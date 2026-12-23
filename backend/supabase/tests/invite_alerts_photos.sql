-- Invitation by name, email and code; silent recorder boxes; product photos (migration 0026). One transaction, rolled back.
begin;
create function public.t_ok(cond boolean, msg text) returns void language plpgsql as $$ begin if not coalesce(cond, false) then raise exception 'ASSERTION FAILED: %', msg; end if; end $$;
create function public.t_no(q text, state text) returns void language plpgsql as $$
begin
  begin execute q; exception when others then if sqlstate = state then return; end if; raise exception 'expected %, got % (%): %', state, sqlstate, sqlerrm, q; end;
  raise exception 'should have failed: %', q;
end $$;
\set A '''aaaaaaaa-0000-0000-0000-000000000001'''
\set B '''aaaaaaaa-0000-0000-0000-000000000002'''
\set V1 '''11111111-0000-0000-0000-000000000001'''
\set V2 '''11111111-0000-0000-0000-000000000002'''
\set P1 '''22222222-0000-0000-0000-000000000001'''
\set P2 '''22222222-0000-0000-0000-000000000002'''
insert into auth.users (id, email, raw_app_meta_data) values (:A, 'a@x', '{}'), (:B, 'b@x', '{}'), ('99999999-0000-0000-0000-000000000001', 's@x', '{"platform_role":"super_admin"}');
update public.tenant_accounts set status = 'active' where true;
insert into public.locations (id, owner_id, code, name, timezone) values (:V1, :A, 'A', 'Cafe', 'Europe/Belgrade'), (:V2, :B, 'B', 'Bar', 'UTC');
create function public.t_as(who text, session uuid default null, employee uuid default null) returns void language sql as $$ select set_config('request.jwt.claims', case who
  when 'staff' then '{"sub":"99999999-0000-0000-0000-000000000001","role":"authenticated","app_metadata":{"platform_role":"super_admin"}}' when 'service' then '{"role":"service_role"}'
  when 'worker' then jsonb_build_object('sub', employee, 'role', 'authenticated', 'app_role', 'employee', 'session_id', session, 'owner_id', 'aaaaaaaa-0000-0000-0000-000000000001', 'location_id', '11111111-0000-0000-0000-000000000001', 'employee_id', employee, 'permissions', jsonb_build_array('activities.view'))::text
  when 'b' then '{"sub":"aaaaaaaa-0000-0000-0000-000000000002","role":"authenticated"}' else '{"sub":"aaaaaaaa-0000-0000-0000-000000000001","role":"authenticated"}' end, true) $$;

-- ===== invitation
insert into public.join_codes (id, owner_id, code_hash, label, email, email_lookup, scope, location_ids, permissions, expires_at, max_uses, created_by) values
  ('dddddddd-0000-0000-0000-000000000001', :A, repeat('a', 64), 'Ben', 'ben@x.al', repeat('1', 64), 'venue', array[:V1]::uuid[], '{activities.view}', now() + interval '1 day', 1, :A),
  ('dddddddd-0000-0000-0000-000000000002', :A, repeat('b', 64), 'Ben Two', 'ben@x.al', repeat('1', 64), 'venue', array[:V1]::uuid[], '{camera.view}', now() + interval '1 day', 1, :A),
  ('dddddddd-0000-0000-0000-000000000003', :B, repeat('c', 64), 'Ben at B', 'ben@x.al', repeat('1', 64), 'venue', array[:V2]::uuid[], '{activities.view}', now() + interval '1 day', 1, :B);
select public.t_as('a'); select public.t_no('select public.redeem_join_code(repeat(''a'', 64), repeat(''1'', 64), ''h'', ''{"11111111-0000-0000-0000-000000000001":"l"}'')', '42501');
select public.t_as('service');
select public.t_no('select public.redeem_join_code(repeat(''a'', 64), repeat(''2'', 64), ''h'', ''{"11111111-0000-0000-0000-000000000001":"l"}'')', 'P0002');      -- the right code with another email
select public.redeem_join_code(repeat('a', 64), repeat('1', 64), 'h', '{"11111111-0000-0000-0000-000000000001":"l"}');
select public.t_no('select public.redeem_join_code(repeat(''a'', 64), repeat(''1'', 64), ''h'', ''{"11111111-0000-0000-0000-000000000001":"l"}'')', 'P0002');      -- only once
select public.t_ok((select display_name || email from public.employees where owner_id = :A) = 'Benben@x.al', 'name and email come from the invitation');
insert into public.employee_sessions (id, employee_id, owner_id, location_id, expires_at) select '55555555-0000-0000-0000-000000000001', id, :A, :V1, now() + interval '1 hour' from public.employees where owner_id = :A;
select public.redeem_join_code(repeat('b', 64), repeat('1', 64), 'h2', '{"11111111-0000-0000-0000-000000000001":"l2"}');
select public.t_ok((select count(*) = 1 and max(display_name) = 'Ben Two' and max(pin_hash) = 'h2' from public.employees where owner_id = :A) and (select revoked_at is not null from public.employee_sessions), 'invited again: one entry, new PIN, old sign-in ended');
select public.redeem_join_code(repeat('c', 64), repeat('1', 64), 'h3', '{"11111111-0000-0000-0000-000000000002":"l3"}');
set local role authenticated; select public.t_as('a');
select public.t_ok((select count(*) from public.owner_list_workers()) = 1 and (select email from public.owner_list_workers()) = 'ben@x.al', 'each owner sees only the own employees');
select public.t_no('select * from public.worker_sign_ins', '42501'); select public.t_no('select * from public.gateway_alerts', '42501');
select public.t_ok(public.my_readable_texts()::text ~ 'employee_email' and public.my_readable_texts()::text ~ 'label_email', 'emails are encrypted too');
select public.save_my_keys(repeat('A', 87) || '=', 'pw1:' || repeat('A', 100), 'pw1:' || repeat('B', 100));
select public.seal_my_texts((select jsonb_agg(x || jsonb_build_object('text', 'enc1:' || repeat('A', 150))) from jsonb_array_elements(public.my_readable_texts()) x)) ;
select public.t_ok((public.my_keys() ->> 'readable')::int = 0 and (select email from public.owner_list_workers()) like 'enc1:%', 'nothing readable is left');
reset role;
select public.t_no('update public.employees set email = ''plain@x.al'' where owner_id = ''aaaaaaaa-0000-0000-0000-000000000001''', '22023');

-- ===== silent boxes
insert into public.camera_gateways (id, owner_id, location_id, name, token_hash, last_seen_at) values ('g-off', :A, :V1, 'Main', 'x', now() - interval '20 minutes'), ('g-on', :A, :V1, 'Second', 'x', now()), ('g-new', :A, :V1, 'New', 'x', null), ('g-short', :A, :V1, 'Short', 'x', now() - interval '6 minutes');
select public.t_as('service');
select public.t_ok(public.gateway_alerts_due() #>> '{offline,0,box}' = 'Main' and jsonb_array_length(public.gateway_alerts_due() -> 'offline') = 1 and public.gateway_alerts_due() -> 'people' = '["s@x"]', 'one box, until the email is out');
select public.gateway_alerts_told(array(select id from public.gateway_alerts), '{}');
select public.t_ok(public.gateway_alerts_due() -> 'offline' = '[]', 'told once');
set local role authenticated; select public.t_as('staff');
select public.t_ok(public.admin_system() #>> '{boxes_offline,0,venue}' = 'Cafe' and jsonb_array_length(public.admin_system() -> 'boxes_offline') = 1, 'in the app as well');
reset role; select public.t_as('service');
update public.camera_gateways set last_seen_at = now() where id = 'g-off';
select public.t_ok(public.gateway_alerts_due() #>> '{back,0,box}' = 'Main', 'and when it is back');
select public.gateway_alerts_told('{}', array(select id from public.gateway_alerts)); select public.t_ok(public.gateway_alerts_due() -> 'back' = '[]', 'also once');
update public.camera_gateways set last_seen_at = now() - interval '1 hour' where id = 'g-on';
update public.tenant_accounts set status = 'suspended' where owner_id = :A; select public.t_ok(public.gateway_alerts_due() -> 'offline' = '[]', 'not for a paused customer'); update public.tenant_accounts set status = 'active' where owner_id = :A;
set local role authenticated; select public.t_as('a'); select public.t_no('select public.admin_set_alerts(false, ''en'')', '42501'); select public.t_as('staff'); select public.admin_set_alerts(false, 'en'); reset role;
select public.t_as('service'); select public.t_ok(public.gateway_alerts_due() -> 'offline' = '[]', 'switched off');

-- ===== photos
insert into public.products (id, owner_id, name) values (:P1, :A, 'Cappuccino'), (:P2, :B, 'Cola');
insert into public.activity_records (id, owner_id, location_id, product_name, classification, title, occurred_at) values ('cccccccc-0000-0000-0000-000000000001', :A, :V1, ' cappuccino', 'confirmed_sale', 'x', now()), ('cccccccc-0000-0000-0000-000000000002', :A, :V1, 'Cola', 'confirmed_sale', 'x', now());
do $$ declare x uuid; begin
  if to_regclass('public.product_variants') is not null then insert into public.product_variants (owner_id, product_id, name) values ('aaaaaaaa-0000-0000-0000-000000000001', '22222222-0000-0000-0000-000000000001', 'Standard') returning id into x;
    insert into public.location_products (owner_id, location_id, product_id, variant_id) values ('aaaaaaaa-0000-0000-0000-000000000001', '11111111-0000-0000-0000-000000000001', '22222222-0000-0000-0000-000000000001', x);
  else insert into public.location_products (owner_id, location_id, product_id) values ('aaaaaaaa-0000-0000-0000-000000000001', '11111111-0000-0000-0000-000000000001', '22222222-0000-0000-0000-000000000001'); end if; end $$;
insert into storage.objects (bucket_id, name) values ('reference-images', 'aaaaaaaa-0000-0000-0000-000000000001/products/22222222-0000-0000-0000-000000000001.jpg'), ('reference-images', 'aaaaaaaa-0000-0000-0000-000000000001/products/22222222-0000-0000-0000-000000000009.jpg'),
  ('reference-images', 'aaaaaaaa-0000-0000-0000-000000000001/profile.jpg'), ('reference-images', 'aaaaaaaa-0000-0000-0000-000000000001/11111111-0000-0000-0000-000000000001/venue.jpg'), ('reference-images', 'aaaaaaaa-0000-0000-0000-000000000002/products/22222222-0000-0000-0000-000000000002.jpg');
set local role authenticated; select public.t_as('a');
select public.t_ok((select count(*) filter (where product_id = '22222222-0000-0000-0000-000000000001') = 1 and count(*) filter (where product_id is null) = 1 from public.activity_page()), 'a sale knows its product, never one of another customer');
select public.t_ok(public.activity_detail('cccccccc-0000-0000-0000-000000000001') ->> 'product_id' = :P1, 'the details too');
select public.t_ok((select count(*) from storage.objects) = 4, 'the owner sees the own pictures');
select public.t_as('b'); select public.t_ok((select count(*) from storage.objects) = 1, 'not those of others');
select public.t_as('staff'); select public.t_ok((select count(*) from storage.objects) = 3 and not exists (select 1 from storage.objects where name !~ '/products/'), 'the Super Admin only product photos');
select public.t_no('insert into storage.objects (bucket_id, name) values (''reference-images'', ''aaaaaaaa-0000-0000-0000-000000000001/profile.jpg'')', '42501');
reset role; update public.employee_sessions set revoked_at = null where true; select public.t_as('worker', '55555555-0000-0000-0000-000000000001', (select id from public.employees where owner_id = :A)); set local role authenticated;
select public.t_ok((select array_agg(split_part(name, '/', 2) order by name) from storage.objects) = '{11111111-0000-0000-0000-000000000001,products}', 'an employee: the venue and what it sells');
select public.t_no('insert into storage.objects (bucket_id, name) values (''reference-images'', ''aaaaaaaa-0000-0000-0000-000000000001/products/x.jpg'')', '42501');
rollback;
select 'ALL INVITATION, ALERT AND PHOTO TESTS PASSED';
