-- Tenant-isolation and ledger-integrity tests. Run against a real Supabase database (CI does this):
--   psql "$DB_URL" -v ON_ERROR_STOP=1 -f backend/supabase/tests/isolation.sql
-- Everything happens in one transaction that is rolled back, so it leaves nothing behind.
begin;

create function public.t_expect_fail(q text, state text) returns void language plpgsql as $$
begin
  begin execute q;
  exception when others then
    if sqlstate = state then return; end if;
    raise exception 'expected SQLSTATE %, got % (%): %', state, sqlstate, sqlerrm, q;
  end;
  raise exception 'expected failure % but succeeded: %', state, q;
end $$;
create function public.t_count(q text) returns bigint language plpgsql as $$
declare n bigint; begin execute 'select count(*) from (' || q || ') s' into n; return n; end $$;
create function public.t_assert(cond boolean, msg text) returns void language plpgsql as $$
begin if not coalesce(cond, false) then raise exception 'ASSERTION FAILED: %', msg; end if; end $$;
create function public.t_rows_affected(q text) returns bigint language plpgsql as $$
declare n bigint; begin execute q; get diagnostics n = row_count; return n; end $$;
grant execute on function public.t_expect_fail(text, text), public.t_count(text), public.t_assert(boolean, text), public.t_rows_affected(text) to authenticated;

-- ----- fixtures (as the database owner) -----
insert into auth.users (id, aud, role, email) values
  ('aaaaaaaa-0000-0000-0000-000000000001', 'authenticated', 'authenticated', 'a@example.test'),
  ('bbbbbbbb-0000-0000-0000-000000000001', 'authenticated', 'authenticated', 'b@example.test');
insert into public.owners (id, display_name) values
  ('aaaaaaaa-0000-0000-0000-000000000001', 'Owner A'), ('bbbbbbbb-0000-0000-0000-000000000001', 'Owner B') on conflict (id) do update set display_name = excluded.display_name;
insert into public.locations (id, owner_id, code, name) values
  ('a1a1a1a1-0000-0000-0000-000000000001', 'aaaaaaaa-0000-0000-0000-000000000001', '01', 'A Prishtina'),
  ('a2a2a2a2-0000-0000-0000-000000000001', 'aaaaaaaa-0000-0000-0000-000000000001', '02', 'A Prizren'),
  ('b1b1b1b1-0000-0000-0000-000000000001', 'bbbbbbbb-0000-0000-0000-000000000001', '01', 'B Ferizaj');
insert into public.products (id, owner_id, name) values
  ('11111111-0000-0000-0000-00000000000a', 'aaaaaaaa-0000-0000-0000-000000000001', 'Cola A'),
  ('11111111-0000-0000-0000-00000000000b', 'bbbbbbbb-0000-0000-0000-000000000001', 'Cola B');
insert into public.location_products (location_id, product_id, owner_id) values
  ('a1a1a1a1-0000-0000-0000-000000000001', '11111111-0000-0000-0000-00000000000a', 'aaaaaaaa-0000-0000-0000-000000000001'),
  ('b1b1b1b1-0000-0000-0000-000000000001', '11111111-0000-0000-0000-00000000000b', 'bbbbbbbb-0000-0000-0000-000000000001');
insert into public.employees (id, owner_id, location_id, display_name, pin_hash, pin_lookup) values
  ('eeeeeeee-0000-0000-0000-000000000001', 'aaaaaaaa-0000-0000-0000-000000000001', 'a1a1a1a1-0000-0000-0000-000000000001', 'Emp A1', 'secret-hash', 'lookup-1');
insert into public.employee_sessions (id, employee_id, owner_id, location_id, expires_at) values
  ('5e550000-0000-4000-8000-000000000001', 'eeeeeeee-0000-0000-0000-000000000001', 'aaaaaaaa-0000-0000-0000-000000000001', 'a1a1a1a1-0000-0000-0000-000000000001', now() + interval '1 hour');
insert into public.location_pins (location_id, pin_hash) values ('a1a1a1a1-0000-0000-0000-000000000001', 'secret-hash');
insert into public.cameras (id, owner_id, location_id, name, kind) values
  ('cccccccc-0000-0000-0000-00000000000a', 'aaaaaaaa-0000-0000-0000-000000000001', 'a1a1a1a1-0000-0000-0000-000000000001', 'Counter', 'phone');
insert into public.recordings (id, owner_id, location_id, camera_id, storage_path, started_at) values
  ('dddddddd-0000-0000-0000-00000000000a', 'aaaaaaaa-0000-0000-0000-000000000001', 'a1a1a1a1-0000-0000-0000-000000000001',
   'cccccccc-0000-0000-0000-00000000000a', 'aaaaaaaa/a1a1/x.mp4', now());

-- ----- 1. retention default is exactly 48 hours -----
select public.t_assert((select expires_at - created_at from public.recordings where id = 'dddddddd-0000-0000-0000-00000000000a') = interval '48 hours',
  'recording expires exactly 48 hours after creation');
select public.t_assert((select preserved = false and preserved_by is null and preserved_at is null and preserved_reason is null
  from public.recordings where id = 'dddddddd-0000-0000-0000-00000000000a'), 'recording cannot be preserved');
select public.t_expect_fail($q$update public.recordings set expires_at = expires_at + interval '1 day' where id = 'dddddddd-0000-0000-0000-00000000000a'$q$, 'P0001');
select public.t_expect_fail($q$update public.recordings set preserved = true where id = 'dddddddd-0000-0000-0000-00000000000a'$q$, 'P0001');

-- ----- 2. the ledger refuses invented sales and unbacked confirmations (as superuser, i.e. even the backend cannot cheat) -----
select public.t_expect_fail($q$insert into public.inventory_events (id, owner_id, location_id, product_id, event_type, occurred_at, verification_status)
  values (gen_random_uuid(), 'aaaaaaaa-0000-0000-0000-000000000001', 'a1a1a1a1-0000-0000-0000-000000000001', '11111111-0000-0000-0000-00000000000a', 'sold', now(), 'estimated')$q$, '23514');
select public.t_expect_fail($q$insert into public.inventory_events (id, owner_id, location_id, product_id, event_type, occurred_at, verification_status)
  values (gen_random_uuid(), 'aaaaaaaa-0000-0000-0000-000000000001', 'a1a1a1a1-0000-0000-0000-000000000001', '11111111-0000-0000-0000-00000000000a', 'placed', now(), 'confirmed')$q$, '23514');
-- a row may not point at another owner's location or product (composite foreign keys)
select public.t_expect_fail($q$insert into public.inventory_events (id, owner_id, location_id, event_type, occurred_at)
  values (gen_random_uuid(), 'aaaaaaaa-0000-0000-0000-000000000001', 'b1b1b1b1-0000-0000-0000-000000000001', 'placed', now())$q$, '23503');
select public.t_expect_fail($q$insert into public.inventory_events (id, owner_id, location_id, product_id, event_type, occurred_at)
  values (gen_random_uuid(), 'aaaaaaaa-0000-0000-0000-000000000001', 'a1a1a1a1-0000-0000-0000-000000000001', '11111111-0000-0000-0000-00000000000b', 'placed', now())$q$, '23503');

-- ----- 3. at most 14 locations per owner -----
do $$ begin
  for i in 3..14 loop
    insert into public.locations (owner_id, code, name) values ('aaaaaaaa-0000-0000-0000-000000000001', lpad(i::text, 2, '0'), 'L' || i);
  end loop;
end $$;
select public.t_expect_fail($q$insert into public.locations (owner_id, code, name) values ('aaaaaaaa-0000-0000-0000-000000000001', '15', 'one too many')$q$, '23514');

-- ----- 4. OWNER A cannot see or touch Owner B -----
set local role authenticated;
select set_config('request.jwt.claims', '{"sub":"aaaaaaaa-0000-0000-0000-000000000001","role":"authenticated"}', true);
select public.t_assert(public.t_count('select 1 from public.locations') = 14, 'owner A sees exactly their 14 locations');
select public.t_assert(public.t_count($q$select 1 from public.locations where id = 'b1b1b1b1-0000-0000-0000-000000000001'$q$) = 0, 'A cannot read B location by id');
select public.t_assert(public.t_count($q$select 1 from public.products where id = '11111111-0000-0000-0000-00000000000b'$q$) = 0, 'A cannot read B product by id');
select public.t_expect_fail($q$insert into public.locations (owner_id, code, name) values ('bbbbbbbb-0000-0000-0000-000000000001', '99', 'planted')$q$, '42501');
select public.t_expect_fail($q$insert into public.products (owner_id, name) values ('bbbbbbbb-0000-0000-0000-000000000001', 'planted')$q$, '42501');
select public.t_assert(public.t_rows_affected($q$update public.locations set name = 'hacked' where id = 'b1b1b1b1-0000-0000-0000-000000000001'$q$) = 0, 'A cannot update B location');
select public.t_expect_fail($q$select pin_hash from public.employees$q$, '42501');           -- hash columns are not granted
select public.t_expect_fail($q$select * from public.location_pins$q$, '42501');
select public.t_expect_fail($q$select * from public.pin_attempts$q$, '42501');
select public.t_expect_fail($q$delete from public.inventory_events$q$, '42501');              -- ledger is append-only for clients
select public.t_expect_fail($q$insert into public.audit_log (owner_id, actor_type, action) values ('aaaaaaaa-0000-0000-0000-000000000001', 'owner', 'forged')$q$, '42501');
select public.t_expect_fail($q$insert into public.stock_levels (location_id, product_id, owner_id, confirmed_qty) values
  ('a1a1a1a1-0000-0000-0000-000000000001', '11111111-0000-0000-0000-00000000000a', 'aaaaaaaa-0000-0000-0000-000000000001', 999)$q$, '42501');
reset role;

-- ----- 5. stock is derived from the ledger, estimated and confirmed are separate -----
set local role authenticated;
select set_config('request.jwt.claims', '{"sub":"aaaaaaaa-0000-0000-0000-000000000001","role":"authenticated"}', true);
insert into public.inventory_events (id, owner_id, location_id, product_id, event_type, quantity, occurred_at, verification_status, confirmed_by_owner)
  values ('00000000-1111-0000-0000-000000000001', 'aaaaaaaa-0000-0000-0000-000000000001', 'a1a1a1a1-0000-0000-0000-000000000001',
          '11111111-0000-0000-0000-00000000000a', 'delivery', 10, now(), 'confirmed', 'aaaaaaaa-0000-0000-0000-000000000001');
insert into public.inventory_events (id, owner_id, location_id, product_id, event_type, quantity, occurred_at, verification_status, ai_confidence)
  values ('00000000-1111-0000-0000-000000000002', 'aaaaaaaa-0000-0000-0000-000000000001', 'a1a1a1a1-0000-0000-0000-000000000001',
          '11111111-0000-0000-0000-00000000000a', 'picked_up', 1, now(), 'estimated', 0.9);
select public.t_assert((select confirmed_qty from public.stock_levels where product_id = '11111111-0000-0000-0000-00000000000a') = 10, 'confirmed stock = 10');
select public.t_assert((select estimated_qty from public.stock_levels where product_id = '11111111-0000-0000-0000-00000000000a') = 9, 'estimated stock = 9 while the removal is unexplained');
select public.resolve_removal('00000000-1111-0000-0000-000000000002', 'sale', 1.50);
select public.t_assert((select confirmed_qty from public.stock_levels where product_id = '11111111-0000-0000-0000-00000000000a') = 9, 'confirmed stock = 9 after the sale is confirmed');
select public.t_assert((select estimated_qty from public.stock_levels where product_id = '11111111-0000-0000-0000-00000000000a') = 9, 'estimated = confirmed once nothing is pending');
select public.t_assert(public.t_count('select 1 from public.sales') = 1, 'exactly one sale was created');
select public.t_expect_fail($q$select public.resolve_removal('00000000-1111-0000-0000-000000000002', 'sale', 1.50)$q$, 'P0001');   -- cannot resolve twice
select public.t_expect_fail($q$update public.inventory_events set quantity = 99 where id = '00000000-1111-0000-0000-000000000001'$q$, 'P0001');
reset role;

-- ----- 6. EMPLOYEE session (location A1) -----
set local role authenticated;
select set_config('request.jwt.claims',
  '{"sub":"eeeeeeee-0000-0000-0000-000000000001","role":"authenticated","app_role":"employee","session_id":"5e550000-0000-4000-8000-000000000001","owner_id":"aaaaaaaa-0000-0000-0000-000000000001","location_id":"a1a1a1a1-0000-0000-0000-000000000001","employee_id":"eeeeeeee-0000-0000-0000-000000000001","permissions":["inventory.view","camera.view","camera.use"]}', true);
select public.t_assert(public.t_count('select 1 from public.locations') = 1, 'employee sees only their own location');
select public.t_assert(public.t_count($q$select 1 from public.locations where id = 'a2a2a2a2-0000-0000-0000-000000000001'$q$) = 0, 'employee cannot see another location of the same owner');
select public.t_assert(public.t_count('select 1 from public.recordings') = 0, 'employees can never list recordings');
select public.t_assert(public.t_count('select 1 from public.audit_log') = 0, 'employees cannot read the audit log');
select public.t_assert(public.t_count('select 1 from public.alerts') = 0, 'employees cannot read alerts');
select public.t_expect_fail($q$select pin_hash from public.employees$q$, '42501');
-- may record camera events at their own location ...
insert into public.inventory_events (id, owner_id, location_id, product_id, event_type, occurred_at, verification_status, employee_id)
  values (gen_random_uuid(), 'aaaaaaaa-0000-0000-0000-000000000001', 'a1a1a1a1-0000-0000-0000-000000000001',
          '11111111-0000-0000-0000-00000000000a', 'placed', now(), 'estimated', 'eeeeeeee-0000-0000-0000-000000000001');
-- ... but not at another location, not as confirmed, and not a sale (no sales.confirm permission)
select public.t_expect_fail($q$insert into public.inventory_events (id, owner_id, location_id, event_type, occurred_at)
  values (gen_random_uuid(), 'aaaaaaaa-0000-0000-0000-000000000001', 'a2a2a2a2-0000-0000-0000-000000000001', 'placed', now())$q$, '42501');
select public.t_expect_fail($q$insert into public.inventory_events (id, owner_id, location_id, event_type, occurred_at, verification_status, employee_id)
  values (gen_random_uuid(), 'aaaaaaaa-0000-0000-0000-000000000001', 'a1a1a1a1-0000-0000-0000-000000000001', 'placed', now(), 'confirmed', 'eeeeeeee-0000-0000-0000-000000000001')$q$, '42501');
select public.t_expect_fail($q$insert into public.inventory_events (id, owner_id, location_id, product_id, event_type, occurred_at, verification_status, employee_id)
  values (gen_random_uuid(), 'aaaaaaaa-0000-0000-0000-000000000001', 'a1a1a1a1-0000-0000-0000-000000000001', '11111111-0000-0000-0000-00000000000a', 'sold', now(), 'confirmed', 'eeeeeeee-0000-0000-0000-000000000001')$q$, '42501');
select public.t_expect_fail($q$select public.resolve_removal(gen_random_uuid(), 'sale', 1)$q$, 'P0001');
select public.t_assert(to_regprocedure('public.preserve_recording(uuid,text)') is null, 'recording preservation function is removed');
select public.t_assert(public.t_count('select 1 from public.sales') = 0, 'employee cannot read sales even with inventory.view');
reset role;

-- ----- 7. SUPER ADMIN is never an owner and cannot retrieve customer sales -----
set local role authenticated;
select set_config('request.jwt.claims',
  '{"sub":"aaaaaaaa-0000-0000-0000-000000000001","role":"authenticated","app_metadata":{"platform_role":"super_admin"}}', true);
select public.t_assert(public.is_platform_admin(), 'trusted app_metadata identifies platform admin');
select public.t_assert(public.auth_owner_id() is null, 'platform admin has no owner tenant identity');
select public.t_assert(public.t_count('select 1 from public.sales') = 0, 'platform admin cannot read sales even if Auth ID also owns a business');
select public.t_assert(public.t_count('select 1 from public.locations') = 0, 'platform admin cannot inherit owner-scoped venue access');
select public.t_expect_fail($q$select public.resolve_removal(gen_random_uuid(), 'sale', 1.00)$q$, 'P0001');
reset role;

-- ----- 8. Owner B sees none of A's data, including stock and events -----
set local role authenticated;
select set_config('request.jwt.claims', '{"sub":"bbbbbbbb-0000-0000-0000-000000000001","role":"authenticated"}', true);
select public.t_assert(public.t_count('select 1 from public.locations') = 1, 'owner B sees one location');
select public.t_assert(public.t_count('select 1 from public.inventory_events') = 0, 'B sees none of A events');
select public.t_assert(public.t_count('select 1 from public.stock_levels') = 0, 'B sees none of A stock');
select public.t_assert(public.t_count('select 1 from public.recordings') = 0, 'B sees none of A recordings');
select public.t_assert(public.t_count('select 1 from public.sales') = 0, 'other owner cannot read sales');
reset role;

-- ----- 9. audit log is append-only even for the database owner -----
insert into public.audit_log (owner_id, actor_type, action) values ('aaaaaaaa-0000-0000-0000-000000000001', 'system', 'test');
select public.t_expect_fail($q$update public.audit_log set action = 'edited'$q$, 'P0001');
select public.t_expect_fail($q$delete from public.audit_log$q$, 'P0001');

select 'ALL ISOLATION TESTS PASSED' as result;
rollback;
