-- One app, three shells. Super Admin = the people who run STOCKVISION GO: tenants, services, cameras, AI rules, password help.
-- Never sales. Owner (tenant) = the customer. Employee = invited with a code. Every admin function checks the caller itself.

create table if not exists public.platform_settings (
  id boolean primary key default true check (id),
  new_account_status text not null default 'active' check (new_account_status in ('active','pending')),
  ai jsonb not null default '{}'::jsonb
);
insert into public.platform_settings default values on conflict do nothing;

create table if not exists public.tenant_accounts (
  owner_id uuid primary key references public.owners(id) on delete cascade,
  status text not null default 'active' check (status in ('active','pending','suspended')),
  services text[] not null default array['cameras','recognition','recordings','workers']
    check (services <@ array['cameras','recognition','recordings','workers']),
  max_venues int not null default 14 check (max_venues between 1 and 100),
  ai jsonb not null default '{}'::jsonb,        -- overrides of platform_settings.ai
  note text not null default '',                -- internal, never shown to the tenant
  created_at timestamptz not null default now()
);
create table if not exists public.camera_gateways (
  id text primary key,
  owner_id uuid not null,
  location_id uuid not null,
  name text not null check (length(trim(name)) between 1 and 80),
  token_hash text not null,
  version text,
  last_seen_at timestamptz,
  created_at timestamptz not null default now(),
  foreign key (location_id, owner_id) references public.locations(id, owner_id) on delete cascade
);
create table if not exists public.platform_audit (
  id bigint generated always as identity primary key,
  admin_id uuid not null,
  owner_id uuid,
  action text not null,
  details jsonb not null default '{}'::jsonb,
  at timestamptz not null default now()
);
do $$ declare t text; begin
  foreach t in array array['platform_settings','tenant_accounts','camera_gateways','platform_audit'] loop
    execute format('alter table public.%I enable row level security', t);
    execute format('revoke all on public.%I from public, anon, authenticated', t);
  end loop;
end $$;

create or replace function private.new_tenant_account() returns trigger
language plpgsql security definer set search_path = public, pg_temp as $$
begin
  insert into public.tenant_accounts (owner_id, status) select new.id, new_account_status from public.platform_settings on conflict do nothing;
  return new;
end $$;
revoke all on function private.new_tenant_account() from public, anon, authenticated;
drop trigger if exists new_tenant_account on public.owners;
create trigger new_tenant_account after insert on public.owners for each row execute function private.new_tenant_account();
insert into public.tenant_accounts (owner_id) select id from public.owners on conflict do nothing;     -- existing customers keep everything

-- ===== enforcement: a suspended or pending tenant, its employees, its cameras: all closed on the server =====
create or replace function public.tenant_allows(p_owner uuid, p_service text default null) returns boolean
language sql stable security definer set search_path = public, pg_temp as $$
  select coalesce((select status = 'active' and (p_service is null or p_service = any (services)) from public.tenant_accounts where owner_id = p_owner), true) $$;
revoke all on function public.tenant_allows(uuid,text) from public, anon, authenticated;
grant execute on function public.tenant_allows(uuid,text) to service_role;

create or replace function public.is_employee_session() returns boolean
language sql stable security definer set search_path = public, pg_temp as $$
  select coalesce(auth.jwt()->>'app_role','') = 'employee'
    and exists (
      select 1 from public.employee_sessions s
      where s.id = nullif(auth.jwt()->>'session_id','')::uuid
        and s.location_id = nullif(auth.jwt()->>'location_id','')::uuid
        and s.owner_id = nullif(auth.jwt()->>'owner_id','')::uuid
        and s.expires_at > now() and s.revoked_at is null and public.tenant_allows(s.owner_id, 'workers'))
$$;
-- An employee token never counts as an owner, also when its session has ended.
create or replace function public.auth_owner_id() returns uuid
language sql stable security definer set search_path = public, pg_temp as $$
  select case when coalesce(auth.jwt()->>'app_role','') = 'employee' or public.is_platform_admin() or not public.tenant_allows(auth.uid()) then null else auth.uid() end $$;
revoke all on function public.auth_owner_id() from public, anon;
grant execute on function public.auth_owner_id() to authenticated, service_role;

drop policy if exists join_codes_owner_read on public.join_codes;
create policy join_codes_owner_read on public.join_codes for select to authenticated using (owner_id = public.auth_owner_id());
drop policy if exists join_redemptions_owner_read on public.join_code_redemptions;
create policy join_redemptions_owner_read on public.join_code_redemptions for select to authenticated using (owner_id = public.auth_owner_id());
drop policy if exists camera_connection_events_owner_read on public.camera_connection_events;
create policy camera_connection_events_owner_read on public.camera_connection_events for select to authenticated using (owner_id = public.auth_owner_id());

create or replace function private.enforce_location_limit() returns trigger
language plpgsql security definer set search_path = public, pg_temp as $$
declare v_max int;
begin
  perform 1 from public.owners where id = new.owner_id for update;
  if not found then raise exception 'owner does not exist'; end if;
  select max_venues into v_max from public.tenant_accounts where owner_id = new.owner_id;
  if (select count(*) from public.locations where owner_id = new.owner_id) >= coalesce(v_max, 14) then
    raise exception 'location limit reached (% per owner)', coalesce(v_max, 14) using errcode = 'check_violation';
  end if;
  return new;
end $$;

-- Venue cameras are set up by STOCKVISION GO. An owner can only add a phone.
create or replace function private.guard_camera_insert() returns trigger
language plpgsql security definer set search_path = public, pg_temp as $$
begin
  if coalesce(auth.role(), '') in ('authenticated', 'anon') and not public.is_platform_admin() then
    if new.kind <> 'phone' then raise exception 'venue cameras are set up by STOCKVISION GO' using errcode = '42501'; end if;
    new.gateway_id := null; new.credential_ref := null; new.status := 'unknown'; new.connection_state := 'unconfigured';
    new.last_seen_at := null; new.last_health_check_at := null; new.last_error_code := null; new.gateway_version := null;
  end if;
  return new;
end $$;
-- Same rule as before for changes; the Super Admin functions below are the one exception.
create or replace function private.protect_camera_gateway_fields() returns trigger
language plpgsql security definer set search_path = public, pg_temp as $$
begin
  if coalesce(auth.role(), '') <> 'service_role' and not public.is_platform_admin() and (
    new.gateway_id is distinct from old.gateway_id or new.credential_ref is distinct from old.credential_ref
    or new.status is distinct from old.status or new.connection_state is distinct from old.connection_state
    or new.last_seen_at is distinct from old.last_seen_at or new.last_health_check_at is distinct from old.last_health_check_at
    or new.last_error_code is distinct from old.last_error_code or new.gateway_version is distinct from old.gateway_version
    or new.kind is distinct from old.kind
  ) then raise exception 'camera gateway fields are server-managed' using errcode = '42501'; end if;
  return new;
end $$;

-- ===== AI rules: defaults < platform < tenant =====
create or replace function public.ai_settings(p_owner uuid default null) returns jsonb
language sql stable security definer set search_path = public, pg_temp as $$
  select '{"sale_confidence":0.90,"review_confidence":0.50,"stable_ms":3000,"repeat_limit":3,"repeat_hours":24}'::jsonb
    || (select ai from public.platform_settings) || coalesce((select ai from public.tenant_accounts where owner_id = p_owner), '{}'::jsonb) $$;
revoke all on function public.ai_settings(uuid) from public, anon, authenticated;
grant execute on function public.ai_settings(uuid) to service_role;

create or replace function public.ingest_camera_event(
  p_event uuid, p_camera uuid, p_type text, p_occurred timestamptz, p_confidence real,
  p_item uuid default null, p_track text default null, p_fill text default 'unknown', p_stable_ms int default 0)
returns jsonb language plpgsql security definer set search_path = public, pg_temp as $$
declare
  c public.cameras; v_product uuid; v_variant uuid; v_name text; v_price numeric; v_has_variants boolean := to_regclass('public.product_variants') is not null;
  v_kind text; v_class text := 'suspicious'; v_pattern text; v_dedupe text; v_title text; v_desc text;
  v_prior uuid[] := '{}'; v_red uuid; v_since timestamptz; v_n int; v_ai jsonb; v_window interval;
begin
  if coalesce(auth.role(), '') <> 'service_role' then raise exception 'trusted ingestion only' using errcode = '42501'; end if;
  if p_type not in ('placed','picked_up','moved','returned','removed_unverified','unknown_product') then raise exception 'invalid event type' using errcode = '22023'; end if;
  select * into c from public.cameras where id = p_camera and is_active;
  if c.id is null then raise exception 'unknown camera' using errcode = 'P0002'; end if;
  if exists (select 1 from public.activity_records where source_event_id = p_event) then
    return jsonb_build_object('outcome', 'duplicate', 'activity_id', p_event);
  end if;
  if not public.tenant_allows(c.owner_id, 'recognition') then return jsonb_build_object('outcome', 'service_off'); end if;
  v_ai := public.ai_settings(c.owner_id); v_window := make_interval(hours => (v_ai ->> 'repeat_hours')::int);
  if not public.recognition_active(c.location_id, c.id, p_occurred) then return jsonb_build_object('outcome', 'outside_schedule'); end if;

  -- resolve the item inside this owner's catalogue only
  if p_item is not null and v_has_variants then
    execute 'select v.product_id, v.id, p.name || '' — '' || v.name, lp.selling_price from public.product_variants v
             join public.products p on p.id = v.product_id
             left join public.location_products lp on lp.variant_id = v.id and lp.location_id = $3
             where v.id = $1 and v.owner_id = $2' into v_product, v_variant, v_name, v_price using p_item, c.owner_id, c.location_id;
  elsif p_item is not null then
    select p.id, p.name, lp.selling_price into v_product, v_name, v_price from public.products p
      left join public.location_products lp on lp.product_id = p.id and lp.location_id = c.location_id
      where p.id = p_item and p.owner_id = c.owner_id;
  end if;

  if p_type = 'placed' then
    if p_fill <> 'full' then return jsonb_build_object('outcome', 'no_activity'); end if;
    if v_product is not null and p_confidence >= (v_ai ->> 'sale_confidence')::real and p_stable_ms >= (v_ai ->> 'stable_ms')::int and nullif(p_track, '') is not null then v_kind := 'confirmed_sale';
    elsif v_product is not null and p_confidence >= (v_ai ->> 'sale_confidence')::real and p_stable_ms < (v_ai ->> 'stable_ms')::int then return jsonb_build_object('outcome', 'not_yet_stable');
    elsif p_confidence >= (v_ai ->> 'review_confidence')::real then v_kind := 'needs_review';
    end if;
  elsif p_type = 'removed_unverified' then v_kind := 'disappeared';
  elsif p_type = 'unknown_product' then v_kind := 'needs_review';
  elsif p_type = 'picked_up' and p_fill = 'full' then
    if not exists (select 1 from public.sales s where s.location_id = c.location_id and s.product_id is not distinct from v_product
                   and s.occurred_at between p_occurred - interval '10 minutes' and p_occurred + interval '2 minutes') then v_kind := 'left_without_sale'; end if;
  end if;
  if v_kind is null then return jsonb_build_object('outcome', 'no_activity'); end if;

  v_dedupe := case when nullif(p_track, '') is not null then v_kind || ':' || p_track end;
  if v_kind = 'confirmed_sale' then
    v_class := 'confirmed_sale'; v_title := 'Confirmed Sale';
    v_desc := 'The order was on the counter, complete, identified and stable.';
  elsif v_kind = 'needs_review' then
    v_title := 'Detection Needs Review'; v_desc := 'The system could not identify this item with enough confidence.';
  else
    v_title := 'Suspicious Activity — Requires Review';
    v_desc := case v_kind when 'disappeared' then 'An item disappeared from view in a way normal movement does not explain.'
                          else 'A complete order left the counter and no matching sale was recorded.' end;
    v_pattern := c.id || '|' || v_kind;
    perform pg_advisory_xact_lock(hashtext(v_pattern));                     -- two events at once cannot both become the 4th
    if v_dedupe is not null and exists (select 1 from public.activity_records where camera_id = c.id and dedupe_key = v_dedupe) then
      return jsonb_build_object('outcome', 'duplicate');
    end if;
    select id into v_red from public.activity_records where pattern_key = v_pattern and classification = 'action_required'
      and resolution_status <> 'resolved' and occurred_at > now() - interval '48 hours' order by occurred_at desc limit 1;
    if v_red is null then
      -- incidents an owner already dealt with in a resolved escalation do not count again
      select greatest(p_occurred - v_window, max(occurred_at)) into v_since from public.activity_records
        where pattern_key = v_pattern and classification = 'action_required' and resolution_status = 'resolved';
      select coalesce(array_agg(id), '{}') into v_prior from public.activity_records
        where pattern_key = v_pattern and occurred_at > coalesce(v_since, p_occurred - v_window) and occurred_at <= p_occurred + interval '1 minute';
      if cardinality(v_prior) >= (v_ai ->> 'repeat_limit')::int then
        v_class := 'action_required'; v_title := 'Action Required';
        v_desc := v_desc || ' The same behaviour was detected ' || (cardinality(v_prior) + 1) || ' times on this camera within ' || (v_ai ->> 'repeat_hours') || ' hours. Please review the evidence.';
      end if;
    end if;
  end if;

  insert into public.activity_records (id, source_event_id, owner_id, location_id, camera_id, camera_name, product_name, classification, kind,
      pattern_key, dedupe_key, fill_state, title, description, occurred_at, confidence, parent_activity_id, resolution_status, resolved_at)
  values (p_event, p_event, c.owner_id, c.location_id, c.id, c.name, v_name, v_class, v_kind, v_pattern, v_dedupe, p_fill, v_title, v_desc,
      p_occurred, p_confidence, v_red, case when v_kind = 'confirmed_sale' then 'resolved' else 'open' end, case when v_kind = 'confirmed_sale' then now() end)
  on conflict do nothing;
  get diagnostics v_n = row_count;
  if v_n = 0 then return jsonb_build_object('outcome', 'duplicate'); end if;
  if v_class = 'action_required' then update public.activity_records set parent_activity_id = p_event where id = any (v_prior); end if;

  if v_kind = 'confirmed_sale' then
    if v_has_variants then
      execute 'insert into public.sales (owner_id, location_id, product_id, variant_id, quantity, unit_price, source, activity_id, occurred_at)
               values ($1,$2,$3,$4,1,$5,''camera'',$6,$7)' using c.owner_id, c.location_id, v_product, v_variant, v_price, p_event, p_occurred;
      execute 'insert into public.inventory_events (id, owner_id, location_id, product_id, variant_id, event_type, quantity, occurred_at, camera_id, track_id, ai_confidence, verification_status, activity_id)
               values (gen_random_uuid(),$1,$2,$3,$4,''sold'',1,$5,$6,$7,$8,''confirmed'',$9)' using c.owner_id, c.location_id, v_product, v_variant, p_occurred, c.id, p_track, p_confidence, p_event;
    else
      insert into public.sales (owner_id, location_id, product_id, quantity, unit_price, source, activity_id, occurred_at)
      values (c.owner_id, c.location_id, v_product, 1, v_price, 'camera', p_event, p_occurred);
      insert into public.inventory_events (id, owner_id, location_id, product_id, event_type, quantity, occurred_at, camera_id, track_id, ai_confidence, verification_status, activity_id)
      values (gen_random_uuid(), c.owner_id, c.location_id, v_product, 'sold', 1, p_occurred, c.id, p_track, p_confidence, 'confirmed', p_event);
    end if;
  end if;
  return jsonb_build_object('outcome', v_class, 'activity_id', p_event);
end $$;
revoke all on function public.ingest_camera_event(uuid,uuid,text,timestamptz,real,uuid,text,text,int) from public, anon, authenticated;
grant execute on function public.ingest_camera_event(uuid,uuid,text,timestamptz,real,uuid,text,text,int) to service_role;

-- ===== who am I (decides which shell the app shows; the server never relies on what the app decides) =====
create or replace function public.my_account() returns jsonb
language sql stable security definer set search_path = public, pg_temp as $$
  select case
    when auth.uid() is null or coalesce(auth.jwt()->>'app_role','') = 'employee' then null
    when public.is_platform_admin() then jsonb_build_object('role', 'super_admin', 'status', 'active', 'services', '[]'::jsonb, 'must_change_password', m.must)
    else jsonb_build_object('role', 'owner', 'status', coalesce(t.status, 'active'), 'services', coalesce(to_jsonb(t.services), '["cameras","recognition","recordings","workers"]'), 'must_change_password', m.must) end
  from (select coalesce((select raw_user_meta_data ->> 'must_change_password' = 'true' from auth.users where id = auth.uid()), false) must) m
  left join public.tenant_accounts t on t.owner_id = auth.uid() $$;

-- ===== Super Admin =====
create or replace function private.require_admin() returns uuid
language plpgsql stable security definer set search_path = public, pg_temp as $$
begin
  if auth.uid() is null or not public.is_platform_admin() then raise exception 'Forbidden' using errcode = '42501'; end if;
  return auth.uid();
end $$;
create or replace function private.admin_log(p_owner uuid, p_action text, p_details jsonb default '{}') returns void
language sql security definer set search_path = public, pg_temp as $$
  insert into public.platform_audit (admin_id, owner_id, action, details) values (auth.uid(), p_owner, p_action, p_details) $$;
create or replace function private.gateway_online(g public.camera_gateways) returns boolean
language sql stable set search_path = public, pg_temp as $$ select coalesce(g.last_seen_at > now() - interval '3 minutes', false) $$;
revoke all on function private.require_admin(), private.admin_log(uuid,text,jsonb), private.gateway_online(public.camera_gateways) from public, anon, authenticated;

create or replace function public.admin_tenants() returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
begin
  perform private.require_admin();
  return coalesce((select jsonb_agg(jsonb_build_object('id', o.id, 'name', o.display_name, 'email', u.email, 'status', t.status, 'services', t.services,
      'created_at', t.created_at, 'last_sign_in_at', to_jsonb(u) ->> 'last_sign_in_at',
      'venues', (select count(*) from public.locations l where l.owner_id = o.id),
      'workers', (select count(*) from public.employees e where e.owner_id = o.id and e.is_active),
      'cameras_total', (select count(*) from public.cameras c where c.owner_id = o.id and c.is_active and c.kind <> 'phone'),
      'cameras_online', (select count(*) from public.cameras c where c.owner_id = o.id and c.kind <> 'phone' and public.camera_is_online(c)),
      'open_risks', (select count(*) from public.activity_records a where a.owner_id = o.id and a.classification <> 'confirmed_sale'
        and a.resolution_status <> 'resolved' and a.occurred_at > now() - interval '48 hours'))
      order by (t.status = 'pending') desc, lower(o.display_name), o.id)
    from public.owners o join public.tenant_accounts t on t.owner_id = o.id join auth.users u on u.id = o.id
    where coalesce(u.raw_app_meta_data ->> 'platform_role', '') <> 'super_admin'), '[]'::jsonb);
end $$;

create or replace function public.admin_tenant(p_owner uuid) returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare v jsonb;
begin
  perform private.require_admin();
  select jsonb_build_object('id', o.id, 'name', o.display_name, 'email', u.email, 'status', t.status, 'services', t.services, 'max_venues', t.max_venues,
    'note', t.note, 'ai', public.ai_settings(o.id), 'ai_custom', t.ai <> '{}'::jsonb,
    'venues', (select coalesce(jsonb_agg(jsonb_build_object('id', l.id, 'name', l.name, 'address', l.address, 'is_active', l.is_active,
      'has_pin', exists (select 1 from public.venue_pins p where p.location_id = l.id),
      'gateways', (select coalesce(jsonb_agg(jsonb_build_object('id', g.id, 'name', g.name, 'online', private.gateway_online(g), 'last_seen_at', g.last_seen_at, 'version', g.version) order by g.created_at), '[]')
        from public.camera_gateways g where g.location_id = l.id),
      'cameras', (select coalesce(jsonb_agg(jsonb_build_object('id', c.id, 'name', c.name, 'kind', c.kind, 'gateway_id', c.gateway_id, 'has_address', c.credential_ref like 'vault:%',
        'online', public.camera_is_online(c), 'state', c.connection_state, 'last_error', c.last_error_code, 'last_seen_at', c.last_seen_at) order by c.created_at), '[]')
        from public.cameras c where c.location_id = l.id and c.is_active and c.kind <> 'phone')) order by l.created_at), '[]') from public.locations l where l.owner_id = o.id),
    'workers', (select coalesce(jsonb_agg(jsonb_build_object('id', e.id, 'name', e.display_name, 'venue', l.name, 'active', e.is_active) order by e.created_at), '[]')
      from public.employees e join public.locations l on l.id = e.location_id where e.owner_id = o.id)) into v
  from public.owners o join public.tenant_accounts t on t.owner_id = o.id join auth.users u on u.id = o.id where o.id = p_owner;
  if v is null then raise exception 'tenant not found' using errcode = 'P0002'; end if;
  return v;
end $$;

create or replace function public.admin_set_tenant(p_owner uuid, p_status text, p_services text[], p_max_venues int, p_note text) returns void
language plpgsql security definer set search_path = public, pg_temp as $$
begin
  perform private.require_admin();
  update public.tenant_accounts set status = p_status, services = p_services, max_venues = p_max_venues, note = left(coalesce(p_note, ''), 2000) where owner_id = p_owner;
  if not found then raise exception 'tenant not found' using errcode = 'P0002'; end if;
  perform private.admin_log(p_owner, 'tenant.changed', jsonb_build_object('status', p_status, 'services', p_services, 'max_venues', p_max_venues));
end $$;

-- p_owner null = the platform default. p_ai null = back to the default.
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
  if p_owner is null then update public.platform_settings set ai = c;
  else update public.tenant_accounts set ai = c where owner_id = p_owner; if not found then raise exception 'tenant not found' using errcode = 'P0002'; end if; end if;
  perform private.admin_log(p_owner, 'ai.changed', c);
end $$;

create or replace function public.admin_set_new_accounts(p_status text) returns void
language plpgsql security definer set search_path = public, pg_temp as $$
begin
  perform private.require_admin();
  update public.platform_settings set new_account_status = p_status;
  perform private.admin_log(null, 'new_accounts.changed', jsonb_build_object('status', p_status));
end $$;

-- The token is shown once and stored only as a hash.
create or replace function public.admin_create_gateway(p_location uuid, p_name text) returns jsonb
language plpgsql security definer set search_path = public, extensions, pg_temp as $$
declare l public.locations; v_id text := 'gw-' || encode(gen_random_bytes(5), 'hex'); v_token text := encode(gen_random_bytes(32), 'hex');
begin
  perform private.require_admin();
  select * into l from public.locations where id = p_location;
  if l.id is null then raise exception 'venue not found' using errcode = 'P0002'; end if;
  insert into public.camera_gateways (id, owner_id, location_id, name, token_hash) values (v_id, l.owner_id, l.id, trim(p_name), encode(digest(v_token, 'sha256'), 'hex'));
  update public.cameras set gateway_id = v_id where location_id = l.id and is_active and kind <> 'phone' and gateway_id is null;
  perform private.admin_log(l.owner_id, 'gateway.created', jsonb_build_object('gateway', v_id, 'venue', l.name));
  return jsonb_build_object('id', v_id, 'token', v_token);
end $$;

create or replace function public.admin_delete_gateway(p_id text) returns void
language plpgsql security definer set search_path = public, pg_temp as $$
declare v_owner uuid;
begin
  perform private.require_admin();
  delete from public.camera_gateways where id = p_id returning owner_id into v_owner;
  if v_owner is null then raise exception 'gateway not found' using errcode = 'P0002'; end if;
  update public.cameras set gateway_id = null, connection_state = 'unconfigured', status = 'unknown' where gateway_id = p_id;
  perform private.admin_log(v_owner, 'gateway.deleted', jsonb_build_object('gateway', p_id));
end $$;

-- The camera address (with its password) goes into Vault. No function gives it back except gateway_config, to the gateway of that venue.
create or replace function public.admin_save_camera(p_location uuid, p_name text, p_kind text, p_gateway text, p_url text default null, p_id uuid default null) returns uuid
language plpgsql security definer set search_path = public, pg_temp as $$
declare l public.locations; c public.cameras; v_id uuid := p_id; v_ref text;
begin
  perform private.require_admin();
  select * into l from public.locations where id = p_location;
  if l.id is null then raise exception 'venue not found' using errcode = 'P0002'; end if;
  if p_kind not in ('rtsp','onvif') then raise exception 'invalid camera type' using errcode = '22023'; end if;
  if p_gateway is not null and not exists (select 1 from public.camera_gateways where id = p_gateway and location_id = l.id) then raise exception 'gateway belongs to another venue' using errcode = '22023'; end if;
  if nullif(trim(p_url), '') is not null and (length(p_url) > 500 or trim(p_url) !~ '^rtsps?://[^[:space:]]+$') then raise exception 'invalid camera address' using errcode = '22023'; end if;
  if v_id is null then
    insert into public.cameras (owner_id, location_id, name, kind, protocol, gateway_id) values (l.owner_id, l.id, trim(p_name), p_kind, p_kind, p_gateway) returning * into c;
    v_id := c.id;
  else
    update public.cameras set name = trim(p_name), kind = p_kind, protocol = p_kind, gateway_id = p_gateway where id = v_id and location_id = l.id and kind <> 'phone' returning * into c;
    if c.id is null then raise exception 'camera not found' using errcode = 'P0002'; end if;
  end if;
  if nullif(trim(p_url), '') is not null then
    if c.credential_ref like 'vault:%' then perform vault.update_secret(substr(c.credential_ref, 7)::uuid, trim(p_url));
    else v_ref := 'vault:' || vault.create_secret(trim(p_url), 'camera-' || v_id); update public.cameras set credential_ref = v_ref where id = v_id; end if;
  end if;
  perform private.admin_log(l.owner_id, case when p_id is null then 'camera.added' else 'camera.changed' end, jsonb_build_object('camera', trim(p_name), 'venue', l.name, 'address_changed', nullif(trim(p_url), '') is not null));
  return v_id;
end $$;

create or replace function public.admin_remove_camera(p_id uuid) returns void
language plpgsql security definer set search_path = public, pg_temp as $$
declare c public.cameras;
begin
  perform private.require_admin();
  select * into c from public.cameras where id = p_id and is_active;
  if c.id is null then raise exception 'camera not found' using errcode = 'P0002'; end if;
  if c.credential_ref like 'vault:%' then delete from vault.secrets where id = substr(c.credential_ref, 7)::uuid; end if;
  update public.cameras set is_active = false, gateway_id = null, credential_ref = null, connection_state = 'unconfigured', status = 'unknown' where id = p_id;
  perform private.admin_log(c.owner_id, 'camera.removed', jsonb_build_object('camera', c.name));
end $$;

create or replace function public.admin_reset_venue_pin(p_location uuid) returns void
language plpgsql security definer set search_path = public, pg_temp as $$
declare v_owner uuid;
begin
  perform private.require_admin();
  delete from public.venue_pins where location_id = p_location returning owner_id into v_owner;
  perform private.admin_log(coalesce(v_owner, (select owner_id from public.locations where id = p_location)), 'venue_pin.reset', jsonb_build_object('venue', (select name from public.locations where id = p_location)));
end $$;

create or replace function public.admin_system() returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
begin
  perform private.require_admin();
  return jsonb_build_object('new_account_status', (select new_account_status from public.platform_settings), 'ai', public.ai_settings(null),
    'tenants_active', (select count(*) from public.tenant_accounts t join auth.users u on u.id = t.owner_id where t.status = 'active' and coalesce(u.raw_app_meta_data ->> 'platform_role', '') <> 'super_admin'),
    'tenants_pending', (select count(*) from public.tenant_accounts where status = 'pending'),
    'cameras_total', (select count(*) from public.cameras c where c.is_active and c.kind <> 'phone'),
    'cameras_online', (select count(*) from public.cameras c where c.kind <> 'phone' and public.camera_is_online(c)),
    'gateways_total', (select count(*) from public.camera_gateways), 'gateways_online', (select count(*) from public.camera_gateways g where private.gateway_online(g)),
    'deletions_failed', (select count(*) from public.recordings where deletion_status = 'failed'),
    'recordings_overdue', (select count(*) from public.recordings where deleted_at is null and expires_at < now() - interval '15 minutes'),
    'camera_problems', (select coalesce(jsonb_agg(x), '[]') from (select jsonb_build_object('tenant_id', c.owner_id, 'tenant', o.display_name, 'venue', l.name, 'camera', c.name, 'state', c.connection_state, 'error', c.last_error_code, 'last_seen_at', c.last_seen_at) x
      from public.cameras c join public.locations l on l.id = c.location_id join public.owners o on o.id = c.owner_id
      where c.is_active and c.kind <> 'phone' and c.connection_state <> 'unconfigured' and not public.camera_is_online(c) order by c.last_seen_at desc nulls last limit 50) p),
    'log', (select coalesce(jsonb_agg(x), '[]') from (select jsonb_build_object('at', a.at, 'action', a.action, 'tenant', o.display_name, 'details', a.details) x
      from public.platform_audit a left join public.owners o on o.id = a.owner_id order by a.at desc limit 50) q));
end $$;

do $$ declare f text; begin
  foreach f in array array['my_account()','admin_tenants()','admin_tenant(uuid)','admin_set_tenant(uuid,text,text[],int,text)','admin_set_ai(uuid,jsonb)','admin_set_new_accounts(text)',
    'admin_create_gateway(uuid,text)','admin_delete_gateway(text)','admin_save_camera(uuid,text,text,text,text,uuid)','admin_remove_camera(uuid)','admin_reset_venue_pin(uuid)','admin_system()'] loop
    execute format('revoke all on function public.%s from public, anon', f);
    execute format('grant execute on function public.%s to authenticated', f);
  end loop;
end $$;

-- ===== camera gateway (service role, called by the Edge Functions) =====
create or replace function public.gateway_auth(p_id text, p_token text, p_version text default null) returns boolean
language plpgsql security definer set search_path = public, extensions, pg_temp as $$
begin
  update public.camera_gateways set last_seen_at = now(), version = coalesce(left(p_version, 40), version)
    where id = p_id and token_hash = encode(digest(coalesce(p_token, ''), 'sha256'), 'hex');
  return found;
end $$;
create or replace function public.gateway_config(p_id text) returns jsonb
language sql stable security definer set search_path = public, pg_temp as $$
  select jsonb_build_object('recordings', public.tenant_allows(g.owner_id, 'recordings'),
    'cameras', case when public.tenant_allows(g.owner_id, 'cameras') then (select coalesce(jsonb_agg(jsonb_build_object('camera_id', c.id, 'protocol', c.kind, 'url', s.decrypted_secret) order by c.created_at), '[]')
      from public.cameras c join vault.decrypted_secrets s on c.credential_ref = 'vault:' || s.id where c.gateway_id = g.id and c.is_active) else '[]'::jsonb end)
  from public.camera_gateways g where g.id = p_id $$;
-- after a password reset: the old sign-ins end
create or replace function public.end_user_sessions(p_user uuid) returns void
language plpgsql security definer set search_path = public, pg_temp as $$
begin
  if to_regclass('auth.sessions') is not null then execute 'delete from auth.sessions where user_id = $1' using p_user; end if;
end $$;
revoke all on function public.gateway_auth(text,text,text), public.gateway_config(text), public.end_user_sessions(uuid) from public, anon, authenticated;
grant execute on function public.gateway_auth(text,text,text), public.gateway_config(text), public.end_user_sessions(uuid) to service_role;
grant select, insert, update on public.tenant_accounts, public.platform_audit to service_role;

-- Run by hand by the database owner only. The person signs in again afterwards.
create or replace function private.make_super_admin(p_email text) returns text
language plpgsql security definer set search_path = public, pg_temp as $$
begin
  update auth.users set raw_app_meta_data = coalesce(raw_app_meta_data, '{}'::jsonb) || '{"platform_role":"super_admin"}' where lower(email) = lower(trim(p_email));
  if not found then raise exception 'no account with this email: sign up in the app first'; end if;
  return 'ok';
end $$;
revoke all on function private.make_super_admin(text) from public, anon, authenticated, service_role;
