-- Supabase refuses "update" without "where" for app requests (safeupdate). Saving the mail server, the default AI rules and the prices
-- failed because of that. Also: any port for the mail server, with SSL/TLS or STARTTLS.

create or replace function public.admin_mail() returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
begin
  perform private.require_admin();
  return (select jsonb_build_object('host', coalesce(mail ->> 'host', ''), 'port', coalesce((mail ->> 'port')::int, 465), 'security', coalesce(mail ->> 'security', 'tls'), 'username', coalesce(mail ->> 'username', ''),
    'from_email', coalesce(mail ->> 'from_email', ''), 'from_name', coalesce(mail ->> 'from_name', 'Gastro Smart'),
    'has_password', exists (select 1 from vault.secrets where name = 'smtp-password')) from public.platform_settings);
end $$;
create or replace function public.admin_save_mail(p jsonb) returns void
language plpgsql security definer set search_path = public, pg_temp as $$
declare v_host text := lower(trim(coalesce(p ->> 'host', ''))); v_user text := trim(coalesce(p ->> 'username', '')); v_from text := lower(trim(coalesce(p ->> 'from_email', '')));
  v_name text := trim(coalesce(p ->> 'from_name', '')); v_port text := coalesce(p ->> 'port', ''); v_security text; v_pass text := coalesce(p ->> 'password', ''); v_old jsonb; v_secret uuid;
begin
  perform private.require_admin();
  -- a public host name (no address of an internal machine); always encrypted: from the first byte (tls) or before the sign-in (starttls)
  if length(v_host) > 253 or v_host !~ '^([a-z0-9]([a-z0-9-]*[a-z0-9])?[.])+[a-z]{2,}$' or v_host ~ '[.](local|internal|localhost)$' then raise exception 'invalid mail server' using errcode = '22023'; end if;
  if v_port !~ '^[0-9]{1,5}$' or v_port::int not between 1 and 65535 then raise exception 'invalid port' using errcode = '22023'; end if;
  v_security := coalesce(p ->> 'security', case when v_port in ('465', '2465') then 'tls' else 'starttls' end);
  if v_security not in ('tls', 'starttls') then raise exception 'invalid encryption' using errcode = '22023'; end if;
  if length(v_user) not between 1 and 200 or v_user ~ '[[:cntrl:]]' then raise exception 'invalid user name' using errcode = '22023'; end if;
  if length(v_from) > 200 or v_from !~ '^[^[:space:]@<>",;]+@[^[:space:]@<>",;]+[.][^[:space:]@<>",;]+$' then raise exception 'invalid sender address' using errcode = '22023'; end if;
  if length(v_name) not between 1 and 80 or v_name ~ '[[:cntrl:]]' then raise exception 'invalid sender name' using errcode = '22023'; end if;
  if length(v_pass) > 500 then raise exception 'invalid password' using errcode = '22023'; end if;
  select mail into v_old from public.platform_settings for update;
  select id into v_secret from vault.secrets where name = 'smtp-password';
  -- the stored password belongs to the stored server and user: it is never sent anywhere else
  if v_pass = '' and (v_secret is null or v_old ->> 'host' is distinct from v_host or v_old ->> 'username' is distinct from v_user) then raise exception 'password required' using errcode = '22023'; end if;
  if v_pass <> '' then
    if v_secret is null then perform vault.create_secret(v_pass, 'smtp-password'); else perform vault.update_secret(v_secret, v_pass); end if;
  end if;
  update public.platform_settings set mail = jsonb_build_object('host', v_host, 'port', v_port::int, 'security', v_security, 'username', v_user, 'from_email', v_from, 'from_name', v_name) where true;
  perform private.admin_log(null, 'mail_server.changed', jsonb_build_object('host', v_host, 'username', v_user));
end $$;

create or replace function public.admin_set_ai(p_owner uuid, p_ai jsonb) returns void
language plpgsql security definer set search_path = public, pg_temp as $$
declare k text; v numeric; c jsonb := '{}'; v_ok boolean;
begin
  perform private.require_admin();
  for k in select jsonb_object_keys(coalesce(p_ai, '{}')) loop
    v := (p_ai ->> k)::numeric;
    v_ok := v is not null and case k when 'sale_confidence' then v between 0.5 and 1 when 'review_confidence' then v between 0.1 and 1 when 'stable_ms' then v between 500 and 60000
      when 'repeat_limit' then v between 1 and 50 when 'repeat_hours' then v between 1 and 48 else false end;
    if not v_ok then raise exception 'invalid AI setting %', k using errcode = '22023'; end if;
    c := c || jsonb_build_object(k, case when k like '%confidence' then v else trunc(v) end);
  end loop;
  if (public.ai_settings(p_owner) || c ->> 'review_confidence')::numeric > (public.ai_settings(p_owner) || c ->> 'sale_confidence')::numeric then
    raise exception 'review confidence is above sale confidence' using errcode = '22023';
  end if;
  if p_owner is null then update public.platform_settings set ai = c where true;
  else update public.tenant_accounts set ai = c where owner_id = p_owner; if not found then raise exception 'tenant not found' using errcode = 'P0002'; end if; end if;
  perform private.admin_log(p_owner, 'ai.changed', c);
end $$;

create or replace function public.admin_set_billing(p jsonb) returns void
language plpgsql security definer set search_path = public, pg_temp as $$
declare b jsonb;
begin
  perform private.require_admin();
  b := private.billing() || p;
  if (select count(*) from jsonb_object_keys(b)) <> 7 or (b ->> 'base')::numeric not between 0 and 100000 or (b ->> 'camera')::numeric not between 0 and 100000 or (b ->> 'included')::int not between 0 and 50
    or (b ->> 'grace_days')::int not between 0 and 60 or (b ->> 'trial_days')::int not between 0 and 90 or b ->> 'currency' !~ '^[A-Z]{3}$' or length(b ->> 'contact') > 200 then
    raise exception 'invalid price settings' using errcode = '22023'; end if;
  update public.platform_settings set billing = b where true;
  perform private.admin_log(null, 'prices.changed', b);
end $$;
