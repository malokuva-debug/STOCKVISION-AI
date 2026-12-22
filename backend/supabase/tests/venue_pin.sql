-- Venue PIN (migration 0015). One transaction, rolled back.
begin;
create function public.t_ok(cond boolean, msg text) returns void language plpgsql as $$
begin if not coalesce(cond, false) then raise exception 'ASSERTION FAILED: %', msg; end if; end $$;
create function public.t_as(who text, signed_in int default null) returns void language sql as $$
  select set_config('request.jwt.claims', jsonb_strip_nulls(jsonb_build_object('sub', who || '-0000-0000-0000-000000000001', 'role', 'authenticated',
    'amr', case when signed_in is not null then jsonb_build_array(jsonb_build_object('method', 'password', 'timestamp', extract(epoch from now())::bigint - signed_in)) end))::text, true) $$;
create function public.t_v(pin text) returns text language sql as $$ select public.verify_venue_pin('a1a1a1a1-0000-0000-0000-000000000001', pin) ->> 'status' $$;
create function public.t_s(pin text, cur text default null) returns text language sql as $$ select public.set_venue_pin('a1a1a1a1-0000-0000-0000-000000000001', pin, cur) ->> 'status' $$;
insert into auth.users (id) values ('aaaaaaaa-0000-0000-0000-000000000001'), ('bbbbbbbb-0000-0000-0000-000000000001');
insert into public.locations (id, owner_id, code, name) values ('a1a1a1a1-0000-0000-0000-000000000001', 'aaaaaaaa-0000-0000-0000-000000000001', '1', 'Cafe');
set local role authenticated;
select public.t_as('aaaaaaaa');
select public.t_ok(public.t_v('7391') = 'not_set', 'no PIN yet');
select public.t_ok(public.t_s('1111') = 'weak' and public.t_s('1234') = 'weak' and public.t_s('8765') = 'weak' and public.t_s('739') = 'weak' and public.t_s('73a1') = 'weak', 'easy PINs are refused');
select public.t_ok(public.t_s('7391') = 'ok', 'first PIN');
select public.t_ok((select count(*) from public.venues_with_pin()) = 1, 'listed');
select public.t_ok(public.t_v('7391') = 'ok' and public.t_v('7392') = 'wrong' and public.t_v(null) = 'wrong', 'right and wrong');
select public.t_ok(public.t_s('2580') = 'sign_in_again', 'cannot be replaced without the old PIN');
select public.t_ok(public.t_s('2580', '0000') = 'wrong', 'nor with a wrong one');
select public.t_ok(public.t_s('2580', '7391') = 'ok' and public.t_v('7391') = 'wrong' and public.t_v('2580') = 'ok', 'changed');
select public.t_v('0001'), public.t_v('0002'), public.t_v('0003'), public.t_v('0004');
select public.t_ok(public.t_v('0005') = 'locked', 'the fifth wrong PIN pauses');
select public.t_ok(public.t_v('2580') = 'locked' and public.t_s('7391', '2580') = 'locked', 'even the right PIN waits');
select public.t_as('aaaaaaaa', 3600);
select public.t_ok(public.t_s('7391') = 'sign_in_again', 'an old sign-in does not reset the PIN');
select public.t_as('aaaaaaaa', 60);
select public.t_ok(public.t_s('7391') = 'ok' and public.t_v('7391') = 'ok', 'a fresh sign-in does, and lifts the pause');
do $$ begin perform 1 from public.venue_pins; raise exception 'pin table is readable'; exception when insufficient_privilege then null; end $$;
select public.t_as('bbbbbbbb', 60);
do $$ begin perform public.t_v('7391'); raise exception 'other owner reached the PIN'; exception when no_data_found then null; end $$;
do $$ begin perform public.t_s('7391'); raise exception 'other owner set the PIN'; exception when no_data_found then null; end $$;
select public.t_ok((select count(*) from public.venues_with_pin()) = 0, 'other owners see nothing');
reset role;
select set_config('request.jwt.claims', '{"role":"service_role"}', true);
insert into public.activity_records (owner_id, location_id, product_name, classification, title, description, occurred_at)
  values ('aaaaaaaa-0000-0000-0000-000000000001', 'a1a1a1a1-0000-0000-0000-000000000001', 'Cappuccino — Standard', 'suspicious', 't', 'd', now());
select public.t_ok((select product_name from public.activity_records) = 'Cappuccino', 'simple products read by their name');
select 'ALL VENUE PIN TESTS PASSED';
rollback;
