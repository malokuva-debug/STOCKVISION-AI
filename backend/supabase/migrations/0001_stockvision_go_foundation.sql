-- STOCKVISION GO: multi-tenant foundation.
-- Tenant isolation is enforced HERE (composite foreign keys + row level security), not in the app.
--
--   owner     = a Supabase Auth user. Sees only rows whose owner_id = auth.uid().
--   employee  = a short-lived JWT minted by the `employee-pin-login` Edge Function with the claims
--               app_role='employee', owner_id, location_id, employee_id (optional), permissions[].
--               Sees only its own location, and only what its permissions allow.
--
-- Everything that must not be client-writable (PIN hashes, stock levels, audit log, PIN attempts)
-- has no client write policy at all and is written by SECURITY DEFINER functions or the service role.

create extension if not exists pgcrypto;
create schema if not exists private;
revoke all on schema private from public, anon, authenticated;

-- ---------------------------------------------------------------------------------------------
-- JWT helpers
-- ---------------------------------------------------------------------------------------------
create or replace function public.is_employee_session() returns boolean
language sql stable as $$ select coalesce(auth.jwt() ->> 'app_role', '') = 'employee' $$;

-- owner id of the signed-in OWNER; null for employee sessions and anonymous requests
create or replace function public.auth_owner_id() returns uuid
language sql stable as $$ select case when public.is_employee_session() then null else auth.uid() end $$;

-- the single location an employee session belongs to; null for owners
create or replace function public.auth_location_id() returns uuid
language sql stable as $$
  select case when public.is_employee_session() then nullif(auth.jwt() ->> 'location_id', '')::uuid end $$;

create or replace function public.auth_employee_owner_id() returns uuid
language sql stable as $$
  select case when public.is_employee_session() then nullif(auth.jwt() ->> 'owner_id', '')::uuid end $$;

create or replace function public.auth_employee_id() returns uuid
language sql stable as $$
  select case when public.is_employee_session() then nullif(auth.jwt() ->> 'employee_id', '')::uuid end $$;

create or replace function public.has_permission(p text) returns boolean
language sql stable as $$
  select public.is_employee_session() and coalesce((auth.jwt() -> 'permissions') ? p, false) $$;

-- ---------------------------------------------------------------------------------------------
-- Tenancy
-- ---------------------------------------------------------------------------------------------
create table public.owners (
  id uuid primary key references auth.users (id) on delete cascade,
  display_name text not null default '',
  created_at timestamptz not null default now()
);

create table public.locations (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null references public.owners (id) on delete cascade,
  code text not null check (length(code) between 1 and 20),
  name text not null check (length(name) between 1 and 120),
  address text,
  timezone text not null default 'Europe/Belgrade',
  is_active boolean not null default true,
  -- what a PIN session at this location may do (the owner edits this)
  employee_permissions text[] not null default array['inventory.view','camera.view','camera.use','sales.confirm'],
  settings jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now(),
  unique (id, owner_id),
  unique (owner_id, code)
);

-- at most 14 locations per owner (the row lock serialises concurrent inserts)
create or replace function private.enforce_location_limit() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  perform 1 from public.owners where id = new.owner_id for update;
  if (select count(*) from public.locations where owner_id = new.owner_id) >= 14 then
    raise exception 'location limit reached (14 per owner)' using errcode = 'check_violation';
  end if;
  return new;
end $$;
create trigger locations_limit before insert on public.locations
  for each row execute function private.enforce_location_limit();

-- Location PIN: service role only (no policies, no grants).
create table public.location_pins (
  location_id uuid primary key references public.locations (id) on delete cascade,
  pin_hash text not null,
  updated_at timestamptz not null default now()
);

create table public.employees (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null,
  location_id uuid not null,
  display_name text not null check (length(display_name) between 1 and 80),
  role text not null default 'employee' check (role in ('employee', 'manager')),
  extra_permissions text[] not null default '{}',
  is_active boolean not null default true,
  pin_hash text,
  pin_lookup text,                       -- HMAC(pepper, location:pin): unique PIN per location without storing it
  created_at timestamptz not null default now(),
  foreign key (location_id, owner_id) references public.locations (id, owner_id) on delete cascade,
  unique (id, owner_id)
);
create unique index employees_pin_unique on public.employees (location_id, pin_lookup) where pin_lookup is not null;

-- PIN attempts for rate limiting: service role only.
create table public.pin_attempts (
  id bigint generated always as identity primary key,
  location_id uuid not null references public.locations (id) on delete cascade,
  client_key text not null,
  success boolean not null,
  attempted_at timestamptz not null default now()
);
create index pin_attempts_lookup on public.pin_attempts (location_id, client_key, attempted_at desc);
create index pin_attempts_location on public.pin_attempts (location_id, attempted_at desc);

-- ---------------------------------------------------------------------------------------------
-- Catalogue
-- ---------------------------------------------------------------------------------------------
create table public.products (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null references public.owners (id) on delete cascade,
  name text not null check (length(name) between 1 and 120),
  brand text,
  category text,
  barcode text,
  packaging text,
  unit text not null default 'piece',
  is_active boolean not null default true,
  created_at timestamptz not null default now(),
  unique (id, owner_id)
);
create index products_owner on public.products (owner_id, name);

-- per-location product configuration (prices, minimum stock, supplier)
create table public.location_products (
  location_id uuid not null,
  product_id uuid not null,
  owner_id uuid not null,
  purchase_price numeric(12, 2) check (purchase_price >= 0),
  selling_price numeric(12, 2) check (selling_price >= 0),
  min_stock numeric(12, 3) not null default 0 check (min_stock >= 0),
  supplier text,
  is_active boolean not null default true,
  primary key (location_id, product_id),
  foreign key (location_id, owner_id) references public.locations (id, owner_id) on delete cascade,
  foreign key (product_id, owner_id) references public.products (id, owner_id) on delete cascade
);

create table public.product_reference_images (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null,
  product_id uuid not null,
  storage_path text not null,
  sha256 text,
  angle text,
  embedding real[],                      -- model-independent: any dimension
  embedding_model text,                  -- which model produced it, so models can be upgraded
  created_by_employee uuid,
  created_at timestamptz not null default now(),
  foreign key (product_id, owner_id) references public.products (id, owner_id) on delete cascade
);
create index reference_images_product on public.product_reference_images (product_id);

-- ---------------------------------------------------------------------------------------------
-- Cameras and zones. Camera credentials never live in these tables: credential_ref points to a secret
-- in Supabase Vault / the camera gateway.
-- ---------------------------------------------------------------------------------------------
create table public.cameras (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null,
  location_id uuid not null,
  name text not null check (length(name) between 1 and 80),
  kind text not null check (kind in ('phone', 'rtsp', 'onvif')),
  status text not null default 'unknown' check (status in ('online', 'offline', 'unknown')),
  last_seen_at timestamptz,
  gateway_id text,
  credential_ref text,
  config jsonb not null default '{}'::jsonb,
  is_active boolean not null default true,
  created_at timestamptz not null default now(),
  foreign key (location_id, owner_id) references public.locations (id, owner_id) on delete cascade,
  unique (id, owner_id),
  unique (id, location_id)
);
create index cameras_location on public.cameras (location_id);

create table public.camera_zones (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null,
  location_id uuid not null,
  camera_id uuid not null,
  name text not null,
  kind text not null check (kind in ('counter','cashier','fridge','shelf','preparation','pickup','restricted')),
  polygon jsonb not null check (jsonb_typeof(polygon) = 'array' and jsonb_array_length(polygon) >= 3),
  monitored boolean not null default false,
  rules jsonb not null default '{}'::jsonb,
  priority int not null default 0,
  foreign key (camera_id, location_id) references public.cameras (id, location_id) on delete cascade,
  foreign key (location_id, owner_id) references public.locations (id, owner_id) on delete cascade,
  unique (id, location_id)
);
create index camera_zones_camera on public.camera_zones (camera_id);

-- ---------------------------------------------------------------------------------------------
-- Events ledger. Append-only: only the resolution / verification fields may change later.
-- ---------------------------------------------------------------------------------------------
create table public.pos_transactions (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null,
  location_id uuid not null,
  external_ref text not null,
  occurred_at timestamptz not null,
  lines jsonb not null default '[]'::jsonb,
  raw jsonb,
  foreign key (location_id, owner_id) references public.locations (id, owner_id) on delete cascade,
  unique (location_id, external_ref)
);

create table public.inventory_events (
  id uuid primary key,                    -- generated by the client: retries are idempotent (no duplicates)
  owner_id uuid not null,
  location_id uuid not null,
  product_id uuid,                        -- null = unknown product
  event_type text not null check (event_type in
    ('placed','picked_up','moved','returned','removed_unverified','unknown_product',
     'sold','wasted','delivery','adjustment')),
  quantity numeric(12, 3) not null default 1,
  occurred_at timestamptz not null,
  camera_id uuid,
  zone_id uuid,
  from_zone_id uuid,
  track_id text,
  employee_id uuid,
  confirmed_by_owner uuid,
  ai_confidence real check (ai_confidence between 0 and 1),
  pos_transaction_id uuid references public.pos_transactions (id),
  verification_status text not null default 'unverified'
    check (verification_status in ('unverified', 'needs_confirmation', 'estimated', 'confirmed')),
  -- what became of a removal: explained by a sale, put back, wasted, or dismissed by a person
  resolution text check (resolution in ('sale', 'returned', 'wasted', 'dismissed')),
  snapshot_path text,
  note text,
  created_at timestamptz not null default now(),
  foreign key (location_id, owner_id) references public.locations (id, owner_id) on delete cascade,
  foreign key (product_id, owner_id) references public.products (id, owner_id),
  foreign key (camera_id, location_id) references public.cameras (id, location_id),
  foreign key (zone_id, location_id) references public.camera_zones (id, location_id),
  foreign key (from_zone_id, location_id) references public.camera_zones (id, location_id),
  foreign key (employee_id, owner_id) references public.employees (id, owner_id),
  -- A sale can never be invented: it must be confirmed AND backed by a POS transaction or a person.
  constraint sold_needs_evidence check (event_type <> 'sold' or (
    verification_status = 'confirmed' and (pos_transaction_id is not null or employee_id is not null or confirmed_by_owner is not null))),
  -- Camera-derived events can never be "confirmed" without a person or POS behind them.
  constraint confirmed_needs_evidence check (verification_status <> 'confirmed' or
    (pos_transaction_id is not null or employee_id is not null or confirmed_by_owner is not null)),
  constraint quantity_sign check ((event_type = 'adjustment') or quantity > 0)
);
create index events_location_time on public.inventory_events (location_id, occurred_at desc);
create index events_product on public.inventory_events (location_id, product_id) where product_id is not null;
create index events_pending_removals on public.inventory_events (location_id, product_id)
  where resolution is null and event_type in ('picked_up', 'removed_unverified');

create or replace function private.guard_event_update() returns trigger
language plpgsql as $$
begin
  if (new.id, new.owner_id, new.location_id, new.product_id, new.event_type, new.quantity, new.occurred_at)
     is distinct from (old.id, old.owner_id, old.location_id, old.product_id, old.event_type, old.quantity, old.occurred_at) then
    raise exception 'inventory events are append-only; only verification and resolution may change';
  end if;
  return new;
end $$;
create trigger events_guard before update on public.inventory_events
  for each row execute function private.guard_event_update();

-- Stock is DERIVED from the ledger, never typed in:
--   confirmed_qty        = confirmed deliveries/adjustments minus confirmed sales and waste
--   pending_removal_qty  = camera-seen removals nobody has explained yet
--   estimated_qty        = confirmed_qty - pending_removal_qty   (shown separately from confirmed)
create table public.stock_levels (
  location_id uuid not null,
  product_id uuid not null,
  owner_id uuid not null,
  confirmed_qty numeric(12, 3) not null default 0,
  pending_removal_qty numeric(12, 3) not null default 0,
  estimated_qty numeric(12, 3) generated always as (confirmed_qty - pending_removal_qty) stored,
  updated_at timestamptz not null default now(),
  primary key (location_id, product_id),
  foreign key (location_id, owner_id) references public.locations (id, owner_id) on delete cascade,
  foreign key (product_id, owner_id) references public.products (id, owner_id) on delete cascade
);

create or replace function private.refresh_stock(p_location uuid, p_product uuid) returns void
language plpgsql security definer set search_path = public as $$
begin
  if p_product is null then return; end if;
  insert into public.stock_levels (location_id, product_id, owner_id, confirmed_qty, pending_removal_qty)
  select l.id, p_product, l.owner_id,
    coalesce((select sum(case e.event_type
                 when 'delivery' then e.quantity when 'adjustment' then e.quantity
                 when 'sold' then -e.quantity when 'wasted' then -e.quantity else 0 end)
              from public.inventory_events e
              where e.location_id = p_location and e.product_id = p_product and e.verification_status = 'confirmed'), 0),
    coalesce((select sum(e.quantity) from public.inventory_events e
              where e.location_id = p_location and e.product_id = p_product
                and e.event_type in ('picked_up', 'removed_unverified')
                and e.resolution is null and e.verification_status <> 'confirmed'), 0)
  from public.locations l where l.id = p_location
  on conflict (location_id, product_id) do update
    set confirmed_qty = excluded.confirmed_qty, pending_removal_qty = excluded.pending_removal_qty, updated_at = now();
end $$;

create or replace function private.on_event_change() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  perform private.refresh_stock(new.location_id, new.product_id);
  if tg_op = 'UPDATE' and old.product_id is distinct from new.product_id then
    perform private.refresh_stock(old.location_id, old.product_id);
  end if;
  return null;
end $$;
create trigger events_stock after insert or update on public.inventory_events
  for each row execute function private.on_event_change();

create table public.sales (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null,
  location_id uuid not null,
  product_id uuid not null,
  quantity numeric(12, 3) not null check (quantity > 0),
  unit_price numeric(12, 2) check (unit_price >= 0),
  source text not null check (source in ('pos', 'employee_pin', 'owner')),
  pos_transaction_id uuid references public.pos_transactions (id),
  confirmed_by_employee uuid,
  confirmed_by_owner uuid,
  matched_event_id uuid references public.inventory_events (id),
  occurred_at timestamptz not null default now(),
  created_at timestamptz not null default now(),
  foreign key (location_id, owner_id) references public.locations (id, owner_id) on delete cascade,
  foreign key (product_id, owner_id) references public.products (id, owner_id),
  foreign key (confirmed_by_employee, owner_id) references public.employees (id, owner_id),
  constraint sale_needs_evidence check (pos_transaction_id is not null or confirmed_by_employee is not null or confirmed_by_owner is not null)
);
create index sales_location_time on public.sales (location_id, occurred_at desc);

-- ---------------------------------------------------------------------------------------------
-- Detections and tracks (diagnostics; short retention handled by the sweeper)
-- ---------------------------------------------------------------------------------------------
create table public.object_tracks (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null,
  location_id uuid not null,
  camera_id uuid not null,
  product_id uuid,
  track_key text not null,
  first_seen_at timestamptz not null,
  last_seen_at timestamptz not null,
  label_confidence real,
  foreign key (camera_id, location_id) references public.cameras (id, location_id) on delete cascade,
  foreign key (location_id, owner_id) references public.locations (id, owner_id) on delete cascade,
  unique (camera_id, track_key, first_seen_at)
);

create table public.ai_detections (
  id bigint generated always as identity primary key,
  owner_id uuid not null,
  location_id uuid not null,
  camera_id uuid not null,
  track_id uuid references public.object_tracks (id) on delete set null,
  product_id uuid,
  label text,
  confidence real,
  box jsonb,
  detected_at timestamptz not null default now(),
  foreign key (camera_id, location_id) references public.cameras (id, location_id) on delete cascade,
  foreign key (location_id, owner_id) references public.locations (id, owner_id) on delete cascade
);
create index detections_camera_time on public.ai_detections (camera_id, detected_at desc);

-- ---------------------------------------------------------------------------------------------
-- Alerts, recordings, notifications, audit
-- ---------------------------------------------------------------------------------------------
create table public.recordings (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null,
  location_id uuid not null,
  camera_id uuid,
  event_id uuid references public.inventory_events (id) on delete set null,
  storage_path text not null,
  started_at timestamptz not null,
  ended_at timestamptz,
  size_bytes bigint,
  encryption_key_id text,
  created_at timestamptz not null default now(),
  expires_at timestamptz not null,
  preserved boolean not null default false,
  preserved_by uuid,
  preserved_at timestamptz,
  preserved_reason text,
  deleted_at timestamptz,
  deletion_status text not null default 'scheduled' check (deletion_status in ('scheduled', 'deleted', 'failed', 'preserved')),
  foreign key (location_id, owner_id) references public.locations (id, owner_id) on delete cascade,
  foreign key (camera_id, location_id) references public.cameras (id, location_id)
);
create index recordings_due on public.recordings (expires_at) where deleted_at is null and not preserved;

-- Event recordings expire 48 hours after creation unless the location sets a different value (1 to 168 h).
create or replace function private.set_recording_expiry() returns trigger
language plpgsql security definer set search_path = public as $$
declare hours int;
begin
  select coalesce(nullif(settings ->> 'recording_retention_hours', '')::int, 48) into hours
    from public.locations where id = new.location_id;
  new.created_at := coalesce(new.created_at, now());
  new.expires_at := new.created_at + make_interval(hours => greatest(1, least(coalesce(hours, 48), 168)));
  return new;
end $$;
create trigger recordings_expiry before insert on public.recordings
  for each row execute function private.set_recording_expiry();

create table public.alerts (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null,
  location_id uuid not null,
  camera_id uuid,
  product_id uuid,
  event_id uuid references public.inventory_events (id) on delete set null,
  recording_id uuid references public.recordings (id) on delete set null,
  type text not null check (type in ('product_removed','camera_offline','low_stock','unknown_product','unusual_activity','restricted_zone')),
  priority text not null default 'medium' check (priority in ('low', 'medium', 'high', 'critical')),
  status text not null default 'open' check (status in ('open', 'acknowledged', 'resolved', 'dismissed')),
  confidence real,
  snapshot_path text,
  message text,
  dedupe_key text,
  created_at timestamptz not null default now(),
  acknowledged_by uuid, acknowledged_at timestamptz,
  resolved_by uuid, resolved_at timestamptz,
  foreign key (location_id, owner_id) references public.locations (id, owner_id) on delete cascade,
  unique (owner_id, dedupe_key)
);
create index alerts_owner_status on public.alerts (owner_id, status, created_at desc);

create table public.push_tokens (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null references public.owners (id) on delete cascade,
  token text not null unique,
  platform text not null default 'ios',
  created_at timestamptz not null default now()
);
create table public.notification_deliveries (
  id uuid primary key default gen_random_uuid(),
  alert_id uuid not null references public.alerts (id) on delete cascade,
  owner_id uuid not null,
  channel text not null check (channel in ('push', 'in_app')),
  status text not null check (status in ('queued', 'sent', 'failed')),
  error text,
  created_at timestamptz not null default now()
);

create table public.audit_log (
  id bigint generated always as identity primary key,
  owner_id uuid not null,
  location_id uuid,
  actor_type text not null check (actor_type in ('owner', 'employee', 'system')),
  actor_id uuid,
  action text not null,
  entity text,
  entity_id text,
  details jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now()
);
create index audit_owner_time on public.audit_log (owner_id, created_at desc);

create or replace function private.audit_immutable() returns trigger
language plpgsql as $$ begin raise exception 'audit_log is append-only'; end $$;
create trigger audit_no_update before update or delete on public.audit_log
  for each row execute function private.audit_immutable();

-- The ONLY way a client writes to the audit log: actor and tenant come from the verified JWT, never from the caller.
create or replace function public.log_audit(p_action text, p_entity text default null, p_entity_id text default null,
                                            p_details jsonb default '{}'::jsonb, p_location uuid default null)
returns void language plpgsql security definer set search_path = public as $$
declare v_owner uuid; v_loc uuid; v_type text; v_actor uuid;
begin
  if public.is_employee_session() then
    v_owner := public.auth_employee_owner_id(); v_loc := public.auth_location_id();
    v_type := 'employee'; v_actor := public.auth_employee_id();
  elsif auth.uid() is not null then
    v_owner := auth.uid(); v_type := 'owner'; v_actor := auth.uid();
    v_loc := p_location;
    if v_loc is not null and not exists (select 1 from public.locations where id = v_loc and owner_id = v_owner) then
      raise exception 'unknown location';
    end if;
  else
    raise exception 'not authenticated';
  end if;
  insert into public.audit_log (owner_id, location_id, actor_type, actor_id, action, entity, entity_id, details)
  values (v_owner, v_loc, v_type, v_actor, p_action, p_entity, p_entity_id, coalesce(p_details, '{}'::jsonb));
end $$;

-- Explicit evidence preservation: owner only, always audited.
create or replace function public.preserve_recording(p_recording uuid, p_reason text) returns void
language plpgsql security definer set search_path = public as $$
declare r public.recordings;
begin
  if public.auth_owner_id() is null then raise exception 'only owners may preserve recordings'; end if;
  if coalesce(length(trim(p_reason)), 0) < 3 then raise exception 'a reason is required'; end if;
  select * into r from public.recordings where id = p_recording and owner_id = public.auth_owner_id() for update;
  if not found then raise exception 'recording not found'; end if;
  if r.deleted_at is not null then raise exception 'recording was already deleted'; end if;
  update public.recordings set preserved = true, preserved_by = auth.uid(), preserved_at = now(),
         preserved_reason = p_reason, deletion_status = 'preserved' where id = p_recording;
  insert into public.audit_log (owner_id, location_id, actor_type, actor_id, action, entity, entity_id, details)
  values (r.owner_id, r.location_id, 'owner', auth.uid(), 'recording.preserved', 'recording', p_recording::text,
          jsonb_build_object('reason', p_reason));
end $$;

-- A person explains a camera-seen removal. This is the ONLY way a removal becomes confirmed, and the only way a
-- camera event turns into a sale: the actor comes from the verified JWT and everything is written atomically.
create or replace function public.resolve_removal(p_event uuid, p_resolution text, p_unit_price numeric default null)
returns void language plpgsql security definer set search_path = public as $$
declare e public.inventory_events; v_owner uuid; v_emp uuid; v_actor_owner uuid; v_new uuid; v_loc uuid;
begin
  if p_resolution not in ('sale', 'returned', 'wasted', 'dismissed') then raise exception 'invalid resolution'; end if;
  if public.is_employee_session() then
    if not public.has_permission('sales.confirm') then raise exception 'not permitted'; end if;
    v_owner := public.auth_employee_owner_id(); v_emp := public.auth_employee_id(); v_loc := public.auth_location_id();
    if v_emp is null then raise exception 'a personal employee PIN is required to confirm'; end if;
    select * into e from public.inventory_events where id = p_event and owner_id = v_owner and location_id = v_loc for update;
  elsif auth.uid() is not null then
    v_owner := auth.uid(); v_actor_owner := auth.uid();
    select * into e from public.inventory_events where id = p_event and owner_id = v_owner for update;
  else
    raise exception 'not authenticated';
  end if;
  if not found then raise exception 'event not found'; end if;
  if e.event_type not in ('picked_up', 'removed_unverified') or e.resolution is not null then
    raise exception 'event cannot be resolved';
  end if;
  if p_resolution in ('sale', 'wasted') and e.product_id is null then raise exception 'assign a product first'; end if;

  update public.inventory_events
     set resolution = p_resolution, verification_status = 'confirmed', employee_id = v_emp, confirmed_by_owner = v_actor_owner
   where id = p_event;

  if p_resolution in ('sale', 'wasted') then
    v_new := gen_random_uuid();
    insert into public.inventory_events (id, owner_id, location_id, product_id, event_type, quantity, occurred_at, camera_id, zone_id,
                                         employee_id, confirmed_by_owner, verification_status, note)
    values (v_new, e.owner_id, e.location_id, e.product_id, case when p_resolution = 'sale' then 'sold' else 'wasted' end,
            e.quantity, e.occurred_at, e.camera_id, e.zone_id, v_emp, v_actor_owner, 'confirmed', 'resolved from event ' || p_event);
    if p_resolution = 'sale' then
      insert into public.sales (owner_id, location_id, product_id, quantity, unit_price, source, confirmed_by_employee,
                                confirmed_by_owner, matched_event_id, occurred_at)
      values (e.owner_id, e.location_id, e.product_id, e.quantity, p_unit_price,
              case when v_emp is not null then 'employee_pin' else 'owner' end, v_emp, v_actor_owner, p_event, e.occurred_at);
    end if;
  end if;

  insert into public.audit_log (owner_id, location_id, actor_type, actor_id, action, entity, entity_id, details)
  values (e.owner_id, e.location_id, case when v_emp is not null then 'employee' else 'owner' end, coalesce(v_emp, v_actor_owner),
          'event.resolved', 'inventory_event', p_event::text, jsonb_build_object('resolution', p_resolution));
end $$;

-- ---------------------------------------------------------------------------------------------
-- Row level security
-- ---------------------------------------------------------------------------------------------
do $$
declare t text;
begin
  foreach t in array array['owners','locations','location_pins','employees','pin_attempts','products','location_products',
    'product_reference_images','cameras','camera_zones','pos_transactions','inventory_events','stock_levels','sales',
    'object_tracks','ai_detections','recordings','alerts','push_tokens','notification_deliveries','audit_log']
  loop
    execute format('alter table public.%I enable row level security', t);
  end loop;
end $$;

-- owners
create policy owners_self on public.owners for all to authenticated
  using (id = public.auth_owner_id()) with check (id = public.auth_owner_id());

-- locations
create policy locations_owner on public.locations for all to authenticated
  using (owner_id = public.auth_owner_id()) with check (owner_id = public.auth_owner_id());
create policy locations_employee_read on public.locations for select to authenticated
  using (id = public.auth_location_id());

-- employees: owner reads (hash columns are not granted); writes go through the service role
create policy employees_owner_read on public.employees for select to authenticated
  using (owner_id = public.auth_owner_id());
create policy employees_self_read on public.employees for select to authenticated
  using (location_id = public.auth_location_id() and id = public.auth_employee_id());

-- products and per-location config
create policy products_owner on public.products for all to authenticated
  using (owner_id = public.auth_owner_id()) with check (owner_id = public.auth_owner_id());
create policy products_employee_read on public.products for select to authenticated
  using (public.has_permission('inventory.view') and exists (
    select 1 from public.location_products lp where lp.product_id = products.id and lp.location_id = public.auth_location_id()));

create policy location_products_owner on public.location_products for all to authenticated
  using (owner_id = public.auth_owner_id()) with check (owner_id = public.auth_owner_id());
create policy location_products_employee_read on public.location_products for select to authenticated
  using (location_id = public.auth_location_id() and public.has_permission('inventory.view'));

create policy reference_images_owner on public.product_reference_images for all to authenticated
  using (owner_id = public.auth_owner_id()) with check (owner_id = public.auth_owner_id());
create policy reference_images_employee_read on public.product_reference_images for select to authenticated
  using (public.has_permission('inventory.view') and exists (
    select 1 from public.location_products lp where lp.product_id = product_reference_images.product_id and lp.location_id = public.auth_location_id()));
create policy reference_images_employee_add on public.product_reference_images for insert to authenticated
  with check (public.has_permission('products.register') and owner_id = public.auth_employee_owner_id() and exists (
    select 1 from public.location_products lp where lp.product_id = product_reference_images.product_id and lp.location_id = public.auth_location_id()));

-- cameras and zones
create policy cameras_owner on public.cameras for all to authenticated
  using (owner_id = public.auth_owner_id()) with check (owner_id = public.auth_owner_id());
create policy cameras_employee_read on public.cameras for select to authenticated
  using (location_id = public.auth_location_id() and public.has_permission('camera.view'));
create policy zones_owner on public.camera_zones for all to authenticated
  using (owner_id = public.auth_owner_id()) with check (owner_id = public.auth_owner_id());
create policy zones_employee_read on public.camera_zones for select to authenticated
  using (location_id = public.auth_location_id() and public.has_permission('camera.view'));

-- ledger
create policy events_owner on public.inventory_events for all to authenticated
  using (owner_id = public.auth_owner_id()) with check (owner_id = public.auth_owner_id());
create policy events_employee_read on public.inventory_events for select to authenticated
  using (location_id = public.auth_location_id() and public.has_permission('inventory.view'));
create policy events_employee_camera_insert on public.inventory_events for insert to authenticated
  with check (location_id = public.auth_location_id() and owner_id = public.auth_employee_owner_id()
    and public.has_permission('camera.use')
    and event_type in ('placed','picked_up','moved','returned','removed_unverified','unknown_product')
    and verification_status <> 'confirmed'
    and (employee_id is null or employee_id = public.auth_employee_id()));
create policy events_employee_confirm_sale on public.inventory_events for insert to authenticated
  with check (location_id = public.auth_location_id() and owner_id = public.auth_employee_owner_id()
    and public.has_permission('sales.confirm') and event_type = 'sold' and verification_status = 'confirmed'
    and employee_id is not null and employee_id = public.auth_employee_id());
-- Employees never UPDATE the ledger directly: they confirm removals through public.resolve_removal().

create policy stock_owner_read on public.stock_levels for select to authenticated
  using (owner_id = public.auth_owner_id());
create policy stock_employee_read on public.stock_levels for select to authenticated
  using (location_id = public.auth_location_id() and public.has_permission('inventory.view'));

create policy sales_owner on public.sales for all to authenticated
  using (owner_id = public.auth_owner_id()) with check (owner_id = public.auth_owner_id());
create policy sales_employee_read on public.sales for select to authenticated
  using (location_id = public.auth_location_id() and public.has_permission('inventory.view'));
create policy sales_employee_insert on public.sales for insert to authenticated
  with check (location_id = public.auth_location_id() and owner_id = public.auth_employee_owner_id()
    and public.has_permission('sales.confirm') and source = 'employee_pin'
    and confirmed_by_employee is not null and confirmed_by_employee = public.auth_employee_id());

create policy pos_owner on public.pos_transactions for all to authenticated
  using (owner_id = public.auth_owner_id()) with check (owner_id = public.auth_owner_id());

create policy tracks_owner on public.object_tracks for all to authenticated
  using (owner_id = public.auth_owner_id()) with check (owner_id = public.auth_owner_id());
create policy detections_owner_read on public.ai_detections for select to authenticated
  using (owner_id = public.auth_owner_id());

create policy recordings_owner_read on public.recordings for select to authenticated
  using (owner_id = public.auth_owner_id());          -- playback itself goes through `recording-url`

create policy alerts_owner on public.alerts for all to authenticated
  using (owner_id = public.auth_owner_id()) with check (owner_id = public.auth_owner_id());
create policy push_tokens_owner on public.push_tokens for all to authenticated
  using (owner_id = public.auth_owner_id()) with check (owner_id = public.auth_owner_id());
create policy deliveries_owner_read on public.notification_deliveries for select to authenticated
  using (owner_id = public.auth_owner_id());
create policy audit_owner_read on public.audit_log for select to authenticated
  using (owner_id = public.auth_owner_id());

-- location_pins and pin_attempts: RLS on, no policies, no grants: reachable only with the service role.

-- ---------------------------------------------------------------------------------------------
-- Grants: start from nothing, then give exactly what the policies above need.
-- ---------------------------------------------------------------------------------------------
revoke all on all tables in schema public from anon, authenticated;
revoke execute on all functions in schema public from public, anon;
grant usage on schema public to authenticated;

grant select, insert, update, delete on public.owners, public.locations, public.products, public.location_products,
  public.product_reference_images, public.cameras, public.camera_zones, public.pos_transactions, public.sales,
  public.object_tracks, public.alerts, public.push_tokens to authenticated;
grant select, insert, update on public.inventory_events to authenticated;           -- no delete: append-only
grant select on public.stock_levels, public.ai_detections, public.recordings, public.notification_deliveries, public.audit_log to authenticated;
-- employees: readable, but never the PIN hash or lookup columns
grant select (id, owner_id, location_id, display_name, role, extra_permissions, is_active, created_at) on public.employees to authenticated;

grant execute on function public.log_audit(text, text, text, jsonb, uuid) to authenticated;
grant execute on function public.preserve_recording(uuid, text) to authenticated;
grant execute on function public.resolve_removal(uuid, text, numeric) to authenticated;
grant execute on function public.auth_owner_id(), public.auth_location_id(), public.auth_employee_owner_id(),
  public.auth_employee_id(), public.has_permission(text), public.is_employee_session() to authenticated;

-- ---------------------------------------------------------------------------------------------
-- Private storage buckets. Path convention: {owner_id}/{location_id}/...
-- `event-recordings` has NO client policy at all: playback uses short-lived signed URLs from an Edge Function.
-- ---------------------------------------------------------------------------------------------
insert into storage.buckets (id, name, public) values
  ('reference-images', 'reference-images', false),
  ('event-snapshots', 'event-snapshots', false),
  ('event-recordings', 'event-recordings', false)
on conflict (id) do update set public = false;

create policy storage_owner_rw on storage.objects for all to authenticated
  using (bucket_id in ('reference-images', 'event-snapshots') and (storage.foldername(name))[1] = public.auth_owner_id()::text)
  with check (bucket_id in ('reference-images', 'event-snapshots') and (storage.foldername(name))[1] = public.auth_owner_id()::text);
create policy storage_employee_rw on storage.objects for all to authenticated
  using (bucket_id in ('reference-images', 'event-snapshots')
         and (storage.foldername(name))[1] = public.auth_employee_owner_id()::text
         and (storage.foldername(name))[2] = public.auth_location_id()::text
         and public.has_permission('camera.use'))
  with check (bucket_id in ('reference-images', 'event-snapshots')
         and (storage.foldername(name))[1] = public.auth_employee_owner_id()::text
         and (storage.foldername(name))[2] = public.auth_location_id()::text
         and public.has_permission('camera.use'));

-- Realtime for the owner dashboard (RLS still decides who receives what).
do $$ begin
  begin alter publication supabase_realtime add table public.alerts; exception when others then null; end;
  begin alter publication supabase_realtime add table public.inventory_events; exception when others then null; end;
  begin alter publication supabase_realtime add table public.cameras; exception when others then null; end;
end $$;
