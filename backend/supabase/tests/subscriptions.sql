-- Subscriptions and late camera data (migration 0017). One transaction, rolled back. Time passes by moving the stored dates back.
begin;
update public.platform_settings set billing = '{}';
create function public.t_ok(cond boolean, msg text) returns void language plpgsql as $$ begin if not coalesce(cond, false) then raise exception 'ASSERTION FAILED: %', msg; end if; end $$;
create function public.t_no(q text, state text) returns void language plpgsql as $$
begin
  begin execute q; exception when others then if sqlstate = state then return; end if; raise exception 'expected %, got % (%): %', state, sqlstate, sqlerrm, q; end;
  raise exception 'should have failed: %', q;
end $$;
create function public.t_as(who text) returns void language sql as $$ select set_config('request.jwt.claims', case who
  when 'staff' then '{"sub":"99999999-0000-0000-0000-000000000001","role":"authenticated","app_metadata":{"platform_role":"super_admin"}}'
  when 'a' then '{"sub":"aaaaaaaa-0000-0000-0000-000000000001","role":"authenticated"}' when 'b' then '{"sub":"bbbbbbbb-0000-0000-0000-000000000001","role":"authenticated"}'
  when 'w' then '{"sub":"eeeeeeee-0000-0000-0000-000000000001","role":"authenticated","app_role":"employee","session_id":"5e550000-0000-4000-8000-000000000001","owner_id":"aaaaaaaa-0000-0000-0000-000000000001","location_id":"a1a1a1a1-0000-0000-0000-000000000001","employee_id":"eeeeeeee-0000-0000-0000-000000000001","permissions":["activities.view","camera.view"]}'
  else '{"role":"service_role"}' end, true) $$;
create function public.t_state() returns text language sql security definer as $$ select private.sub_state('a1a1a1a1-0000-0000-0000-000000000001') $$;
create function public.t_sub(a text, v int default null) returns jsonb language sql as $$ select public.admin_subscription('a1a1a1a1-0000-0000-0000-000000000001', a, v) $$;
create function public.t_pass(i interval) returns void language sql security definer as $$
  update public.venue_subscriptions set anchor = anchor - i; update public.subscription_payments set due_at = due_at - i, period_start = period_start - i, period_end = period_end - i; $$;
create function public.t_end() returns void language plpgsql security definer as $$ declare v timestamptz := now() - interval '1 hour' - interval '1 month'; begin
  while v + interval '1 month' < now() - interval '20 hours' loop v := v + interval '12 hours'; end loop;      -- short months
  update public.venue_subscriptions set anchor = v, months = 1 where location_id = 'a1a1a1a1-0000-0000-0000-000000000001'; end $$;
create function public.t_renew() returns int language sql security definer as $$ select private.renew_subscriptions() $$;
create function public.t_open() returns numeric language sql security definer as $$ select coalesce(sum(amount), 0) from public.subscription_payments where status = 'open' $$;
create function public.t_ids() returns setof bigint language sql security definer as $$ select id from public.subscription_payments where status = 'open' order by id $$;
create function public.t_pay() returns void language sql as $$ select public.admin_payment(id, 'paid') from public.t_ids() id $$;
insert into auth.users (id, email, raw_app_meta_data) values ('aaaaaaaa-0000-0000-0000-000000000001', 'a@x', '{}'), ('bbbbbbbb-0000-0000-0000-000000000001', 'b@x', '{}'), ('99999999-0000-0000-0000-000000000001', 's@x', '{"platform_role":"super_admin"}');
insert into public.locations (id, owner_id, code, name) values ('a1a1a1a1-0000-0000-0000-000000000001', 'aaaaaaaa-0000-0000-0000-000000000001', '1', 'Cafe'), ('a2a2a2a2-0000-0000-0000-000000000001', 'aaaaaaaa-0000-0000-0000-000000000001', '2', 'Second');
insert into public.employees (id, owner_id, location_id, display_name) values ('eeeeeeee-0000-0000-0000-000000000001', 'aaaaaaaa-0000-0000-0000-000000000001', 'a1a1a1a1-0000-0000-0000-000000000001', 'W');
insert into public.employee_sessions (id, employee_id, owner_id, location_id, expires_at) values ('5e550000-0000-4000-8000-000000000001', 'eeeeeeee-0000-0000-0000-000000000001', 'aaaaaaaa-0000-0000-0000-000000000001', 'a1a1a1a1-0000-0000-0000-000000000001', now() + interval '9 days');

-- nobody but the Super Admin
set local role authenticated; select public.t_as('a');
select public.t_no(q, '42501') from unnest(array['select public.admin_billing()', $$select public.t_sub('gift', 12)$$, $$select public.admin_payment(1, 'paid')$$, $$select public.admin_set_billing('{"base":0}')$$, 'select private.renew_subscriptions()',
  'select * from public.venue_subscriptions', 'select * from public.subscription_payments', $$select public.venue_allows('a1a1a1a1-0000-0000-0000-000000000001')$$, $$select public.gateway_ingest('x','[]','[]')$$]) q;

-- a new venue is closed until its subscription starts
select public.t_ok(public.t_state() = 'none' and (select count(*) from public.locations) = 2 and public.my_subscriptions() #>> '{venues,0,state}' = 'none', 'owner sees the venue and why it is closed');
select public.t_ok(public.verify_venue_pin('a1a1a1a1-0000-0000-0000-000000000001', '1') ->> 'status' = 'no_subscription', 'and cannot open it');
select public.t_no($$insert into public.cameras (owner_id, location_id, name, kind) values ('aaaaaaaa-0000-0000-0000-000000000001','a1a1a1a1-0000-0000-0000-000000000001','p','phone')$$, '42501');

-- 150 with one camera, works at once, cash within 7 days
select public.t_as('staff');
select public.t_ok(s ->> 'state' = 'active' and (s ->> 'monthly')::numeric = 150 and (s ->> 'open_amount')::numeric = 150 and (s ->> 'auto_renew')::boolean, 'started') from public.t_sub('start') s;
select public.t_no($$select public.t_sub('start')$$, '22023');
select public.t_as('a'); select public.t_ok(public.verify_venue_pin('a1a1a1a1-0000-0000-0000-000000000001', '1') ->> 'status' = 'not_set', 'open');
select public.t_ok((select count(*) from public.my_open_venues()) = 1, 'only this venue, the second one has its own subscription');
insert into public.cameras (owner_id, location_id, name, kind) values ('aaaaaaaa-0000-0000-0000-000000000001', 'a1a1a1a1-0000-0000-0000-000000000001', 'p', 'phone');
select public.t_as('w'); select public.t_ok((select count(*) from public.locations) = 1, 'employee works');
-- not paid: closes by itself after the grace days, opens the moment the cash is confirmed
select public.t_pass('6 days'); select public.t_ok(public.t_state() = 'active', 'day 6'); select public.t_pass('2 days'); select public.t_ok(public.t_state() = 'unpaid', 'day 8');
select public.t_ok((select count(*) from public.locations) = 0, 'employee is out');
select public.t_as('a'); select public.t_ok((select count(*) from public.cameras) = 0 and public.verify_venue_pin('a1a1a1a1-0000-0000-0000-000000000001', '1') ->> 'status' = 'no_subscription', 'owner is out');
select public.t_ok((public.my_subscriptions() #>> '{venues,0,open_amount}')::numeric = 150, 'and sees what is owed');
select public.t_as('staff'); select public.t_pay(); select public.t_ok(public.t_state() = 'active' and public.t_open() = 0, 'paid');

-- cameras: one included, the next costs 50 a month, this month only the rest
select public.admin_save_camera('a1a1a1a1-0000-0000-0000-000000000001', 'One', 'rtsp', null);
select public.t_no($$select public.admin_save_camera('a1a1a1a1-0000-0000-0000-000000000001', 'Two', 'rtsp', null)$$, '23514');
select public.t_ok((s ->> 'monthly')::numeric = 250 and (s ->> 'open_amount')::numeric between 65 and 80, 'three cameras: 250 a month, about 23 days of 100 now') from public.t_sub('cameras', 3) s;
select public.admin_save_camera('a1a1a1a1-0000-0000-0000-000000000001', 'Two', 'rtsp', null);
select public.t_no($$select public.t_sub('cameras', 1)$$, '22023');
select public.t_ok((s ->> 'monthly')::numeric = 200, 'one less from the next month, nothing back') from public.t_sub('cameras', 2) s;
select public.t_pay();

-- renews itself once, never twice, and a debt does not pile up
select public.t_end(); select public.t_ok(public.t_state() = 'active', 'the renewal may be up to a day late');
select public.t_ok(public.t_renew() = 1 and public.t_renew() = 0 and public.t_open() = 200, 'next month: 200');
select public.t_pass('70 days'); select public.t_ok(public.t_state() = 'unpaid' and public.t_renew() = 0 and public.t_open() = 200, 'still one month owed after 70 days');
select public.t_pay(); select public.t_ok(public.t_state() = 'active' and public.t_open() = 200, 'paying opens it and starts a new month today');
select public.t_pay();

-- on/off by hand, gifts, end without renewal
select public.t_sub('disable'); select public.t_ok(public.t_state() = 'disabled', 'off'); select public.t_sub('enable'); select public.t_ok(public.t_state() = 'active' and public.t_open() = 0, 'on again, nothing extra to pay');
select public.t_ok((s ->> 'until')::timestamptz > now() + interval '85 days' and (s ->> 'open_amount')::numeric = 0, 'two free months at the end') from public.t_sub('gift', 2) s;
select public.t_as('a'); select public.set_auto_renew('a1a1a1a1-0000-0000-0000-000000000001', false); select public.t_no($$select public.set_auto_renew('a2a2a2a2-0000-0000-0000-000000000001', true)$$, 'P0002');
select public.t_as('b'); select public.t_no($$select public.set_auto_renew('a1a1a1a1-0000-0000-0000-000000000001', true)$$, 'P0002'); select public.t_ok(public.my_subscriptions() -> 'venues' = '[]', 'other owners see nothing');
select public.t_pass('95 days'); select public.t_ok(public.t_renew() = 0 and public.t_state() = 'ended', 'ended');
select public.t_as('staff'); select public.t_ok(s ->> 'state' = 'active' and (s ->> 'open_amount')::numeric = 0, 'a gift opens an ended venue') from public.t_sub('gift', 1) s;
select public.t_ok(s ->> 'state' = 'active', 'a gift opens a venue that never had one') from public.admin_subscription('a2a2a2a2-0000-0000-0000-000000000001', 'gift', 1) s;
select public.admin_set_billing('{"base":120,"trial_days":14}'); select public.t_no($$select public.admin_set_billing('{"base":-1}')$$, '22023'); select public.t_no($$select public.admin_set_billing('{"x":1}')$$, '22023');
select public.t_ok((public.admin_billing() #>> '{settings,base}')::int = 120 and jsonb_array_length(public.admin_billing() -> 'venues') = 2, 'prices');
reset role;
insert into public.locations (id, owner_id, code, name) values ('b1b1b1b1-0000-0000-0000-000000000001', 'bbbbbbbb-0000-0000-0000-000000000001', '1', 'Trial');
select public.t_ok(private.sub_state('b1b1b1b1-0000-0000-0000-000000000001') = 'active' and (select private.sub_end(s) - now() from public.venue_subscriptions s where owner_id = 'bbbbbbbb-0000-0000-0000-000000000001') between interval '12 days' and interval '16 days', 'trial');

-- the camera box was offline for hours: everything arrives with its real time, once
insert into public.camera_gateways (id, owner_id, location_id, name, token_hash) values ('gw-1', 'aaaaaaaa-0000-0000-0000-000000000001', 'a1a1a1a1-0000-0000-0000-000000000001', 'Box', 'x');
update public.cameras set gateway_id = 'gw-1' where name = 'One';
select public.t_as('svc');
create temp table r as select public.gateway_ingest('gw-1', e, o) j from (select jsonb_build_array(
    jsonb_build_object('id', 'e0000000-0000-4000-8000-000000000002', 'camera_id', c.id, 'type', 'removed_unverified', 'at', now() - interval '5 hours', 'confidence', 0.9, 'track', 't2'),
    jsonb_build_object('id', 'e0000000-0000-4000-8000-000000000001', 'camera_id', c.id, 'type', 'removed_unverified', 'at', now() - interval '7 hours', 'confidence', 0.9, 'track', 't1'),
    jsonb_build_object('id', 'e0000000-0000-4000-8000-000000000003', 'camera_id', c.id, 'type', 'removed_unverified', 'at', now() - interval '49 hours', 'confidence', 0.9),
    jsonb_build_object('id', 'e0000000-0000-4000-8000-000000000004', 'camera_id', c.id, 'type', 'nonsense', 'at', now(), 'confidence', 0.9),
    jsonb_build_object('id', 'broken', 'camera_id', c.id, 'type', 'moved', 'at', now(), 'confidence', 'x'),
    jsonb_build_object('id', 'e0000000-0000-4000-8000-000000000005', 'camera_id', gen_random_uuid(), 'type', 'moved', 'at', now(), 'confidence', 0.9)) e,
  jsonb_build_array(jsonb_build_object('id', 'f0000000-0000-4000-8000-000000000001', 'kind', 'power', 'from', now() - interval '8 hours', 'to', now() - interval '7 hours'), '{"id":"x"}'::jsonb) o from public.cameras c where name = 'One') x;
select public.t_ok((select string_agg(x ->> 'outcome', ',') from r, jsonb_array_elements(j) x) = 'too_old,suspicious,suspicious,invalid,invalid,unknown_camera', (select string_agg(x ->> 'outcome', ',') from r, jsonb_array_elements(j) x));
select public.t_ok((select max(occurred_at) from public.activity_records) = now() - interval '5 hours', 'the time it happened, not the time it arrived');
select public.t_ok(public.gateway_ingest('gw-1', jsonb_build_array(jsonb_build_object('id', 'e0000000-0000-4000-8000-000000000001', 'camera_id', id, 'type', 'removed_unverified', 'at', now() - interval '7 hours', 'confidence', 0.9)), '[]') #>> '{0,outcome}' = 'duplicate', 'sent again: no double') from public.cameras where name = 'One';
select public.t_ok((select count(*) from public.gateway_outages) = 1, 'interruption kept');
select public.t_ok(public.gateway_sync('gw-1', '[]', '[]', jsonb_build_array(jsonb_build_object('camera_id', id, 'state', 'online'), '{"camera_id":"x","state":"online"}'::jsonb)) ? 'server_time', 'one call for everything') from public.cameras where name = 'One';
select public.gateway_sync('gw-1', '[]', '[]', jsonb_build_array(jsonb_build_object('camera_id', id, 'state', 'online'))) from public.cameras where name = 'One';
select public.t_ok((select public.camera_is_online(c) from public.cameras c where name = 'One') and (select count(*) from public.camera_connection_events) = 1, 'online, and one line of history for two reports');
select public.t_no($$select public.gateway_sync('gw-x', '[]', '[]', '[]')$$, 'P0002');
set local role authenticated; select public.t_as('a'); select public.t_ok((select count(*) from public.gateway_outages) = 1 and (select count(*) from public.activity_page()) = 2, 'owner sees both');
select public.t_as('b'); select public.t_ok((select count(*) from public.gateway_outages) = 0, 'others do not');
select public.t_as('staff'); select public.t_sub('disable');
reset role; select public.t_as('svc'); select public.t_ok(public.gateway_config('gw-1') -> 'cameras' = '[]', 'subscription off: cameras stop');
select 'ALL SUBSCRIPTION TESTS PASSED';
rollback;
