-- Three roles (migration 0016). One transaction, rolled back.
begin;
create function public.t_ok(cond boolean, msg text) returns void language plpgsql as $$
begin if not coalesce(cond, false) then raise exception 'ASSERTION FAILED: %', msg; end if; end $$;
create function public.t_no(q text, state text) returns void language plpgsql as $$
begin
  begin execute q; exception when others then if sqlstate = state then return; end if; raise exception 'expected %, got % (%): %', state, sqlstate, sqlerrm, q; end;
  raise exception 'should have failed: %', q;
end $$;
create function public.t_as(who text) returns void language sql as $$ select set_config('request.jwt.claims', case who
  when 'staff' then '{"sub":"99999999-0000-0000-0000-000000000001","role":"authenticated","app_metadata":{"platform_role":"super_admin"}}'
  when 'a' then '{"sub":"aaaaaaaa-0000-0000-0000-000000000001","role":"authenticated"}'
  when 'b' then '{"sub":"bbbbbbbb-0000-0000-0000-000000000001","role":"authenticated","user_metadata":{"platform_role":"super_admin"}}'
  when 'w' then '{"sub":"eeeeeeee-0000-0000-0000-000000000001","role":"authenticated","app_role":"employee","session_id":"5e550000-0000-4000-8000-000000000001","owner_id":"aaaaaaaa-0000-0000-0000-000000000001","location_id":"a1a1a1a1-0000-0000-0000-000000000001","employee_id":"eeeeeeee-0000-0000-0000-000000000001","permissions":["activities.view"]}'
  else '{"role":"service_role"}' end, true) $$;
insert into auth.users (id, email, raw_app_meta_data) values ('aaaaaaaa-0000-0000-0000-000000000001', 'a@x', '{}'), ('bbbbbbbb-0000-0000-0000-000000000001', 'b@x', '{}'), ('99999999-0000-0000-0000-000000000001', 'staff@x', '{"platform_role":"super_admin"}');
insert into public.locations (id, owner_id, code, name) values ('a1a1a1a1-0000-0000-0000-000000000001', 'aaaaaaaa-0000-0000-0000-000000000001', '1', 'Cafe'), ('b1b1b1b1-0000-0000-0000-000000000001', 'bbbbbbbb-0000-0000-0000-000000000001', '1', 'Bar');
update public.venue_subscriptions set cameras = 10;
insert into public.employees (id, owner_id, location_id, display_name, extra_permissions) values ('eeeeeeee-0000-0000-0000-000000000001', 'aaaaaaaa-0000-0000-0000-000000000001', 'a1a1a1a1-0000-0000-0000-000000000001', 'Worker', '{activities.view}');
insert into public.employee_sessions (id, employee_id, owner_id, location_id, expires_at) values ('5e550000-0000-4000-8000-000000000001', 'eeeeeeee-0000-0000-0000-000000000001', 'aaaaaaaa-0000-0000-0000-000000000001', 'a1a1a1a1-0000-0000-0000-000000000001', now() + interval '1 hour');
create temp table keep(k text primary key, v text); grant all on keep to authenticated, service_role;

-- only the Super Admin gets in; a role a user writes into their own profile (user_metadata) does not count
set local role authenticated;
select public.t_as(w) from unnest(array['a']) w;
select public.t_ok(public.my_account() ->> 'role' = 'owner' and public.my_account() ->> 'status' = 'active', 'owner shell');
select public.t_no(q, '42501') from unnest(array['select public.admin_tenants()', 'select public.admin_system()', $$select public.admin_tenant('bbbbbbbb-0000-0000-0000-000000000001')$$,
  $$select public.admin_set_tenant('aaaaaaaa-0000-0000-0000-000000000001','active','{}',14,'')$$, $$select public.admin_set_ai(null, '{}')$$, $$select public.admin_set_new_accounts('active')$$,
  $$select public.admin_create_gateway('a1a1a1a1-0000-0000-0000-000000000001','x')$$, $$select public.admin_delete_gateway('x')$$, $$select public.admin_remove_camera(gen_random_uuid())$$,
  $$select public.admin_save_camera('a1a1a1a1-0000-0000-0000-000000000001','x','rtsp',null)$$, $$select public.admin_reset_venue_pin('a1a1a1a1-0000-0000-0000-000000000001')$$,
  $$select public.gateway_config('x')$$, $$select public.gateway_auth('x','y')$$, $$select public.end_user_sessions(gen_random_uuid())$$, $$select public.ai_settings()$$, $$select public.tenant_allows(gen_random_uuid())$$,
  $$select private.make_super_admin('a@x')$$, 'select * from public.tenant_accounts', 'select * from public.camera_gateways', 'select * from public.platform_audit', 'select * from public.platform_settings']) q;
select public.t_as('b'); select public.t_no('select public.admin_tenants()', '42501');
select public.t_as('w'); select public.t_no('select public.admin_tenants()', '42501');
select public.t_as('a');
select public.t_no($$insert into public.cameras (owner_id, location_id, name, kind) values ('aaaaaaaa-0000-0000-0000-000000000001','a1a1a1a1-0000-0000-0000-000000000001','x','rtsp')$$, '42501');
insert into public.cameras (owner_id, location_id, name, kind) values ('aaaaaaaa-0000-0000-0000-000000000001','a1a1a1a1-0000-0000-0000-000000000001','My phone','phone');
select public.t_no($$update public.cameras set kind = 'rtsp'$$, '42501');

-- the Super Admin sees tenants, not sales
reset role;
insert into public.products (id, owner_id, name) values ('11111111-0000-0000-0000-00000000000a', 'aaaaaaaa-0000-0000-0000-000000000001', 'Cola');
do $$ declare v boolean := to_regclass('public.product_variants') is not null; begin
  if v then execute $q$insert into public.product_variants (id, owner_id, product_id, name) values ('22222222-0000-0000-0000-00000000000a', 'aaaaaaaa-0000-0000-0000-000000000001', '11111111-0000-0000-0000-00000000000a', 'Standard')$q$; end if;
  execute 'insert into public.sales (owner_id, location_id, product_id, ' || case when v then 'variant_id, ' else '' end || $q$quantity, unit_price, source, confirmed_by_owner, occurred_at)
    values ('aaaaaaaa-0000-0000-0000-000000000001', 'a1a1a1a1-0000-0000-0000-000000000001', '11111111-0000-0000-0000-00000000000a', $q$ || case when v then $q$'22222222-0000-0000-0000-00000000000a', $q$ else '' end || $q$1, 777.77, 'owner', 'aaaaaaaa-0000-0000-0000-000000000001', now())$q$;
end $$;
set local role authenticated; select public.t_as('staff');
select public.t_ok(public.my_account() ->> 'role' = 'super_admin', 'super admin shell');
select public.t_ok(jsonb_array_length(public.admin_tenants()) = 2, 'both tenants, not the staff account itself');
select public.t_ok(public.admin_tenants()::text || public.admin_tenant('aaaaaaaa-0000-0000-0000-000000000001')::text || public.admin_system()::text !~* '777|sales|revenue|amount|price', 'no sales anywhere');
select public.t_ok((select count(*) from public.sales) = 0 and public.dashboard_summary() is null, 'sales tables stay closed');

-- gateway and camera
insert into keep select 'gw', g ->> 'id' from (select public.admin_create_gateway('a1a1a1a1-0000-0000-0000-000000000001', 'Counter box') g) x;
reset role; update public.camera_gateways set token_hash = encode(sha256('tok'), 'hex'); set local role authenticated; select public.t_as('staff');
select public.t_no($$select public.admin_save_camera('a1a1a1a1-0000-0000-0000-000000000001','Cam','rtsp',null,'http://evil')$$, '22023');
select public.t_no(format($$select public.admin_save_camera('b1b1b1b1-0000-0000-0000-000000000001','Cam','rtsp',%L)$$, (select v from keep where k = 'gw')), '22023');
insert into keep select 'cam', public.admin_save_camera('a1a1a1a1-0000-0000-0000-000000000001', 'Counter', 'rtsp', (select v from keep where k = 'gw'), 'rtsp://user:hunter2@10.0.0.5/ch1');
select public.t_ok(public.admin_save_camera('a1a1a1a1-0000-0000-0000-000000000001', 'Counter 1', 'rtsp', (select v from keep where k = 'gw'), null, (select v::uuid from keep where k = 'cam'))::text = (select v from keep where k = 'cam'), 'rename keeps the address');
select public.t_ok(public.admin_tenant('aaaaaaaa-0000-0000-0000-000000000001')::text ~ '"has_address": true' and public.admin_tenant('aaaaaaaa-0000-0000-0000-000000000001')::text || public.admin_system()::text !~ 'hunter2', 'the camera password never comes back');
select public.t_as('a');
select public.t_ok((select string_agg(to_jsonb(c)::text, '') from public.cameras c) !~ 'hunter2', 'nor to the owner');
reset role; select public.t_as('svc');
select public.t_ok(public.gateway_auth((select v from keep where k = 'gw'), 'tok', '1') and not public.gateway_auth((select v from keep where k = 'gw'), 'nope') and not public.gateway_auth((select v from keep where k = 'gw'), null), 'gateway token');
select public.t_ok(public.gateway_config((select v from keep where k = 'gw')) #>> '{cameras,0,url}' = 'rtsp://user:hunter2@10.0.0.5/ch1', 'the gateway gets its camera');

-- AI rules
select public.t_as('staff'); set local role authenticated;
select public.t_no($$select public.admin_set_ai(null, '{"sale_confidence": 0.2}')$$, '22023');
select public.t_no($$select public.admin_set_ai(null, '{"other": 1}')$$, '22023');
select public.t_no($$select public.admin_set_ai(null, '{"review_confidence": 0.95}')$$, '22023');
select public.admin_set_ai('aaaaaaaa-0000-0000-0000-000000000001', '{"repeat_limit": 1, "repeat_hours": 12}');
reset role; select public.t_as('svc');
create function public.t_gone(n int) returns text language sql as $$ select public.ingest_camera_event(gen_random_uuid(), (select v::uuid from keep where k = 'cam'), 'removed_unverified', now(), 0.9::real, null, 'gone-' || n) ->> 'outcome' $$;
select public.t_ok(public.t_gone(1) = 'suspicious' and public.t_gone(2) = 'action_required', 'this tenant escalates after one repeat');

-- services
select public.t_as('staff'); set local role authenticated;
select public.admin_set_tenant('aaaaaaaa-0000-0000-0000-000000000001', 'active', '{cameras,workers}', 1, 'pays monthly');
select public.t_no($$select public.admin_set_tenant('aaaaaaaa-0000-0000-0000-000000000001', 'active', '{free_beer}', 1, '')$$, '23514');
select public.t_as('a');
select public.t_ok(public.my_account()::text !~ 'pays monthly', 'internal note stays internal');
select public.t_no($$insert into public.locations (owner_id, code, name) values ('aaaaaaaa-0000-0000-0000-000000000001', '2', 'Second')$$, '23514');
reset role; select public.t_as('svc');
select public.t_ok(public.t_gone(3) = 'service_off', 'recognition off');
select public.t_ok(public.gateway_config((select v from keep where k = 'gw')) ->> 'recordings' = 'false', 'recordings off');

-- suspending closes the owner, the employees and the cameras at once, and only that tenant
set local role authenticated; select public.t_as('w');
select public.t_ok((select count(*) from public.activity_page()) = 2, 'employee works');
select public.t_as('staff'); select public.admin_set_tenant('aaaaaaaa-0000-0000-0000-000000000001', 'suspended', '{cameras,recognition,recordings,workers}', 14, '');
select public.t_as('a');
select public.t_ok((select count(*) from public.locations) = 0 and (select count(*) from public.venue_overview()) = 0 and public.dashboard_summary() is null, 'owner is locked out');
select public.t_ok(public.my_account() ->> 'status' = 'suspended', 'and is told why');
select public.t_no($$select public.verify_venue_pin('a1a1a1a1-0000-0000-0000-000000000001', '1')$$, '42501');
select public.t_as('w'); select public.t_ok((select count(*) from public.activity_page()) = 0 and (select count(*) from public.locations) = 0, 'employees too');
select public.t_as('b'); select public.t_ok((select count(*) from public.locations) = 1, 'the other tenant is not affected');
reset role; select public.t_as('svc');
select public.t_ok(public.gateway_config((select v from keep where k = 'gw')) -> 'cameras' = '[]', 'cameras stop');
set local role authenticated; select public.t_as('staff');
select public.admin_set_tenant('aaaaaaaa-0000-0000-0000-000000000001', 'active', '{cameras,recognition,recordings,workers}', 14, '');
select public.admin_remove_camera((select v::uuid from keep where k = 'cam')); select public.admin_delete_gateway((select v from keep where k = 'gw'));
select public.admin_set_new_accounts('pending');
reset role;
select public.t_ok((select count(*) from vault.secrets) = 0, 'removing a camera removes its password');
insert into auth.users (id, email) values ('cccccccc-0000-0000-0000-000000000001', 'c@x');
select public.t_ok((select status from public.tenant_accounts where owner_id = 'cccccccc-0000-0000-0000-000000000001') = 'pending', 'new accounts wait for approval');
select public.t_ok((select count(*) from public.platform_audit) >= 8, 'everything is logged');
select 'ALL PLATFORM ADMIN TESTS PASSED';
rollback;
