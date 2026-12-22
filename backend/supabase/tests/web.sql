-- The web version (migration 0023). One transaction, rolled back.
begin;
create function public.t_ok(cond boolean, msg text) returns void language plpgsql as $$ begin if not coalesce(cond, false) then raise exception 'ASSERTION FAILED: %', msg; end if; end $$;
create function public.t_no(q text, state text) returns void language plpgsql as $$
begin
  begin execute q; exception when others then if sqlstate = state then return; end if; raise exception 'expected %, got % (%): %', state, sqlstate, sqlerrm, q; end;
  raise exception 'should have failed: %', q;
end $$;
insert into auth.users (id, email, raw_app_meta_data) values ('aaaaaaaa-0000-0000-0000-000000000001', 'a@x', '{}'), ('aaaaaaaa-0000-0000-0000-000000000002', 'b@x', '{}'), ('99999999-0000-0000-0000-000000000001', 's@x', '{"platform_role":"super_admin"}');
update public.tenant_accounts set status = 'active' where true;
insert into public.locations (id, owner_id, code, name) values ('11111111-0000-0000-0000-000000000001', 'aaaaaaaa-0000-0000-0000-000000000001', 'A', 'Cafe'), ('11111111-0000-0000-0000-000000000002', 'aaaaaaaa-0000-0000-0000-000000000002', 'B', 'Bar');
create function public.t_as(who text) returns void language sql as $$ select set_config('request.jwt.claims', case who when 'staff' then '{"sub":"99999999-0000-0000-0000-000000000001","role":"authenticated","app_metadata":{"platform_role":"super_admin"}}'
  when 'employee' then '{"sub":"aaaaaaaa-0000-0000-0000-000000000001","role":"authenticated","app_role":"employee"}' else '{"sub":"aaaaaaaa-0000-0000-0000-000000000001","role":"authenticated"}' end, true) $$;
set local role authenticated; select public.t_as('a');
select public.t_no(q, '42501') from unnest(array['select public.admin_web_url()', 'select public.admin_set_web_url(''https://x.com'')', 'select public.web_url()', 'select public.owner_products(''11111111-0000-0000-0000-000000000002'')', 'select public.owner_save_product(''11111111-0000-0000-0000-000000000002'', ''x'', 1)', 'select private.save_product(''11111111-0000-0000-0000-000000000002'', ''x'', 1, null)']) q;
select public.t_ok(public.owner_products('11111111-0000-0000-0000-000000000001') = '[]', 'empty');
do $$ declare p uuid; v uuid := '11111111-0000-0000-0000-000000000001'; begin
  if to_regclass('public.product_variants') is null then return; end if;
  p := public.owner_save_product(v, 'Espresso', 1.2); perform public.t_no(format('select public.owner_save_product(%L, %L, 1)', v, 'espresso'), '23505');
  perform public.owner_save_product(v, 'Espresso', 1.5, p); perform public.t_ok(public.owner_products(v) #>> '{0,price}' = '1.50', 'price');
  perform public.t_as('employee'); perform public.t_no(format('select public.owner_save_product(%L, %L, 1)', v, 'Tea'), '42501'); perform public.t_as('a');
  perform public.owner_remove_product(v, p); perform public.t_ok(public.owner_products(v) = '[]', 'removed'); perform public.t_no(format('select public.owner_remove_product(%L, %L)', v, p), 'P0002');
end $$;
select public.t_as('staff');
select public.t_no(format('select public.admin_set_web_url(%L)', u), '22023') from unnest(array['http://x.com', 'https://x.com/a', 'https://x.com?a', 'javascript:alert(1)', 'https://localhost', 'https://u@x.com']) u;
select public.admin_set_web_url(' https://App.example.com/ '); select public.t_ok(public.admin_web_url() = 'https://app.example.com', 'saved');
reset role; update public.venue_subscriptions set enabled = false where location_id = '11111111-0000-0000-0000-000000000001'; set local role authenticated; select public.t_as('a');
select public.t_no('select public.owner_products(''11111111-0000-0000-0000-000000000001'')', '42501');
select 'ALL WEB TESTS PASSED';
rollback;
