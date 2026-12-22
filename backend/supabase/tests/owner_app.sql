-- Roles, activity rules, escalation, schedule, dashboard, retention and worker management (migration 0014).
-- Runs on both database bases, see run.sh. One transaction, rolled back.
begin;
create function public.t_fail(q text, state text) returns void language plpgsql as $$
begin
  begin execute q; exception when others then
    if sqlstate = state then return; end if; raise exception 'expected %, got % (%): %', state, sqlstate, sqlerrm, q; end;
  raise exception 'expected failure % but it succeeded: %', state, q;
end $$;
create function public.t_ok(cond boolean, msg text) returns void language plpgsql as $$
begin if not coalesce(cond, false) then raise exception 'ASSERTION FAILED: %', msg; end if; end $$;
create function public.t_n(q text) returns bigint language plpgsql as $$ declare n bigint; begin execute 'select count(*) from (' || q || ') s' into n; return n; end $$;
create function public.t_as(claims text) returns void language plpgsql as $$ begin perform set_config('request.jwt.claims', claims, true); end $$;
\set A '\'{"sub":"aaaaaaaa-0000-0000-0000-000000000001","role":"authenticated"}\''
\set B '\'{"sub":"bbbbbbbb-0000-0000-0000-000000000001","role":"authenticated"}\''
\set STAFF '\'{"sub":"aaaaaaaa-0000-0000-0000-000000000001","role":"authenticated","app_metadata":{"platform_role":"super_admin"}}\''
\set SVC '\'{"role":"service_role"}\''
\set W '\'{"sub":"eeeeeeee-0000-0000-0000-000000000001","role":"authenticated","app_role":"employee","session_id":"5e550000-0000-4000-8000-000000000001","owner_id":"aaaaaaaa-0000-0000-0000-000000000001","location_id":"a1a1a1a1-0000-0000-0000-000000000001","employee_id":"eeeeeeee-0000-0000-0000-000000000001","permissions":["activities.view","activities.acknowledge"]}\''

insert into auth.users (id) values ('aaaaaaaa-0000-0000-0000-000000000001'), ('bbbbbbbb-0000-0000-0000-000000000001');
select public.t_ok((select count(*) from public.owners) = 2, 'signing up creates the business row');
insert into public.locations (id, owner_id, code, name) values
  ('a1a1a1a1-0000-0000-0000-000000000001', 'aaaaaaaa-0000-0000-0000-000000000001', '1', 'Cafe One'),
  ('a2a2a2a2-0000-0000-0000-000000000001', 'aaaaaaaa-0000-0000-0000-000000000001', '2', 'Cafe Two'),
  ('b1b1b1b1-0000-0000-0000-000000000001', 'bbbbbbbb-0000-0000-0000-000000000001', '1', 'Other');
update public.venue_subscriptions set cameras = 10;
insert into public.products (id, owner_id, name) values
  ('11111111-0000-0000-0000-00000000000a', 'aaaaaaaa-0000-0000-0000-000000000001', 'Cola'), ('11111111-0000-0000-0000-00000000000b', 'bbbbbbbb-0000-0000-0000-000000000001', 'Theirs');
do $$ begin                                             -- the catalogue item is a variant on the unified base, a product otherwise
  if to_regclass('public.product_variants') is not null then
    execute $q$insert into public.product_variants (id, owner_id, product_id, name) values
      ('22222222-0000-0000-0000-00000000000a', 'aaaaaaaa-0000-0000-0000-000000000001', '11111111-0000-0000-0000-00000000000a', '330 ml'),
      ('22222222-0000-0000-0000-00000000000b', 'bbbbbbbb-0000-0000-0000-000000000001', '11111111-0000-0000-0000-00000000000b', '330 ml')$q$;
    execute $q$insert into public.location_products (location_id, product_id, variant_id, owner_id, selling_price) values
      ('a1a1a1a1-0000-0000-0000-000000000001', '11111111-0000-0000-0000-00000000000a', '22222222-0000-0000-0000-00000000000a', 'aaaaaaaa-0000-0000-0000-000000000001', 2.50)$q$;
  else
    insert into public.location_products (location_id, product_id, owner_id, selling_price) values
      ('a1a1a1a1-0000-0000-0000-000000000001', '11111111-0000-0000-0000-00000000000a', 'aaaaaaaa-0000-0000-0000-000000000001', 2.50);
  end if;
end $$;
create function public.t_item(o text) returns uuid language sql as $$ select (case when to_regclass('public.product_variants') is null then '1111' else '2222' end
  || (case when to_regclass('public.product_variants') is null then '1111' else '2222' end) || '-0000-0000-0000-00000000000' || o)::uuid $$;
insert into public.employees (id, owner_id, location_id, display_name, extra_permissions) values
  ('eeeeeeee-0000-0000-0000-000000000001', 'aaaaaaaa-0000-0000-0000-000000000001', 'a1a1a1a1-0000-0000-0000-000000000001', 'Worker', '{activities.view,activities.acknowledge}');
insert into public.employee_sessions (id, employee_id, owner_id, location_id, expires_at) values
  ('5e550000-0000-4000-8000-000000000001', 'eeeeeeee-0000-0000-0000-000000000001', 'aaaaaaaa-0000-0000-0000-000000000001', 'a1a1a1a1-0000-0000-0000-000000000001', now() + interval '1 hour');
insert into public.cameras (id, owner_id, location_id, name, kind, connection_state, last_health_check_at) values
  ('cccccccc-0000-0000-0000-000000000001', 'aaaaaaaa-0000-0000-0000-000000000001', 'a1a1a1a1-0000-0000-0000-000000000001', 'Counter', 'rtsp', 'online', now()),
  ('cccccccc-0000-0000-0000-000000000002', 'aaaaaaaa-0000-0000-0000-000000000001', 'a1a1a1a1-0000-0000-0000-000000000001', 'Stale', 'rtsp', 'online', now() - interval '10 minutes'),
  ('cccccccc-0000-0000-0000-000000000003', 'aaaaaaaa-0000-0000-0000-000000000001', 'a2a2a2a2-0000-0000-0000-000000000001', 'Second venue', 'onvif', 'offline', now()),
  ('cccccccc-0000-0000-0000-000000000004', 'aaaaaaaa-0000-0000-0000-000000000001', 'a1a1a1a1-0000-0000-0000-000000000001', 'Phone', 'phone', 'unconfigured', null);
create function public.t_ev(cam int, typ text, ago interval, conf real default 0.95, item uuid default null, track text default null, fill text default 'unknown', stable int default 0, ev uuid default gen_random_uuid())
returns text language sql as $$ select public.ingest_camera_event(ev, ('cccccccc-0000-0000-0000-00000000000' || cam)::uuid, typ, now() - ago, conf, item, track, fill, stable) ->> 'outcome' $$;

-- ===== confirmed sale =====
select public.t_as(:SVC);
select public.t_ok(public.t_ev(1, 'placed', '1 min', 0.95, public.t_item('a'), 'order-1', 'full', 3500) = 'confirmed_sale', 'full + identified + confident + stable = sale');
select public.t_ok(public.t_ev(1, 'placed', '1 min', 0.95, public.t_item('a'), 'order-1', 'full', 6000) = 'duplicate', 'the same tracked order never sells twice');
select public.t_ok(public.t_ev(1, 'placed', '1 min', 0.95, public.t_item('a'), 'o2', 'partial', 9000) = 'no_activity', 'not full: no sale');
select public.t_ok(public.t_ev(1, 'placed', '1 min', 0.95, public.t_item('a'), 'o3', 'unknown', 9000) = 'no_activity', 'fill state unknown: no sale');
select public.t_ok(public.t_ev(1, 'placed', '1 min', 0.95, public.t_item('a'), 'o4', 'full', 2999) = 'not_yet_stable', 'not stable long enough: no sale');
select public.t_ok(public.t_ev(1, 'placed', '1 min', 0.95, public.t_item('a'), null, 'full', 9000) = 'suspicious', 'no tracked object id: cannot prevent duplicates, so review instead of a sale');
select public.t_ok(public.t_ev(1, 'placed', '1 min', 0.89, public.t_item('a'), 'o5', 'full', 9000) = 'suspicious', 'low confidence: review, not sale');
select public.t_ok(public.t_ev(1, 'placed', '1 min', 0.99, public.t_item('b'), 'o6', 'full', 9000) = 'suspicious', 'another business''s product id is not recognised here');
select public.t_ok((select count(*) = 1 and sum(unit_price) = 2.50 and bool_and(source = 'camera' and activity_id is not null) from public.sales), 'exactly one sale, with the venue price');
select public.t_ok((select count(*) from public.inventory_events where event_type = 'sold' and verification_status = 'confirmed') = 1, 'one ledger entry');
delete from public.activity_records where kind = 'needs_review';

-- ===== normal movement =====
select public.t_ok(public.t_ev(1, 'moved', '1 min') = 'no_activity' and public.t_ev(1, 'returned', '1 min') = 'no_activity' and public.t_ev(1, 'picked_up', '1 min') = 'no_activity', 'normal movement creates nothing');
select public.t_ok(public.t_ev(1, 'picked_up', '30 sec', 0.9, public.t_item('a'), 'p1', 'full') = 'no_activity', 'a full order leaving right after its sale is normal');
select public.t_ok(public.t_ev(3, 'picked_up', '30 sec', 0.9, public.t_item('a'), 'p2', 'full') = 'suspicious', 'a full order leaving without a sale needs review');

-- ===== more than three = action required =====
select public.t_ok(public.t_ev(1, 'removed_unverified', '6 hours', ev => 'd0000000-0000-4000-8000-000000000001') = 'suspicious', '1st');
select public.t_ok(public.t_ev(1, 'removed_unverified', '6 hours', ev => 'd0000000-0000-4000-8000-000000000001') = 'duplicate', 're-delivery does not count');
select public.t_ok(public.t_ev(1, 'removed_unverified', '5 hours') = 'suspicious', '2nd');
select public.t_ok(public.t_ev(1, 'removed_unverified', '4 hours') = 'suspicious', '3rd: exactly three is not more than three');
select public.t_ok(public.t_ev(2, 'removed_unverified', '3 hours') = 'suspicious', 'another camera is a different pattern');
select public.t_ok(public.t_ev(1, 'unknown_product', '3 hours') = 'suspicious', 'another behaviour is a different pattern');
select public.t_ok(public.t_ev(1, 'removed_unverified', '2 hours', ev => 'd0000000-0000-4000-8000-000000000004') = 'action_required', '4th escalates');
select public.t_ok((select count(*) from public.activity_records where parent_activity_id = 'd0000000-0000-4000-8000-000000000004') = 3, 'the three earlier incidents are linked');
select public.t_ok(public.t_ev(1, 'removed_unverified', '1 hour') = 'suspicious', '5th attaches to the open escalation instead of a second red');
select public.t_ok((select count(*) from public.activity_records where classification = 'action_required') = 1, 'one open red');
select public.t_ok((select count(*) from public.activity_records where parent_activity_id = 'd0000000-0000-4000-8000-000000000004') = 4, '5th is linked too');
select public.t_ok(not exists (select 1 from public.activity_records where lower(title || description) ~ '(theft|steal|stole|thief|fraud|dishonest)'), 'neutral wording');
insert into public.activity_records (owner_id, location_id, classification, title, occurred_at) values
  ('aaaaaaaa-0000-0000-0000-000000000001', 'a1a1a1a1-0000-0000-0000-000000000001', 'suspicious', 'too old', now() - interval '49 hours');

-- ===== owner =====
set local role authenticated; select public.t_as(:A);
select public.t_ok(public.activity_counts() = '{"confirmed_sale":1,"suspicious":7,"action_required":1}', 'counts exclude anything older than 48 hours: ' || public.activity_counts()::text);
select public.t_ok(public.t_n($$select 1 from public.activity_page(p_classifications => '{action_required}')$$) = 1, 'colour filter');
select public.t_ok(public.t_n($$select 1 from public.activity_page(p_location => 'a2a2a2a2-0000-0000-0000-000000000001')$$) = 1, 'venue filter');
select public.t_ok(public.t_n($$select 1 from public.activity_page(p_query => 'COLA', p_classifications => '{confirmed_sale}')$$) = 1, 'search combined with a filter');
select public.t_ok(public.t_n($$select 1 from public.activity_page(p_status => 'unresolved')$$) = 8, 'the unresolved list matches the risk tile');
select public.t_ok(public.t_n($$select 1 from public.activity_page(p_query => '%')$$) = 0, 'search text is literal, not a pattern');
select public.t_ok((with a as (select * from public.activity_page(p_limit => 4)), last as (select * from a order by occurred_at, id limit 1),
  b as (select * from public.activity_page(p_before => (select occurred_at from last), p_before_id => (select id from last)))
  select (select count(*) from a) = 4 and (select count(*) from b) = 5 and not exists (select 1 from a join b using (id))), 'paging: 4 + 5, no overlap');
select public.t_ok((public.dashboard_summary() ->> 'sales_today_count')::int = 1 and (public.dashboard_summary() ->> 'sales_today')::numeric = 2.50, 'sales today');
select public.t_ok((public.dashboard_summary() ->> 'cameras_total')::int = 3 and (public.dashboard_summary() ->> 'cameras_online')::int = 1, 'a silent camera is not online, a phone is not counted');
select public.t_ok((public.dashboard_summary() ->> 'open_risks')::int = 8 and (public.dashboard_summary('a2a2a2a2-0000-0000-0000-000000000001') ->> 'open_risks')::int = 1, 'open risks');
select public.t_ok(public.t_n('select 1 from public.venue_overview()') = 2, 'venue overview: own venues only');
select public.t_ok(jsonb_array_length(public.activity_detail('d0000000-0000-4000-8000-000000000004') -> 'related') = 4 and public.activity_detail('d0000000-0000-4000-8000-000000000004') ->> 'recording' = 'none', 'detail shows earlier incidents and an honest recording state');
select public.review_activity('d0000000-0000-4000-8000-000000000004', 'acknowledged');
select public.t_fail($$select public.review_activity('d0000000-0000-4000-8000-000000000004', 'resolved', ' ')$$, '22023');
select public.review_activity('d0000000-0000-4000-8000-000000000004', 'resolved', 'Checked with the team');
select public.t_fail($$select public.review_activity('d0000000-0000-4000-8000-000000000004', 'resolved', 'again')$$, '22023');
select public.t_ok(jsonb_array_length(public.activity_detail('d0000000-0000-4000-8000-000000000004') -> 'timeline') = 3 and public.activity_detail('d0000000-0000-4000-8000-000000000004') -> 'notes' -> 0 ->> 'text' = 'Checked with the team', 'timeline and note');
select public.t_ok(public.t_n($$select 1 from public.audit_log where action in ('activity.acknowledged', 'activity.resolved')$$) = 2, 'reviews are audited');
-- clients cannot fabricate camera evidence, gateway state, or sales backed by an activity
select public.t_fail($$insert into public.activity_records (owner_id, location_id, classification, title) values ('aaaaaaaa-0000-0000-0000-000000000001', 'a1a1a1a1-0000-0000-0000-000000000001', 'confirmed_sale', 'x')$$, '42501');
select public.t_fail($$select public.ingest_camera_event(gen_random_uuid(), 'cccccccc-0000-0000-0000-000000000001', 'moved', now(), 1)$$, '42501');
select public.t_fail($$insert into public.inventory_events (id, owner_id, location_id, event_type, occurred_at, verification_status, activity_id) values
  (gen_random_uuid(), 'aaaaaaaa-0000-0000-0000-000000000001', 'a1a1a1a1-0000-0000-0000-000000000001', 'sold', now(), 'confirmed', gen_random_uuid())$$, '42501');
insert into public.cameras (id, owner_id, location_id, name, kind, connection_state, last_health_check_at, gateway_id) values
  ('cccccccc-0000-0000-0000-000000000009', 'aaaaaaaa-0000-0000-0000-000000000001', 'a2a2a2a2-0000-0000-0000-000000000001', 'New', 'phone', 'online', now(), 'someone-elses-gateway');
select public.t_ok((select connection_state = 'unconfigured' and gateway_id is null from public.cameras where id = 'cccccccc-0000-0000-0000-000000000009'), 'a new camera cannot claim to be online or connected');
update public.owners set display_name = 'Kafe Group', currency = 'EUR' where id = 'aaaaaaaa-0000-0000-0000-000000000001';
insert into public.notification_prefs (owner_id, confirmed_sale) values ('aaaaaaaa-0000-0000-0000-000000000001', true);
-- worker management (both calls failed before 0014)
select public.t_ok((select permissions from public.owner_list_workers()) = '{activities.acknowledge,activities.view}', 'invited permissions are effective');
select public.t_fail($$select public.owner_update_worker_permissions('eeeeeeee-0000-0000-0000-000000000001', 'a1a1a1a1-0000-0000-0000-000000000001', '{root}')$$, '42501');
-- schedule
select public.set_recognition_schedule('a1a1a1a1-0000-0000-0000-000000000001', true, '[{"weekday":0,"start":"08:00","end":"23:00"},{"weekday":4,"start":"20:00","end":"02:00"}]');
select public.t_fail($$select public.set_recognition_schedule('b1b1b1b1-0000-0000-0000-000000000001', false)$$, 'P0002');
select public.t_fail($$select public.recognition_active('a1a1a1a1-0000-0000-0000-000000000001')$$, '42501');
reset role;
select public.t_ok(not public.recognition_active('a1a1a1a1-0000-0000-0000-000000000001', null, '2026-01-05 07:59+01') and public.recognition_active('a1a1a1a1-0000-0000-0000-000000000001', null, '2026-01-05 08:00+01')
  and public.recognition_active('a1a1a1a1-0000-0000-0000-000000000001', null, '2026-01-05 22:59+01') and not public.recognition_active('a1a1a1a1-0000-0000-0000-000000000001', null, '2026-01-05 23:00+01'), 'Monday 08:00-23:00 local');
select public.t_ok(not public.recognition_active('a1a1a1a1-0000-0000-0000-000000000001', null, '2026-01-06 12:00+01'), 'Tuesday is not scheduled');
select public.t_ok(public.recognition_active('a1a1a1a1-0000-0000-0000-000000000001', null, '2026-01-10 01:30+01') and not public.recognition_active('a1a1a1a1-0000-0000-0000-000000000001', null, '2026-01-10 02:00+01'), 'Friday night runs into Saturday');
select public.t_ok(public.recognition_active('a2a2a2a2-0000-0000-0000-000000000001', null, '2026-01-06 03:00+01'), 'no schedule = always on');
update public.locations set recognition_enabled = false where id = 'a2a2a2a2-0000-0000-0000-000000000001';
select public.t_as(:SVC); select public.t_ok(public.t_ev(3, 'removed_unverified', '1 min') = 'outside_schedule', 'recognition switched off creates nothing');

-- ===== worker =====
set local role authenticated; select public.t_as(:W);
select public.t_ok(public.t_n('select 1 from public.activity_page()') = 8, 'worker sees only their venue');
select public.t_fail($$select public.activity_detail((select id from public.activity_records where kind = 'left_without_sale'))$$, 'P0002');
select public.t_ok(public.dashboard_summary() is null and public.t_n('select 1 from public.sales') = 0 and public.t_n('select 1 from public.venue_overview()') = 0, 'worker gets no sales and no owner dashboard');
select public.review_activity('d0000000-0000-4000-8000-000000000001', 'acknowledged');
select public.t_fail($$select public.review_activity('d0000000-0000-4000-8000-000000000001', 'resolved', 'done')$$, '42501');
select public.t_fail($$select public.owner_set_worker_active('eeeeeeee-0000-0000-0000-000000000001', true)$$, '42501');

-- ===== other owner, and staff =====
select public.t_as(:B);
select public.t_ok(public.t_n('select 1 from public.activity_page()') = 0 and (public.dashboard_summary() ->> 'sales_48h_count')::int = 0, 'other owner sees nothing');
select public.t_fail($$select public.activity_detail('d0000000-0000-4000-8000-000000000001')$$, 'P0002');
select public.t_fail($$select public.review_activity('d0000000-0000-4000-8000-000000000001', 'resolved', 'x')$$, 'P0002');
select public.t_fail($$select public.owner_set_worker_active('eeeeeeee-0000-0000-0000-000000000001', false)$$, 'P0002');
select public.t_fail($$select public.platform_overview()$$, '42501');
select public.t_as(:STAFF);      -- the same login also owns business A: staff access must still hide its sales
select public.t_ok(public.dashboard_summary() is null and public.t_n('select 1 from public.sales') = 0 and public.t_n('select 1 from public.inventory_events') = 0
  and public.t_n('select 1 from public.activity_page()') = 0, 'SUPER ADMIN CANNOT RETRIEVE SALES');
select public.t_ok(jsonb_array_length(public.platform_overview() -> 'venues') = 3 and public.platform_overview()::text !~* '(sale|price|amount|revenue)', 'staff overview has all venues and no sales field');
select public.t_fail($$select public.review_activity('d0000000-0000-4000-8000-000000000001', 'resolved', 'x')$$, '42501');

-- ===== removing a worker ends their access at once =====
select public.t_as(:A); select public.owner_set_worker_active('eeeeeeee-0000-0000-0000-000000000001', false);
select public.t_as(:W); select public.t_ok(public.t_n('select 1 from public.activity_page()') = 0, 'a removed worker is locked out immediately');
reset role;

-- ===== 48 hours =====
select public.t_as(:SVC);
select public.t_ok(public.prune_expired_activity_records() = 1, 'one expired activity deleted');
select public.t_ok(not exists (select 1 from public.activity_records where occurred_at <= now() - interval '48 hours'), 'old activities are deleted');
insert into public.recordings (owner_id, location_id, camera_id, storage_path, started_at, expires_at) values ('aaaaaaaa-0000-0000-0000-000000000001', 'a1a1a1a1-0000-0000-0000-000000000001', 'cccccccc-0000-0000-0000-000000000001', 'x', now(), now() + interval '30 days');
select public.t_ok((select expires_at - created_at from public.recordings) = interval '48 hours', 'recordings expire after exactly 48 hours');
select public.t_fail($$update public.recordings set expires_at = now() + interval '9 days'$$, 'P0001');

-- ===== confirming a removal as a sale (broken on the unified base before 0014) =====
do $$ begin
  execute format('insert into public.inventory_events (id, owner_id, location_id, product_id, %s event_type, quantity, occurred_at) values
    (''f0000000-0000-4000-8000-000000000001'', ''aaaaaaaa-0000-0000-0000-000000000001'', ''a1a1a1a1-0000-0000-0000-000000000001'', ''11111111-0000-0000-0000-00000000000a'', %s ''picked_up'', 1, now())',
    case when to_regclass('public.product_variants') is null then '' else 'variant_id,' end, case when to_regclass('public.product_variants') is null then '' else quote_literal(public.t_item('a')) || ',' end);
end $$;
set local role authenticated; select public.t_as(:A);
select public.resolve_removal('f0000000-0000-4000-8000-000000000001', 'sale', 3);
select public.t_ok(public.t_n('select 1 from public.sales') = 2, 'owner confirmed a removal as a sale');
reset role;
select 'ALL OWNER APP TESTS PASSED';
rollback;
