-- Venue PIN: the owner app asks for it before opening or switching to a venue. It is checked here, never on the phone,
-- with a lockout after wrong attempts. It protects a phone that is already signed in; it does not replace the account login
-- or row level security. The shared worker PIN (location_pins) is a different thing.
create table if not exists public.venue_pins (
  location_id uuid primary key,
  owner_id uuid not null,
  pin_hash text not null,
  failures int not null default 0,
  locked_until timestamptz,
  updated_at timestamptz not null default now(),
  foreign key (location_id, owner_id) references public.locations(id, owner_id) on delete cascade
);
alter table public.venue_pins enable row level security;
revoke all on public.venue_pins from public, anon, authenticated;

create or replace function public.venues_with_pin() returns setof uuid
language sql stable security definer set search_path = public, pg_temp as $$
  select location_id from public.venue_pins where owner_id = public.auth_owner_id() $$;

-- Returns {"status": "ok" | "wrong" | "locked" | "not_set", "left": tries before a pause, "retry_after": seconds}.
-- A wrong PIN is a normal answer, not an exception: an exception would roll the failure counter back.
create or replace function public.verify_venue_pin(p_location uuid, p_pin text) returns jsonb
language plpgsql security definer set search_path = public, extensions, pg_temp as $$
declare v_owner uuid := public.auth_owner_id(); p public.venue_pins; v_wait interval;
begin
  if v_owner is null then raise exception 'owner access required' using errcode = '42501'; end if;
  select * into p from public.venue_pins where location_id = p_location and owner_id = v_owner for update;
  if p.location_id is null then
    if not exists (select 1 from public.locations where id = p_location and owner_id = v_owner) then raise exception 'venue not found' using errcode = 'P0002'; end if;
    return jsonb_build_object('status', 'not_set');
  end if;
  if p.locked_until > now() then
    return jsonb_build_object('status', 'locked', 'retry_after', ceil(extract(epoch from p.locked_until - now()))::int);
  end if;
  if p.pin_hash = crypt(coalesce(p_pin, ''), p.pin_hash) then
    update public.venue_pins set failures = 0, locked_until = null where location_id = p_location;
    return jsonb_build_object('status', 'ok');
  end if;
  p.failures := p.failures + 1;
  -- every 5th wrong PIN pauses: 1 minute, 15 minutes, then 1 hour each time
  if p.failures % 5 = 0 then v_wait := case p.failures when 5 then interval '1 minute' when 10 then interval '15 minutes' else interval '1 hour' end; end if;
  update public.venue_pins set failures = p.failures, locked_until = now() + v_wait where location_id = p_location;
  if v_wait is not null then
    insert into public.audit_log (owner_id, location_id, actor_type, actor_id, action, entity, entity_id)
    values (v_owner, p_location, 'owner', v_owner, 'venue.pin_locked', 'location', p_location::text);
    return jsonb_build_object('status', 'locked', 'retry_after', extract(epoch from v_wait)::int);
  end if;
  return jsonb_build_object('status', 'wrong', 'left', 5 - p.failures % 5);
end $$;

-- Sets the first PIN, or replaces it. Replacing needs the current PIN, or (forgotten PIN) an account sign-in in the last
-- 15 minutes. The sign-in time comes from the token's "amr" claim, which a token refresh does not renew.
-- Returns the same shape as verify_venue_pin, or {"status": "sign_in_again"}.
create or replace function public.set_venue_pin(p_location uuid, p_pin text, p_current text default null) returns jsonb
language plpgsql security definer set search_path = public, extensions, pg_temp as $$
declare v_owner uuid := public.auth_owner_id(); v_check jsonb; v_signed_in bigint;
begin
  if v_owner is null then raise exception 'owner access required' using errcode = '42501'; end if;
  if p_pin is null or p_pin !~ '^[0-9]{4}$' or p_pin ~ '^(.)\1{3}$' or strpos('0123456789', p_pin) > 0 or strpos('9876543210', p_pin) > 0 then
    return jsonb_build_object('status', 'weak');
  end if;
  if not exists (select 1 from public.locations where id = p_location and owner_id = v_owner) then raise exception 'venue not found' using errcode = 'P0002'; end if;
  if exists (select 1 from public.venue_pins where location_id = p_location) then
    if p_current is not null then
      v_check := public.verify_venue_pin(p_location, p_current);
      if v_check ->> 'status' <> 'ok' then return v_check; end if;
    else
      select max((a ->> 'timestamp')::bigint) into v_signed_in
      from jsonb_array_elements(case when jsonb_typeof(auth.jwt() -> 'amr') = 'array' then auth.jwt() -> 'amr' else '[]'::jsonb end) a
      where jsonb_typeof(a) = 'object';
      if coalesce(v_signed_in, 0) < extract(epoch from now()) - 900 then return jsonb_build_object('status', 'sign_in_again'); end if;
    end if;
  end if;
  insert into public.venue_pins (location_id, owner_id, pin_hash) values (p_location, v_owner, crypt(p_pin, gen_salt('bf', 10)))
  on conflict (location_id) do update set pin_hash = excluded.pin_hash, failures = 0, locked_until = null, updated_at = now();
  insert into public.audit_log (owner_id, location_id, actor_type, actor_id, action, entity, entity_id)
  values (v_owner, p_location, 'owner', v_owner, 'venue.pin_set', 'location', p_location::text);
  return jsonb_build_object('status', 'ok');
end $$;

revoke all on function public.venues_with_pin(), public.verify_venue_pin(uuid,text), public.set_venue_pin(uuid,text,text) from public, anon;
grant execute on function public.venues_with_pin(), public.verify_venue_pin(uuid,text), public.set_venue_pin(uuid,text,text) to authenticated;

-- The app now creates products with just a name and a price. The database still needs one variant per product, named
-- "Standard"; activities should read "Cappuccino", not "Cappuccino — Standard".
create or replace function private.plain_product_name() returns trigger
language plpgsql set search_path = public, pg_temp as $$
begin
  new.product_name := regexp_replace(new.product_name, ' — Standard$', '');
  return new;
end $$;
revoke all on function private.plain_product_name() from public, anon, authenticated;
drop trigger if exists plain_product_name on public.activity_records;
create trigger plain_product_name before insert on public.activity_records for each row execute function private.plain_product_name();
