-- 1. Names and notes only the owner can read. 2. Revenue reports. 3. Deleting a customer.

-- ===== 1. Personal data that Gastro Smart does not need =====
-- Employee names, internal notes and the labels of join codes are encrypted with the owner's public key ('enc1:...').
-- Only the owner's private key opens them. It never reaches the server readable: it is locked once with the owner's password
-- and once with a recovery code, on the owner's own device. Nobody here can open it, not even with full access to this database.
create table if not exists public.owner_keys (
  owner_id uuid primary key references public.owners(id) on delete cascade,
  public_key text not null check (public_key ~ '^[A-Za-z0-9+/]{87}=$'),
  by_password text not null check (by_password ~ '^pw1:[A-Za-z0-9+/=]{80,160}$'),
  by_recovery text not null check (by_recovery ~ '^pw1:[A-Za-z0-9+/=]{80,160}$'),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
alter table public.owner_keys enable row level security;
revoke all on public.owner_keys from public, anon, authenticated;

create or replace function private.is_sealed(p text) returns boolean language sql immutable set search_path = '' as $$ select coalesce(p ~ '^enc1:[A-Za-z0-9+/]{120,}={0,2}$', false) $$;
create or replace function private.require_owner() returns uuid language plpgsql stable security definer set search_path = public, pg_temp as $$
begin if public.auth_owner_id() is null then raise exception 'Forbidden' using errcode = '42501'; end if; return public.auth_owner_id(); end $$;

-- longer texts fit, but only encrypted ones
do $$ declare c record; begin
  for c in select conrelid::regclass t, conname from pg_constraint where contype = 'c' and conname not like '%_or_sealed' and (
      (conrelid = 'public.employees'::regclass and pg_get_constraintdef(oid) like '%display_name%') or (conrelid = 'public.activity_review_notes'::regclass and pg_get_constraintdef(oid) like '%note%')
      or (conrelid = 'public.join_codes'::regclass and pg_get_constraintdef(oid) like '%label%')) loop
    execute format('alter table %s drop constraint %I', c.t, c.conname);
  end loop;
end $$;
alter table public.employees drop constraint if exists employee_name_or_sealed, add constraint employee_name_or_sealed check (length(trim(display_name)) between 1 and 80 or (private.is_sealed(display_name) and length(display_name) <= 700));
alter table public.activity_review_notes drop constraint if exists note_or_sealed, add constraint note_or_sealed check (char_length(note) between 1 and 2000 or (private.is_sealed(note) and char_length(note) <= 12000));
alter table public.join_codes drop constraint if exists label_or_sealed, add constraint label_or_sealed check (length(label) between 1 and 100 or (private.is_sealed(label) and length(label) <= 800));

-- From the moment an owner has a key, readable text is refused, whichever program sends it.
create or replace function private.only_sealed() returns trigger language plpgsql security definer set search_path = public, pg_temp as $$
begin
  if not private.is_sealed(to_jsonb(new) ->> tg_argv[0]) and exists (select 1 from public.owner_keys k where k.owner_id = new.owner_id) then
    raise exception 'personal data has to be encrypted' using errcode = '22023';
  end if;
  return new;
end $$;
drop trigger if exists only_sealed on public.employees; create trigger only_sealed before insert or update of display_name on public.employees for each row execute function private.only_sealed('display_name');
drop trigger if exists only_sealed on public.activity_review_notes; create trigger only_sealed before insert or update of note on public.activity_review_notes for each row execute function private.only_sealed('note');
drop trigger if exists only_sealed on public.join_codes; create trigger only_sealed before insert or update of label on public.join_codes for each row execute function private.only_sealed('label');

/* The owner's locked key, and how many texts are still readable. */
create or replace function public.my_keys() returns jsonb language plpgsql stable security definer set search_path = public, pg_temp as $$
declare v uuid := private.require_owner();
begin
  return jsonb_build_object('keys', (select jsonb_build_object('public_key', public_key, 'by_password', by_password, 'by_recovery', by_recovery) from public.owner_keys where owner_id = v),
    'readable', (select count(*) from public.employees where owner_id = v and not private.is_sealed(display_name)) + (select count(*) from public.activity_review_notes where owner_id = v and not private.is_sealed(note))
      + (select count(*) from public.join_codes where owner_id = v and not private.is_sealed(label)));
end $$;
/* First key, a new lock for the same key, or (p_replace) a new key after both password and recovery code were lost. */
create or replace function public.save_my_keys(p_public text, p_by_password text, p_by_recovery text default null, p_replace boolean default false) returns void language plpgsql security definer set search_path = public, pg_temp as $$
declare v uuid := private.require_owner(); k public.owner_keys;
begin
  select * into k from public.owner_keys where owner_id = v for update;
  if k.owner_id is null then
    insert into public.owner_keys (owner_id, public_key, by_password, by_recovery) values (v, p_public, p_by_password, p_by_recovery);     -- two devices at once: the second one gets 23505
  elsif k.public_key = p_public then
    update public.owner_keys set by_password = coalesce(p_by_password, by_password), by_recovery = coalesce(p_by_recovery, by_recovery), updated_at = now() where owner_id = v;
  elsif p_replace then
    update public.owner_keys set public_key = p_public, by_password = p_by_password, by_recovery = p_by_recovery, updated_at = now() where owner_id = v;
  else raise exception 'this account already has a key' using errcode = '23505'; end if;
end $$;
/* What was written before the owner had a key, for the owner's device to encrypt. */
create or replace function public.my_readable_texts() returns jsonb language plpgsql stable security definer set search_path = public, pg_temp as $$
declare v uuid := private.require_owner();
begin
  return (select coalesce(jsonb_agg(x), '[]') from (
    select 'employee' kind, id, display_name text from public.employees where owner_id = v and not private.is_sealed(display_name)
    union all select 'note', id, note from public.activity_review_notes where owner_id = v and not private.is_sealed(note)
    union all select 'label', id, label from public.join_codes where owner_id = v and not private.is_sealed(label) limit 500) x);
end $$;
/* Stores encrypted texts: [{"kind":"employee","id":"...","text":"enc1:..."}]. Also used to give an employee another name. */
create or replace function public.seal_my_texts(p jsonb) returns void language plpgsql security definer set search_path = public, pg_temp as $$
declare v uuid := private.require_owner(); x jsonb;
begin
  if jsonb_typeof(p) is distinct from 'array' or jsonb_array_length(p) > 500 then raise exception 'invalid texts' using errcode = '22023'; end if;
  for x in select * from jsonb_array_elements(p) loop
    if not private.is_sealed(x ->> 'text') then raise exception 'personal data has to be encrypted' using errcode = '22023'; end if;
    if x ->> 'kind' = 'employee' then update public.employees set display_name = x ->> 'text' where id = (x ->> 'id')::uuid and owner_id = v;
    elsif x ->> 'kind' = 'note' then update public.activity_review_notes set note = x ->> 'text' where id = (x ->> 'id')::uuid and owner_id = v;
    elsif x ->> 'kind' = 'label' then update public.join_codes set label = x ->> 'text' where id = (x ->> 'id')::uuid and owner_id = v;
    else raise exception 'invalid texts' using errcode = '22023'; end if;
  end loop;
end $$;
/* Public by design: with it one can only encrypt. For our functions and for an employee who writes a note. */
create or replace function public.owner_public_key(p_owner uuid) returns text language sql stable security definer set search_path = public, pg_temp as $$ select public_key from public.owner_keys where owner_id = p_owner $$;
create or replace function public.my_public_key() returns text language sql stable security definer set search_path = public, pg_temp as $$
  select public_key from public.owner_keys where owner_id = case when public.is_employee_session() then public.auth_employee_owner_id() else public.auth_owner_id() end $$;

create or replace function public.redeem_join_code(p_code_hash text, p_display_name text, p_pin_hashes jsonb, p_pin_lookups jsonb)
returns jsonb language plpgsql security definer set search_path = public, private as $$
declare c public.join_codes; v_location uuid; v_employee uuid; v_ids uuid[] := '{}'; v_hash text; v_lookup text;
begin
  if auth.role() <> 'service_role' then raise exception 'trusted redemption only'; end if;
  if p_code_hash !~ '^[0-9a-f]{64}$' or not (length(trim(coalesce(p_display_name,''))) between 1 and 80 or private.is_sealed(p_display_name)) then raise exception 'invalid invitation'; end if;
  select * into c from public.join_codes where code_hash = p_code_hash for update;
  if not found or c.revoked_at is not null or c.expires_at <= now() or c.uses >= c.max_uses then raise exception 'invitation is invalid, expired, revoked, or exhausted'; end if;
  if jsonb_typeof(p_pin_hashes) <> 'object' or jsonb_typeof(p_pin_lookups) <> 'object' then raise exception 'invalid worker credentials'; end if;
  foreach v_location in array c.location_ids loop
    v_hash := p_pin_hashes ->> v_location::text; v_lookup := p_pin_lookups ->> v_location::text;
    if coalesce(v_hash,'') = '' or coalesce(v_lookup,'') = '' then raise exception 'missing venue PIN material'; end if;
    insert into public.employees(owner_id, location_id, display_name, role, extra_permissions, pin_hash, pin_lookup)
      values (c.owner_id, v_location, trim(p_display_name), 'employee', c.permissions, v_hash, v_lookup) returning id into v_employee;
    insert into public.join_code_redemptions(join_code_id, owner_id, location_id, employee_id) values (c.id, c.owner_id, v_location, v_employee);
    v_ids := array_append(v_ids, v_employee);
    insert into public.audit_log(owner_id, location_id, actor_type, action, entity, entity_id, details)
      values (c.owner_id, v_location, 'system', 'join_code.redeemed', 'employee', v_employee::text, jsonb_build_object('join_code_id', c.id, 'scope', c.scope));
  end loop;
  update public.join_codes set uses = uses + 1 where id = c.id;
  return jsonb_build_object('employee_ids', to_jsonb(v_ids), 'location_ids', to_jsonb(c.location_ids));
end $$;

create or replace function public.review_activity(p_activity_id uuid, p_action text, p_note text default null) returns void language plpgsql security definer set search_path = public, pg_temp as $$
declare a public.activity_records; v_employee boolean := public.is_employee_session(); v_actor uuid;
  v_note text := case when private.is_sealed(p_note) then p_note else nullif(left(trim(coalesce(p_note, '')), 2000), '') end;      -- an encrypted note is never cut
begin
  if p_action not in ('acknowledged','resolved','note_added') then raise exception 'Invalid action' using errcode = '22023'; end if;
  v_actor := case when v_employee then public.auth_employee_id() else public.auth_owner_id() end;
  if v_actor is null then raise exception 'Forbidden' using errcode = '42501'; end if;
  select * into a from public.activity_records where id = p_activity_id and occurred_at > now() - interval '48 hours'
    and case when v_employee then owner_id = public.auth_employee_owner_id() and location_id = public.auth_location_id() else owner_id = v_actor end for update;
  if a.id is null or not public.venue_allows(a.location_id) then raise exception 'Activity unavailable' using errcode = 'P0002'; end if;      -- same answer for "not yours"
  if v_employee and not public.has_permission(case p_action when 'acknowledged' then 'activities.acknowledge' when 'resolved' then 'activities.resolve' else 'activities.note' end) then raise exception 'Forbidden' using errcode = '42501'; end if;
  if p_action <> 'note_added' and a.resolution_status = 'resolved' then raise exception 'Activity is already resolved' using errcode = '22023'; end if;
  if p_action <> 'acknowledged' and v_note is null then raise exception 'A note is required' using errcode = '22023'; end if;
  if p_action = 'acknowledged' then update public.activity_records set resolution_status = 'acknowledged', acknowledged_at = now() where id = a.id;
  elsif p_action = 'resolved' then update public.activity_records set resolution_status = 'resolved', resolved_at = now() where id = a.id; end if;
  if v_note is not null then insert into public.activity_review_notes (activity_id, owner_id, location_id, actor_id, note) values (a.id, a.owner_id, a.location_id, v_actor, v_note); end if;
  insert into public.activity_audit_log (activity_id, owner_id, location_id, actor_id, action, details) values (a.id, a.owner_id, a.location_id, v_actor, p_action, '{}');
  insert into public.audit_log (owner_id, location_id, actor_type, actor_id, action, entity, entity_id)
  values (a.owner_id, a.location_id, case when v_employee then 'employee' else 'owner' end, v_actor, 'activity.' || p_action, 'activity', a.id::text);
end $$;

-- The Super Admin sees how many employees there are, never who they are. 'name' stays, empty, for apps that are already installed.
create or replace function public.admin_tenant(p_owner uuid) returns jsonb language plpgsql stable security definer set search_path = public, pg_temp as $$
declare v jsonb;
begin
  perform private.require_admin();
  select jsonb_build_object('id', o.id, 'name', o.display_name, 'email', u.email, 'status', t.status, 'confirmed', to_jsonb(u) ->> 'email_confirmed_at' is not null, 'setup_done', t.setup_done, 'language', t.language, 'announcements', t.announcements, 'services', t.services, 'max_venues', t.max_venues,
    'note', t.note, 'ai', public.ai_settings(o.id), 'ai_custom', t.ai <> '{}'::jsonb, 'encrypted', exists (select 1 from public.owner_keys k where k.owner_id = o.id),
    'venues', (select coalesce(jsonb_agg(jsonb_build_object('id', l.id, 'name', l.name, 'address', l.address, 'is_active', l.is_active,
      'state', private.sub_state(l.id), 'products', (select count(*) from public.location_products lp join public.products p on p.id = lp.product_id where lp.location_id = l.id and p.is_active),
      'has_pin', exists (select 1 from public.venue_pins p where p.location_id = l.id),
      'gateways', (select coalesce(jsonb_agg(jsonb_build_object('id', g.id, 'name', g.name, 'online', private.gateway_online(g), 'last_seen_at', g.last_seen_at, 'version', g.version) order by g.created_at), '[]') from public.camera_gateways g where g.location_id = l.id),
      'cameras', (select coalesce(jsonb_agg(jsonb_build_object('id', c.id, 'name', c.name, 'kind', c.kind, 'gateway_id', c.gateway_id, 'has_address', c.credential_ref like 'vault:%',
        'online', public.camera_is_online(c), 'state', c.connection_state, 'last_error', c.last_error_code, 'last_seen_at', c.last_seen_at) order by c.created_at), '[]')
        from public.cameras c where c.location_id = l.id and c.is_active and c.kind <> 'phone')) order by l.created_at), '[]') from public.locations l where l.owner_id = o.id),
    'workers', (select coalesce(jsonb_agg(jsonb_build_object('id', e.id, 'name', '', 'venue', l.name, 'active', e.is_active) order by l.created_at, e.created_at), '[]')
      from public.employees e join public.locations l on l.id = e.location_id where e.owner_id = o.id)) into v
  from public.owners o join public.tenant_accounts t on t.owner_id = o.id join auth.users u on u.id = o.id where o.id = p_owner;
  if v is null then raise exception 'tenant not found' using errcode = 'P0002'; end if;
  return v;
end $$;

-- ===== 2. Revenue =====
create or replace function private.check_period(p_from date, p_to date) returns void language plpgsql immutable set search_path = '' as $$
begin if p_from is null or p_to is null or p_from > p_to or p_to - p_from > 366 then raise exception 'invalid period' using errcode = '22023'; end if; end $$;

/* The owner's own sales. Every venue counts in its own time zone. */
create or replace function public.owner_report(p_from date, p_to date, p_location uuid default null) returns jsonb language plpgsql stable security definer set search_path = public, pg_temp as $$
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
    'products', (select coalesce(jsonb_agg(jsonb_build_object('name', name, 'items', items, 'total', total) order by total desc, items desc, name), '[]')
      from (select coalesce(p.name, '—') name, sum(s.quantity) items, sum(s.amount) total from s left join public.products p on p.id = s.product_id group by 1) x)) into v;
  return v;
end $$;

/* What Gastro Smart itself earns: subscriptions paid in cash. No sales of any customer. */
create or replace function public.admin_report(p_from date, p_to date, p_timezone text default 'Europe/Belgrade') returns jsonb language plpgsql stable security definer set search_path = public, pg_temp as $$
declare v jsonb; n int := p_to - p_from + 1;
begin
  perform private.require_admin(); perform private.check_period(p_from, p_to);
  if not exists (select 1 from pg_timezone_names where name = p_timezone) then raise exception 'invalid time zone' using errcode = '22023'; end if;
  with p as (select s.*, (s.closed_at at time zone p_timezone)::date as day, o.display_name as tenant, coalesce(l.name, s.venue_name) as venue
    from public.subscription_payments s left join public.owners o on o.id = s.owner_id left join public.locations l on l.id = s.location_id),
  c as (select * from p where status <> 'open' and day between p_from and p_to), o as (select * from p where status = 'open')
  select jsonb_build_object('from', p_from, 'to', p_to, 'currency', private.billing() ->> 'currency',
    'received', (select coalesce(sum(amount), 0) from c where status = 'paid'), 'payments_count', (select count(*) from c where status = 'paid'),
    'previous', (select coalesce(sum(amount), 0) from p where status = 'paid' and day between p_from - n and p_from - 1),
    'waived', (select coalesce(sum(amount), 0) from c where status = 'waived' and kind <> 'gift'), 'gifts', (select count(*) from c where kind = 'gift'),
    'open', (select coalesce(sum(amount), 0) from o), 'overdue', (select coalesce(sum(amount), 0) from o where due_at < now()),
    'monthly', (select coalesce(sum(private.monthly_price(s.cameras)), 0) from public.venue_subscriptions s where private.sub_state(s.location_id) = 'active' and s.auto_renew),
    'active_venues', (select count(*) from public.venue_subscriptions s where private.sub_state(s.location_id) = 'active'),
    'months', (select jsonb_agg(jsonb_build_object('month', to_char(m, 'YYYY-MM'), 'received', (select coalesce(sum(amount), 0) from c where status = 'paid' and date_trunc('month', day) = m), 'payments', (select count(*) from c where status = 'paid' and date_trunc('month', day) = m)) order by m)
      from generate_series(date_trunc('month', p_from::timestamp), p_to::timestamp, interval '1 month') m),
    'tenants', (select coalesce(jsonb_agg(jsonb_build_object('name', tenant, 'venues', venues, 'received', received, 'open', open) order by received desc, open desc, tenant nulls last), '[]')
      from (select owner_id, max(tenant) tenant, count(distinct location_id) venues, coalesce(sum(amount) filter (where status = 'paid'), 0) received, coalesce(sum(amount) filter (where status = 'open'), 0) open from (select * from c union all select * from o) x group by owner_id) x),
    'payments', (select coalesce(jsonb_agg(jsonb_build_object('id', id, 'day', day, 'tenant', tenant, 'venue', venue, 'kind', kind, 'from', period_start, 'to', period_end, 'cameras', cameras, 'amount', amount, 'status', status) order by day, id), '[]') from (select * from c order by day desc, id desc limit 2000) x),
    'to_collect', (select coalesce(jsonb_agg(jsonb_build_object('id', id, 'tenant', tenant, 'venue', venue, 'kind', kind, 'amount', amount, 'due', due_at, 'overdue', due_at < now()) order by due_at, id), '[]') from o)) into v;
  return v;
end $$;

-- ===== 3. Deleting a customer =====
-- The audit log can still not be changed. It only goes together with the whole customer.
create or replace function private.audit_immutable() returns trigger language plpgsql set search_path = '' as $$
begin
  if tg_op = 'DELETE' and current_setting('private.deleting_tenant', true) = old.owner_id::text then return old; end if;
  raise exception 'audit_log is append-only';
end $$;
/* Called by the function platform-admin after all files are gone. Everything or nothing. Paid and waived amounts stay for the accounts, without the customer's name. */
create or replace function public.delete_tenant(p_owner uuid, p_admin uuid) returns void language plpgsql security definer set search_path = public, pg_temp as $$
declare t text;
begin
  if not exists (select 1 from auth.users where id = p_owner) then raise exception 'tenant not found' using errcode = 'P0002'; end if;
  if exists (select 1 from auth.users where id = p_owner and raw_app_meta_data ->> 'platform_role' = 'super_admin') then raise exception 'not a tenant' using errcode = '42501'; end if;
  perform set_config('private.deleting_tenant', p_owner::text, true);
  delete from vault.secrets where id in (select substr(credential_ref, 7)::uuid from public.cameras where owner_id = p_owner and credential_ref like 'vault:%');
  delete from public.subscription_payments where owner_id = p_owner and status = 'open';
  delete from public.owners where id = p_owner;
  -- tables that are not tied to the owner by a foreign key
  for t in select c.table_name from information_schema.columns c join information_schema.tables b using (table_schema, table_name)
    where c.table_schema = 'public' and c.column_name = 'owner_id' and b.table_type = 'BASE TABLE' and c.table_name <> 'subscription_payments' loop
    execute format('delete from public.%I where owner_id = $1', t) using p_owner;
  end loop;
  delete from auth.users where id = p_owner;
  insert into public.platform_audit (admin_id, action) values (p_admin, 'tenant.deleted');
  perform set_config('private.deleting_tenant', '', true);
end $$;

revoke all on function private.is_sealed(text), private.require_owner(), private.only_sealed(), private.check_period(date,date), public.owner_public_key(uuid), public.delete_tenant(uuid,uuid), public.redeem_join_code(text,text,jsonb,jsonb) from public, anon, authenticated;
grant execute on function public.owner_public_key(uuid), public.delete_tenant(uuid,uuid), public.redeem_join_code(text,text,jsonb,jsonb), private.is_sealed(text) to service_role;
grant execute on function private.is_sealed(text) to authenticated;      -- the length rules above call it
do $$ declare f text; begin
  foreach f in array array['my_keys()', 'save_my_keys(text,text,text,boolean)', 'my_readable_texts()', 'seal_my_texts(jsonb)', 'my_public_key()', 'review_activity(uuid,text,text)', 'admin_tenant(uuid)', 'owner_report(date,date,uuid)', 'admin_report(date,date,text)'] loop
    execute format('revoke all on function public.%s from public, anon', f);
    execute format('grant execute on function public.%s to authenticated', f);
  end loop;
end $$;
