-- The box at the venue (migration 0022). One transaction, rolled back.
begin;
create function public.t_ok(cond boolean, msg text) returns void language plpgsql as $$ begin if not coalesce(cond, false) then raise exception 'ASSERTION FAILED: %', msg; end if; end $$;
insert into auth.users (id, email, raw_app_meta_data) values ('aaaaaaaa-0000-0000-0000-000000000001', 'a@x', '{}'), ('99999999-0000-0000-0000-000000000001', 's@x', '{"platform_role":"super_admin"}');
update public.tenant_accounts set status = 'active' where true;
insert into public.locations (id, owner_id, code, name) values ('11111111-0000-0000-0000-000000000001', 'aaaaaaaa-0000-0000-0000-000000000001', 'A', 'Cafe');
select public.t_ok(to_regprocedure('public.admin_save_camera_link(uuid,text,text,uuid)') is null and to_regprocedure('public.admin_recorder()') is null and not exists (select 1 from public.camera_gateways where id = 'cloud-recorder'), 'the server on the internet is gone');
select set_config('request.jwt.claims', '{"sub":"99999999-0000-0000-0000-000000000001","role":"authenticated","app_metadata":{"platform_role":"super_admin"}}', true);
set local role authenticated;
-- the link first, the box later
select set_config('t.c', public.admin_save_camera('11111111-0000-0000-0000-000000000001', 'Counter', 'rtsp', null, 'rtsp://u:p@192.168.1.50:554/1')::text, true);
select set_config('t.g', public.admin_create_gateway('11111111-0000-0000-0000-000000000001', 'Main box')::text, true);
reset role; set local role service_role;
select public.t_ok(public.gateway_config(current_setting('t.g')::jsonb ->> 'id') #>> '{cameras,0,url}' = 'rtsp://u:p@192.168.1.50:554/1', 'the box gets the camera, also with an address of the venue');
select 'ALL VENUE BOX TESTS PASSED';
rollback;
