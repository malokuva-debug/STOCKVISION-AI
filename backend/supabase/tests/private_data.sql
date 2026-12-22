-- Encrypted personal data, revenue reports, deleting a customer (migration 0025). One transaction, rolled back.
begin;
create function public.t_ok(cond boolean, msg text) returns void language plpgsql as $$ begin if not coalesce(cond, false) then raise exception 'ASSERTION FAILED: %', msg; end if; end $$;
create function public.t_no(q text, state text) returns void language plpgsql as $$
begin
  begin execute q; exception when others then if sqlstate = state then return; end if; raise exception 'expected %, got % (%): %', state, sqlstate, sqlerrm, q; end;
  raise exception 'should have failed: %', q;
end $$;
create function public.t_sealed(n int default 150) returns text language sql as $$ select 'enc1:' || repeat('A', n) $$;
create function public.t_pub(c text) returns text language sql as $$ select repeat(c, 87) || '=' $$;
create function public.t_lock(c text) returns text language sql as $$ select 'pw1:' || repeat(c, 100) $$;
insert into auth.users (id, email, raw_app_meta_data) values ('aaaaaaaa-0000-0000-0000-000000000001', 'a@x', '{}'), ('aaaaaaaa-0000-0000-0000-000000000002', 'b@x', '{}'), ('99999999-0000-0000-0000-000000000001', 's@x', '{"platform_role":"super_admin"}');
update public.tenant_accounts set status = 'active' where true; update public.owners set display_name = 'Ana' where id = 'aaaaaaaa-0000-0000-0000-000000000001';
insert into public.locations (id, owner_id, code, name, timezone) values ('11111111-0000-0000-0000-000000000001', 'aaaaaaaa-0000-0000-0000-000000000001', 'A', 'Cafe', 'Europe/Belgrade'), ('11111111-0000-0000-0000-000000000003', 'aaaaaaaa-0000-0000-0000-000000000001', 'C', 'Second', 'UTC'), ('11111111-0000-0000-0000-000000000002', 'aaaaaaaa-0000-0000-0000-000000000002', 'B', 'Bar', 'UTC');
insert into public.employees (id, owner_id, location_id, display_name) values ('eeeeeeee-0000-0000-0000-000000000001', 'aaaaaaaa-0000-0000-0000-000000000001', '11111111-0000-0000-0000-000000000001', 'Besa Krasniqi'), ('eeeeeeee-0000-0000-0000-000000000002', 'aaaaaaaa-0000-0000-0000-000000000002', '11111111-0000-0000-0000-000000000002', 'Other');
create function public.t_as(who text) returns void language sql as $$ select set_config('request.jwt.claims', case who when 'staff' then '{"sub":"99999999-0000-0000-0000-000000000001","role":"authenticated","app_metadata":{"platform_role":"super_admin"}}'
  when 'employee' then '{"sub":"aaaaaaaa-0000-0000-0000-000000000001","role":"authenticated","app_role":"employee"}' when 'service' then '{"role":"service_role"}' when 'b' then '{"sub":"aaaaaaaa-0000-0000-0000-000000000002","role":"authenticated"}' else '{"sub":"aaaaaaaa-0000-0000-0000-000000000001","role":"authenticated"}' end, true) $$;

-- ===== keys and texts
set local role authenticated; select public.t_as('a');
select public.t_no('select * from public.owner_keys', '42501');
select public.t_no(q, '42501') from unnest(array['select public.owner_public_key(''aaaaaaaa-0000-0000-0000-000000000002'')', 'select public.delete_tenant(''aaaaaaaa-0000-0000-0000-000000000002'', ''aaaaaaaa-0000-0000-0000-000000000001'')', 'select public.admin_report(current_date, current_date)']) q;
select public.t_ok(public.my_keys() -> 'keys' = 'null' and (public.my_keys() ->> 'readable')::int = 1, 'no key yet, one readable name');
select public.t_no('select public.save_my_keys(''short'', public.t_lock(''A''), public.t_lock(''B''))', '23514');
select public.t_no('select public.save_my_keys(public.t_pub(''A''), ''my password'', public.t_lock(''B''))', '23514');
select public.save_my_keys(public.t_pub('A'), public.t_lock('A'), public.t_lock('B'));
select public.t_ok(public.my_readable_texts() = '[{"kind":"employee","id":"eeeeeeee-0000-0000-0000-000000000001","text":"Besa Krasniqi"}]', 'only my own names');
select public.t_no('select public.seal_my_texts(''[{"kind":"employee","id":"eeeeeeee-0000-0000-0000-000000000001","text":"Readable"}]'')', '22023');
select public.seal_my_texts(jsonb_build_array(jsonb_build_object('kind', 'employee', 'id', 'eeeeeeee-0000-0000-0000-000000000001', 'text', public.t_sealed()), jsonb_build_object('kind', 'employee', 'id', 'eeeeeeee-0000-0000-0000-000000000002', 'text', public.t_sealed())));
select public.t_ok((public.my_keys() ->> 'readable')::int = 0 and (select display_name from public.owner_list_workers()) = public.t_sealed(), 'nothing readable is left');
select public.t_no('select public.save_my_keys(public.t_pub(''B''), public.t_lock(''A''), public.t_lock(''B''))', '23505');
select public.save_my_keys(public.t_pub('A'), public.t_lock('C')); select public.t_ok(public.my_keys() #>> '{keys,by_password}' = public.t_lock('C') and public.my_keys() #>> '{keys,by_recovery}' = public.t_lock('B'), 'new password, same recovery code');
select public.save_my_keys(public.t_pub('B'), public.t_lock('D'), public.t_lock('E'), true); select public.t_ok(public.my_public_key() = public.t_pub('B'), 'started again');
select public.t_as('employee'); select public.t_no('select public.my_keys()', '42501'); select public.t_no('select public.my_readable_texts()', '42501'); select public.t_ok(public.my_public_key() is null, 'an ended employee session gets nothing');
select public.t_as('staff'); select public.t_no('select public.my_keys()', '42501'); select public.t_no('select public.owner_report(current_date, current_date)', '42501');
select public.t_ok(public.admin_tenant('aaaaaaaa-0000-0000-0000-000000000001')::text !~ 'Besa|enc1' and (public.admin_tenant('aaaaaaaa-0000-0000-0000-000000000001') ->> 'encrypted')::boolean, 'the Super Admin gets no names');
select public.t_ok(public.admin_tenant('aaaaaaaa-0000-0000-0000-000000000002') #>> '{workers,0,name}' = '', 'also not of customers without a key');
reset role;
select public.t_ok((select display_name from public.employees where id = 'eeeeeeee-0000-0000-0000-000000000002') = 'Other', 'nobody writes into another account');
-- readable text is refused even for the server itself
select public.t_no('insert into public.employees (owner_id, location_id, display_name) values (''aaaaaaaa-0000-0000-0000-000000000001'', ''11111111-0000-0000-0000-000000000001'', ''Readable'')', '22023');
select public.t_no('update public.employees set display_name = ''Readable'' where id = ''eeeeeeee-0000-0000-0000-000000000001''', '22023');
update public.employees set is_active = false where id = 'eeeeeeee-0000-0000-0000-000000000001';
insert into public.join_codes (id, owner_id, code_hash, label, scope, location_ids, permissions, expires_at, max_uses, created_by) values ('dddddddd-0000-0000-0000-000000000001', 'aaaaaaaa-0000-0000-0000-000000000001', repeat('a', 64), public.t_sealed(400), 'venue', '{11111111-0000-0000-0000-000000000001}', '{activities.view}', now() + interval '1 day', 5, 'aaaaaaaa-0000-0000-0000-000000000001');
select public.t_as('service');
select public.redeem_join_code(repeat('a', 64), public.t_sealed(500), '{"11111111-0000-0000-0000-000000000001":"h"}', '{"11111111-0000-0000-0000-000000000001":"l"}');
select public.t_no('select public.redeem_join_code(repeat(''a'', 64), ''Readable'', ''{"11111111-0000-0000-0000-000000000001":"h"}'', ''{"11111111-0000-0000-0000-000000000001":"m"}'')', '22023');
-- notes
insert into public.activity_records (id, owner_id, location_id, camera_name, product_name, classification, title, description, occurred_at) values ('cccccccc-0000-0000-0000-00000000000a', 'aaaaaaaa-0000-0000-0000-000000000001', '11111111-0000-0000-0000-000000000001', 'Bar', 'Tea', 'suspicious', 'x', 'y', now());
set local role authenticated; select public.t_as('a');
select public.t_no('select public.review_activity(''cccccccc-0000-0000-0000-00000000000a'', ''note_added'', ''Besa did it'')', '22023');
select public.review_activity('cccccccc-0000-0000-0000-00000000000a', 'note_added', public.t_sealed(8000));
select public.t_ok(public.activity_detail('cccccccc-0000-0000-0000-00000000000a') #>> '{notes,0,text}' = public.t_sealed(8000), 'a long note is not cut');
select public.t_as('b'); select public.t_ok((public.my_keys() ->> 'readable')::int = 1, 'b still works without a key');

-- ===== reports
reset role;
do $$ declare o uuid := 'aaaaaaaa-0000-0000-0000-000000000001'; v uuid := '11111111-0000-0000-0000-000000000001'; p uuid; x uuid; r jsonb; begin
  if to_regclass('public.product_variants') is not null then
    insert into public.products (owner_id, name) values (o, 'Espresso') returning id into p;
    insert into public.product_variants (owner_id, product_id, name) values (o, p, 'One') returning id into x;
    insert into public.sales (owner_id, location_id, product_id, variant_id, quantity, unit_price, source, occurred_at, confirmed_by_owner) values
      (o, v, p, x, 2, 1.50, 'owner', '2026-03-01 23:30+01', o), (o, v, p, x, 1, 1.50, 'owner', '2026-03-02 00:30+01', o), (o, v, p, x, 1, null, 'owner', '2026-03-02 12:00+01', o),
      (o, '11111111-0000-0000-0000-000000000003', p, x, 10, 1, 'owner', '2026-03-02 12:00+00', o), (o, v, p, x, 4, 1, 'owner', '2026-02-27 12:00+01', o);
    perform public.t_as('a');
    r := public.owner_report('2026-03-01', '2026-03-02');
    perform public.t_ok((r ->> 'total')::numeric = 14.5 and (r ->> 'sales')::int = 4 and (r ->> 'unpriced')::int = 1 and (r ->> 'previous')::numeric = 4, 'totals ' || (r - 'days')::text);
    perform public.t_ok((r #>> '{days,0,total}')::numeric = 3 and (r #>> '{days,1,total}')::numeric = 11.5 and jsonb_array_length(r -> 'days') = 2, 'midnight at the venue ' || (r -> 'days')::text);
    perform public.t_ok(r #>> '{venues,0,name}' = 'Second' and r #>> '{products,0,name}' = 'Espresso' and (r #>> '{products,0,items}')::numeric = 14, 'venues and products');
    r := public.owner_report('2026-03-01', '2026-03-02', v); perform public.t_ok((r ->> 'total')::numeric = 4.5 and r ->> 'venue' = 'Cafe', 'one venue');
    perform public.t_as('b'); perform public.t_ok((public.owner_report('2026-03-01', '2026-03-02') ->> 'total')::numeric = 0, 'nobody sees sales of others');
  end if;
  perform public.t_as('b'); perform public.t_no(format('select public.owner_report(%L, %L, %L)', '2026-03-01', '2026-03-02', v), 'P0002');
  perform public.t_no('select public.owner_report(''2026-03-02'', ''2026-03-01'')', '22023'); perform public.t_no('select public.owner_report(''2020-03-02'', ''2026-03-01'')', '22023');
end $$;
delete from public.subscription_payments where true;
insert into public.subscription_payments (location_id, owner_id, venue_name, kind, period_start, period_end, cameras, amount, currency, status, due_at, closed_at) values
  ('11111111-0000-0000-0000-000000000001', 'aaaaaaaa-0000-0000-0000-000000000001', 'Cafe', 'month', '2026-03-01', '2026-04-01', 1, 150, 'EUR', 'paid', '2026-03-08', '2026-03-31 23:30+02'),
  ('11111111-0000-0000-0000-000000000001', 'aaaaaaaa-0000-0000-0000-000000000001', 'Cafe', 'month', '2026-04-01', '2026-05-01', 1, 200, 'EUR', 'paid', '2026-04-08', '2026-04-01 00:30+02'),
  ('11111111-0000-0000-0000-000000000001', 'aaaaaaaa-0000-0000-0000-000000000001', 'Cafe', 'month', '2026-05-01', '2026-06-01', 1, 150, 'EUR', 'open', '2026-05-08', null),
  ('11111111-0000-0000-0000-000000000002', 'aaaaaaaa-0000-0000-0000-000000000002', 'Bar', 'gift', '2026-04-01', '2026-05-01', 1, 0, 'EUR', 'waived', '2026-04-08', '2026-04-05');
set local role authenticated; select public.t_as('staff');
select public.t_ok((r ->> 'received')::numeric = 200 and (r ->> 'previous')::numeric = 150 and (r ->> 'open')::numeric = 150 and (r ->> 'overdue')::numeric = 150 and (r ->> 'gifts')::int = 1 and jsonb_array_length(r -> 'payments') = 2 and r #>> '{tenants,0,name}' = 'Ana' and r #>> '{months,0,month}' = '2026-04', r::text) from public.admin_report('2026-04-01', '2026-04-30') r;
select public.t_no('select public.admin_report(''2026-04-01'', ''2026-04-30'', ''Mars'')', '22023');

-- ===== delete
reset role; select public.t_as('service');
insert into public.audit_log (owner_id, actor_type, action) values ('aaaaaaaa-0000-0000-0000-000000000001', 'owner', 'x'), ('aaaaaaaa-0000-0000-0000-000000000002', 'owner', 'x');
select public.t_no('delete from public.audit_log where owner_id = ''aaaaaaaa-0000-0000-0000-000000000001''', 'P0001');
insert into public.platform_audit (admin_id, owner_id, action, details) values ('99999999-0000-0000-0000-000000000001', 'aaaaaaaa-0000-0000-0000-000000000001', 'tenant.invited', '{"email":"a@x"}');
do $$ declare s uuid := vault.create_secret('rtsp://user:pw@192.168.1.5/1', 'camera-test'); begin
  update public.venue_subscriptions set cameras = 5 where true;
  insert into public.camera_gateways (id, owner_id, location_id, name, token_hash) values ('box-test', 'aaaaaaaa-0000-0000-0000-000000000001', '11111111-0000-0000-0000-000000000001', 'Box', 'h');
  perform public.t_as('staff'); perform public.admin_save_camera('11111111-0000-0000-0000-000000000001', 'Counter', 'rtsp', 'box-test', 'rtsp://a:b@192.168.1.9/1'); perform public.t_as('service');
end $$;
select public.t_no('select public.delete_tenant(''99999999-0000-0000-0000-000000000001'', ''99999999-0000-0000-0000-000000000001'')', '42501');
create temp table before as select count(*) n from vault.secrets;
select public.delete_tenant('aaaaaaaa-0000-0000-0000-000000000001', '99999999-0000-0000-0000-000000000001');
do $$ declare t record; n int; begin
  for t in select c.table_name from information_schema.columns c join information_schema.tables using (table_schema, table_name) where table_schema = 'public' and column_name = 'owner_id' and table_type = 'BASE TABLE' loop
    execute format('select count(*) from public.%I where owner_id = %L', t.table_name, 'aaaaaaaa-0000-0000-0000-000000000001') into n;
    perform public.t_ok(n = case t.table_name when 'subscription_payments' then 2 else 0 end, t.table_name || ' still has ' || n);
  end loop;
end $$;
select public.t_ok(not exists (select 1 from auth.users where email = 'a@x') and not exists (select 1 from public.locations where name = 'Cafe') and (select count(*) from vault.secrets) = (select n - 1 from before), 'account, venues and camera link are gone');
select public.t_ok(exists (select 1 from public.audit_log where owner_id = 'aaaaaaaa-0000-0000-0000-000000000002') and exists (select 1 from auth.users where email = 'b@x'), 'the others are untouched');
select public.t_no('delete from public.audit_log where owner_id = ''aaaaaaaa-0000-0000-0000-000000000002''', 'P0001');
select public.t_no('select public.delete_tenant(''aaaaaaaa-0000-0000-0000-000000000001'', ''99999999-0000-0000-0000-000000000001'')', 'P0002');
set local role authenticated; select public.t_as('staff');
select public.t_ok((r ->> 'received')::numeric = 200 and r #>> '{tenants,0,name}' is null and r #>> '{payments,0,venue}' = 'Bar' or r #>> '{payments,1,venue}' = 'Bar', 'the accounts keep what was paid') from public.admin_report('2026-04-01', '2026-04-30') r;
select 'ALL PRIVATE DATA TESTS PASSED';
rollback;
