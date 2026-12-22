-- Emails are sent by our own functions through the SMTP server the Super Admin enters. Supabase's own mailer is not used.
-- Every customer has a language; invitation, password email and announcements use it.

alter table public.tenant_accounts add column if not exists language text not null default 'en';
alter table public.tenant_accounts add column if not exists announcements boolean not null default true;
create or replace function private.mail_languages() returns text[] language sql immutable as $$ select array['en','sq','de','fr','es','it','tr','pt','ar','ru','zh'] $$;
alter table public.tenant_accounts drop constraint if exists tenant_accounts_language_check;
alter table public.tenant_accounts add constraint tenant_accounts_language_check check (language in ('en','sq','de','fr','es','it','tr','pt','ar','ru','zh'));

-- host, port, username, from_email, from_name. The password is in Vault under the name smtp-password.
alter table public.platform_settings add column if not exists mail jsonb not null default '{}';

-- The links in our emails. Only the hash is stored; a link works once and only until expires_at.
create table if not exists public.mail_links (
  token_hash text primary key check (length(token_hash) = 64),
  user_id uuid not null references auth.users(id) on delete cascade,
  kind text not null check (kind in ('invite','recovery')),
  created_at timestamptz not null default now(), expires_at timestamptz not null, used_at timestamptz);
create index if not exists mail_links_user on public.mail_links (user_id, created_at desc);

create table if not exists public.announcements (
  id uuid primary key, created_by uuid, created_at timestamptz not null default now(), content jsonb not null);
create table if not exists public.announcement_recipients (
  announcement_id uuid not null references public.announcements(id) on delete cascade,
  owner_id uuid not null references public.owners(id) on delete cascade,
  status text not null default 'pending' check (status in ('pending','sending','sent','failed')),
  error text, changed_at timestamptz not null default now(), primary key (announcement_id, owner_id));

-- Nobody reads these directly, only the functions below.
do $$ declare t text; begin
  foreach t in array array['mail_links','announcements','announcement_recipients'] loop
    execute format('alter table public.%I enable row level security', t);
    execute format('revoke all on public.%I from public, anon, authenticated', t);
  end loop;
end $$;

create or replace function public.admin_tenants() returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
begin
  perform private.require_admin();
  return coalesce((select jsonb_agg(jsonb_build_object('id', o.id, 'name', o.display_name, 'email', u.email, 'status', t.status, 'confirmed', to_jsonb(u) ->> 'email_confirmed_at' is not null, 'setup_done', t.setup_done, 'language', t.language, 'announcements', t.announcements, 'services', t.services,
      'created_at', t.created_at, 'last_sign_in_at', to_jsonb(u) ->> 'last_sign_in_at',
      'venues', (select count(*) from public.locations l where l.owner_id = o.id),
      'workers', (select count(*) from public.employees e where e.owner_id = o.id and e.is_active),
      'cameras_total', (select count(*) from public.cameras c where c.owner_id = o.id and c.is_active and c.kind <> 'phone'),
      'cameras_online', (select count(*) from public.cameras c where c.owner_id = o.id and c.kind <> 'phone' and public.camera_is_online(c)),
      'open_risks', (select count(*) from public.activity_records a where a.owner_id = o.id and a.classification <> 'confirmed_sale'
        and a.resolution_status <> 'resolved' and a.occurred_at > now() - interval '48 hours'))
      order by (t.status = 'pending') desc, lower(o.display_name), o.id)
    from public.owners o join public.tenant_accounts t on t.owner_id = o.id join auth.users u on u.id = o.id
    where coalesce(u.raw_app_meta_data ->> 'platform_role', '') <> 'super_admin'), '[]'::jsonb);
end $$;
create or replace function public.admin_tenant(p_owner uuid) returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare v jsonb;
begin
  perform private.require_admin();
  select jsonb_build_object('id', o.id, 'name', o.display_name, 'email', u.email, 'status', t.status, 'confirmed', to_jsonb(u) ->> 'email_confirmed_at' is not null, 'setup_done', t.setup_done, 'language', t.language, 'announcements', t.announcements, 'services', t.services, 'max_venues', t.max_venues,
    'note', t.note, 'ai', public.ai_settings(o.id), 'ai_custom', t.ai <> '{}'::jsonb,
    'venues', (select coalesce(jsonb_agg(jsonb_build_object('id', l.id, 'name', l.name, 'address', l.address, 'is_active', l.is_active,
      'state', private.sub_state(l.id), 'products', (select count(*) from public.location_products lp join public.products p on p.id = lp.product_id where lp.location_id = l.id and p.is_active),
      'has_pin', exists (select 1 from public.venue_pins p where p.location_id = l.id),
      'gateways', (select coalesce(jsonb_agg(jsonb_build_object('id', g.id, 'name', g.name, 'online', private.gateway_online(g), 'last_seen_at', g.last_seen_at, 'version', g.version) order by g.created_at), '[]')
        from public.camera_gateways g where g.location_id = l.id),
      'cameras', (select coalesce(jsonb_agg(jsonb_build_object('id', c.id, 'name', c.name, 'kind', c.kind, 'gateway_id', c.gateway_id, 'has_address', c.credential_ref like 'vault:%',
        'online', public.camera_is_online(c), 'state', c.connection_state, 'last_error', c.last_error_code, 'last_seen_at', c.last_seen_at) order by c.created_at), '[]')
        from public.cameras c where c.location_id = l.id and c.is_active and c.kind <> 'phone')) order by l.created_at), '[]') from public.locations l where l.owner_id = o.id),
    'workers', (select coalesce(jsonb_agg(jsonb_build_object('id', e.id, 'name', e.display_name, 'venue', l.name, 'active', e.is_active) order by e.created_at), '[]')
      from public.employees e join public.locations l on l.id = e.location_id where e.owner_id = o.id)) into v
  from public.owners o join public.tenant_accounts t on t.owner_id = o.id join auth.users u on u.id = o.id where o.id = p_owner;
  if v is null then raise exception 'tenant not found' using errcode = 'P0002'; end if;
  return v;
end $$;

create or replace function public.admin_set_mail_options(p_owner uuid, p_language text, p_announcements boolean) returns void
language plpgsql security definer set search_path = public, pg_temp as $$
begin
  perform private.require_admin();
  if p_language is null or p_language <> all (private.mail_languages()) or p_announcements is null then raise exception 'invalid language' using errcode = '22023'; end if;
  update public.tenant_accounts set language = p_language, announcements = p_announcements where owner_id = p_owner;
  if not found then raise exception 'tenant not found' using errcode = 'P0002'; end if;
  perform private.admin_log(p_owner, 'tenant.emails_changed', jsonb_build_object('language', p_language, 'announcements', p_announcements));
end $$;

-- The mail server. The password goes in and never comes out again, except to our own functions (mail_config).
create or replace function public.admin_mail() returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
begin
  perform private.require_admin();
  return (select jsonb_build_object('host', coalesce(mail ->> 'host', ''), 'port', coalesce((mail ->> 'port')::int, 465), 'username', coalesce(mail ->> 'username', ''),
    'from_email', coalesce(mail ->> 'from_email', ''), 'from_name', coalesce(mail ->> 'from_name', 'Gastro Smart'),
    'has_password', exists (select 1 from vault.secrets where name = 'smtp-password')) from public.platform_settings);
end $$;
create or replace function public.admin_save_mail(p jsonb) returns void
language plpgsql security definer set search_path = public, pg_temp as $$
declare v_host text := lower(trim(coalesce(p ->> 'host', ''))); v_user text := trim(coalesce(p ->> 'username', '')); v_from text := lower(trim(coalesce(p ->> 'from_email', '')));
  v_name text := trim(coalesce(p ->> 'from_name', '')); v_port text := coalesce(p ->> 'port', ''); v_pass text := coalesce(p ->> 'password', ''); v_old jsonb; v_secret uuid;
begin
  perform private.require_admin();
  -- a public host name (no address of an internal machine) and a port that is encrypted from the first byte
  if length(v_host) > 253 or v_host !~ '^([a-z0-9]([a-z0-9-]*[a-z0-9])?[.])+[a-z]{2,}$' or v_host ~ '[.](local|internal|localhost)$' then raise exception 'invalid mail server' using errcode = '22023'; end if;
  if v_port not in ('465', '2465') then raise exception 'invalid port' using errcode = '22023'; end if;
  if length(v_user) not between 1 and 200 or v_user ~ '[[:cntrl:]]' then raise exception 'invalid user name' using errcode = '22023'; end if;
  if length(v_from) > 200 or v_from !~ '^[^[:space:]@<>",;]+@[^[:space:]@<>",;]+[.][^[:space:]@<>",;]+$' then raise exception 'invalid sender address' using errcode = '22023'; end if;
  if length(v_name) not between 1 and 80 or v_name ~ '[[:cntrl:]]' then raise exception 'invalid sender name' using errcode = '22023'; end if;
  if length(v_pass) > 500 then raise exception 'invalid password' using errcode = '22023'; end if;
  select mail into v_old from public.platform_settings for update;
  select id into v_secret from vault.secrets where name = 'smtp-password';
  -- the stored password belongs to the stored server and user: it is never sent anywhere else
  if v_pass = '' and (v_secret is null or v_old ->> 'host' is distinct from v_host or v_old ->> 'username' is distinct from v_user) then raise exception 'password required' using errcode = '22023'; end if;
  if v_pass <> '' then
    if v_secret is null then perform vault.create_secret(v_pass, 'smtp-password'); else perform vault.update_secret(v_secret, v_pass); end if;
  end if;
  update public.platform_settings set mail = jsonb_build_object('host', v_host, 'port', v_port::int, 'username', v_user, 'from_email', v_from, 'from_name', v_name);
  perform private.admin_log(null, 'mail_server.changed', jsonb_build_object('host', v_host, 'username', v_user));
end $$;

-- Announcements. content: {category, url, image, main, texts: {<language>: {title, intro, body, highlight, button}}}
create or replace function public.admin_announcement_audience() returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
begin
  perform private.require_admin();
  return coalesce((select jsonb_object_agg(language, n) from (select t.language, count(*) n from private.announcement_audience() a join public.tenant_accounts t on t.owner_id = a.owner_id group by 1) x), '{}'::jsonb);
end $$;
-- every customer who accepted the invitation and has announcements switched on
create or replace function private.announcement_audience() returns table (owner_id uuid)
language sql stable security definer set search_path = public, pg_temp as $$
  select t.owner_id from public.tenant_accounts t join auth.users u on u.id = t.owner_id
  where t.announcements and t.status <> 'pending' and u.email is not null and to_jsonb(u) ->> 'email_confirmed_at' is not null and coalesce(u.raw_app_meta_data ->> 'platform_role', '') <> 'super_admin' $$;

create or replace function private.check_announcement(p jsonb) returns void language plpgsql immutable set search_path = public, pg_temp as $$
declare k text; x jsonb; v_url text; v_buttons boolean := false;
begin
  if jsonb_typeof(p -> 'texts') is distinct from 'object' or coalesce(p ->> 'category', '') not in ('news','feature','maintenance','important','offer') or not coalesce(p -> 'texts' ? (p ->> 'main'), false) then raise exception 'invalid announcement' using errcode = '22023'; end if;
  for k, x in select * from jsonb_each(p -> 'texts') loop
    if k <> all (private.mail_languages()) or length(trim(coalesce(x ->> 'title', ''))) not between 1 and 150 or length(trim(coalesce(x ->> 'body', ''))) not between 1 and 8000
      or length(coalesce(x ->> 'intro', '')) > 600 or length(coalesce(x ->> 'highlight', '')) > 600 or length(coalesce(x ->> 'button', '')) > 60 then raise exception 'invalid announcement text' using errcode = '22023'; end if;
    v_buttons := v_buttons or trim(coalesce(x ->> 'button', '')) <> '';
  end loop;
  foreach v_url in array array[coalesce(p ->> 'url', ''), coalesce(p ->> 'image', '')] loop
    if v_url <> '' and (length(v_url) > 1000 or v_url !~ '^https://[^[:space:]"<>]+$') then raise exception 'invalid link' using errcode = '22023'; end if;
  end loop;
  if v_buttons and coalesce(p ->> 'url', '') = '' then raise exception 'button without link' using errcode = '22023'; end if;
end $$;
-- p_id comes from the app, so pressing Send twice creates one announcement.
create or replace function public.admin_create_announcement(p_id uuid, p_content jsonb) returns int
language plpgsql security definer set search_path = public, pg_temp as $$
declare n int;
begin
  perform private.require_admin(); perform private.check_announcement(p_content);
  insert into public.announcements (id, created_by, content) values (p_id, auth.uid(), p_content) on conflict (id) do nothing;
  if found then
    insert into public.announcement_recipients (announcement_id, owner_id) select p_id, owner_id from private.announcement_audience();
    perform private.admin_log(null, 'announcement.sent', jsonb_build_object('title', p_content -> 'texts' -> (p_content ->> 'main') ->> 'title'));
  end if;
  select count(*) into n from public.announcement_recipients where announcement_id = p_id;
  return n;
end $$;
create or replace function public.admin_announcements() returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
begin
  perform private.require_admin();
  return coalesce((select jsonb_agg(jsonb_build_object('id', a.id, 'title', a.content -> 'texts' -> (a.content ->> 'main') ->> 'title', 'created_at', a.created_at,
      'sent', (select count(*) from public.announcement_recipients r where r.announcement_id = a.id and r.status = 'sent'),
      'waiting', (select count(*) from public.announcement_recipients r where r.announcement_id = a.id and r.status in ('pending','sending')),
      'failed', (select coalesce(jsonb_agg(jsonb_build_object('name', o.display_name, 'error', r.error) order by o.display_name), '[]') from public.announcement_recipients r join public.owners o on o.id = r.owner_id where r.announcement_id = a.id and r.status = 'failed')) order by a.created_at desc)
    from (select * from public.announcements order by created_at desc limit 30) a), '[]'::jsonb);
end $$;
create or replace function public.admin_retry_announcement(p_id uuid) returns void
language plpgsql security definer set search_path = public, pg_temp as $$
begin
  perform private.require_admin();
  update public.announcement_recipients set status = 'pending', error = null, changed_at = now() where announcement_id = p_id and status = 'failed';
end $$;

-- For our functions only (service role).
create or replace function public.mail_config() returns jsonb
language sql stable security definer set search_path = public, pg_temp as $$
  select p.mail || jsonb_build_object('password', s.decrypted_secret) from public.platform_settings p join vault.decrypted_secrets s on s.name = 'smtp-password' where p.mail ? 'host' $$;
create or replace function public.mail_person(p_user uuid) returns jsonb
language sql stable security definer set search_path = public, pg_temp as $$
  select jsonb_build_object('id', u.id, 'email', u.email, 'name', coalesce(nullif(o.display_name, ''), nullif(u.raw_user_meta_data ->> 'name', ''), split_part(u.email, '@', 1)), 'language', coalesce(t.language, 'en'),
    'timezone', coalesce((select l.timezone from public.locations l where l.owner_id = u.id order by l.created_at limit 1), 'UTC'))
  from auth.users u left join public.owners o on o.id = u.id left join public.tenant_accounts t on t.owner_id = u.id where u.id = p_user $$;
-- Returns false when too many password emails were asked for: 3 in 15 minutes for one person, 100 an hour for everybody.
create or replace function public.mail_link_create(p_hash text, p_user uuid, p_kind text, p_minutes int, p_limited boolean) returns boolean
language plpgsql security definer set search_path = public, pg_temp as $$
begin
  if p_limited then
    perform pg_advisory_xact_lock(7340019);
    if (select count(*) from public.mail_links where user_id = p_user and kind = p_kind and created_at > now() - interval '15 minutes') >= 3
      or (select count(*) from public.mail_links where kind = p_kind and created_at > now() - interval '1 hour') >= 100 then return false; end if;
  end if;
  delete from public.mail_links where expires_at < now() - interval '30 days';
  if p_kind = 'invite' then update public.mail_links set expires_at = now() where user_id = p_user and kind = 'invite' and used_at is null and expires_at > now(); end if;
  insert into public.mail_links (token_hash, user_id, kind, expires_at) values (p_hash, p_user, p_kind, now() + make_interval(mins => p_minutes));
  return true;
end $$;
create or replace function public.mail_link_use(p_hash text, p_kind text) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare v_user uuid;
begin
  update public.mail_links set used_at = now() where token_hash = p_hash and kind = p_kind and used_at is null and expires_at > now() returning user_id into v_user;
  return case when v_user is null then null else public.mail_person(v_user) end;
end $$;
-- the sign-in server was not reachable: the link stays usable
create or replace function public.mail_link_release(p_hash text) returns void
language sql security definer set search_path = public, pg_temp as $$ update public.mail_links set used_at = null where token_hash = p_hash and used_at > now() - interval '5 minutes' $$;
-- Takes the next few recipients. Whoever was taken and never reported back may have the email already, so they are shown as failed and not sent twice.
create or replace function public.announcement_claim(p_id uuid, p_limit int) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare v jsonb;
begin
  update public.announcement_recipients set status = 'failed', error = 'interrupted', changed_at = now() where announcement_id = p_id and status = 'sending' and changed_at < now() - interval '4 minutes';
  with next as (select owner_id from public.announcement_recipients where announcement_id = p_id and status = 'pending' order by owner_id limit p_limit for update skip locked),
    taken as (update public.announcement_recipients r set status = 'sending', changed_at = now() from next where r.announcement_id = p_id and r.owner_id = next.owner_id returning r.owner_id)
  select coalesce(jsonb_agg(public.mail_person(owner_id)), '[]') into v from taken;
  return jsonb_build_object('people', v, 'content', (select content from public.announcements where id = p_id), 'created_at', (select created_at from public.announcements where id = p_id));
end $$;
create or replace function public.announcement_mark(p_id uuid, p_owner uuid, p_error text) returns void
language sql security definer set search_path = public, pg_temp as $$
  update public.announcement_recipients set status = case when p_error is null then 'sent' else 'failed' end, error = left(p_error, 200), changed_at = now() where announcement_id = p_id and owner_id = p_owner and status = 'sending' $$;
create or replace function public.announcement_left(p_id uuid) returns int
language sql stable security definer set search_path = public, pg_temp as $$ select count(*)::int from public.announcement_recipients where announcement_id = p_id and status in ('pending','sending') $$;

revoke all on function private.mail_languages(), private.announcement_audience(), private.check_announcement(jsonb) from public, anon, authenticated;
do $$ declare f text; begin
  foreach f in array array['admin_tenants()','admin_tenant(uuid)','admin_set_mail_options(uuid,text,boolean)','admin_mail()','admin_save_mail(jsonb)','admin_announcement_audience()','admin_create_announcement(uuid,jsonb)','admin_announcements()','admin_retry_announcement(uuid)'] loop
    execute format('revoke all on function public.%s from public, anon', f);
    execute format('grant execute on function public.%s to authenticated', f);
  end loop;
  foreach f in array array['mail_config()','mail_person(uuid)','mail_link_create(text,uuid,text,int,boolean)','mail_link_use(text,text)','mail_link_release(text)','announcement_claim(uuid,int)','announcement_mark(uuid,uuid,text)','announcement_left(uuid)'] loop
    execute format('revoke all on function public.%s from public, anon, authenticated', f);
    execute format('grant execute on function public.%s to service_role', f);
  end loop;
end $$;
