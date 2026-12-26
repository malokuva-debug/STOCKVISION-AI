-- Products taught with pictures (migration 0027). One transaction, rolled back.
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
create function public.t_as(who text) returns void language sql as $$ select set_config('request.jwt.claims', case who
  when 'staff' then '{"sub":"99999999-0000-0000-0000-000000000001","role":"authenticated","app_metadata":{"platform_role":"super_admin"}}' when 'service' then '{"role":"service_role"}'
  when 'b' then '{"sub":"aaaaaaaa-0000-0000-0000-000000000002","role":"authenticated"}' else '{"sub":"aaaaaaaa-0000-0000-0000-000000000001","role":"authenticated"}' end, true) $$;
insert into public.products (id, owner_id, name) values (:P1, :A, 'Cola'), (:P2, :B, 'Beer');
do $$ declare x uuid; begin
  if to_regclass('public.product_variants') is not null then insert into public.product_variants (id, owner_id, product_id, name) values ('33333333-0000-0000-0000-000000000001', 'aaaaaaaa-0000-0000-0000-000000000001', '22222222-0000-0000-0000-000000000001', 'Standard') returning id into x;
    insert into public.location_products (owner_id, location_id, product_id, variant_id, selling_price) values ('aaaaaaaa-0000-0000-0000-000000000001', '11111111-0000-0000-0000-000000000001', '22222222-0000-0000-0000-000000000001', x, 2);
  else insert into public.location_products (owner_id, location_id, product_id, selling_price) values ('aaaaaaaa-0000-0000-0000-000000000001', '11111111-0000-0000-0000-000000000001', '22222222-0000-0000-0000-000000000001', 2); end if; end $$;
insert into public.camera_gateways (id, owner_id, location_id, name, token_hash, last_seen_at) values ('g-1', :A, :V1, 'Main', 'x', now());
create function public.t_path(n int) returns text language sql as $$ select 'aaaaaaaa-0000-0000-0000-000000000001/products/22222222-0000-0000-0000-000000000001/44444444-0000-0000-0000-' || lpad(n::text, 12, '0') || '.jpg' $$;
insert into storage.objects (bucket_id, name) select 'reference-images', public.t_path(n) from generate_series(1, 60) n;

set local role authenticated; select public.t_as('a');
select public.t_ok((public.teach_overview() ->> 'allowed')::boolean, 'an owner teaches the own drinks'); select public.t_as('staff'); select public.admin_set_teaching('aaaaaaaa-0000-0000-0000-000000000001', false); select public.t_as('a');
select public.t_ok(public.teach_overview() = '{"allowed": false}', 'unless it is switched off');
select public.t_no('select public.teach_add(''22222222-0000-0000-0000-000000000001'', public.t_path(1), ''full'')', '42501');
select public.t_no('select public.admin_set_teaching(''aaaaaaaa-0000-0000-0000-000000000001'', true)', '42501');
select public.t_no('insert into public.product_reference_images (owner_id, product_id, storage_path) values (''aaaaaaaa-0000-0000-0000-000000000001'', ''22222222-0000-0000-0000-000000000001'', ''x'')', '42501');
select public.t_as('staff');
select public.teach_add('22222222-0000-0000-0000-000000000001', public.t_path(n), 'full') from generate_series(1, 5) n;
select public.t_ok((public.teach_overview('aaaaaaaa-0000-0000-0000-000000000001') #>> '{products,22222222-0000-0000-0000-000000000001,ready}') = 'false', 'without the empty one it is not ready');
select public.teach_add('22222222-0000-0000-0000-000000000001', public.t_path(n), 'empty') from generate_series(6, 8) n;
select public.t_ok(public.teach_overview('aaaaaaaa-0000-0000-0000-000000000001') @> '{"allowed": true, "boxes": 1, "boxes_ready": 0, "products": {"22222222-0000-0000-0000-000000000001": {"full": 5, "half": 0, "empty": 3, "ready": true}}}', 'ready, and the box still has to load it');
select public.t_no('select public.teach_add(''22222222-0000-0000-0000-000000000001'', ''aaaaaaaa-0000-0000-0000-000000000001/profile.jpg'', ''full'')', '22023');
select public.t_no('select public.teach_add(''22222222-0000-0000-0000-000000000001'', public.t_path(99), ''full'')', '22023');       -- never uploaded
select public.t_no('select public.teach_add(''22222222-0000-0000-0000-000000000002'', public.t_path(9), ''full'')', '22023');       -- another customer's product
select public.t_no('select public.teach_add(''22222222-0000-0000-0000-000000000001'', public.t_path(n), ''half'') from generate_series(10, 50) n', '23514');
select public.admin_set_teaching('aaaaaaaa-0000-0000-0000-000000000001', true);
select public.t_as('a'); select public.t_ok((public.teach_overview() ->> 'allowed')::boolean and jsonb_array_length(public.teach_pictures('22222222-0000-0000-0000-000000000001')) = 8, 'now the owner can');
select public.t_no('select public.gateway_examples(''g-1'')', '42501');
select public.t_as('b'); select public.t_no('select public.teach_pictures(''22222222-0000-0000-0000-000000000001'')', '42501'); select public.t_ok(public.teach_overview('aaaaaaaa-0000-0000-0000-000000000001') = '{"allowed": false}', 'not for others');
reset role; select public.t_as('service');
select public.t_ok(public.gateway_config('g-1') ->> 'teach' = public.gateway_examples('g-1') ->> 'version' and public.gateway_config('g-1') ->> 'teach' <> 'none', 'the box hears about it');
select public.t_ok(jsonb_array_length(public.gateway_examples('g-1') #> '{products,0,pictures}') = 8, 'and gets the pictures');
-- the item the box gets is the one the sale rule understands
insert into public.cameras (id, owner_id, location_id, name, kind, gateway_id) values ('66666666-0000-0000-0000-000000000001', :A, :V1, 'Counter', 'rtsp', 'g-1');
select public.t_ok(public.ingest_camera_event('77777777-0000-0000-0000-000000000001', '66666666-0000-0000-0000-000000000001', 'placed', now(), 0.95, (public.gateway_examples('g-1') #>> '{products,0,item}')::uuid, 't1', 'full', 3500) ->> 'outcome' = 'confirmed_sale', 'a taught product becomes a sale');
select public.t_ok((select unit_price from public.sales where owner_id = :A) = 2, 'with its price');
create temp table before as select public.gateway_config('g-1') ->> 'teach' v; update public.camera_gateways set taught_version = (select v from before) where id = 'g-1';
grant select on before to authenticated; set local role authenticated; select public.t_as('a'); select public.t_ok(public.teach_overview() @> '{"boxes_ready": 1}', 'loaded');
select public.teach_remove((public.teach_pictures('22222222-0000-0000-0000-000000000001') #>> '{0,id}')::uuid); select public.t_ok(public.teach_overview() @> '{"boxes_ready": 0}', 'a change has to be loaded again');
reset role; update public.tenant_accounts set services = array_remove(services, 'recognition') where owner_id = :A; select public.t_as('service');
select public.t_ok(public.gateway_examples('g-1') -> 'products' = '[]', 'nothing without the service');
rollback;
select 'ALL TEACHING TESTS PASSED';
