-- Notifications that arrive with the app closed. The phone or browser of an owner gives an address of Apple, Google, Mozilla or Microsoft; the function
-- "push" sends there, encrypted for that one device (Web Push, RFC 8291). Safe to run twice.
create table if not exists public.push_devices (id uuid primary key default gen_random_uuid(), owner_id uuid not null references public.owners(id) on delete cascade, endpoint text not null unique, p256dh text not null, auth text not null,
  language text not null default 'sq' check (language in ('sq', 'en')), created_at timestamptz not null default now(), last_sent_at timestamptz);
create index if not exists push_devices_owner on public.push_devices (owner_id);
create table if not exists public.push_outbox (id uuid primary key default gen_random_uuid(), owner_id uuid not null references public.owners(id) on delete cascade, kind text not null check (kind in ('activity', 'camera', 'test')),
  activity_id uuid references public.activity_records(id) on delete cascade, camera_id uuid references public.cameras(id) on delete cascade, created_at timestamptz not null default now(), claimed_at timestamptz, attempts int not null default 0);
create index if not exists push_outbox_age on public.push_outbox (created_at);
alter table public.push_devices enable row level security; alter table public.push_outbox enable row level security;
revoke all on public.push_devices, public.push_outbox from public, anon, authenticated; grant all on public.push_devices, public.push_outbox to service_role;
alter table public.cameras add column if not exists offline_told boolean not null default false;
alter table public.platform_settings add column if not exists push_key text, add column if not exists push_url text;       -- both public: the key to subscribe with, the address of the function

create or replace function public.push_setup() returns jsonb language plpgsql stable security definer set search_path = public, pg_temp as $$
begin
  if auth.uid() is null then raise exception 'not allowed' using errcode = '42501'; end if;
  return (select jsonb_build_object('key', push_key, 'web', web_url) from public.platform_settings limit 1);
end $$;
create or replace function private.push_owner() returns uuid language plpgsql stable security definer set search_path = public, pg_temp as $$
begin
  if auth.uid() is null or coalesce(auth.jwt() ->> 'app_role', '') = 'employee' or not exists (select 1 from public.owners where id = auth.uid()) or public.is_platform_admin() then raise exception 'not allowed' using errcode = '42501'; end if;
  return auth.uid();
end $$;
create or replace function public.push_subscribe(p_endpoint text, p_p256dh text, p_auth text, p_language text) returns void language plpgsql security definer set search_path = public, pg_temp as $$
declare o uuid := private.push_owner();
begin
  -- only the push services of the browsers: the server must not be sent anywhere else
  if p_endpoint is null or length(p_endpoint) > 1000 or p_endpoint !~ '^https://(fcm\.googleapis\.com|[a-z0-9-]+\.push\.apple\.com|updates\.push\.services\.mozilla\.com|[a-z0-9.-]+\.notify\.windows\.com)/[^[:space:]]+$'
    or coalesce(p_p256dh, '') !~ '^[A-Za-z0-9_-]{87}$' or coalesce(p_auth, '') !~ '^[A-Za-z0-9_-]{22}$' then raise exception 'invalid device' using errcode = '22023'; end if;
  insert into public.push_devices (owner_id, endpoint, p256dh, auth, language) values (o, p_endpoint, p_p256dh, p_auth, case when p_language = 'en' then 'en' else 'sq' end)
    on conflict (endpoint) do update set owner_id = excluded.owner_id, p256dh = excluded.p256dh, auth = excluded.auth, language = excluded.language;
  delete from public.push_devices where owner_id = o and id in (select id from public.push_devices where owner_id = o order by created_at desc offset 20);
end $$;
create or replace function public.push_unsubscribe(p_endpoint text) returns void language plpgsql security definer set search_path = public, pg_temp as $$
declare o uuid := private.push_owner(); begin delete from public.push_devices where owner_id = o and endpoint = p_endpoint; end $$;

/* Wakes the function. A problem here must never stop a sale from being saved; the cleanup every five minutes sends what is left. */
create or replace function private.push_wake() returns void language plpgsql security definer set search_path = public, pg_temp as $$
declare u text := (select push_url from public.platform_settings limit 1); k text;
begin
  if u is null or to_regnamespace('net') is null then return; end if;
  execute 'select decrypted_secret from vault.decrypted_secrets where name = ''sweeper_key''' into k;
  if k is not null then execute 'select net.http_post(url := $1, body := ''{}''::jsonb, headers := jsonb_build_object(''Content-Type'', ''application/json'', ''x-sweeper-key'', $2))' using u, k; end if;
exception when others then raise warning 'push: %', sqlerrm; end $$;
create or replace function private.push_wants(p_owner uuid, p_location uuid, p_what text) returns boolean language sql stable security definer set search_path = public, pg_temp as $$
  select exists (select 1 from public.push_devices where owner_id = p_owner) and coalesce((select n.enabled and not p_location = any (n.muted_location_ids) and
    case p_what when 'suspicious' then n.suspicious when 'action_required' then n.action_required when 'confirmed_sale' then n.confirmed_sale else n.camera_offline end from public.notification_prefs n where n.owner_id = p_owner), p_what <> 'confirmed_sale') $$;
create or replace function private.push_activity() returns trigger language plpgsql security definer set search_path = public, pg_temp as $$
begin
  -- what a box sends after a long outage is history, not news
  if new.occurred_at > now() - interval '1 hour' and private.push_wants(new.owner_id, new.location_id, new.classification) then
    insert into public.push_outbox (owner_id, kind, activity_id) values (new.owner_id, 'activity', new.id); perform private.push_wake();
  end if;
  return null;
exception when others then raise warning 'push: %', sqlerrm; return null; end $$;
drop trigger if exists push_activity on public.activity_records;
create trigger push_activity after insert on public.activity_records for each row execute function private.push_activity();
create or replace function public.push_test() returns void language plpgsql security definer set search_path = public, pg_temp as $$
declare o uuid := private.push_owner();
begin
  if not exists (select 1 from public.push_devices where owner_id = o) then raise exception 'no device' using errcode = 'P0002'; end if;
  if exists (select 1 from public.push_outbox where owner_id = o and kind = 'test' and created_at > now() - interval '15 seconds') then raise exception 'wait a moment' using errcode = '54000'; end if;
  insert into public.push_outbox (owner_id, kind) values (o, 'test'); perform private.push_wake();
end $$;

-- ===== for the function "push" =====
/* Cameras without a sign of life for five minutes, once each until they are back. */
create or replace function public.push_cameras() returns void language plpgsql security definer set search_path = public, pg_temp as $$
begin
  if auth.role() is distinct from 'service_role' then raise exception 'trusted only' using errcode = '42501'; end if;
  update public.cameras c set offline_told = false where c.offline_told and public.camera_is_online(c);
  with lost as (update public.cameras c set offline_told = true where not c.offline_told and c.is_active and c.kind <> 'phone' and c.connection_state <> 'unconfigured' and not public.camera_is_online(c)
    and c.last_seen_at < now() - interval '5 minutes' returning c.id, c.owner_id, c.location_id, c.last_seen_at)
  insert into public.push_outbox (owner_id, kind, camera_id) select owner_id, 'camera', id from lost where last_seen_at > now() - interval '1 day' and private.push_wants(owner_id, location_id, 'camera_offline');
end $$;
/* Every message is given out once; if it was not confirmed, again after two minutes, three times at most. */
create or replace function public.push_claim() returns jsonb language plpgsql security definer set search_path = public, pg_temp as $$
declare ids uuid[];
begin
  if auth.role() is distinct from 'service_role' then raise exception 'trusted only' using errcode = '42501'; end if;
  delete from public.push_outbox where created_at < now() - interval '1 hour' or attempts >= 3 and claimed_at < now() - interval '2 minutes';
  with next as (select id from public.push_outbox where attempts < 3 and (claimed_at is null or claimed_at < now() - interval '2 minutes') order by created_at limit 100 for update skip locked)
  , given as (update public.push_outbox b set claimed_at = now(), attempts = attempts + 1 from next where b.id = next.id returning b.id) select array_agg(id) into ids from given;
  return (select coalesce(jsonb_agg(jsonb_build_object('id', b.id, 'kind', b.kind, 'activity', a.id, 'classification', a.classification, 'what', a.kind, 'title', a.title, 'product', a.product_name, 'camera', c.name, 'venue', l.name,
      'devices', (select coalesce(jsonb_agg(jsonb_build_object('id', d.id, 'endpoint', d.endpoint, 'p256dh', d.p256dh, 'auth', d.auth, 'language', d.language)), '[]') from public.push_devices d where d.owner_id = b.owner_id)) order by b.created_at), '[]')
    from public.push_outbox b left join public.activity_records a on a.id = b.activity_id left join public.cameras c on c.id = b.camera_id left join public.locations l on l.id = coalesce(a.location_id, c.location_id) where b.id = any (ids));
end $$;
create or replace function public.push_done(p_ids uuid[], p_reached uuid[], p_gone uuid[]) returns void language plpgsql security definer set search_path = public, pg_temp as $$
begin
  if auth.role() is distinct from 'service_role' then raise exception 'trusted only' using errcode = '42501'; end if;
  delete from public.push_outbox where id = any (p_ids); update public.push_devices set last_sent_at = now() where id = any (p_reached); delete from public.push_devices where id = any (p_gone);
end $$;
revoke all on function private.push_owner(), private.push_wake(), private.push_wants(uuid, uuid, text), private.push_activity() from public, anon, authenticated;
revoke all on function public.push_cameras(), public.push_claim(), public.push_done(uuid[], uuid[], uuid[]) from public, anon, authenticated; grant execute on function public.push_cameras(), public.push_claim(), public.push_done(uuid[], uuid[], uuid[]) to service_role;
revoke all on function public.push_setup(), public.push_subscribe(text, text, text, text), public.push_unsubscribe(text), public.push_test() from public, anon;
grant execute on function public.push_setup(), public.push_subscribe(text, text, text, text), public.push_unsubscribe(text), public.push_test() to authenticated;
