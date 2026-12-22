-- Own emails: language, mail server, links, announcements (migration 0019). One transaction, rolled back.
begin;
create function public.t_ok(cond boolean, msg text) returns void language plpgsql as $$ begin if not coalesce(cond, false) then raise exception 'ASSERTION FAILED: %', msg; end if; end $$;
create function public.t_no(q text, state text) returns void language plpgsql as $$
begin
  begin execute q; exception when others then if sqlstate = state then return; end if; raise exception 'expected %, got % (%): %', state, sqlstate, sqlerrm, q; end;
  raise exception 'should have failed: %', q;
end $$;
do $$ begin if not exists (select 1 from information_schema.columns where table_schema='auth' and table_name='users' and column_name='email_confirmed_at') then alter table auth.users add column email_confirmed_at timestamptz; end if; end $$;
insert into auth.users (id, email, raw_app_meta_data, raw_user_meta_data, email_confirmed_at) values
  ('aaaaaaaa-0000-0000-0000-000000000001', 'a@x.com', '{}', '{"name":"Kafe"}', now()), ('aaaaaaaa-0000-0000-0000-000000000002', 'b@x.com', '{}', '{"name":"Bar"}', now()),
  ('aaaaaaaa-0000-0000-0000-000000000003', 'c@x.com', '{}', '{"name":"Not yet"}', null), ('aaaaaaaa-0000-0000-0000-000000000004', 'd@x.com', '{}', '{"name":"No news"}', now()),
  ('99999999-0000-0000-0000-000000000001', 's@x.com', '{"platform_role":"super_admin"}', null, now());
update public.tenant_accounts set status = 'active';
create function public.t_as(who text) returns void language sql as $$ select set_config('request.jwt.claims', case who when 'staff' then '{"sub":"99999999-0000-0000-0000-000000000001","role":"authenticated","app_metadata":{"platform_role":"super_admin"}}' else '{"sub":"aaaaaaaa-0000-0000-0000-000000000001","role":"authenticated"}' end, true) $$;
create function public.t_mail(p jsonb) returns text language sql as $$ select format('select public.admin_save_mail(%L)', '{"host":"smtp.gmail.com","port":465,"username":"me@gmail.com","from_email":"me@gmail.com","from_name":"Gastro Smart","password":"pw-1"}'::jsonb || p) $$;
create function public.t_ann(p jsonb) returns text language sql as $$ select format('select public.admin_create_announcement(%L, %L)', '11111111-0000-0000-0000-000000000001', '{"category":"news","main":"en","texts":{"en":{"title":"Hi","body":"Text"}}}'::jsonb || p) $$;
set local role authenticated; select public.t_as('a');
select public.t_no(q, '42501') from unnest(array['select public.admin_mail()', 'select public.admin_save_mail(''{}'')', 'select public.admin_announcements()', 'select public.admin_announcement_audience()', 'select public.admin_create_announcement(gen_random_uuid(), ''{}'')',
  'select public.admin_retry_announcement(gen_random_uuid())', 'select public.admin_set_mail_options(auth.uid(), ''sq'', true)', 'select public.mail_config()', 'select public.mail_person(auth.uid())', 'select public.mail_link_use('''', '''')',
  'select public.mail_link_create('''', auth.uid(), ''invite'', 1, false)', 'select public.announcement_claim(gen_random_uuid(), 1)', 'select * from public.mail_links', 'select * from public.announcements', 'select * from public.announcement_recipients']) q;
select public.t_as('staff');
select public.t_no(q, '42501') from unnest(array['select public.mail_config()', 'select * from public.mail_links']) q;
-- mail server
select public.t_no(public.t_mail(p), '22023') from unnest(array['{"host":"127.0.0.1"}','{"host":"localhost"}','{"host":"db.internal"}','{"host":"a b.com"}','{"port":0}','{"port":70000}','{"port":"x"}','{"security":"none"}','{"from_email":"x"}','{"from_name":"a\nb"}','{"username":""}','{"password":""}']::jsonb[]) p;
select public.admin_save_mail('{"host":"SMTP.gmail.com","port":465,"username":"me@gmail.com","from_email":"me@gmail.com","from_name":"Gastro Smart","password":"pw-1"}');
select public.t_ok((public.admin_mail() ->> 'has_password')::boolean and public.admin_mail() ->> 'host' = 'smtp.gmail.com' and public.admin_mail()::text not like '%pw-1%', 'the password never comes back');
select public.t_no(public.t_mail('{"host":"smtp.evil.com","password":""}'), '22023');      -- the stored password is not sent to another server
select public.admin_save_mail('{"host":"smtp.gmail.com","port":465,"username":"me@gmail.com","from_email":"me@gmail.com","from_name":"Gastro","password":""}');
select public.admin_save_mail('{"host":"smtp.gmail.com","port":2525,"username":"me@gmail.com","from_email":"me@gmail.com","from_name":"Gastro","password":""}');
select public.t_ok(public.admin_mail() ->> 'security' = 'starttls' and (public.admin_mail() ->> 'port')::int = 2525, 'any port');
-- language and audience
select public.t_no($$select public.admin_set_mail_options('aaaaaaaa-0000-0000-0000-000000000001', 'de', true)$$, '22023');
select public.admin_set_mail_options('aaaaaaaa-0000-0000-0000-000000000001', 'sq', true), public.admin_set_mail_options('aaaaaaaa-0000-0000-0000-000000000004', 'en', false), public.admin_set_mail_options('aaaaaaaa-0000-0000-0000-000000000002', 'en', true), public.admin_set_mail_options('aaaaaaaa-0000-0000-0000-000000000003', 'en', true);
select public.t_ok(public.admin_tenant('aaaaaaaa-0000-0000-0000-000000000001') ->> 'language' = 'sq' and (select count(*) from jsonb_array_elements(public.admin_tenants()) e where e ->> 'language' = 'sq') = 1, 'language is shown');
select public.t_ok(public.admin_announcement_audience() = '{"sq":1,"en":1}', 'without waiting, switched off and team accounts');
-- announcement
select public.t_no(public.t_ann(p), '22023') from unnest(array['{"category":"x"}','{"main":"de"}','{"texts":{}}','{"texts":{"en":{"title":"","body":"x"}}}','{"texts":{"en":{"title":"x","body":"x"},"xx":{"title":"x","body":"x"}}}','{"url":"javascript:alert(1)"}','{"image":"http://x.com/a.png"}','{"texts":{"en":{"title":"x","body":"x","button":"Go"}}}']::jsonb[]) p;
do $$ declare q text := public.t_ann('{}'); n int; begin execute q into n; perform public.t_ok(n = 2, 'two recipients'); execute q into n; perform public.t_ok(n = 2, 'pressed twice, created once'); end $$;
select public.t_ok(jsonb_array_length(public.admin_announcements()) = 1 and (public.admin_announcements() #>> '{0,waiting}')::int = 2, 'waiting');
reset role; set local role service_role;
do $$ declare a uuid := '11111111-0000-0000-0000-000000000001'; c jsonb; begin
  perform public.t_ok(public.mail_config() ->> 'password' = 'pw-1' and public.mail_config() ->> 'from_name' = 'Gastro', 'our functions get it');
  c := public.announcement_claim(a, 1); perform public.t_ok(jsonb_array_length(c -> 'people') = 1 and c #>> '{people,0,language}' = 'sq' and c #>> '{content,texts,en,title}' = 'Hi', 'first one');
  perform public.announcement_mark(a, (c #>> '{people,0,id}')::uuid, null);
  c := public.announcement_claim(a, 5); perform public.t_ok(jsonb_array_length(c -> 'people') = 1, 'nobody twice'); perform public.t_ok(public.announcement_left(a) = 1, 'one on its way');
  perform public.t_ok(public.announcement_claim(a, 5) -> 'people' = '[]', 'none left');
  reset role; update public.announcement_recipients set changed_at = now() - interval '5 minutes' where status = 'sending'; set local role service_role;
  perform public.t_ok(public.announcement_claim(a, 5) -> 'people' = '[]', 'an interrupted one is not sent again by itself'); perform public.t_ok(public.announcement_left(a) = 0, 'nothing left');
end $$;
-- links
do $$ declare u uuid := 'aaaaaaaa-0000-0000-0000-000000000001'; h text := repeat('a', 64); i int; begin
  perform public.mail_link_create(repeat('0', 64), u, 'invite', 10080, false); perform public.mail_link_create(h, u, 'invite', 10080, false);
  perform public.t_ok(public.mail_link_use(repeat('0', 64), 'invite') is null, 'a new invitation ends the old one');
  perform public.t_ok(public.mail_link_use(h, 'recovery') is null, 'wrong kind');
  perform public.t_ok(public.mail_link_use(h, 'invite') ->> 'email' = 'a@x.com' and public.mail_link_use(h, 'invite') is null, 'works once');
  perform public.mail_link_release(h); perform public.t_ok(public.mail_link_use(h, 'invite') is not null, 'given back');
  for i in 1..3 loop perform public.t_ok(public.mail_link_create(repeat(i::text, 64), u, 'recovery', 60, true), 'allowed'); end loop;
  perform public.t_ok(not public.mail_link_create(repeat('4', 64), u, 'recovery', 60, true), 'fourth in 15 minutes');
  reset role; update public.mail_links set expires_at = now() - interval '1 second' where token_hash = repeat('1', 64); set local role service_role;
  perform public.t_ok(public.mail_link_use(repeat('1', 64), 'recovery') is null, 'expired');
end $$;
reset role; set local role authenticated; select public.t_as('staff');
select public.t_ok(public.admin_announcements() #>> '{0,failed,0,error}' = 'interrupted' and (public.admin_announcements() #>> '{0,sent}')::int = 1, 'the failed one is listed');
select public.admin_retry_announcement('11111111-0000-0000-0000-000000000001'); select public.t_ok((public.admin_announcements() #>> '{0,waiting}')::int = 1, 'again');
select 'ALL EMAIL TESTS PASSED';
rollback;
