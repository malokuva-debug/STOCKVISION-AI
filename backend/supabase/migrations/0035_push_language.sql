-- The language of the notifications follows the last change of the language, in the app or on the web, on all devices of the owner. Safe to run twice.
create or replace function public.push_language(p_language text) returns void language plpgsql security definer set search_path = public, pg_temp as $$
declare o uuid := private.push_owner();
begin
  if p_language is null or p_language not in ('sq', 'en') then raise exception 'unknown language' using errcode = '22023'; end if;
  update public.push_devices set language = p_language where owner_id = o and language <> p_language;
end $$;
/* As before, but a device that is known keeps its language: opening the app is not a change. */
create or replace function public.push_subscribe(p_endpoint text, p_p256dh text, p_auth text, p_language text) returns void language plpgsql security definer set search_path = public, pg_temp as $$
declare o uuid := private.push_owner();
begin
  if p_endpoint is null or length(p_endpoint) > 1000 or p_endpoint !~ '^https://(fcm\.googleapis\.com|[a-z0-9-]+\.push\.apple\.com|updates\.push\.services\.mozilla\.com|[a-z0-9.-]+\.notify\.windows\.com)/[^[:space:]]+$'
    or coalesce(p_p256dh, '') !~ '^[A-Za-z0-9_-]{87}$' or coalesce(p_auth, '') !~ '^[A-Za-z0-9_-]{22}$' then raise exception 'invalid device' using errcode = '22023'; end if;
  insert into public.push_devices as d (owner_id, endpoint, p256dh, auth, language) values (o, p_endpoint, p_p256dh, p_auth, case when p_language = 'en' then 'en' else 'sq' end)
    on conflict (endpoint) do update set language = case when d.owner_id = excluded.owner_id then d.language else excluded.language end, owner_id = excluded.owner_id, p256dh = excluded.p256dh, auth = excluded.auth;
  delete from public.push_devices where owner_id = o and id in (select id from public.push_devices where owner_id = o order by created_at desc offset 20);
end $$;
revoke all on function public.push_language(text), public.push_subscribe(text, text, text, text) from public, anon; grant execute on function public.push_language(text), public.push_subscribe(text, text, text, text) to authenticated;
