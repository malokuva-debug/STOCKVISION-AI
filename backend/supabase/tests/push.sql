-- Notifications with the app closed (migration 0034). One transaction, rolled back.
begin;
create function public.t_fail(q text, state text) returns void language plpgsql as $$
begin
  begin execute q; exception when others then
    if sqlstate = state then return; end if; raise exception 'expected %, got % (%): %', state, sqlstate, sqlerrm, q; end;
  raise exception 'expected failure % but it succeeded: %', state, q;
end $$;
create function public.t_ok(cond boolean, msg text) returns void language plpgsql as $$
begin if not coalesce(cond, false) then raise exception 'ASSERTION FAILED: %', msg; end if; end $$;
create function public.t_n(q text) returns bigint language plpgsql as $$ declare n bigint; begin execute 'select count(*) from (' || q || ') s' into n; return n; end $$;
create function public.t_as(claims text) returns void language plpgsql as $$ begin perform set_config('request.jwt.claims', claims, true); end $$;
\set A '\'{"sub":"aaaaaaaa-0000-0000-0000-000000000001","role":"authenticated"}\''
\set B '\'{"sub":"bbbbbbbb-0000-0000-0000-000000000001","role":"authenticated"}\''
\set SVC '\'{"role":"service_role"}\''
\set KEY 'repeat(\'A\', 87), repeat(\'b\', 22), \'en\''
\set V1 '\'a1a1a1a1-0000-0000-0000-000000000001\''
insert into auth.users (id) values ('aaaaaaaa-0000-0000-0000-000000000001'), ('bbbbbbbb-0000-0000-0000-000000000001');
insert into public.owners (id, display_name) values ('aaaaaaaa-0000-0000-0000-000000000001', 'A'), ('bbbbbbbb-0000-0000-0000-000000000001', 'B') on conflict do nothing;
insert into public.locations (id, owner_id, code, name) values (:V1, 'aaaaaaaa-0000-0000-0000-000000000001', 'A1', 'Cafe');
set local role authenticated; select public.t_as(:A);
select public.t_fail(q, '42501') from unnest(array['select * from public.push_devices', 'select * from public.push_outbox', 'select public.push_claim()', 'select public.push_cameras()', 'select public.push_done(''{}'', ''{}'', ''{}'')', 'select private.push_wake()']) q;
select public.t_fail(format('select public.push_subscribe(%L, repeat(''A'', 87), repeat(''b'', 22), ''en'')', u), '22023') from unnest(array['https://evil.example/x', 'http://web.push.apple.com/x', 'https://web.push.apple.com.evil.example/x', 'https://evil@web.push.apple.com/x', 'https://127.0.0.1/x', 'https://web.push.apple.com/']) u;
select public.t_fail('select public.push_subscribe(''https://web.push.apple.com/1'', ''short'', repeat(''b'', 22), ''en'')', '22023'); select public.t_fail('select public.push_test()', 'P0002');
select public.push_subscribe('https://web.push.apple.com/1', :KEY); select public.push_subscribe('https://web.push.apple.com/1', :KEY); select public.push_test(); select public.t_fail('select public.push_test()', '54000');
reset role; select public.t_as(:SVC); select public.t_ok((select count(*) from public.push_devices) = 1, 'one device');
-- a suspicious one is told, a sale only when wanted, old ones never
insert into public.activity_records (owner_id, location_id, classification, title, product_name, occurred_at) values ('aaaaaaaa-0000-0000-0000-000000000001', :V1, 'suspicious', 'TEST', 'Cola', now()), ('aaaaaaaa-0000-0000-0000-000000000001', :V1, 'confirmed_sale', 'TEST', 'Cola', now()), ('aaaaaaaa-0000-0000-0000-000000000001', :V1, 'suspicious', 'OLD', 'Cola', now() - interval '3 hours');
create temp table job as select public.push_claim() j; select public.t_ok((select jsonb_array_length(j) = 2 and j @> '[{"kind": "test", "devices": [{"endpoint": "https://web.push.apple.com/1", "language": "en"}]}, {"kind": "activity", "title": "TEST", "product": "Cola", "venue": "Cafe", "classification": "suspicious"}]' from job), 'test and suspicious');
select public.t_ok(public.push_claim() = '[]', 'given out once'); update public.push_outbox set claimed_at = now() - interval '3 minutes' where true; select public.t_ok(jsonb_array_length(public.push_claim()) = 2, 'not confirmed: again');
select public.push_done((select array_agg(id) from public.push_outbox), (select array_agg(id) from public.push_devices), '{}'); select public.t_ok(not exists (select 1 from public.push_outbox) and (select last_sent_at is not null from public.push_devices), 'done');
insert into public.notification_prefs (owner_id, suspicious, confirmed_sale) values ('aaaaaaaa-0000-0000-0000-000000000001', false, true);
insert into public.activity_records (owner_id, location_id, classification, title) values ('aaaaaaaa-0000-0000-0000-000000000001', :V1, 'suspicious', 'x'), ('aaaaaaaa-0000-0000-0000-000000000001', :V1, 'confirmed_sale', 'y'); select public.t_ok(public.push_claim() @> '[{"title": "y"}]' and (select count(*) from public.push_outbox) = 1, 'as wanted');
update public.notification_prefs set muted_location_ids = array[:V1]::uuid[] where true; insert into public.activity_records (owner_id, location_id, classification, title) values ('aaaaaaaa-0000-0000-0000-000000000001', :V1, 'confirmed_sale', 'z'); select public.t_ok((select count(*) from public.push_outbox) = 1, 'muted venue');
-- a camera that went silent: once
update public.notification_prefs set muted_location_ids = '{}' where true; delete from public.push_outbox where true;
insert into public.cameras (owner_id, location_id, name, kind, protocol, connection_state, last_seen_at) values ('aaaaaaaa-0000-0000-0000-000000000001', :V1, 'Bar', 'rtsp', 'rtsp', 'online', now() - interval '6 minutes');
select public.push_cameras(); select public.push_cameras(); select public.t_ok((select jsonb_array_length(j) = 1 and j @> '[{"kind": "camera", "camera": "Bar", "venue": "Cafe"}]' from (select public.push_claim() j) x), 'camera once');
-- the language: the last change counts, on every device; opening the app changes nothing
set local role authenticated; select public.t_as(:A); select public.push_language('sq'); select public.push_subscribe('https://web.push.apple.com/1', :KEY); select public.t_fail('select public.push_language(''de'')', '22023'); reset role; select public.t_ok((select language from public.push_devices) = 'sq', 'follows the change');
set local role authenticated; select public.t_as(:B); select public.push_language('en'); reset role; select public.t_ok((select language from public.push_devices) = 'sq', 'not for others');
-- the same phone, another person: only the new one gets anything
set local role authenticated; select public.t_as(:B); select public.push_subscribe('https://web.push.apple.com/1', :KEY); reset role; select public.t_ok((select owner_id from public.push_devices) = 'bbbbbbbb-0000-0000-0000-000000000001', 'moved');
set local role authenticated; select public.t_as(:A); select public.push_unsubscribe('https://web.push.apple.com/1'); reset role; select public.t_ok((select count(*) from public.push_devices) = 1, 'not that of others');
set local role authenticated; select public.t_as(:B); select public.push_unsubscribe('https://web.push.apple.com/1'); reset role; select public.t_ok((select count(*) from public.push_devices) = 0, 'signed out');
rollback;
select 'PUSH TESTS PASSED';
