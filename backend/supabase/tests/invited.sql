-- Invited customers and their setup (migration 0018). One transaction, rolled back.
begin;
update public.platform_settings set new_account_status = 'pending', billing = '{}';
create function public.t_ok(cond boolean, msg text) returns void language plpgsql as $$ begin if not coalesce(cond, false) then raise exception 'ASSERTION FAILED: %', msg; end if; end $$;
create function public.t_no(q text, state text) returns void language plpgsql as $$
begin
  begin execute q; exception when others then if sqlstate = state then return; end if; raise exception 'expected %, got % (%): %', state, sqlstate, sqlerrm, q; end;
  raise exception 'should have failed: %', q;
end $$;
insert into auth.users (id, email, raw_app_meta_data, raw_user_meta_data) values ('aaaaaaaa-0000-0000-0000-000000000001', 'a@x', '{}', '{"name":"Kafe Group","invited":true,"must_change_password":true}'), ('99999999-0000-0000-0000-000000000001', 's@x', '{"platform_role":"super_admin"}', null);
create function public.t_as(who text) returns void language sql as $$ select set_config('request.jwt.claims', case who when 'staff' then '{"sub":"99999999-0000-0000-0000-000000000001","role":"authenticated","app_metadata":{"platform_role":"super_admin"}}' else '{"sub":"aaaaaaaa-0000-0000-0000-000000000001","role":"authenticated"}' end, true) $$;
set local role authenticated; select public.t_as('a');
select public.t_ok(public.my_account() ->> 'status' = 'pending', 'an account nobody invited stays shut');
select public.t_no($$insert into public.locations (owner_id, code, name) values ('aaaaaaaa-0000-0000-0000-000000000001', '1', 'x')$$, '42501');
select public.t_no(q, '42501') from unnest(array[$$select public.admin_create_venue('aaaaaaaa-0000-0000-0000-000000000001','x','','UTC')$$, $$select public.admin_products(gen_random_uuid())$$, $$select public.admin_save_product(gen_random_uuid(),'x',1)$$, $$select public.admin_remove_product(gen_random_uuid())$$, $$select public.admin_finish_setup(gen_random_uuid())$$]) q;
reset role; update public.tenant_accounts set status = 'active', setup_done = false where owner_id = 'aaaaaaaa-0000-0000-0000-000000000001'; set local role authenticated;
select public.t_ok((public.my_account() ->> 'invited')::boolean and (public.my_account() ->> 'must_change_password')::boolean, 'creates a password first');
select public.t_as('staff');
select public.t_ok(t #>> '{0,name}' = 'Kafe Group' and not (t #>> '{0,setup_done}')::boolean and not (t #>> '{0,confirmed}')::boolean, 'waiting for the customer') from public.admin_tenants() t;
select public.t_no($$select public.admin_create_venue('aaaaaaaa-0000-0000-0000-000000000001','Cafe','','Mars/Base')$$, '22023');
select set_config('t.v', public.admin_create_venue('aaaaaaaa-0000-0000-0000-000000000001', ' Cafe ', 'Street 1', 'Europe/Belgrade')::text, true);
select public.admin_subscription(current_setting('t.v')::uuid, 'start');
do $$ declare p uuid; begin
  if to_regclass('public.product_variants') is null then return; end if;          -- the older base has no variants; the app does not use it
  p := public.admin_save_product(current_setting('t.v')::uuid, 'Espresso', 1.2);
  perform public.t_no(format('select public.admin_save_product(%L, %L, 2)', current_setting('t.v'), 'ESPRESSO'), '23505'); perform public.t_no(format('select public.admin_save_product(%L, %L, -1)', current_setting('t.v'), 'Tea'), '22023');
  perform public.admin_save_product(current_setting('t.v')::uuid, 'Espresso', 1.5, p);
  perform public.t_ok(public.admin_products(current_setting('t.v')::uuid) #>> '{0,price}' = '1.50' and jsonb_array_length(public.admin_products(current_setting('t.v')::uuid)) = 1, 'one product, new price');
  perform public.t_ok((public.admin_tenant('aaaaaaaa-0000-0000-0000-000000000001') #>> '{venues,0,products}')::int = 1, 'counted');
  perform public.t_as('a'); perform public.t_ok((select count(*) from public.location_products where selling_price = 1.5) = 1, 'the owner has it');
  perform public.t_as('staff'); perform public.admin_remove_product(p); perform public.t_ok(public.admin_products(current_setting('t.v')::uuid) = '[]', 'removed');
end $$;
select public.t_as('staff'); select public.admin_finish_setup('aaaaaaaa-0000-0000-0000-000000000001');
select public.t_ok((public.admin_tenants() #>> '{0,setup_done}')::boolean and public.admin_tenant('aaaaaaaa-0000-0000-0000-000000000001') #>> '{venues,0,state}' = 'active', 'ready');
select 'ALL INVITATION TESTS PASSED';
rollback;
