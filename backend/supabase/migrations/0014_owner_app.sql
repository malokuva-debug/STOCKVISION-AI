-- STOCKVISION GO 0014: everything the five-tab owner app needs, plus fixes found by running 0001-0013 for real.
-- Safe to run more than once. Works on both bases: `0001_stockvision_go_foundation.sql` and `supabase/schema.sql`
-- (the unified schema with product_variants that the iOS app syncs with), after 0002-0013.
--
-- Fixes
--   1. owner_set_worker_active / owner_update_worker_permissions always failed with "permission denied".
--   2. Invited workers never received activity permissions (the venue allow-list did not contain them).
--   3. resolve_removal from 0002 did not know product_variants, so confirming a sale failed on the unified schema.
--   4. Review and activity reads used auth.uid() and did not exclude platform administrators.
--   5. A client could claim a gateway identity or an "online" state when INSERTING a camera.
-- New
--   Activity rules (sale / suspicious / more-than-three escalation), recognition schedule, notification preferences,
--   dashboard, activity list/detail, venue overview, and a platform overview that contains no sales data.

-- ---------------------------------------------------------------------------------------------
-- Owners, venues
-- ---------------------------------------------------------------------------------------------
alter table public.owners add column if not exists currency text not null default 'EUR';
alter table public.locations add column if not exists recognition_enabled boolean not null default true;
do $$ begin
  if not exists (select 1 from pg_constraint where conname = 'owners_currency_check') then
    alter table public.owners add constraint owners_currency_check check (currency ~ '^[A-Z]{3}$');
  end if;
end $$;

-- The allow-list is a CEILING for personal workers: what a worker really gets is this list intersected with the grants
-- the owner chose. Shared venue PIN sessions never receive activities.* (enforced in employee-pin-login).
alter table public.locations alter column employee_permissions set default
  array['inventory.view','camera.view','camera.use','sales.confirm',
        'activities.view','activities.acknowledge','activities.resolve','activities.note'];
do $$ begin
  if not exists (select 1 from information_schema.columns where table_schema = 'public' and table_name = 'recognition_schedules') then
    -- once only: later edits by an owner must not be overwritten by a re-run
    update public.locations set employee_permissions = employee_permissions || array(
      select p from unnest(array['activities.view','activities.acknowledge','activities.resolve','activities.note']) p
      where not (p = any (employee_permissions)));
  end if;
end $$;

-- ---------------------------------------------------------------------------------------------
-- Fix 1: worker management. The functions check ownership themselves, so they may run as definer.
-- ---------------------------------------------------------------------------------------------
create or replace function public.owner_set_worker_active(p_employee_id uuid, p_active boolean)
returns void language plpgsql security definer set search_path = public, pg_temp as $$
declare v_owner uuid := public.auth_owner_id(); v_loc uuid;
begin
  if v_owner is null then raise exception 'owner access required' using errcode = '42501'; end if;
  update public.employees set is_active = p_active where id = p_employee_id and owner_id = v_owner returning location_id into v_loc;
  if v_loc is null then raise exception 'worker not found' using errcode = 'P0002'; end if;
  if not p_active then
    update public.employee_sessions set revoked_at = now() where employee_id = p_employee_id and revoked_at is null;
  end if;
  insert into public.audit_log (owner_id, location_id, actor_type, actor_id, action, entity, entity_id)
  values (v_owner, v_loc, 'owner', v_owner, case when p_active then 'worker.enabled' else 'worker.removed' end, 'employee', p_employee_id::text);
end $$;

create or replace function public.owner_update_worker_permissions(p_employee_id uuid, p_location_id uuid, p_permissions text[])
returns void language plpgsql security definer set search_path = public, pg_temp as $$
declare v_owner uuid := public.auth_owner_id(); v_allowed text[];
begin
  if v_owner is null then raise exception 'owner access required' using errcode = '42501'; end if;
  select l.employee_permissions into v_allowed from public.locations l where l.id = p_location_id and l.owner_id = v_owner;
  if v_allowed is null then raise exception 'venue not found' using errcode = 'P0002'; end if;
  if not (coalesce(p_permissions, '{}') <@ v_allowed) then raise exception 'permission exceeds venue allow-list' using errcode = '42501'; end if;
  update public.employees set extra_permissions = coalesce(p_permissions, '{}')
   where id = p_employee_id and location_id = p_location_id and owner_id = v_owner;
  if not found then raise exception 'worker not found' using errcode = 'P0002'; end if;
  update public.employee_sessions set revoked_at = now() where employee_id = p_employee_id and revoked_at is null;
  insert into public.audit_log (owner_id, location_id, actor_type, actor_id, action, entity, entity_id, details)
  values (v_owner, p_location_id, 'owner', v_owner, 'worker.permissions_changed', 'employee', p_employee_id::text,
          jsonb_build_object('permissions', p_permissions));
end $$;

-- ---------------------------------------------------------------------------------------------
-- Fix 3: variant-aware resolve_removal, only where product_variants exists
-- ---------------------------------------------------------------------------------------------
do $do$ begin
  if to_regclass('public.product_variants') is not null then
    execute $fn$
create or replace function public.resolve_removal(p_event uuid, p_resolution text, p_unit_price numeric default null)
returns void language plpgsql security definer set search_path = public, pg_temp as $body$
declare e public.inventory_events; v_owner uuid; v_emp uuid; v_actor_owner uuid; v_new uuid;
begin
  if public.is_platform_admin() then raise exception 'platform administrators cannot access customer sale workflows'; end if;
  if p_resolution not in ('sale','returned','wasted','dismissed') then raise exception 'invalid resolution'; end if;
  if public.is_employee_session() then
    if not public.has_permission('sales.confirm') then raise exception 'not permitted'; end if;
    v_owner := public.auth_employee_owner_id(); v_emp := public.auth_employee_id();
    if v_emp is null then raise exception 'a personal employee PIN is required to confirm'; end if;
    select * into e from public.inventory_events where id = p_event and owner_id = v_owner and location_id = public.auth_location_id() for update;
  elsif public.auth_owner_id() is not null then
    v_owner := public.auth_owner_id(); v_actor_owner := v_owner;
    select * into e from public.inventory_events where id = p_event and owner_id = v_owner for update;
  else raise exception 'not authenticated'; end if;
  if e.id is null then raise exception 'event not found'; end if;
  if e.event_type not in ('picked_up','removed_unverified') or e.resolution is not null then raise exception 'event cannot be resolved'; end if;
  if p_resolution in ('sale','wasted') and (e.product_id is null or e.variant_id is null) then raise exception 'assign a product variant first'; end if;
  update public.inventory_events set resolution = p_resolution, verification_status = 'confirmed', employee_id = v_emp, confirmed_by_owner = v_actor_owner where id = p_event;
  if p_resolution in ('sale','wasted') then
    v_new := gen_random_uuid();
    insert into public.inventory_events (id, owner_id, location_id, product_id, variant_id, event_type, quantity, occurred_at, camera_id, zone_id, employee_id, confirmed_by_owner, verification_status, note)
    values (v_new, e.owner_id, e.location_id, e.product_id, e.variant_id, case when p_resolution = 'sale' then 'sold' else 'wasted' end, e.quantity, e.occurred_at, e.camera_id, e.zone_id, v_emp, v_actor_owner, 'confirmed', 'resolved from event ' || p_event);
    if p_resolution = 'sale' then
      insert into public.sales (owner_id, location_id, product_id, variant_id, quantity, unit_price, source, confirmed_by_employee, confirmed_by_owner, matched_event_id, occurred_at)
      values (e.owner_id, e.location_id, e.product_id, e.variant_id, e.quantity, p_unit_price, case when v_emp is not null then 'employee_pin' else 'owner' end, v_emp, v_actor_owner, p_event, e.occurred_at);
    end if;
  end if;
  insert into public.audit_log (owner_id, location_id, actor_type, actor_id, action, entity, entity_id, details)
  values (e.owner_id, e.location_id, case when v_emp is not null then 'employee' else 'owner' end, coalesce(v_emp, v_actor_owner), 'event.resolved', 'inventory_event', p_event::text, jsonb_build_object('resolution', p_resolution));
end $body$ $fn$;
  end if;
end $do$;

-- ---------------------------------------------------------------------------------------------
-- Fix 5: gateway identity and health are server-managed on INSERT too
-- ---------------------------------------------------------------------------------------------
create or replace function private.guard_camera_insert() returns trigger
language plpgsql security definer set search_path = public, pg_temp as $$
begin
  if coalesce(auth.role(), '') in ('authenticated', 'anon') then
    new.gateway_id := null; new.credential_ref := null; new.status := 'unknown'; new.connection_state := 'unconfigured';
    new.last_seen_at := null; new.last_health_check_at := null; new.last_error_code := null; new.gateway_version := null;
  end if;
  return new;
end $$;
drop trigger if exists guard_camera_insert on public.cameras;
create trigger guard_camera_insert before insert on public.cameras for each row execute function private.guard_camera_insert();

-- One definition of "online": the gateway says so AND reported within the last 3 minutes.
create or replace function public.camera_is_online(c public.cameras) returns boolean
language sql stable set search_path = public, pg_temp as $$
  select c.is_active and c.connection_state = 'online' and coalesce(c.last_health_check_at > now() - interval '3 minutes', false) $$;

-- ---------------------------------------------------------------------------------------------
-- Activities: columns for the rules, and review state
-- ---------------------------------------------------------------------------------------------
alter table public.activity_records
  add column if not exists kind text not null default 'other',
  add column if not exists pattern_key text,
  add column if not exists dedupe_key text,
  add column if not exists fill_state text not null default 'unknown',
  add column if not exists parent_activity_id uuid references public.activity_records(id) on delete set null,
  add column if not exists acknowledged_at timestamptz;
do $$ begin
  if not exists (select 1 from pg_constraint where conname = 'activity_records_fill_check') then
    alter table public.activity_records add constraint activity_records_fill_check check (fill_state in ('full','partial','empty','unknown'));
  end if;
end $$;
create unique index if not exists activity_records_dedupe on public.activity_records (camera_id, dedupe_key) where dedupe_key is not null;
create index if not exists activity_records_pattern on public.activity_records (pattern_key, occurred_at desc) where pattern_key is not null;
create index if not exists activity_records_owner_time on public.activity_records (owner_id, occurred_at desc, id desc);

drop policy if exists activity_owner_read on public.activity_records;
create policy activity_owner_read on public.activity_records for select to authenticated
  using (owner_id = public.auth_owner_id() and occurred_at > now() - interval '48 hours');

-- A sale may now be backed by a camera activity. Everything else still needs a person or a POS transaction.
alter table public.sales add column if not exists activity_id uuid;
alter table public.inventory_events add column if not exists activity_id uuid;
do $$ declare r record; begin
  for r in select conrelid::regclass::text t, conname from pg_constraint
           where contype = 'c' and conrelid in ('public.sales'::regclass, 'public.inventory_events'::regclass)
             and (pg_get_constraintdef(oid) like '%pos_transaction_id IS NOT NULL%' or (conrelid = 'public.sales'::regclass and pg_get_constraintdef(oid) like '%''employee_pin''%'))
  loop execute format('alter table %s drop constraint %I', r.t, r.conname); end loop;
end $$;
alter table public.sales
  add constraint sales_source_check check (source in ('pos','employee_pin','owner','camera')),
  add constraint sale_needs_evidence check (pos_transaction_id is not null or confirmed_by_employee is not null
    or confirmed_by_owner is not null or (source = 'camera' and activity_id is not null));
alter table public.inventory_events drop constraint if exists sold_needs_confirmation;
alter table public.inventory_events
  add constraint sold_needs_confirmation check (event_type <> 'sold' or verification_status = 'confirmed'),
  add constraint confirmed_needs_evidence check (verification_status <> 'confirmed' or pos_transaction_id is not null
    or employee_id is not null or confirmed_by_owner is not null or activity_id is not null);
create unique index if not exists sales_one_per_activity on public.sales (activity_id) where activity_id is not null;

-- Only the trusted ingest may link rows to an activity (a client must not dress a manual row up as camera evidence).
create or replace function private.guard_activity_link() returns trigger
language plpgsql security definer set search_path = public, pg_temp as $$
begin
  if new.activity_id is not null and coalesce(auth.role(), '') in ('authenticated', 'anon') then
    raise exception 'activity links are server-managed' using errcode = '42501';
  end if;
  return new;
end $$;
drop trigger if exists guard_activity_link on public.sales;
create trigger guard_activity_link before insert or update of activity_id on public.sales for each row execute function private.guard_activity_link();
drop trigger if exists guard_activity_link on public.inventory_events;
create trigger guard_activity_link before insert or update of activity_id on public.inventory_events for each row execute function private.guard_activity_link();

-- ---------------------------------------------------------------------------------------------
-- Recognition schedule. No rows for a venue = always on. A camera's own rows replace the venue's.
-- ---------------------------------------------------------------------------------------------
create table if not exists public.recognition_schedules (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null,
  location_id uuid not null,
  camera_id uuid,
  weekday smallint not null check (weekday between 0 and 6),   -- 0 = Monday
  start_time time not null,
  end_time time not null,
  foreign key (location_id, owner_id) references public.locations(id, owner_id) on delete cascade,
  foreign key (camera_id, location_id) references public.cameras(id, location_id) on delete cascade
);
create unique index if not exists recognition_schedules_unique on public.recognition_schedules
  (location_id, coalesce(camera_id, '00000000-0000-0000-0000-000000000000'::uuid), weekday);
alter table public.recognition_schedules enable row level security;
revoke all on public.recognition_schedules from anon, authenticated;
grant select on public.recognition_schedules to authenticated;
drop policy if exists recognition_schedules_owner on public.recognition_schedules;
create policy recognition_schedules_owner on public.recognition_schedules for select to authenticated using (owner_id = public.auth_owner_id());

create or replace function public.recognition_active(p_location uuid, p_camera uuid default null, p_at timestamptz default now())
returns boolean language plpgsql stable security definer set search_path = public, pg_temp as $$
declare l public.locations; scope uuid; loc timestamp; d int; t time;
begin
  select * into l from public.locations where id = p_location;
  if l.id is null or not l.is_active or not l.recognition_enabled then return false; end if;
  if exists (select 1 from public.recognition_schedules where location_id = p_location and camera_id = p_camera) then scope := p_camera; end if;
  if not exists (select 1 from public.recognition_schedules where location_id = p_location and camera_id is not distinct from scope) then return true; end if;
  loc := p_at at time zone l.timezone; d := extract(isodow from loc)::int - 1; t := loc::time;
  -- a window that ends before it starts runs past midnight and still belongs to the day it started on
  return exists (select 1 from public.recognition_schedules s where s.location_id = p_location and s.camera_id is not distinct from scope and (
       (s.weekday = d and s.start_time = s.end_time)
    or (s.weekday = d and s.start_time < s.end_time and t >= s.start_time and t < s.end_time)
    or (s.weekday = d and s.start_time > s.end_time and t >= s.start_time)
    or (s.weekday = (d + 6) % 7 and s.start_time > s.end_time and t < s.end_time)));
end $$;

-- p_days: [{"weekday":0,"start":"08:00","end":"23:00"}, ...]. Days left out are off. null = remove the schedule (always on).
create or replace function public.set_recognition_schedule(p_location uuid, p_enabled boolean, p_days jsonb default null, p_camera uuid default null)
returns void language plpgsql security definer set search_path = public, pg_temp as $$
declare v_owner uuid := public.auth_owner_id();
begin
  if v_owner is null or not exists (select 1 from public.locations where id = p_location and owner_id = v_owner) then
    raise exception 'venue not found' using errcode = 'P0002';
  end if;
  if p_days is not null and (jsonb_typeof(p_days) <> 'array' or jsonb_array_length(p_days) = 0) then
    raise exception 'choose at least one day' using errcode = '22023';
  end if;
  if p_camera is null then update public.locations set recognition_enabled = p_enabled where id = p_location; end if;
  delete from public.recognition_schedules where location_id = p_location and camera_id is not distinct from p_camera;
  if p_days is not null then
    insert into public.recognition_schedules (owner_id, location_id, camera_id, weekday, start_time, end_time)
    select v_owner, p_location, p_camera, (d ->> 'weekday')::smallint, (d ->> 'start')::time, (d ->> 'end')::time from jsonb_array_elements(p_days) d;
  end if;
  insert into public.audit_log (owner_id, location_id, actor_type, actor_id, action, entity, entity_id, details)
  values (v_owner, p_location, 'owner', v_owner, 'recognition.schedule_changed', 'location', p_location::text,
          jsonb_build_object('enabled', p_enabled, 'days', p_days, 'camera_id', p_camera));
end $$;

-- ---------------------------------------------------------------------------------------------
-- The activity rules. Service role only. Owner and venue always come from the camera row.
--   confirmed_sale   placed + full + identified catalogue item + confidence >= 0.90 + stable >= 3 s, once per tracked object
--   suspicious       a product vanished in view, a FULL order left without a sale, or a detection that needs review
--   action_required  the same behaviour on the same camera happened MORE than three times within 24 hours
-- Anything else is normal movement and creates nothing. A missing product is never a sale.
-- ---------------------------------------------------------------------------------------------
create or replace function public.ingest_camera_event(
  p_event uuid, p_camera uuid, p_type text, p_occurred timestamptz, p_confidence real,
  p_item uuid default null, p_track text default null, p_fill text default 'unknown', p_stable_ms int default 0)
returns jsonb language plpgsql security definer set search_path = public, pg_temp as $$
declare
  c public.cameras; v_product uuid; v_variant uuid; v_name text; v_price numeric; v_has_variants boolean := to_regclass('public.product_variants') is not null;
  v_kind text; v_class text := 'suspicious'; v_pattern text; v_dedupe text; v_title text; v_desc text;
  v_prior uuid[] := '{}'; v_red uuid; v_since timestamptz; v_n int;
begin
  if coalesce(auth.role(), '') <> 'service_role' then raise exception 'trusted ingestion only' using errcode = '42501'; end if;
  if p_type not in ('placed','picked_up','moved','returned','removed_unverified','unknown_product') then raise exception 'invalid event type' using errcode = '22023'; end if;
  select * into c from public.cameras where id = p_camera and is_active;
  if c.id is null then raise exception 'unknown camera' using errcode = 'P0002'; end if;
  if exists (select 1 from public.activity_records where source_event_id = p_event) then
    return jsonb_build_object('outcome', 'duplicate', 'activity_id', p_event);
  end if;
  if not public.recognition_active(c.location_id, c.id, p_occurred) then return jsonb_build_object('outcome', 'outside_schedule'); end if;

  -- resolve the item inside this owner's catalogue only
  if p_item is not null and v_has_variants then
    execute 'select v.product_id, v.id, p.name || '' — '' || v.name, lp.selling_price from public.product_variants v
             join public.products p on p.id = v.product_id
             left join public.location_products lp on lp.variant_id = v.id and lp.location_id = $3
             where v.id = $1 and v.owner_id = $2' into v_product, v_variant, v_name, v_price using p_item, c.owner_id, c.location_id;
  elsif p_item is not null then
    select p.id, p.name, lp.selling_price into v_product, v_name, v_price from public.products p
      left join public.location_products lp on lp.product_id = p.id and lp.location_id = c.location_id
      where p.id = p_item and p.owner_id = c.owner_id;
  end if;

  if p_type = 'placed' then
    if p_fill <> 'full' then return jsonb_build_object('outcome', 'no_activity'); end if;
    if v_product is not null and p_confidence >= 0.90 and p_stable_ms >= 3000 and nullif(p_track, '') is not null then v_kind := 'confirmed_sale';
    elsif v_product is not null and p_confidence >= 0.90 and p_stable_ms < 3000 then return jsonb_build_object('outcome', 'not_yet_stable');
    elsif p_confidence >= 0.50 then v_kind := 'needs_review';
    end if;
  elsif p_type = 'removed_unverified' then v_kind := 'disappeared';
  elsif p_type = 'unknown_product' then v_kind := 'needs_review';
  elsif p_type = 'picked_up' and p_fill = 'full' then
    if not exists (select 1 from public.sales s where s.location_id = c.location_id and s.product_id is not distinct from v_product
                   and s.occurred_at between p_occurred - interval '10 minutes' and p_occurred + interval '2 minutes') then v_kind := 'left_without_sale'; end if;
  end if;
  if v_kind is null then return jsonb_build_object('outcome', 'no_activity'); end if;

  v_dedupe := case when nullif(p_track, '') is not null then v_kind || ':' || p_track end;
  if v_kind = 'confirmed_sale' then
    v_class := 'confirmed_sale'; v_title := 'Confirmed Sale';
    v_desc := 'The order was on the counter, complete, identified and stable.';
  elsif v_kind = 'needs_review' then
    v_title := 'Detection Needs Review'; v_desc := 'The system could not identify this item with enough confidence.';
  else
    v_title := 'Suspicious Activity — Requires Review';
    v_desc := case v_kind when 'disappeared' then 'An item disappeared from view in a way normal movement does not explain.'
                          else 'A complete order left the counter and no matching sale was recorded.' end;
    v_pattern := c.id || '|' || v_kind;
    perform pg_advisory_xact_lock(hashtext(v_pattern));                     -- two events at once cannot both become the 4th
    if v_dedupe is not null and exists (select 1 from public.activity_records where camera_id = c.id and dedupe_key = v_dedupe) then
      return jsonb_build_object('outcome', 'duplicate');
    end if;
    select id into v_red from public.activity_records where pattern_key = v_pattern and classification = 'action_required'
      and resolution_status <> 'resolved' and occurred_at > now() - interval '48 hours' order by occurred_at desc limit 1;
    if v_red is null then
      -- incidents an owner already dealt with in a resolved escalation do not count again
      select greatest(p_occurred - interval '24 hours', max(occurred_at)) into v_since from public.activity_records
        where pattern_key = v_pattern and classification = 'action_required' and resolution_status = 'resolved';
      select coalesce(array_agg(id), '{}') into v_prior from public.activity_records
        where pattern_key = v_pattern and occurred_at > coalesce(v_since, p_occurred - interval '24 hours') and occurred_at <= p_occurred + interval '1 minute';
      if cardinality(v_prior) >= 3 then
        v_class := 'action_required'; v_title := 'Action Required';
        v_desc := v_desc || ' The same behaviour was detected ' || (cardinality(v_prior) + 1) || ' times on this camera within 24 hours. Please review the evidence.';
      end if;
    end if;
  end if;

  insert into public.activity_records (id, source_event_id, owner_id, location_id, camera_id, camera_name, product_name, classification, kind,
      pattern_key, dedupe_key, fill_state, title, description, occurred_at, confidence, parent_activity_id, resolution_status, resolved_at)
  values (p_event, p_event, c.owner_id, c.location_id, c.id, c.name, v_name, v_class, v_kind, v_pattern, v_dedupe, p_fill, v_title, v_desc,
      p_occurred, p_confidence, v_red, case when v_kind = 'confirmed_sale' then 'resolved' else 'open' end, case when v_kind = 'confirmed_sale' then now() end)
  on conflict do nothing;
  get diagnostics v_n = row_count;
  if v_n = 0 then return jsonb_build_object('outcome', 'duplicate'); end if;
  if v_class = 'action_required' then update public.activity_records set parent_activity_id = p_event where id = any (v_prior); end if;

  if v_kind = 'confirmed_sale' then
    if v_has_variants then
      execute 'insert into public.sales (owner_id, location_id, product_id, variant_id, quantity, unit_price, source, activity_id, occurred_at)
               values ($1,$2,$3,$4,1,$5,''camera'',$6,$7)' using c.owner_id, c.location_id, v_product, v_variant, v_price, p_event, p_occurred;
      execute 'insert into public.inventory_events (id, owner_id, location_id, product_id, variant_id, event_type, quantity, occurred_at, camera_id, track_id, ai_confidence, verification_status, activity_id)
               values (gen_random_uuid(),$1,$2,$3,$4,''sold'',1,$5,$6,$7,$8,''confirmed'',$9)' using c.owner_id, c.location_id, v_product, v_variant, p_occurred, c.id, p_track, p_confidence, p_event;
    else
      insert into public.sales (owner_id, location_id, product_id, quantity, unit_price, source, activity_id, occurred_at)
      values (c.owner_id, c.location_id, v_product, 1, v_price, 'camera', p_event, p_occurred);
      insert into public.inventory_events (id, owner_id, location_id, product_id, event_type, quantity, occurred_at, camera_id, track_id, ai_confidence, verification_status, activity_id)
      values (gen_random_uuid(), c.owner_id, c.location_id, v_product, 'sold', 1, p_occurred, c.id, p_track, p_confidence, 'confirmed', p_event);
    end if;
  end if;
  return jsonb_build_object('outcome', v_class, 'activity_id', p_event);
end $$;
revoke all on function public.ingest_camera_event(uuid,uuid,text,timestamptz,real,uuid,text,text,int) from public, anon, authenticated;
grant execute on function public.ingest_camera_event(uuid,uuid,text,timestamptz,real,uuid,text,text,int) to service_role;

-- ---------------------------------------------------------------------------------------------
-- Review: acknowledge, resolve, add a note. Every action lands in both audit logs.
-- ---------------------------------------------------------------------------------------------
create or replace function public.review_activity(p_activity_id uuid, p_action text, p_note text default null)
returns void language plpgsql security definer set search_path = public, pg_temp as $$
declare a public.activity_records; v_employee boolean := public.is_employee_session(); v_actor uuid; v_note text := nullif(left(trim(coalesce(p_note, '')), 2000), '');
begin
  if p_action not in ('acknowledged','resolved','note_added') then raise exception 'Invalid action' using errcode = '22023'; end if;
  v_actor := case when v_employee then public.auth_employee_id() else public.auth_owner_id() end;
  if v_actor is null then raise exception 'Forbidden' using errcode = '42501'; end if;
  select * into a from public.activity_records where id = p_activity_id and occurred_at > now() - interval '48 hours'
    and case when v_employee then owner_id = public.auth_employee_owner_id() and location_id = public.auth_location_id() else owner_id = v_actor end for update;
  if a.id is null then raise exception 'Activity unavailable' using errcode = 'P0002'; end if;      -- same answer for "not yours"
  if v_employee and not public.has_permission(case p_action when 'acknowledged' then 'activities.acknowledge' when 'resolved' then 'activities.resolve' else 'activities.note' end) then
    raise exception 'Forbidden' using errcode = '42501';
  end if;
  if p_action <> 'note_added' and a.resolution_status = 'resolved' then raise exception 'Activity is already resolved' using errcode = '22023'; end if;
  if p_action <> 'acknowledged' and v_note is null then raise exception 'A note is required' using errcode = '22023'; end if;
  if p_action = 'acknowledged' then update public.activity_records set resolution_status = 'acknowledged', acknowledged_at = now() where id = a.id;
  elsif p_action = 'resolved' then update public.activity_records set resolution_status = 'resolved', resolved_at = now() where id = a.id; end if;
  if v_note is not null then
    insert into public.activity_review_notes (activity_id, owner_id, location_id, actor_id, note) values (a.id, a.owner_id, a.location_id, v_actor, v_note);
  end if;
  insert into public.activity_audit_log (activity_id, owner_id, location_id, actor_id, action, details)
  values (a.id, a.owner_id, a.location_id, v_actor, p_action, '{}');
  insert into public.audit_log (owner_id, location_id, actor_type, actor_id, action, entity, entity_id)
  values (a.owner_id, a.location_id, case when v_employee then 'employee' else 'owner' end, v_actor, 'activity.' || p_action, 'activity', a.id::text);
end $$;

-- ---------------------------------------------------------------------------------------------
-- Reads for the owner app. SECURITY INVOKER: row level security decides what each caller sees.
-- ---------------------------------------------------------------------------------------------
create or replace function public.activity_page(
  p_location uuid default null, p_classifications text[] default null, p_status text default null, p_camera uuid default null,
  p_from timestamptz default null, p_to timestamptz default null, p_query text default null,
  p_before timestamptz default null, p_before_id uuid default null, p_limit int default 30)
returns table (id uuid, location_id uuid, venue_name text, camera_id uuid, camera_name text, product_name text, classification text, kind text,
               title text, description text, occurred_at timestamptz, confidence float8, status text, has_recording boolean)
language sql stable set search_path = public, pg_temp as $$
  select a.id, a.location_id, l.name, a.camera_id, a.camera_name, a.product_name, a.classification, a.kind, a.title, a.description,
         a.occurred_at, a.confidence::float8, a.resolution_status, a.evidence_recording_id is not null
  from public.activity_records a join public.locations l on l.id = a.location_id
  where (p_location is null or a.location_id = p_location)
    and (p_classifications is null or a.classification = any (p_classifications))
    and (p_status is null or a.resolution_status = p_status or (p_status = 'unresolved' and a.resolution_status <> 'resolved')) and (p_camera is null or a.camera_id = p_camera)
    and (p_from is null or a.occurred_at >= p_from) and (p_to is null or a.occurred_at < p_to)
    and (nullif(trim(p_query), '') is null or strpos(lower(concat_ws(' ', a.title, a.description, a.product_name, a.camera_name, l.name)), lower(trim(p_query))) > 0)
    and (p_before is null or (a.occurred_at, a.id) < (p_before, coalesce(p_before_id, 'ffffffff-ffff-ffff-ffff-ffffffffffff'::uuid)))
  order by a.occurred_at desc, a.id desc limit least(greatest(p_limit, 1), 100) $$;

create or replace function public.activity_counts(p_location uuid default null) returns jsonb
language sql stable set search_path = public, pg_temp as $$
  select jsonb_build_object('confirmed_sale', count(*) filter (where classification = 'confirmed_sale'),
    'suspicious', count(*) filter (where classification = 'suspicious'), 'action_required', count(*) filter (where classification = 'action_required'))
  from public.activity_records where p_location is null or location_id = p_location $$;

-- Notes and history have no client grants, so this one is definer and checks access itself.
create or replace function public.activity_detail(p_id uuid) returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare a public.activity_records; v_employee boolean := public.is_employee_session(); r public.recordings;
begin
  select * into a from public.activity_records where id = p_id and occurred_at > now() - interval '48 hours' and case
    when v_employee then location_id = public.auth_location_id() and public.has_permission('activities.view') else owner_id = public.auth_owner_id() end;
  if a.id is null then raise exception 'Activity unavailable' using errcode = 'P0002'; end if;
  select * into r from public.recordings where id = a.evidence_recording_id;
  return jsonb_build_object(
    'id', a.id, 'location_id', a.location_id, 'venue_name', (select name from public.locations where id = a.location_id), 'camera_id', a.camera_id,
    'camera_name', a.camera_name, 'product_name', a.product_name, 'classification', a.classification, 'kind', a.kind, 'title', a.title,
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
end $$;

create or replace function public.venue_overview() returns table (id uuid, name text, address text, timezone text, is_active boolean, recognition_enabled boolean,
  cameras_total bigint, cameras_online bigint, last_activity_at timestamptz, open_risks bigint)
language sql stable set search_path = public, pg_temp as $$
  select l.id, l.name, l.address, l.timezone, l.is_active, l.recognition_enabled,
    (select count(*) from public.cameras c where c.location_id = l.id and c.is_active and c.kind <> 'phone'),
    (select count(*) from public.cameras c where c.location_id = l.id and c.kind <> 'phone' and public.camera_is_online(c)),
    (select max(a.occurred_at) from public.activity_records a where a.location_id = l.id),
    (select count(*) from public.activity_records a where a.location_id = l.id and a.classification <> 'confirmed_sale' and a.resolution_status <> 'resolved')
  from public.locations l where l.owner_id = public.auth_owner_id() order by l.created_at $$;

-- "Today" is the venue's own calendar day. Sales without a price are counted but add nothing to the amount.
create or replace function public.dashboard_summary(p_location uuid default null) returns jsonb
language sql stable set search_path = public, pg_temp as $$
  with v as (select l.id, l.timezone from public.locations l where l.owner_id = public.auth_owner_id() and (p_location is null or l.id = p_location)),
  s as (select sa.quantity * coalesce(sa.unit_price, 0) amount, sa.occurred_at,
          (now() at time zone v.timezone)::date - (sa.occurred_at at time zone v.timezone)::date as days_ago
        from public.sales sa join v on v.id = sa.location_id where sa.occurred_at > now() - interval '96 hours'),
  c as (select public.camera_is_online(cam) online from public.cameras cam join v on v.id = cam.location_id where cam.is_active and cam.kind <> 'phone')
  select case when public.auth_owner_id() is null then null else jsonb_build_object(
    'currency', (select currency from public.owners where id = public.auth_owner_id()),
    'sales_today', (select coalesce(sum(amount), 0) from s where days_ago = 0), 'sales_today_count', (select count(*) from s where days_ago = 0),
    'sales_yesterday', (select coalesce(sum(amount), 0) from s where days_ago = 1),
    'sales_48h', (select coalesce(sum(amount), 0) from s where occurred_at > now() - interval '48 hours'),
    'sales_48h_count', (select count(*) from s where occurred_at > now() - interval '48 hours'),
    'sales_previous_48h', (select coalesce(sum(amount), 0) from s where occurred_at <= now() - interval '48 hours'),
    'cameras_total', (select count(*) from c), 'cameras_online', (select count(*) from c where online),
    'open_risks', (select count(*) from public.activity_records a join v on v.id = a.location_id where a.classification <> 'confirmed_sale' and a.resolution_status <> 'resolved')) end $$;

-- ---------------------------------------------------------------------------------------------
-- Notification preferences
-- ---------------------------------------------------------------------------------------------
create table if not exists public.notification_prefs (
  owner_id uuid primary key references public.owners(id) on delete cascade,
  enabled boolean not null default true,
  suspicious boolean not null default true,
  action_required boolean not null default true,
  confirmed_sale boolean not null default false,
  camera_offline boolean not null default true,
  sound boolean not null default true,
  muted_location_ids uuid[] not null default '{}'
);
alter table public.notification_prefs enable row level security;
revoke all on public.notification_prefs from anon, authenticated;
grant select, insert, update on public.notification_prefs to authenticated;
drop policy if exists notification_prefs_owner on public.notification_prefs;
create policy notification_prefs_owner on public.notification_prefs for all to authenticated
  using (owner_id = public.auth_owner_id()) with check (owner_id = public.auth_owner_id());

-- ---------------------------------------------------------------------------------------------
-- Platform overview for STOCKVISION GO staff. Deliberately has no sales field, and staff have no policy on any sales table.
-- ---------------------------------------------------------------------------------------------
create or replace function public.platform_overview() returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
begin
  if not public.is_platform_admin() then raise exception 'Forbidden' using errcode = '42501'; end if;
  return jsonb_build_object('owners', (select count(*) from public.owners), 'workers', (select count(*) from public.employees where is_active),
    'venues', (select coalesce(jsonb_agg(jsonb_build_object('id', l.id, 'name', l.name, 'owner', o.display_name, 'is_active', l.is_active,
      'cameras_total', (select count(*) from public.cameras c where c.location_id = l.id and c.is_active and c.kind <> 'phone'),
      'cameras_online', (select count(*) from public.cameras c where c.location_id = l.id and c.kind <> 'phone' and public.camera_is_online(c)),
      'open_risks', (select count(*) from public.activity_records a where a.location_id = l.id and a.classification <> 'confirmed_sale'
        and a.resolution_status <> 'resolved' and a.occurred_at > now() - interval '48 hours')) order by o.display_name, l.name), '[]')
      from public.locations l join public.owners o on o.id = l.owner_id));
end $$;

-- ---------------------------------------------------------------------------------------------
-- Audit venue changes, realtime, function privileges
-- ---------------------------------------------------------------------------------------------
create or replace function private.audit_location_change() returns trigger
language plpgsql security definer set search_path = public, pg_temp as $$
begin
  if public.auth_owner_id() is not null then
    insert into public.audit_log (owner_id, location_id, actor_type, actor_id, action, entity, entity_id)
    values (new.owner_id, new.id, 'owner', public.auth_owner_id(), case when tg_op = 'INSERT' then 'venue.created' else 'venue.updated' end, 'location', new.id::text);
  end if;
  return null;
end $$;
drop trigger if exists audit_location_change on public.locations;
create trigger audit_location_change after insert or update of name, address, timezone, is_active, employee_permissions on public.locations
  for each row execute function private.audit_location_change();

do $$ begin
  alter publication supabase_realtime add table public.activity_records;
exception when duplicate_object or undefined_object then null; end $$;

do $$ declare f text; begin
  foreach f in array array['camera_is_online(public.cameras)','recognition_active(uuid,uuid,timestamptz)','set_recognition_schedule(uuid,boolean,jsonb,uuid)',
    'activity_page(uuid,text[],text,uuid,timestamptz,timestamptz,text,timestamptz,uuid,int)','activity_counts(uuid)','activity_detail(uuid)',
    'venue_overview()','dashboard_summary(uuid)','platform_overview()','is_platform_admin()','review_activity(uuid,text,text)','resolve_removal(uuid,text,numeric)',
    'owner_set_worker_active(uuid,boolean)','owner_update_worker_permissions(uuid,uuid,text[])'] loop
    execute format('revoke all on function public.%s from public, anon', f);
    execute format('grant execute on function public.%s to authenticated, service_role', f);
  end loop;
end $$;
revoke all on function public.recognition_active(uuid,uuid,timestamptz) from authenticated;   -- would reveal other venues' opening hours
grant execute on function public.prune_expired_activity_records() to service_role;
revoke all on function private.guard_camera_insert(), private.guard_activity_link(), private.audit_location_change() from public, anon, authenticated;

revoke all on function public.employee_effective_permissions(uuid,uuid) from authenticated;   -- could read any venue's grants

-- Every new account gets its business (owners) row. Existing accounts without one are filled in.
create or replace function private.handle_new_user() returns trigger
language plpgsql security definer set search_path = public, pg_temp as $$
begin
  insert into public.owners (id, display_name)
  values (new.id, left(coalesce(new.raw_user_meta_data ->> 'name', split_part(new.email, '@', 1), ''), 80)) on conflict (id) do nothing;
  return new;
end $$;
revoke all on function private.handle_new_user() from public, anon, authenticated;
drop trigger if exists on_auth_user_created on auth.users;
create trigger on_auth_user_created after insert on auth.users for each row execute function private.handle_new_user();
insert into public.owners (id, display_name)
  select id, left(coalesce(raw_user_meta_data ->> 'name', split_part(email, '@', 1), ''), 80) from auth.users on conflict (id) do nothing;
