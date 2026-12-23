-- 1. An employee is invited by name and email. Only email and code together open the invitation, and nobody sees a list of venues
--    before that. 2. The Super Admin hears about a silent recorder box. 3. Products have a photo, and every sale shows it.
-- Safe to run twice.

-- ===== 1. Invitation: name (label), email, code =====
-- email: encrypted for the owner like the name. email_lookup: a keyed hash the server can compare, but nobody can turn back into the address.
alter table public.join_codes add column if not exists email text, add column if not exists email_lookup text;
alter table public.employees add column if not exists email text, add column if not exists email_lookup text;
do $$ declare t text; begin
  foreach t in array array['join_codes', 'employees'] loop
    execute format('alter table public.%1$I drop constraint if exists %1$s_email_or_sealed, add constraint %1$s_email_or_sealed check (length(email) between 3 and 200 or (private.is_sealed(email) and length(email) <= 1200))', t);
    execute format('alter table public.%1$I drop constraint if exists %1$s_email_lookup_check, add constraint %1$s_email_lookup_check check (email_lookup ~ ''^[0-9a-f]{64}$'')', t);
    execute format('drop trigger if exists only_sealed_email on public.%1$I; create trigger only_sealed_email before insert or update of email on public.%1$I for each row when (new.email is not null) execute function private.only_sealed(''email'')', t);
  end loop;
end $$;
create unique index if not exists employees_one_per_email on public.employees (location_id, email_lookup) where email_lookup is not null;
create index if not exists employees_by_email on public.employees (email_lookup) where email_lookup is not null;
grant select (email) on public.employees, public.join_codes to authenticated;      -- never email_lookup
-- invitations without an email cannot be used any more
update public.join_codes set revoked_at = now() where email_lookup is null and revoked_at is null;

-- wrong codes and PINs, counted per email and per network; only the server functions see this
create table if not exists public.worker_sign_ins (id bigint generated always as identity primary key, who text not null, client_key text not null, success boolean not null, attempted_at timestamptz not null default now());
create index if not exists worker_sign_ins_who on public.worker_sign_ins (who, attempted_at desc);
create index if not exists worker_sign_ins_client on public.worker_sign_ins (client_key, attempted_at desc);
alter table public.worker_sign_ins enable row level security;
revoke all on public.worker_sign_ins from public, anon, authenticated;
grant select, insert, update, delete on public.worker_sign_ins to service_role;

drop function if exists public.redeem_join_code(text, text, jsonb, jsonb);
/* The name comes from the invitation. Whoever is invited again to the same venue keeps the entry and gets the new PIN and the new rights. */
create or replace function public.redeem_join_code(p_code_hash text, p_email_lookup text, p_pin_hash text, p_pin_lookups jsonb) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare c public.join_codes; v_location uuid; v_employee uuid; v_ids uuid[] := '{}';
begin
  if auth.role() is distinct from 'service_role' then raise exception 'trusted redemption only' using errcode = '42501'; end if;
  select * into c from public.join_codes where code_hash = p_code_hash and email_lookup = p_email_lookup for update;
  if not found or c.revoked_at is not null or c.expires_at <= now() or c.uses >= c.max_uses then raise exception 'invitation is invalid, expired, revoked, or exhausted' using errcode = 'P0002'; end if;
  if coalesce(p_pin_hash, '') = '' or jsonb_typeof(p_pin_lookups) is distinct from 'object' then raise exception 'invalid worker credentials' using errcode = '22023'; end if;
  foreach v_location in array c.location_ids loop
    if coalesce(p_pin_lookups ->> v_location::text, '') = '' then raise exception 'missing venue PIN material' using errcode = '22023'; end if;
    insert into public.employees as e (owner_id, location_id, display_name, role, extra_permissions, pin_hash, pin_lookup, email, email_lookup)
      values (c.owner_id, v_location, c.label, 'employee', c.permissions, p_pin_hash, p_pin_lookups ->> v_location::text, c.email, c.email_lookup)
      on conflict (location_id, email_lookup) where email_lookup is not null do update set display_name = excluded.display_name, extra_permissions = excluded.extra_permissions,
        pin_hash = excluded.pin_hash, pin_lookup = excluded.pin_lookup, email = excluded.email, is_active = true
      returning e.id into v_employee;
    update public.employee_sessions set revoked_at = now() where employee_id = v_employee and revoked_at is null;
    insert into public.join_code_redemptions (join_code_id, owner_id, location_id, employee_id) values (c.id, c.owner_id, v_location, v_employee);
    v_ids := array_append(v_ids, v_employee);
    insert into public.audit_log (owner_id, location_id, actor_type, action, entity, entity_id, details)
      values (c.owner_id, v_location, 'system', 'join_code.redeemed', 'employee', v_employee::text, jsonb_build_object('join_code_id', c.id, 'scope', c.scope));
  end loop;
  update public.join_codes set uses = uses + 1 where id = c.id;
  return jsonb_build_object('employee_ids', to_jsonb(v_ids), 'location_ids', to_jsonb(c.location_ids));
end $$;
revoke all on function public.redeem_join_code(text, text, text, jsonb) from public, anon, authenticated;
grant execute on function public.redeem_join_code(text, text, text, jsonb) to service_role;

CREATE OR REPLACE FUNCTION public.my_keys()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
declare v uuid := private.require_owner();
begin
  return jsonb_build_object('keys', (select jsonb_build_object('public_key', public_key, 'by_password', by_password, 'by_recovery', by_recovery) from public.owner_keys where owner_id = v),
    'readable', (select count(*) from public.employees where owner_id = v and not private.is_sealed(display_name)) + (select count(*) from public.activity_review_notes where owner_id = v and not private.is_sealed(note))
      + (select count(*) from public.join_codes where owner_id = v and not private.is_sealed(label))
      + (select count(*) from public.employees where owner_id = v and email is not null and not private.is_sealed(email)) + (select count(*) from public.join_codes where owner_id = v and email is not null and not private.is_sealed(email)));
end $function$;

CREATE OR REPLACE FUNCTION public.my_readable_texts()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
declare v uuid := private.require_owner();
begin
  return (select coalesce(jsonb_agg(x), '[]') from (
    select 'employee' kind, id, display_name text from public.employees where owner_id = v and not private.is_sealed(display_name)
    union all select 'note', id, note from public.activity_review_notes where owner_id = v and not private.is_sealed(note)
    union all select 'label', id, label from public.join_codes where owner_id = v and not private.is_sealed(label)
    union all select 'employee_email', id, email from public.employees where owner_id = v and email is not null and not private.is_sealed(email)
    union all select 'label_email', id, email from public.join_codes where owner_id = v and email is not null and not private.is_sealed(email) limit 500) x);
end $function$;

CREATE OR REPLACE FUNCTION public.seal_my_texts(p jsonb)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
declare v uuid := private.require_owner(); x jsonb;
begin
  if jsonb_typeof(p) is distinct from 'array' or jsonb_array_length(p) > 500 then raise exception 'invalid texts' using errcode = '22023'; end if;
  for x in select * from jsonb_array_elements(p) loop
    if not private.is_sealed(x ->> 'text') then raise exception 'personal data has to be encrypted' using errcode = '22023'; end if;
    if x ->> 'kind' = 'employee' then update public.employees set display_name = x ->> 'text' where id = (x ->> 'id')::uuid and owner_id = v;
    elsif x ->> 'kind' = 'note' then update public.activity_review_notes set note = x ->> 'text' where id = (x ->> 'id')::uuid and owner_id = v;
    elsif x ->> 'kind' = 'label' then update public.join_codes set label = x ->> 'text' where id = (x ->> 'id')::uuid and owner_id = v;
    elsif x ->> 'kind' = 'employee_email' then update public.employees set email = x ->> 'text' where id = (x ->> 'id')::uuid and owner_id = v;
    elsif x ->> 'kind' = 'label_email' then update public.join_codes set email = x ->> 'text' where id = (x ->> 'id')::uuid and owner_id = v;
    else raise exception 'invalid texts' using errcode = '22023'; end if;
  end loop;
end $function$;

drop function if exists public.owner_list_workers();
CREATE OR REPLACE FUNCTION public.owner_list_workers()
 RETURNS TABLE(employee_id uuid, location_id uuid, display_name text, role text, permissions text[], active boolean, created_at timestamp with time zone, email text)
 LANGUAGE sql
 STABLE
 SET search_path TO 'public'
AS $function$
  select e.id,e.location_id,e.display_name,e.role,
    coalesce(array(select g from unnest(coalesce(e.extra_permissions,'{}'::text[])) g where g=any(coalesce(l.employee_permissions,'{}'::text[])) order by g),'{}'::text[]),e.is_active,e.created_at,e.email
  from public.employees e join public.locations l on l.id=e.location_id and l.owner_id=e.owner_id
  where e.owner_id = auth.uid() and not public.is_employee_session()
  order by e.created_at desc
$function$;

-- ===== 2. Recorder boxes that went silent =====
alter table public.platform_settings add column if not exists alerts jsonb not null default '{"on": true, "language": "sq"}';
create table if not exists public.gateway_alerts (
  id uuid primary key default gen_random_uuid(), gateway_id text not null references public.camera_gateways(id) on delete cascade, owner_id uuid not null references public.owners(id) on delete cascade,
  offline_since timestamptz not null, told_at timestamptz, back_at timestamptz, told_back_at timestamptz, created_at timestamptz not null default now());
create unique index if not exists gateway_alerts_open on public.gateway_alerts (gateway_id) where back_at is null;
alter table public.gateway_alerts enable row level security;
revoke all on public.gateway_alerts from public, anon, authenticated;

/* Ten minutes without a sign of life, only at venues that are open and paid. A box that was never connected is not a problem yet. */
create or replace function private.gateway_silent(g public.camera_gateways) returns boolean language sql stable security definer set search_path = public, pg_temp as $$
  select coalesce(g.last_seen_at < now() - interval '10 minutes', false) and coalesce((select l.is_active from public.locations l where l.id = g.location_id), false) and public.venue_allows(g.location_id) $$;

/* Every five minutes, from the retention-sweeper. Remembers what is new and says which emails are still missing. */
create or replace function public.gateway_alerts_due() returns jsonb language plpgsql security definer set search_path = public, pg_temp as $$
declare s jsonb := (select alerts from public.platform_settings);
begin
  insert into public.gateway_alerts (gateway_id, owner_id, offline_since) select g.id, g.owner_id, g.last_seen_at from public.camera_gateways g where private.gateway_silent(g) on conflict do nothing;
  update public.gateway_alerts a set back_at = now() from public.camera_gateways g where g.id = a.gateway_id and a.back_at is null and (private.gateway_online(g) or not private.gateway_silent(g) and g.last_seen_at < now() - interval '10 minutes');
  delete from public.gateway_alerts where back_at < now() - interval '30 days';
  if not coalesce((s ->> 'on')::boolean, true) then return jsonb_build_object('people', '[]'::jsonb, 'offline', '[]'::jsonb, 'back', '[]'::jsonb); end if;
  return jsonb_build_object('language', s ->> 'language',
    'people', (select coalesce(jsonb_agg(u.email order by u.email), '[]') from auth.users u where u.raw_app_meta_data ->> 'platform_role' = 'super_admin' and u.email is not null),
    'offline', (select coalesce(jsonb_agg(x order by x ->> 'since'), '[]') from (select jsonb_build_object('id', a.id, 'tenant', o.display_name, 'email', u.email, 'venue', l.name, 'box', g.name, 'since', a.offline_since, 'timezone', l.timezone) x
      from public.gateway_alerts a join public.camera_gateways g on g.id = a.gateway_id join public.locations l on l.id = g.location_id join public.owners o on o.id = a.owner_id join auth.users u on u.id = a.owner_id
      where a.told_at is null and a.back_at is null) q),
    'back', (select coalesce(jsonb_agg(x order by x ->> 'since'), '[]') from (select jsonb_build_object('id', a.id, 'tenant', o.display_name, 'email', u.email, 'venue', l.name, 'box', g.name, 'since', a.offline_since, 'until', a.back_at, 'timezone', l.timezone) x
      from public.gateway_alerts a join public.camera_gateways g on g.id = a.gateway_id join public.locations l on l.id = g.location_id join public.owners o on o.id = a.owner_id join auth.users u on u.id = a.owner_id
      where a.told_at is not null and a.back_at is not null and a.told_back_at is null and private.gateway_online(g)) q));
end $$;
create or replace function public.gateway_alerts_told(p_offline uuid[], p_back uuid[]) returns void language sql security definer set search_path = public, pg_temp as $$
  update public.gateway_alerts set told_at = coalesce(told_at, now()), told_back_at = case when id = any (p_back) then now() else told_back_at end where id = any (p_offline || p_back) $$;
revoke all on function public.gateway_alerts_due(), public.gateway_alerts_told(uuid[], uuid[]), private.gateway_silent(public.camera_gateways) from public, anon, authenticated;
grant execute on function public.gateway_alerts_due(), public.gateway_alerts_told(uuid[], uuid[]) to service_role;

create or replace function public.admin_set_alerts(p_on boolean, p_language text) returns void language plpgsql security definer set search_path = public, pg_temp as $$
begin
  perform private.require_admin();
  if p_on is null or p_language is null or p_language not in ('sq', 'en') then raise exception 'invalid alerts' using errcode = '22023'; end if;
  update public.platform_settings set alerts = jsonb_build_object('on', p_on, 'language', p_language) where id;
end $$;
CREATE OR REPLACE FUNCTION public.admin_system()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
begin
  perform private.require_admin();
  return jsonb_build_object('new_account_status', (select new_account_status from public.platform_settings), 'ai', public.ai_settings(null),
    'tenants_active', (select count(*) from public.tenant_accounts t join auth.users u on u.id = t.owner_id where t.status = 'active' and coalesce(u.raw_app_meta_data ->> 'platform_role', '') <> 'super_admin'),
    'tenants_pending', (select count(*) from public.tenant_accounts where status = 'pending'),
    'cameras_total', (select count(*) from public.cameras c where c.is_active and c.kind <> 'phone'),
    'cameras_online', (select count(*) from public.cameras c where c.kind <> 'phone' and public.camera_is_online(c)),
    'gateways_total', (select count(*) from public.camera_gateways), 'gateways_online', (select count(*) from public.camera_gateways g where private.gateway_online(g)),
    'alerts', (select alerts from public.platform_settings),
    'boxes_offline', (select coalesce(jsonb_agg(jsonb_build_object('tenant_id', g.owner_id, 'tenant', o.display_name, 'venue', l.name, 'box', g.name, 'last_seen_at', g.last_seen_at, 'told_at', a.told_at) order by g.last_seen_at), '[]')
      from public.camera_gateways g join public.locations l on l.id = g.location_id join public.owners o on o.id = g.owner_id left join public.gateway_alerts a on a.gateway_id = g.id and a.back_at is null where private.gateway_silent(g)),
    'deletions_failed', (select count(*) from public.recordings where deletion_status = 'failed'),
    'recordings_overdue', (select count(*) from public.recordings where deleted_at is null and expires_at < now() - interval '15 minutes'),
    'camera_problems', (select coalesce(jsonb_agg(x), '[]') from (select jsonb_build_object('tenant_id', c.owner_id, 'tenant', o.display_name, 'venue', l.name, 'camera', c.name, 'state', c.connection_state, 'error', c.last_error_code, 'last_seen_at', c.last_seen_at) x
      from public.cameras c join public.locations l on l.id = c.location_id join public.owners o on o.id = c.owner_id
      where c.is_active and c.kind <> 'phone' and c.connection_state <> 'unconfigured' and not public.camera_is_online(c) order by c.last_seen_at desc nulls last limit 50) p),
    'log', (select coalesce(jsonb_agg(x), '[]') from (select jsonb_build_object('at', a.at, 'action', a.action, 'tenant', o.display_name, 'details', a.details) x
      from public.platform_audit a left join public.owners o on o.id = a.owner_id order by a.at desc limit 50) q));
end $function$;

-- ===== 3. Product photos: <owner>/products/<product>.jpg in reference-images =====
alter table public.activity_records add column if not exists product_id uuid references public.products(id) on delete set null;
/* The boxes report a product by name. */
create or replace function private.activity_product() returns trigger language plpgsql security definer set search_path = public, pg_temp as $$
begin
  if new.product_id is null and new.product_name is not null then
    new.product_id := (select p.id from public.products p where p.owner_id = new.owner_id and lower(trim(p.name)) = lower(trim(new.product_name)) order by p.is_active desc, p.created_at desc limit 1);
  elsif new.product_id is not null and not exists (select 1 from public.products p where p.id = new.product_id and p.owner_id = new.owner_id) then new.product_id := null; end if;
  return new;
end $$;
revoke all on function private.activity_product() from public, anon, authenticated;
drop trigger if exists activity_product on public.activity_records;
create trigger activity_product before insert on public.activity_records for each row execute function private.activity_product();
update public.activity_records a set product_id = (select p.id from public.products p where p.owner_id = a.owner_id and lower(trim(p.name)) = lower(trim(a.product_name)) order by p.is_active desc, p.created_at desc limit 1)
  where a.product_id is null and a.product_name is not null;

drop function if exists public.activity_page(uuid,text[],text,uuid,timestamptz,timestamptz,text,timestamptz,uuid,integer);
CREATE OR REPLACE FUNCTION public.activity_page(p_location uuid DEFAULT NULL::uuid, p_classifications text[] DEFAULT NULL::text[], p_status text DEFAULT NULL::text, p_camera uuid DEFAULT NULL::uuid, p_from timestamp with time zone DEFAULT NULL::timestamp with time zone, p_to timestamp with time zone DEFAULT NULL::timestamp with time zone, p_query text DEFAULT NULL::text, p_before timestamp with time zone DEFAULT NULL::timestamp with time zone, p_before_id uuid DEFAULT NULL::uuid, p_limit integer DEFAULT 30)
 RETURNS TABLE(id uuid, location_id uuid, venue_name text, camera_id uuid, camera_name text, product_name text, classification text, kind text, title text, description text, occurred_at timestamp with time zone, confidence double precision, status text, has_recording boolean, product_id uuid)
 LANGUAGE sql
 STABLE
 SET search_path TO 'public', 'pg_temp'
AS $function$
  select a.id, a.location_id, l.name, a.camera_id, a.camera_name, a.product_name, a.classification, a.kind, a.title, a.description,
         a.occurred_at, a.confidence::float8, a.resolution_status, a.evidence_recording_id is not null, a.product_id
  from public.activity_records a join public.locations l on l.id = a.location_id
  where (p_location is null or a.location_id = p_location)
    and (p_classifications is null or a.classification = any (p_classifications))
    and (p_status is null or a.resolution_status = p_status or (p_status = 'unresolved' and a.resolution_status <> 'resolved')) and (p_camera is null or a.camera_id = p_camera)
    and (p_from is null or a.occurred_at >= p_from) and (p_to is null or a.occurred_at < p_to)
    and (nullif(trim(p_query), '') is null or strpos(lower(concat_ws(' ', a.title, a.description, a.product_name, a.camera_name, l.name)), lower(trim(p_query))) > 0)
    and (p_before is null or (a.occurred_at, a.id) < (p_before, coalesce(p_before_id, 'ffffffff-ffff-ffff-ffff-ffffffffffff'::uuid)))
  order by a.occurred_at desc, a.id desc limit least(greatest(p_limit, 1), 100) $function$;

CREATE OR REPLACE FUNCTION public.activity_detail(p_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
declare a public.activity_records; v_employee boolean := public.is_employee_session(); r public.recordings;
begin
  select * into a from public.activity_records where id = p_id and occurred_at > now() - interval '48 hours' and case
    when v_employee then location_id = public.auth_location_id() and public.has_permission('activities.view') else owner_id = public.auth_owner_id() end;
  if a.id is null or not public.venue_allows(a.location_id) then raise exception 'Activity unavailable' using errcode = 'P0002'; end if;
  select * into r from public.recordings where id = a.evidence_recording_id;
  return jsonb_build_object(
    'id', a.id, 'location_id', a.location_id, 'venue_name', (select name from public.locations where id = a.location_id), 'camera_id', a.camera_id,
    'camera_name', a.camera_name, 'product_name', a.product_name, 'product_id', a.product_id, 'classification', a.classification, 'kind', a.kind, 'title', a.title,
    'description', a.description, 'occurred_at', a.occurred_at, 'confidence', a.confidence, 'status', a.resolution_status, 'fill_state', a.fill_state,
    'recording', case when r.id is null then 'none' when r.deleted_at is not null or r.expires_at <= now() then 'expired' else 'available' end,
    'recording_started_at', r.started_at,
    'timeline', (select coalesce(jsonb_agg(x order by x ->> 'at'), '[]') from (
        select jsonb_build_object('at', a.created_at, 'action', 'created', 'actor', 'system') x
        union all select jsonb_build_object('at', g.created_at, 'action', g.action, 'actor',
          case when g.actor_id = a.owner_id then 'owner' else coalesce((select e.display_name from public.employees e where e.id = g.actor_id), 'worker') end)
          from public.activity_audit_log g where g.activity_id = a.id) t),
    'notes', case when v_employee and not public.has_permission('activities.note') then '[]'::jsonb else (
        select coalesce(jsonb_agg(jsonb_build_object('at', n.created_at, 'text', n.note) order by n.created_at), '[]')
        from public.activity_review_notes n where n.activity_id = a.id) end,
    'related', (select coalesce(jsonb_agg(jsonb_build_object('id', b.id, 'classification', b.classification, 'title', b.title, 'occurred_at', b.occurred_at, 'status', b.resolution_status)
        order by b.occurred_at desc), '[]') from (select * from public.activity_records b where b.owner_id = a.owner_id and b.id <> a.id
        and b.occurred_at > now() - interval '48 hours' and b.pattern_key = a.pattern_key order by b.occurred_at desc limit 20) b));
end $function$;

CREATE OR REPLACE FUNCTION public.owner_report(p_from date, p_to date, p_location uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
declare v_owner uuid := private.require_owner(); v jsonb; n int := p_to - p_from + 1;
begin
  perform private.check_period(p_from, p_to);
  if p_location is not null and not exists (select 1 from public.locations where id = p_location and owner_id = v_owner) then raise exception 'venue not found' using errcode = 'P0002'; end if;
  with venues as (select id, name, timezone, created_at from public.locations where owner_id = v_owner and (p_location is null or id = p_location)),
  every as (select s.location_id, s.product_id, s.variant_id, s.quantity, s.unit_price, s.quantity * coalesce(s.unit_price, 0) amount, s.occurred_at at time zone l.timezone as at
    from public.sales s join venues l on l.id = s.location_id where s.occurred_at >= (p_from - n - 1)::timestamptz and s.occurred_at < (p_to + 2)::timestamptz),
  s as (select * from every where at::date between p_from and p_to),
  b as (select * from every where at::date between p_from - n and p_from - 1)
  select jsonb_build_object('from', p_from, 'to', p_to, 'business', (select display_name from public.owners where id = v_owner), 'currency', (select currency from public.owners where id = v_owner),
    'venue', (select name from public.locations where id = p_location),
    'total', (select coalesce(sum(amount), 0) from s), 'sales', (select count(*) from s), 'items', (select coalesce(sum(quantity), 0) from s), 'unpriced', (select count(*) from s where unit_price is null),
    'previous', (select coalesce(sum(amount), 0) from b),
    'days', (select jsonb_agg(jsonb_build_object('day', d::date, 'total', coalesce(x.total, 0), 'sales', coalesce(x.sales, 0)) order by d) from generate_series(p_from::timestamp, p_to::timestamp, interval '1 day') d
      left join (select at::date as day, sum(amount) total, count(*) sales from s group by 1) x on x.day = d::date),
    'hours', (select coalesce(jsonb_agg(jsonb_build_object('hour', h, 'total', total, 'sales', sales) order by h), '[]') from (select extract(hour from at)::int h, sum(amount) total, count(*) sales from s group by 1) x),
    'venues', (select coalesce(jsonb_agg(jsonb_build_object('name', l.name, 'total', coalesce(x.total, 0), 'sales', coalesce(x.sales, 0), 'items', coalesce(x.items, 0)) order by coalesce(x.total, 0) desc, l.created_at), '[]')
      from venues l left join (select location_id, sum(amount) total, count(*) sales, sum(quantity) items from s group by 1) x on x.location_id = l.id),
    'products', (select coalesce(jsonb_agg(jsonb_build_object('id', id, 'name', name, 'items', items, 'total', total) order by total desc, items desc, name), '[]')
      from (select (array_agg(p.id))[1] id, coalesce(p.name, '—') name, sum(s.quantity) items, sum(s.amount) total from s left join public.products p on p.id = s.product_id group by 2) x)) into v;
  return v;
end $function$;

/* What an employee may look at: the picture of the own venue, and photos of products this venue sells. */
create or replace function public.employee_may_see_picture(p_name text) returns boolean language sql stable security definer set search_path = public, pg_temp as $$
  select public.is_employee_session() and split_part(p_name, '/', 1) = public.auth_employee_owner_id()::text and (p_name = public.auth_employee_owner_id()::text || '/' || public.auth_location_id()::text || '/venue.jpg'
    or (split_part(p_name, '/', 2) = 'products' and (public.has_permission('inventory.view') or public.has_permission('activities.view'))
      and exists (select 1 from public.location_products lp where lp.location_id = public.auth_location_id() and lp.product_id::text = split_part(split_part(p_name, '/', 3), '.', 1)))) $$;
drop policy if exists gastro_employee_pictures on storage.objects;
create policy gastro_employee_pictures on storage.objects for select to authenticated using (bucket_id = 'reference-images' and public.employee_may_see_picture(name));
-- the Super Admin enters products together with the customer: product photos, nothing else in the customer's folder
drop policy if exists gastro_admin_product_photos on storage.objects;
create policy gastro_admin_product_photos on storage.objects for all to authenticated
  using (bucket_id = 'reference-images' and (storage.foldername(name))[2] = 'products' and public.is_platform_admin())
  with check (bucket_id = 'reference-images' and (storage.foldername(name))[2] = 'products' and public.is_platform_admin());

do $$ declare f text; begin
  foreach f in array array['my_keys()', 'my_readable_texts()', 'seal_my_texts(jsonb)', 'owner_list_workers()', 'admin_set_alerts(boolean,text)', 'admin_system()', 'activity_detail(uuid)', 'owner_report(date,date,uuid)', 'employee_may_see_picture(text)',
      'activity_page(uuid,text[],text,uuid,timestamptz,timestamptz,text,timestamptz,uuid,integer)'] loop
    execute format('revoke all on function public.%s from public, anon', f);
    execute format('grant execute on function public.%s to authenticated', f);
  end loop;
end $$;
