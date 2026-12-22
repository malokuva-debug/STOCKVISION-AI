-- Cameras with only a link (migration 0021). One transaction, rolled back.
begin;
create function public.t_ok(cond boolean, msg text) returns void language plpgsql as $$ begin if not coalesce(cond, false) then raise exception 'ASSERTION FAILED: %', msg; end if; end $$;
create function public.t_no(q text, state text, msg text default null) returns void language plpgsql as $$
begin
  begin execute q; exception when others then if sqlstate = state and (msg is null or sqlerrm = msg) then return; end if; raise exception 'expected % %, got % (%): %', state, msg, sqlstate, sqlerrm, q; end;
  raise exception 'should have failed: %', q;
end $$;
insert into auth.users (id, email, raw_app_meta_data) values ('aaaaaaaa-0000-0000-0000-000000000001', 'a@x', '{}'), ('aaaaaaaa-0000-0000-0000-000000000002', 'b@x', '{}'), ('99999999-0000-0000-0000-000000000001', 's@x', '{"platform_role":"super_admin"}');
update public.tenant_accounts set status = 'active' where true;
insert into public.locations (id, owner_id, code, name) values ('11111111-0000-0000-0000-000000000001', 'aaaaaaaa-0000-0000-0000-000000000001', 'A', 'Cafe'), ('11111111-0000-0000-0000-000000000002', 'aaaaaaaa-0000-0000-0000-000000000002', 'B', 'Bar');
create function public.t_as(who text) returns void language sql as $$ select set_config('request.jwt.claims', case who when 'staff' then '{"sub":"99999999-0000-0000-0000-000000000001","role":"authenticated","app_metadata":{"platform_role":"super_admin"}}' when 'service' then '{"role":"service_role"}' else '{"sub":"aaaaaaaa-0000-0000-0000-000000000001","role":"authenticated"}' end, true) $$;
create function public.t_link(u text) returns text language sql as $$ select format('select public.admin_save_camera_link(%L, %L, %L)', '11111111-0000-0000-0000-000000000001', 'Counter', u) $$;
set local role authenticated; select public.t_as('a');
select public.t_no(public.t_link('rtsp://cam.example.com/1'), '42501'); select public.t_no('select public.admin_recorder()', '42501'); select public.t_no('select public.gateway_config(''cloud-recorder'')', '42501');
select public.t_as('staff');
select public.t_no(public.t_link(u), '22023', 'link is local') from unnest(array['rtsp://192.168.1.50:554/ch1','rtsp://user:p@ss@10.0.0.4/1','rtsp://cam/1','rtsps://localhost/1','rtsp://nas.local/1','https://172.20.1.1/x.m3u8','rtsp://user@169.254.169.254/','rtsp://100.100.1.1/','rtsp://[::1]/1','rtsp://2130706433/1','https://metadata.google.internal/']) u;
select public.t_no(public.t_link(u), '22023', 'link not supported') from unnest(array['http://cam.example.com/1','file:///etc/passwd','ftp://x.com/1','rtsp://x.com/a b','hello','concat:rtsp://x.com']) u;
select public.t_no(public.t_link(''), '22023', 'link missing');
select set_config('t.c', public.admin_save_camera_link('11111111-0000-0000-0000-000000000001', ' Counter ', ' RTSP://user:p@ss@cam.example.com:554/ch1 ')::text, true);
select public.admin_save_camera_link('11111111-0000-0000-0000-000000000002', 'Door', 'https://stream.example.com/live.m3u8');
select public.t_no(public.t_link('rtsp://88.1.2.3/2'), '23514');        -- one camera is paid for
select public.admin_save_camera_link('11111111-0000-0000-0000-000000000001', 'Bar', null, current_setting('t.c')::uuid);
select public.t_ok(public.admin_tenant('aaaaaaaa-0000-0000-0000-000000000001')::text not like '%cam.example%' and public.admin_tenant('aaaaaaaa-0000-0000-0000-000000000001') #>> '{venues,0,cameras,0,name}' = 'Bar', 'the link never comes back');
select public.t_ok(not (public.admin_recorder() ->> 'set_up')::boolean, 'no server yet');
reset role; set local role service_role; select public.t_as('service');
select public.t_ok(not public.gateway_auth('cloud-recorder', 'not set up') and not public.gateway_auth('cloud-recorder', ''), 'nobody signs in before the setup');
select public.t_ok(jsonb_array_length(public.gateway_config('cloud-recorder') -> 'cameras') = 2 and public.gateway_config('cloud-recorder') #>> '{cameras,0,url}' = 'rtsp://user:p@ss@cam.example.com:554/ch1', 'the recorder gets every camera');
select public.t_ok(jsonb_array_length(public.gateway_sync('cloud-recorder', '[]', '[{"id":"22222222-0000-0000-0000-000000000001","kind":"network","from":"2020-01-01","to":"2099-01-01"}]', jsonb_build_array(jsonb_build_object('camera_id', current_setting('t.c'), 'state', 'online'))) -> 'cameras') = 2, 'sync');
reset role; update public.venue_subscriptions set enabled = false where location_id = '11111111-0000-0000-0000-000000000002'; set local role service_role;
select public.t_ok(jsonb_array_length(public.gateway_config('cloud-recorder') -> 'cameras') = 1, 'a closed venue is not recorded');
reset role; set local role authenticated; select public.t_as('staff');
select public.t_ok((public.admin_tenant('aaaaaaaa-0000-0000-0000-000000000001') #>> '{venues,0,cameras,0,online}')::boolean, 'online');
select 'ALL CAMERA LINK TESTS PASSED';
rollback;
