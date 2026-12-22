-- 1. Monthly subscription per venue, paid in cash. 2. Everything a venue camera box recorded or saw while it was offline arrives later.

-- ===== Subscription =====
-- One row per venue that ever had a subscription. The end is computed from anchor + months, so a subscription that began on the 31st does not drift.
create table if not exists public.venue_subscriptions (
  location_id uuid primary key,
  owner_id uuid not null,
  enabled boolean not null default true,          -- the Super Admin's on/off switch
  auto_renew boolean not null default true,
  anchor timestamptz not null default now(),
  months int not null default 1 check (months >= 1),
  cameras int not null default 1 check (cameras between 1 and 50),
  created_at timestamptz not null default now(),
  foreign key (location_id, owner_id) references public.locations(id, owner_id) on delete cascade
);
-- What is owed and what was received. Not a fiscal invoice. Rows stay when a venue is deleted.
create table if not exists public.subscription_payments (
  id bigint generated always as identity (start with 1001) primary key,
  location_id uuid not null,
  owner_id uuid not null,
  venue_name text not null,
  kind text not null check (kind in ('month','cameras','gift')),
  period_start timestamptz not null,
  period_end timestamptz not null,
  cameras int not null,
  amount numeric(10,2) not null check (amount >= 0),
  currency text not null,
  status text not null default 'open' check (status in ('open','paid','waived')),
  due_at timestamptz not null,
  closed_at timestamptz,
  closed_by uuid,
  note text not null default '',
  created_at timestamptz not null default now()
);
create index if not exists subscription_payments_venue on public.subscription_payments (location_id, id desc);
alter table public.platform_settings add column if not exists billing jsonb not null default '{}'::jsonb;

-- Interruptions the camera box reports after it is back.
create table if not exists public.gateway_outages (
  id uuid primary key,
  owner_id uuid not null,
  location_id uuid not null,
  gateway_id text not null,
  kind text not null check (kind in ('power','network')),
  started_at timestamptz not null,
  ended_at timestamptz not null check (ended_at >= started_at),
  foreign key (location_id, owner_id) references public.locations(id, owner_id) on delete cascade
);
create index if not exists gateway_outages_venue on public.gateway_outages (location_id, started_at desc);
do $$ declare t text; begin
  foreach t in array array['venue_subscriptions','subscription_payments','gateway_outages'] loop
    execute format('alter table public.%I enable row level security', t);
    execute format('revoke all on public.%I from public, anon, authenticated', t);
  end loop;
end $$;

create or replace function private.billing() returns jsonb
language sql stable security definer set search_path = public, pg_temp as $$
  select '{"base":150,"camera":50,"included":1,"grace_days":7,"trial_days":0,"currency":"EUR","contact":""}'::jsonb || (select billing from public.platform_settings) $$;
create or replace function private.monthly_price(p_cameras int) returns numeric
language sql stable security definer set search_path = public, pg_temp as $$
  select (b ->> 'base')::numeric + greatest(0, p_cameras - (b ->> 'included')::int) * (b ->> 'camera')::numeric from private.billing() b $$;
create or replace function private.sub_end(s public.venue_subscriptions) returns timestamptz
language sql stable set search_path = public, pg_temp as $$ select s.anchor + make_interval(months => s.months) $$;

-- none = never started, disabled = switched off by hand, unpaid = the cash is overdue, ended = ran out without renewal, active = works
create or replace function private.sub_state(p_location uuid) returns text
language sql stable security definer set search_path = public, pg_temp as $$
  select coalesce((select case
      when not s.enabled then 'disabled'
      when exists (select 1 from public.subscription_payments p where p.location_id = s.location_id and p.status = 'open' and p.due_at < now()) then 'unpaid'
      -- a day of slack: the hourly renewal may run late, the venue must not go dark because of that
      when now() < private.sub_end(s) or (s.auto_renew and now() < private.sub_end(s) + interval '1 day') then 'active'
      else 'ended' end
    from public.venue_subscriptions s where s.location_id = p_location), 'none') $$;
create or replace function public.venue_allows(p_location uuid, p_service text default null) returns boolean
language sql stable security definer set search_path = public, pg_temp as $$
  select coalesce((select public.tenant_allows(l.owner_id, p_service) and private.sub_state(l.id) = 'active' from public.locations l where l.id = p_location), false) $$;
revoke all on function private.billing(), private.monthly_price(int), private.sub_end(public.venue_subscriptions), private.sub_state(uuid) from public, anon, authenticated;
revoke all on function public.venue_allows(uuid,text) from public, anon, authenticated;
grant execute on function public.venue_allows(uuid,text) to service_role;

create or replace function private.add_payment(p_location uuid, p_kind text, p_from timestamptz, p_to timestamptz, p_cameras int, p_amount numeric, p_note text default '') returns void
language sql security definer set search_path = public, pg_temp as $$
  insert into public.subscription_payments (location_id, owner_id, venue_name, kind, period_start, period_end, cameras, amount, currency, status, due_at, closed_at, note)
  select l.id, l.owner_id, l.name, p_kind, p_from, p_to, p_cameras, p_amount, b ->> 'currency', case when p_amount = 0 then 'waived' else 'open' end,
    now() + make_interval(days => (b ->> 'grace_days')::int), case when p_amount = 0 then now() end, p_note
  from public.locations l, private.billing() b where l.id = p_location $$;

-- Hourly: starts the next month of every venue with auto-renew. While cash is overdue nothing new is added, so a debt never grows on its own.
create or replace function private.renew_subscriptions(p_location uuid default null) returns int
language plpgsql security definer set search_path = public, pg_temp as $$
declare s public.venue_subscriptions; v_end timestamptz; n int := 0;
begin
  for s in select * from public.venue_subscriptions x where x.enabled and x.auto_renew and private.sub_end(x) <= now() and (p_location is null or x.location_id = p_location)
      and not exists (select 1 from public.subscription_payments p where p.location_id = x.location_id and p.status = 'open' and p.due_at < now()) for update skip locked loop
    v_end := private.sub_end(s);
    if v_end < now() - interval '1 day' then                       -- it was off: the new month starts today, not in the past
      s.anchor := now(); s.months := 1; v_end := now();
    else s.months := s.months + 1; end if;
    update public.venue_subscriptions set anchor = s.anchor, months = s.months where location_id = s.location_id;
    perform private.add_payment(s.location_id, 'month', v_end, private.sub_end(s), s.cameras, private.monthly_price(s.cameras));
    n := n + 1;
  end loop;
  return n;
end $$;

create or replace function private.new_venue_trial() returns trigger
language plpgsql security definer set search_path = public, pg_temp as $$
declare d int := (private.billing() ->> 'trial_days')::int;
begin
  if d > 0 then
    insert into public.venue_subscriptions (location_id, owner_id, auto_renew, anchor) values (new.id, new.owner_id, false, now() + make_interval(days => d) - interval '1 month');
    perform private.add_payment(new.id, 'gift', now(), now() + make_interval(days => d), 1, 0, 'Trial');
  end if;
  return null;
end $$;
revoke all on function private.add_payment(uuid,text,timestamptz,timestamptz,int,numeric,text), private.renew_subscriptions(uuid), private.new_venue_trial() from public, anon, authenticated;
drop trigger if exists new_venue_trial on public.locations;
create trigger new_venue_trial after insert on public.locations for each row execute function private.new_venue_trial();

-- Venues that exist today get one free month, so nothing goes dark because of this update.
do $$ declare l record; begin
  if not exists (select 1 from public.venue_subscriptions) and not exists (select 1 from public.subscription_payments) then
    for l in select id, owner_id, (select count(*) from public.cameras c where c.location_id = x.id and c.is_active and c.kind <> 'phone')::int cams from public.locations x loop
      insert into public.venue_subscriptions (location_id, owner_id, auto_renew, cameras) values (l.id, l.owner_id, false, greatest(1, least(50, l.cams)));
      perform private.add_payment(l.id, 'gift', now(), now() + interval '1 month', greatest(1, l.cams), 0, 'Start of subscriptions');
    end loop;
  end if;
end $$;

-- ===== What a venue without a running subscription loses: everything except its name and its subscription page =====
create or replace function public.my_open_venues() returns setof uuid
language sql stable security definer set search_path = public, pg_temp as $$
  select id from public.locations where owner_id = public.auth_owner_id() and private.sub_state(id) = 'active'
  union all select public.auth_location_id() where public.auth_location_id() is not null $$;
revoke all on function public.my_open_venues() from public, anon;
grant execute on function public.my_open_venues() to authenticated;
do $$ declare t text; begin
  foreach t in array array['sales','inventory_events','location_products','camera_zones','object_tracks','alerts','cameras','stock_levels','ai_detections','monitoring_activities',
      'recordings','activity_records','camera_connection_events','recognition_schedules','pos_transactions'] loop
    execute format('drop policy if exists venue_subscription on public.%I', t);
    execute format('create policy venue_subscription on public.%I as restrictive for all to authenticated using (location_id in (select public.my_open_venues())) with check (location_id in (select public.my_open_venues()))', t);
  end loop;
end $$;
drop policy if exists gateway_outages_read on public.gateway_outages;
create policy gateway_outages_read on public.gateway_outages for select to authenticated
  using (location_id in (select public.my_open_venues()) and (owner_id = public.auth_owner_id() or public.has_permission('camera.view')));
grant select on public.gateway_outages to authenticated;

create or replace function public.is_employee_session() returns boolean
language sql stable security definer set search_path = public, pg_temp as $$
  select coalesce(auth.jwt()->>'app_role','') = 'employee'
    and exists (
      select 1 from public.employee_sessions s
      where s.id = nullif(auth.jwt()->>'session_id','')::uuid
        and s.location_id = nullif(auth.jwt()->>'location_id','')::uuid
        and s.owner_id = nullif(auth.jwt()->>'owner_id','')::uuid
        and s.expires_at > now() and s.revoked_at is null and public.venue_allows(s.location_id, 'workers'))
$$;

-- These functions read past row level security, so they check the subscription themselves (one changed line each).
create or replace function public.ingest_camera_event(
  p_event uuid, p_camera uuid, p_type text, p_occurred timestamptz, p_confidence real,
  p_item uuid default null, p_track text default null, p_fill text default 'unknown', p_stable_ms int default 0)
returns jsonb language plpgsql security definer set search_path = public, pg_temp as $$
declare
  c public.cameras; v_product uuid; v_variant uuid; v_name text; v_price numeric; v_has_variants boolean := to_regclass('public.product_variants') is not null;
  v_kind text; v_class text := 'suspicious'; v_pattern text; v_dedupe text; v_title text; v_desc text;
  v_prior uuid[] := '{}'; v_red uuid; v_since timestamptz; v_n int; v_ai jsonb; v_window interval;
begin
  if coalesce(auth.role(), '') <> 'service_role' then raise exception 'trusted ingestion only' using errcode = '42501'; end if;
  if p_type not in ('placed','picked_up','moved','returned','removed_unverified','unknown_product') then raise exception 'invalid event type' using errcode = '22023'; end if;
  select * into c from public.cameras where id = p_camera and is_active;
  if c.id is null then raise exception 'unknown camera' using errcode = 'P0002'; end if;
  if exists (select 1 from public.activity_records where source_event_id = p_event) then
    return jsonb_build_object('outcome', 'duplicate', 'activity_id', p_event);
  end if;
  if not public.venue_allows(c.location_id, 'recognition') then return jsonb_build_object('outcome', 'service_off'); end if;
  v_ai := public.ai_settings(c.owner_id); v_window := make_interval(hours => (v_ai ->> 'repeat_hours')::int);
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
    if v_product is not null and p_confidence >= (v_ai ->> 'sale_confidence')::real and p_stable_ms >= (v_ai ->> 'stable_ms')::int and nullif(p_track, '') is not null then v_kind := 'confirmed_sale';
    elsif v_product is not null and p_confidence >= (v_ai ->> 'sale_confidence')::real and p_stable_ms < (v_ai ->> 'stable_ms')::int then return jsonb_build_object('outcome', 'not_yet_stable');
    elsif p_confidence >= (v_ai ->> 'review_confidence')::real then v_kind := 'needs_review';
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
      select greatest(p_occurred - v_window, max(occurred_at)) into v_since from public.activity_records
        where pattern_key = v_pattern and classification = 'action_required' and resolution_status = 'resolved';
      select coalesce(array_agg(id), '{}') into v_prior from public.activity_records
        where pattern_key = v_pattern and occurred_at > coalesce(v_since, p_occurred - v_window) and occurred_at <= p_occurred + interval '1 minute';
      if cardinality(v_prior) >= (v_ai ->> 'repeat_limit')::int then
        v_class := 'action_required'; v_title := 'Action Required';
        v_desc := v_desc || ' The same behaviour was detected ' || (cardinality(v_prior) + 1) || ' times on this camera within ' || (v_ai ->> 'repeat_hours') || ' hours. Please review the evidence.';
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
create or replace function public.review_activity(p_activity_id uuid, p_action text, p_note text default null)
returns void language plpgsql security definer set search_path = public, pg_temp as $$
declare a public.activity_records; v_employee boolean := public.is_employee_session(); v_actor uuid; v_note text := nullif(left(trim(coalesce(p_note, '')), 2000), '');
begin
  if p_action not in ('acknowledged','resolved','note_added') then raise exception 'Invalid action' using errcode = '22023'; end if;
  v_actor := case when v_employee then public.auth_employee_id() else public.auth_owner_id() end;
  if v_actor is null then raise exception 'Forbidden' using errcode = '42501'; end if;
  select * into a from public.activity_records where id = p_activity_id and occurred_at > now() - interval '48 hours'
    and case when v_employee then owner_id = public.auth_employee_owner_id() and location_id = public.auth_location_id() else owner_id = v_actor end for update;
  if a.id is null or not public.venue_allows(a.location_id) then raise exception 'Activity unavailable' using errcode = 'P0002'; end if;      -- same answer for "not yours"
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
create or replace function public.activity_detail(p_id uuid) returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare a public.activity_records; v_employee boolean := public.is_employee_session(); r public.recordings;
begin
  select * into a from public.activity_records where id = p_id and occurred_at > now() - interval '48 hours' and case
    when v_employee then location_id = public.auth_location_id() and public.has_permission('activities.view') else owner_id = public.auth_owner_id() end;
  if a.id is null or not public.venue_allows(a.location_id) then raise exception 'Activity unavailable' using errcode = 'P0002'; end if;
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
  if e.id is null or not public.venue_allows(e.location_id) then raise exception 'event not found'; end if;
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
create or replace function public.verify_venue_pin(p_location uuid, p_pin text) returns jsonb
language plpgsql security definer set search_path = public, extensions, pg_temp as $$
declare v_owner uuid := public.auth_owner_id(); p public.venue_pins; v_wait interval;
begin
  if v_owner is null then raise exception 'owner access required' using errcode = '42501'; end if;
  if private.sub_state(p_location) <> 'active' and exists (select 1 from public.locations where id = p_location and owner_id = v_owner) then return jsonb_build_object('status', 'no_subscription'); end if;
  select * into p from public.venue_pins where location_id = p_location and owner_id = v_owner for update;
  if p.location_id is null then
    if not exists (select 1 from public.locations where id = p_location and owner_id = v_owner) then raise exception 'venue not found' using errcode = 'P0002'; end if;
    return jsonb_build_object('status', 'not_set');
  end if;
  if p.locked_until > now() then
    return jsonb_build_object('status', 'locked', 'retry_after', ceil(extract(epoch from p.locked_until - now()))::int);
  end if;
  if p.pin_hash = crypt(coalesce(p_pin, ''), p.pin_hash) then
    update public.venue_pins set failures = 0, locked_until = null where location_id = p_location;
    return jsonb_build_object('status', 'ok');
  end if;
  p.failures := p.failures + 1;
  -- every 5th wrong PIN pauses: 1 minute, 15 minutes, then 1 hour each time
  if p.failures % 5 = 0 then v_wait := case p.failures when 5 then interval '1 minute' when 10 then interval '15 minutes' else interval '1 hour' end; end if;
  update public.venue_pins set failures = p.failures, locked_until = now() + v_wait where location_id = p_location;
  if v_wait is not null then
    insert into public.audit_log (owner_id, location_id, actor_type, actor_id, action, entity, entity_id)
    values (v_owner, p_location, 'owner', v_owner, 'venue.pin_locked', 'location', p_location::text);
    return jsonb_build_object('status', 'locked', 'retry_after', extract(epoch from v_wait)::int);
  end if;
  return jsonb_build_object('status', 'wrong', 'left', 5 - p.failures % 5);
end $$;

-- ===== Owner =====
create or replace function private.sub_json(p_location uuid) returns jsonb
language sql stable security definer set search_path = public, pg_temp as $$
  select jsonb_build_object('location_id', l.id, 'venue', l.name, 'state', private.sub_state(l.id), 'until', case when s.location_id is not null then private.sub_end(s) end,
    'auto_renew', coalesce(s.auto_renew, false), 'cameras', coalesce(s.cameras, 1), 'monthly', private.monthly_price(coalesce(s.cameras, 1)), 'currency', b ->> 'currency',
    'open_amount', (select coalesce(sum(amount), 0) from public.subscription_payments p where p.location_id = l.id and p.status = 'open'),
    'due_at', (select min(due_at) from public.subscription_payments p where p.location_id = l.id and p.status = 'open'),
    'payments', (select coalesce(jsonb_agg(jsonb_build_object('id', p.id, 'kind', p.kind, 'from', p.period_start, 'to', p.period_end, 'cameras', p.cameras, 'amount', p.amount, 'currency', p.currency,
      'status', p.status, 'due_at', p.due_at, 'closed_at', p.closed_at) order by p.id desc), '[]') from (select * from public.subscription_payments where location_id = l.id order by id desc limit 24) p))
  from private.billing() b, public.locations l left join public.venue_subscriptions s on s.location_id = l.id where l.id = p_location $$;
revoke all on function private.sub_json(uuid) from public, anon, authenticated;
create or replace function public.my_subscriptions() returns jsonb
language sql stable security definer set search_path = public, pg_temp as $$
  select jsonb_build_object('contact', private.billing() ->> 'contact', 'base', (private.billing() ->> 'base')::numeric, 'camera', (private.billing() ->> 'camera')::numeric, 'currency', private.billing() ->> 'currency',
    'venues', coalesce((select jsonb_agg(private.sub_json(id) order by created_at, id) from public.locations where owner_id = public.auth_owner_id()), '[]'::jsonb)) $$;
create or replace function public.set_auto_renew(p_location uuid, p_on boolean) returns void
language plpgsql security definer set search_path = public, pg_temp as $$
begin
  update public.venue_subscriptions set auto_renew = p_on where location_id = p_location and owner_id = public.auth_owner_id();
  if not found then raise exception 'subscription not found' using errcode = 'P0002'; end if;
  insert into public.audit_log (owner_id, location_id, actor_type, actor_id, action, entity, entity_id, details)
  values (public.auth_owner_id(), p_location, 'owner', public.auth_owner_id(), 'subscription.auto_renew', 'location', p_location::text, jsonb_build_object('on', p_on));
end $$;

-- ===== Super Admin =====
create or replace function public.admin_billing() returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
begin
  perform private.require_admin();
  return jsonb_build_object('settings', private.billing(),
    'monthly_total', (select coalesce(sum(private.monthly_price(s.cameras)), 0) from public.venue_subscriptions s where private.sub_state(s.location_id) = 'active' and s.auto_renew),
    'received_this_month', (select coalesce(sum(amount), 0) from public.subscription_payments where status = 'paid' and closed_at >= date_trunc('month', now())),
    'venues', coalesce((select jsonb_agg(private.sub_json(l.id) || jsonb_build_object('tenant_id', o.id, 'tenant', o.display_name) order by lower(o.display_name), l.created_at, l.id)
      from public.locations l join public.owners o on o.id = l.owner_id), '[]'::jsonb));
end $$;
create or replace function public.admin_subscription(p_location uuid, p_action text, p_value int default null) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare s public.venue_subscriptions; l public.locations; v_state text; v_end timestamptz; v_used int; v_share numeric;
begin
  perform private.require_admin();
  select * into l from public.locations where id = p_location;
  if l.id is null then raise exception 'venue not found' using errcode = 'P0002'; end if;
  select * into s from public.venue_subscriptions where location_id = p_location for update;
  v_state := private.sub_state(p_location); v_end := case when s.location_id is not null then private.sub_end(s) end;
  select greatest(1, count(*)) into v_used from public.cameras c where c.location_id = p_location and c.is_active and c.kind <> 'phone';
  if p_action = 'start' then                                         -- a new paid month from now, renewing itself
    if s.location_id is not null and s.enabled and now() < v_end then raise exception 'this subscription is still running' using errcode = '22023'; end if;
    if s.location_id is not null and not s.enabled and now() < v_end then update public.venue_subscriptions set enabled = true, auto_renew = true where location_id = p_location;
    else
      insert into public.venue_subscriptions as x (location_id, owner_id, cameras) values (l.id, l.owner_id, v_used)
      on conflict (location_id) do update set enabled = true, auto_renew = true, anchor = now(), months = 1, cameras = greatest(x.cameras, v_used) returning * into s;
      perform private.add_payment(l.id, 'month', now(), private.sub_end(s), s.cameras, private.monthly_price(s.cameras));
    end if;
  elsif p_action = 'gift' then                                       -- free months: added at the end, or from today when nothing is running
    if p_value is null or p_value not between 1 and 24 then raise exception 'gift 1 to 24 months' using errcode = '22023'; end if;
    if s.location_id is null then insert into public.venue_subscriptions (location_id, owner_id, auto_renew, cameras, months) values (l.id, l.owner_id, false, v_used, p_value) returning * into s; v_end := now();
    elsif v_end <= now() then update public.venue_subscriptions set enabled = true, anchor = now(), months = p_value where location_id = p_location returning * into s; v_end := now();
    else update public.venue_subscriptions set enabled = true, months = months + p_value where location_id = p_location returning * into s; end if;
    perform private.add_payment(l.id, 'gift', v_end, private.sub_end(s), s.cameras, 0);
  elsif s.location_id is null then raise exception 'subscription not found' using errcode = 'P0002';
  elsif p_action = 'disable' then update public.venue_subscriptions set enabled = false where location_id = p_location;
  elsif p_action = 'enable' then
    update public.venue_subscriptions set enabled = true where location_id = p_location;
    perform private.renew_subscriptions(p_location);
  elsif p_action = 'auto_renew' then
    update public.venue_subscriptions set auto_renew = (p_value = 1) where location_id = p_location;
    perform private.renew_subscriptions(p_location);
  elsif p_action = 'cameras' then
    if p_value is null or p_value not between 1 and 50 then raise exception '1 to 50 cameras' using errcode = '22023'; end if;
    if p_value < v_used then raise exception 'remove a camera first' using errcode = '22023'; end if;
    -- a camera added during a paid month costs only the rest of it; fewer cameras count from the next month
    if v_state = 'active' and now() < v_end and private.monthly_price(p_value) > private.monthly_price(s.cameras) then
      v_share := extract(epoch from v_end - now()) / extract(epoch from v_end - (v_end - interval '1 month'));
      perform private.add_payment(l.id, 'cameras', now(), v_end, p_value, round((private.monthly_price(p_value) - private.monthly_price(s.cameras)) * v_share, 2));
    end if;
    update public.venue_subscriptions set cameras = p_value where location_id = p_location;
  else raise exception 'unknown action' using errcode = '22023'; end if;
  perform private.admin_log(l.owner_id, 'subscription.' || p_action, jsonb_build_object('venue', l.name, 'value', p_value));
  return private.sub_json(p_location);
end $$;
-- Cash: 'paid' = received, 'waived' = not needed, 'open' = undo a mistake.
create or replace function public.admin_payment(p_id bigint, p_status text, p_note text default '') returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare p public.subscription_payments;
begin
  perform private.require_admin();
  update public.subscription_payments set status = p_status, closed_at = case when p_status = 'open' then null else now() end, closed_by = case when p_status = 'open' then null else auth.uid() end,
    note = case when p_note = '' then note else left(p_note, 500) end where id = p_id and kind <> 'gift' returning * into p;
  if p.id is null then raise exception 'payment not found' using errcode = 'P0002'; end if;
  perform private.renew_subscriptions(p.location_id);
  perform private.admin_log((select id from public.owners where id = p.owner_id), 'payment.' || p_status, jsonb_build_object('payment', p.id, 'venue', p.venue_name, 'amount', p.amount));
  return coalesce(private.sub_json(p.location_id), '{}'::jsonb);
end $$;
create or replace function public.admin_set_billing(p jsonb) returns void
language plpgsql security definer set search_path = public, pg_temp as $$
declare b jsonb;
begin
  perform private.require_admin();
  b := private.billing() || p;
  if (select count(*) from jsonb_object_keys(b)) <> 7 or (b ->> 'base')::numeric not between 0 and 100000 or (b ->> 'camera')::numeric not between 0 and 100000 or (b ->> 'included')::int not between 0 and 50
    or (b ->> 'grace_days')::int not between 0 and 60 or (b ->> 'trial_days')::int not between 0 and 90 or b ->> 'currency' !~ '^[A-Z]{3}$' or length(b ->> 'contact') > 200 then
    raise exception 'invalid price settings' using errcode = '22023'; end if;
  update public.platform_settings set billing = b;
  perform private.admin_log(null, 'prices.changed', b);
end $$;
do $$ declare f text; begin
  foreach f in array array['my_subscriptions()','set_auto_renew(uuid,boolean)','admin_billing()','admin_subscription(uuid,text,int)','admin_payment(bigint,text,text)','admin_set_billing(jsonb)'] loop
    execute format('revoke all on function public.%s from public, anon', f);
    execute format('grant execute on function public.%s to authenticated', f);
  end loop;
end $$;

-- A venue has as many cameras as it pays for.
create or replace function private.enforce_camera_limit() returns trigger
language plpgsql security definer set search_path = public, pg_temp as $$
declare v_max int;
begin
  if new.kind = 'phone' or not new.is_active or (tg_op = 'UPDATE' and old.is_active and old.kind <> 'phone') then return new; end if;
  select cameras into v_max from public.venue_subscriptions where location_id = new.location_id for update;
  if (select count(*) from public.cameras where location_id = new.location_id and is_active and kind <> 'phone' and id <> new.id) >= coalesce(v_max, 1) then
    raise exception 'camera limit of the subscription reached' using errcode = 'check_violation';
  end if;
  return new;
end $$;
revoke all on function private.enforce_camera_limit() from public, anon, authenticated;
drop trigger if exists enforce_camera_limit on public.cameras;
create trigger enforce_camera_limit before insert or update of is_active, kind on public.cameras for each row execute function private.enforce_camera_limit();

-- ===== Camera box =====
create or replace function public.gateway_config(p_id text) returns jsonb
language sql stable security definer set search_path = public, pg_temp as $$
  select jsonb_build_object('server_time', extract(epoch from clock_timestamp()), 'recordings', public.venue_allows(g.location_id, 'recordings'),
    'cameras', case when public.venue_allows(g.location_id, 'cameras') then (select coalesce(jsonb_agg(jsonb_build_object('camera_id', c.id, 'protocol', c.kind, 'url', s.decrypted_secret) order by c.created_at), '[]')
      from public.cameras c join vault.decrypted_secrets s on c.credential_ref = 'vault:' || s.id where c.gateway_id = g.id and c.is_active) else '[]'::jsonb end)
  from public.camera_gateways g where g.id = p_id $$;
-- Events and interruptions from a camera box, live or hours later. Every item gets an answer, so the box knows what it may forget.
-- Sending the same item twice is harmless: the event id decides.
create or replace function public.gateway_ingest(p_gateway text, p_events jsonb, p_outages jsonb) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare g public.camera_gateways; e jsonb; v_out jsonb := '[]'; v_r jsonb; v_at timestamptz;
begin
  if coalesce(auth.role(), '') <> 'service_role' then raise exception 'trusted ingestion only' using errcode = '42501'; end if;
  select * into g from public.camera_gateways where id = p_gateway;
  if g.id is null then raise exception 'unknown gateway' using errcode = 'P0002'; end if;
  for e in select x from jsonb_array_elements(p_events) x order by x ->> 'at' loop
    begin
      v_at := (e ->> 'at')::timestamptz;
      if not exists (select 1 from public.cameras where id = (e ->> 'camera_id')::uuid and gateway_id = g.id and is_active) then v_r := '{"outcome":"unknown_camera"}';
      elsif v_at <= now() - interval '48 hours' then v_r := '{"outcome":"too_old"}';
      elsif v_at > now() + interval '5 minutes' then v_r := '{"outcome":"in_the_future"}';
      else v_r := public.ingest_camera_event((e ->> 'id')::uuid, (e ->> 'camera_id')::uuid, e ->> 'type', least(v_at, now()), (e ->> 'confidence')::real, nullif(e ->> 'item', '')::uuid,
        left(e ->> 'track', 80), coalesce(e ->> 'fill', 'unknown'), coalesce((e ->> 'stable_ms')::int, 0)); end if;
    exception when data_exception or not_null_violation or check_violation or foreign_key_violation then v_r := '{"outcome":"invalid"}';
    end;
    v_out := v_out || (v_r || jsonb_build_object('id', e ->> 'id'));
  end loop;
  for e in select x from jsonb_array_elements(p_outages) x loop
    begin
      if (e ->> 'to')::timestamptz > now() - interval '48 hours' then
        insert into public.gateway_outages (id, owner_id, location_id, gateway_id, kind, started_at, ended_at)
        values ((e ->> 'id')::uuid, g.owner_id, g.location_id, g.id, e ->> 'kind', (e ->> 'from')::timestamptz, least((e ->> 'to')::timestamptz, now())) on conflict (id) do nothing;
      end if;
    exception when data_exception or not_null_violation or check_violation then null;
    end;
  end loop;
  delete from public.gateway_outages where gateway_id = g.id and ended_at < now() - interval '48 hours';
  return v_out;
end $$;
create or replace function public.gateway_sync(p_gateway text, p_events jsonb, p_outages jsonb, p_cameras jsonb) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare v_results jsonb := public.gateway_ingest(p_gateway, p_events, p_outages); e jsonb; c public.cameras; v_state text; v_error text; v_version text;
begin
  select version into v_version from public.camera_gateways where id = p_gateway;
  for e in select x from jsonb_array_elements(p_cameras) x loop
    v_state := e ->> 'state'; v_error := left(e ->> 'error', 80);
    continue when v_state is null or v_state not in ('connecting','online','offline','error');
    select * into c from public.cameras where id::text = e ->> 'camera_id' and gateway_id = p_gateway and is_active;
    continue when c.id is null;
    update public.cameras set status = case v_state when 'online' then 'online' when 'connecting' then 'unknown' else 'offline' end, connection_state = v_state, last_error_code = v_error,
      last_health_check_at = now(), last_seen_at = case when v_state = 'online' then now() else last_seen_at end, gateway_version = v_version where id = c.id;
    if c.connection_state is distinct from v_state or c.last_error_code is distinct from v_error then      -- the history keeps changes, not every report
      insert into public.camera_connection_events (owner_id, location_id, camera_id, gateway_id, state, error_code, gateway_version) values (c.owner_id, c.location_id, c.id, p_gateway, v_state, v_error, v_version);
    end if;
  end loop;
  return public.gateway_config(p_gateway) || jsonb_build_object('results', v_results);
end $$;
revoke all on function public.gateway_config(text), public.gateway_ingest(text,jsonb,jsonb), public.gateway_sync(text,jsonb,jsonb,jsonb) from public, anon, authenticated;
grant execute on function public.gateway_config(text), public.gateway_ingest(text,jsonb,jsonb), public.gateway_sync(text,jsonb,jsonb,jsonb) to service_role;
