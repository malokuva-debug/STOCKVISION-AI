-- The library of default products (migration 0028). One transaction, rolled back.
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
insert into public.products (id, owner_id, name) values (:P1, :A, 'Kafe  e vogël'), (:P2, :B, 'Homemade juice');
do $$ declare x uuid; begin
  if to_regclass('public.product_variants') is not null then insert into public.product_variants (id, owner_id, product_id, name) values ('33333333-0000-0000-0000-000000000001', 'aaaaaaaa-0000-0000-0000-000000000001', '22222222-0000-0000-0000-000000000001', 'Standard') returning id into x;
    insert into public.location_products (owner_id, location_id, product_id, variant_id, selling_price) values ('aaaaaaaa-0000-0000-0000-000000000001', '11111111-0000-0000-0000-000000000001', '22222222-0000-0000-0000-000000000001', x, 2);
  else insert into public.location_products (owner_id, location_id, product_id, selling_price) values ('aaaaaaaa-0000-0000-0000-000000000001', '11111111-0000-0000-0000-000000000001', '22222222-0000-0000-0000-000000000001', 2); end if; end $$;
insert into public.camera_gateways (id, owner_id, location_id, name, token_hash, last_seen_at) values ('g-1', :A, :V1, 'Main', 'x', now());
create function public.t_path(n int) returns text language sql as $$ select 'aaaaaaaa-0000-0000-0000-000000000001/products/22222222-0000-0000-0000-000000000001/44444444-0000-0000-0000-' || lpad(n::text, 12, '0') || '.jpg' $$;
insert into storage.objects (bucket_id, name) select 'reference-images', public.t_path(n) from generate_series(1, 60) n;


set local role authenticated; select public.t_as('a');
select public.t_no('select public.library_save(null, ''Macchiato'')', '42501');
select public.t_no('select * from public.library_products', '42501'); select public.t_no('select * from public.library_pictures', '42501');
select public.t_as('staff');
create temp table lib as select public.library_save(null, 'Macchiato', array['kafe e vogël ', '', 'macchiato']) id; 
insert into storage.objects (bucket_id, name) select 'reference-images', 'library/products/' || id || '/55555555-0000-0000-0000-' || lpad(n::text, 12, '0') || '.jpg' from lib, generate_series(1, 9) n;
insert into storage.objects (bucket_id, name) select 'reference-images', 'library/products/' || id || '.jpg' from lib;
select public.t_no('select public.library_save(null, ''KAFE E VOGËL'')', '23505');
select public.teach_add(id, 'library/products/' || id || '/55555555-0000-0000-0000-' || lpad(n::text, 12, '0') || '.jpg', case when n <= 5 then 'full' else 'empty' end) from lib, generate_series(1, 8) n;
select public.t_no('select public.teach_add(id, ''library/products/x.jpg'', ''full'') from lib', '22023');
select public.t_ok(jsonb_array_length(public.teach_pictures((select id from lib))) = 8, 'the library has its pictures');
select public.t_ok(public.library_list() #>> '{0,name}' = 'Macchiato' and public.library_list() @> '[{"ready": true, "full": 5, "used": 1}]', 'and a customer who called it otherwise already uses it');
select public.t_ok((public.teach_overview('aaaaaaaa-0000-0000-0000-000000000001') #>> '{products,22222222-0000-0000-0000-000000000001,ready}')::boolean, 'known without an own picture');
select public.t_as('a');
select public.t_ok(public.library_list() @> '[{"name": "Macchiato", "ready": true}]' and not public.library_list() @> '[{"full": 5}]', 'an owner can choose from it');
select public.t_ok((select count(*) from storage.objects where name like 'library/%') = 1, 'and sees how it looks, not the pictures for the cameras');
select public.t_no('select public.teach_pictures(id) from lib', '42501'); select public.t_no('select public.teach_add(id, ''x'', ''full'') from lib', '42501');
select public.teach_remove(id) from (select '00000000-0000-0000-0000-000000000000'::uuid id) x;
reset role; select public.t_as('service');
select public.t_ok(jsonb_array_length(public.gateway_examples('g-1') #> '{products,0,pictures}') = 8 and public.gateway_examples('g-1') #>> '{products,0,name}' = 'Kafe  e vogël', 'the box gets the library pictures under the name of the venue');
-- an own picture comes on top
set local role authenticated; select public.t_as('staff'); select public.teach_add('22222222-0000-0000-0000-000000000001', public.t_path(1), 'full'); reset role; select public.t_as('service');
select public.t_ok(jsonb_array_length(public.gateway_examples('g-1') #> '{products,0,pictures}') = 9, 'own pictures are added');
-- another name is another product; a new product of the customer is not in the library
update public.products set name = 'House coffee' where id = :P1; select public.t_ok((select library_id is not null from public.products where id = :P1), 'an own name keeps the pictures');
-- existing customers get it when the Super Admin says so: B as a new product without a price, A had it already under another name
select public.t_ok((select count(*) from public.products where owner_id = :B) = 1, 'nothing by itself');
set local role authenticated; select public.t_as('a'); select public.t_no('select public.admin_library_tenants()', '42501'); select public.t_no('select public.admin_import_library(array[''aaaaaaaa-0000-0000-0000-000000000001'']::uuid[])', '42501');
select public.t_as('staff'); select public.t_ok(public.admin_library_tenants() @> '{"ready": 1, "tenants": [{"email": "a@x", "venues": ["Cafe"], "have": 1, "missing": 0}, {"email": "b@x", "have": 0, "missing": 1, "deleted": 0}]}', 'who has it and who does not');
select public.t_ok(public.admin_import_library(array[:A, :B, :B]::uuid[]) = '{"tenants": 1, "products": 1}', 'only what is missing'); select public.t_ok(public.admin_import_library(array[:B]::uuid[]) = '{"tenants": 0, "products": 0}', 'and only once');
reset role; select public.t_as('service');
select public.t_ok((select count(*) from public.products where owner_id = :A) = 1, 'not twice'); select public.t_ok((select count(*) from public.products where owner_id = :B and name = 'Macchiato' and library_id is not null) = 1, 'imported');
set local role authenticated; select public.t_as('b');
select public.t_ok(public.owner_products(:V2) @> '[{"name": "Macchiato", "price": null}]', 'the owner sees it and only has to enter a price');
reset role; select public.t_as('service');
insert into public.camera_gateways (id, owner_id, location_id, name, token_hash, last_seen_at) values ('g-2', :B, :V2, 'Main', 'x', now());
select public.t_ok(public.gateway_examples('g-2') -> 'products' = '[]', 'without a price the camera does not look for it');
do $$ declare p uuid := (select id from public.products where owner_id = 'aaaaaaaa-0000-0000-0000-000000000002' and name = 'Macchiato'); begin
  if to_regclass('public.product_variants') is not null then perform private.save_product('11111111-0000-0000-0000-000000000002', 'Macchiato', 1.2, p);
  else insert into public.location_products (owner_id, location_id, product_id, selling_price) values ('aaaaaaaa-0000-0000-0000-000000000002', '11111111-0000-0000-0000-000000000002', p, 1.2); end if; end $$; select public.t_as('service'); select public.t_ok(jsonb_array_length(public.gateway_examples('g-2') #> '{products,0,pictures}') = 8, 'with a price it does');
update public.products set is_active = false where owner_id = :B and name = 'Macchiato'; insert into public.locations (owner_id, code, name) values (:B, 'B2', 'Second');
select public.t_ok((select count(*) from public.products where owner_id = :B and library_id is not null) = 1, 'deleted stays deleted, also with another venue');
set local role authenticated; select public.t_as('b'); select public.t_ok(public.sold_elsewhere(:V2) = '[]' and jsonb_array_length(public.sold_elsewhere((select id from public.locations where code = 'B2'))) = 1, 'the other venue sells it');
select public.t_as('a'); select public.t_no('select public.sold_elsewhere(''11111111-0000-0000-0000-000000000002'')', '42501'); reset role; select public.t_as('service');
set local role authenticated; select public.t_as('staff'); select public.t_ok(public.admin_library_tenants() @> '{"tenants": [{"email": "b@x", "have": 0, "deleted": 1, "missing": 0}]}', 'deleted there');
select public.t_ok(public.admin_import_library(array[:B]::uuid[]) ->> 'products' = '0' and public.admin_import_library(array[:B]::uuid[], true) ->> 'products' = '1', 'comes back only when asked for');
reset role; select public.t_as('service'); select public.t_ok((select count(*) from public.products where owner_id = :B and library_id is not null) = 1, 'the same product, not a second one');
-- a new customer starts with it
insert into auth.users (id, email, raw_app_meta_data) values ('aaaaaaaa-0000-0000-0000-000000000003', 'c@x', '{}'); update public.tenant_accounts set status = 'active' where true;
insert into public.locations (owner_id, code, name) values ('aaaaaaaa-0000-0000-0000-000000000003', 'C', 'New'); select public.t_ok((select array_agg(name) from public.products where owner_id = 'aaaaaaaa-0000-0000-0000-000000000003') = '{Macchiato}', 'a new customer starts with the library');
select public.t_ok((select library_id is null from public.products where id = :P2), 'an own product stays an own product');
-- only into one venue of a customer who has two
insert into public.locations (id, owner_id, code, name) values ('11111111-0000-0000-0000-0000000000c2', 'aaaaaaaa-0000-0000-0000-000000000003', 'C2', 'Second');
delete from public.products where owner_id = 'aaaaaaaa-0000-0000-0000-000000000003';
create temp table venue_new as select id from public.locations where name = 'New'; grant select on venue_new to authenticated;
set local role authenticated; select public.t_as('a'); select public.t_no('select public.admin_dataset_venues()', '42501'); select public.t_no('select public.admin_import_dataset(array[''11111111-0000-0000-0000-0000000000c2'']::uuid[])', '42501'); select public.t_no('select public.admin_own_products()', '42501');
select public.t_no('select public.hidden_products(''11111111-0000-0000-0000-0000000000c2'')', '42501'); select public.t_no('select * from public.venue_hidden_products', '42501');
select public.t_as('staff'); select public.t_ok(public.admin_import_dataset(array['11111111-0000-0000-0000-0000000000c2']::uuid[]) = '{"venues": 1, "products": 1}', 'one venue');
select public.t_ok(public.admin_dataset_venues() @> '{"tenants": [{"email": "c@x", "venues": [{"name": "Second", "have": 1, "missing": 0}, {"name": "New", "have": 0, "missing": 1}]}]}', 'the other one does not have it');
select public.t_ok(public.admin_products('11111111-0000-0000-0000-0000000000c2') @> '[{"name": "Macchiato"}]' and public.admin_products((select id from venue_new)) = '[]' and jsonb_array_length(public.hidden_products((select id from venue_new))) = 1, 'and does not list it');
select public.t_ok(public.admin_import_dataset(array[(select id from venue_new)]::uuid[]) = '{"venues": 1, "products": 1}', 'the other venue too'); select public.t_ok(public.admin_products((select id from venue_new)) @> '[{"name": "Macchiato"}]', 'later it does');
select public.t_ok(public.admin_import_dataset(array[(select id from venue_new)]::uuid[]) = '{"venues": 0, "products": 0}', 'still one product');
select public.t_ok(public.admin_own_products() @> '[{"name": "Homemade juice", "ready": false}]' and not public.admin_own_products() @> '[{"name": "Macchiato"}]', 'own drinks of the venues');
reset role; select public.t_as('service');
-- the dataset in the source code
select set_config('t.d', private.dataset_product('5a000000-0000-5000-8000-000000000001', 'Red Bull', array['Redbull'])::text, false);
select public.t_ok(current_setting('t.d')::jsonb = '{"id": "5a000000-0000-5000-8000-000000000001", "pictures": [], "photo": false}', 'new in the library');
select public.t_ok(private.dataset_pictures('5a000000-0000-5000-8000-000000000001', '[{"id": "5b000000-0000-5000-8000-000000000001", "state": "full"}, {"id": "5b000000-0000-5000-8000-000000000002", "state": "empty"}]') = '[]', 'pictures');
insert into public.library_pictures (id, library_id, storage_path, state) values ('5b000000-0000-4000-8000-000000000003', '5a000000-0000-5000-8000-000000000001', 'app', 'full');
select public.t_ok(private.dataset_pictures('5a000000-0000-5000-8000-000000000001', '[{"id": "5b000000-0000-5000-8000-000000000001", "state": "half"}]') = '["library/products/5a000000-0000-5000-8000-000000000001/5b000000-0000-5000-8000-000000000002.jpg"]', 'a deleted one goes');
select public.t_ok((select array_agg(state order by id) from public.library_pictures where library_id = '5a000000-0000-5000-8000-000000000001') = '{full,half}', 'one from the app stays');
select public.t_ok(private.dataset_product('5a000000-0000-5000-8000-000000000009', 'macchiato', '{}') ->> 'id' <> '5a000000-0000-5000-8000-000000000009', 'the same drink is not added twice');
update public.library_products set is_active = false where name = 'Red Bull'; select public.t_ok(private.dataset_product('5a000000-0000-5000-8000-000000000001', 'Red Bull', '{}') is null, 'removed stays removed');
delete from public.library_products where name = 'Red Bull';
set local role authenticated; select public.t_as('staff'); select public.library_remove(id) from lib;
select public.t_ok(public.library_list() = '[]', 'no longer to choose'); reset role; select public.t_as('service');
select public.t_ok(jsonb_array_length(public.gateway_examples('g-1') #> '{products,0,pictures}') = 9, 'but the venue that uses it keeps it');
rollback;
select 'ALL LIBRARY TESTS PASSED';
