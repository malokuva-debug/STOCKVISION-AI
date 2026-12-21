-- =============================================================================
-- STOCKVISION GO — UNIFIED SUPABASE / POSTGRESQL SCHEMA
-- Canonical tenancy: owners -> locations -> products / variants / inventory
-- Replaces the legacy venues / venue_members / products / inventory model.
--
-- IMPORTANT:
-- 1. This is a DESTRUCTIVE application reset. It drops the STOCKVISION tables,
--    views, functions, triggers and policies listed below, including legacy
--    venue tables. It does not drop auth.users, Supabase system schemas, or
--    unrelated public tables.
-- 2. Run in Supabase SQL Editor as the project database administrator.
-- 3. Back up production data before running.
-- 4. Employee JWTs must be minted and signed by a trusted Edge Function. Never
--    let a client choose app_role, owner_id, location_id or permissions.
-- =============================================================================

begin;

create extension if not exists pgcrypto;
create schema if not exists private;
revoke all on schema private from public, anon, authenticated;

-- -----------------------------------------------------------------------------
-- 0. COMPLETE STOCKVISION RESET (application objects only)
-- -----------------------------------------------------------------------------

-- These names existed as tables in some legacy installations and as views
-- in others. Inspect the relation type before dropping so reset works in both.
do $$
declare
  r record;
begin
  for r in
    select n.nspname, c.relname, c.relkind
    from pg_class c
    join pg_namespace n on n.oid = c.relnamespace
    where n.nspname = 'public'
      and c.relname in ('inventory','stock_movements','location_stock')
      and c.relkind in ('r','p','v','m','f')
  loop
    if r.relkind in ('v','m') then
      execute format('drop view if exists %I.%I cascade', r.nspname, r.relname);
    else
      execute format('drop table if exists %I.%I cascade', r.nspname, r.relname);
    end if;
  end loop;
end;
$$;

drop table if exists public.notification_deliveries cascade;
drop table if exists public.push_tokens cascade;
drop table if exists public.alerts cascade;
drop table if exists public.recordings cascade;
drop table if exists public.ai_detections cascade;
drop table if exists public.object_tracks cascade;
drop table if exists public.sales cascade;
drop table if exists public.stock_levels cascade;
drop table if exists public.inventory_events cascade;
drop table if exists public.pos_transactions cascade;
drop table if exists public.camera_zones cascade;
drop table if exists public.cameras cascade;
drop table if exists public.product_reference_images cascade;
drop table if exists public.location_products cascade;
drop table if exists public.product_variants cascade;
drop table if exists public.products cascade;
drop table if exists public.pin_attempts cascade;
drop table if exists public.location_pins cascade;
drop table if exists public.employees cascade;
drop table if exists public.locations cascade;
drop table if exists public.owners cascade;
drop table if exists public.audit_log cascade;

-- Legacy venue model and any old duplicate inventory objects.
drop table if exists public.venue_members cascade;
drop table if exists public.venues cascade;
drop table if exists public.product_variants cascade;

drop function if exists public.is_member(uuid) cascade;
drop function if exists public.create_venue(text) cascade;
drop function if exists public.join_venue(text) cascade;
drop function if exists public.touch_updated_at() cascade;
drop function if exists public.is_employee_session() cascade;
drop function if exists public.auth_owner_id() cascade;
drop function if exists public.auth_location_id() cascade;
drop function if exists public.auth_employee_owner_id() cascade;
drop function if exists public.auth_employee_id() cascade;
drop function if exists public.has_permission(text) cascade;
drop function if exists public.log_audit(text,text,text,jsonb,uuid) cascade;
drop function if exists public.preserve_recording(uuid,text) cascade;
drop function if exists public.resolve_removal(uuid,text,numeric) cascade;
drop function if exists private.enforce_location_limit() cascade;
drop function if exists private.guard_event_update() cascade;
drop function if exists private.refresh_stock(uuid,uuid) cascade;
drop function if exists private.on_event_change() cascade;
drop function if exists private.set_recording_expiry() cascade;
drop function if exists private.audit_immutable() cascade;

drop schema if exists private cascade;
create schema private;
revoke all on schema private from public, anon, authenticated;

-- Remove old STOCKVISION Storage policies as well; otherwise legacy broad
-- policies could remain active alongside the new policy set.
drop policy if exists storage_owner_rw on storage.objects;
drop policy if exists storage_employee_rw on storage.objects;
drop policy if exists stockvision_storage_owner on storage.objects;
drop policy if exists stockvision_storage_employee on storage.objects;

-- Buckets are NOT deleted here (Supabase forbids direct deletes on storage
-- tables). Section 12 upserts them as private. To wipe old files, empty the
-- buckets first via Dashboard -> Storage -> (bucket) -> Empty bucket, or the
-- Storage API.

-- -----------------------------------------------------------------------------
-- 1. JWT / TENANT HELPERS
-- -----------------------------------------------------------------------------

create or replace function public.is_employee_session()
returns boolean
language sql stable
as $$
  select coalesce(auth.jwt() ->> 'app_role', '') = 'employee';
$$;

create or replace function public.auth_owner_id()
returns uuid
language sql stable
as $$
  select case
    when public.is_employee_session() then null
    else auth.uid()
  end;
$$;

create or replace function public.auth_location_id()
returns uuid
language sql stable
as $$
  select case
    when public.is_employee_session()
    then nullif(auth.jwt() ->> 'location_id', '')::uuid
    else null
  end;
$$;

create or replace function public.auth_employee_owner_id()
returns uuid
language sql stable
as $$
  select case
    when public.is_employee_session()
    then nullif(auth.jwt() ->> 'owner_id', '')::uuid
    else null
  end;
$$;

create or replace function public.auth_employee_id()
returns uuid
language sql stable
as $$
  select case
    when public.is_employee_session()
    then nullif(auth.jwt() ->> 'employee_id', '')::uuid
    else null
  end;
$$;

create or replace function public.has_permission(p_permission text)
returns boolean
language sql stable
as $$
  select
    public.is_employee_session()
    and coalesce((auth.jwt() -> 'permissions') ? p_permission, false);
$$;

revoke all on function public.is_employee_session() from public, anon;
revoke all on function public.auth_owner_id() from public, anon;
revoke all on function public.auth_location_id() from public, anon;
revoke all on function public.auth_employee_owner_id() from public, anon;
revoke all on function public.auth_employee_id() from public, anon;
revoke all on function public.has_permission(text) from public, anon;

grant execute on function public.is_employee_session() to authenticated;
grant execute on function public.auth_owner_id() to authenticated;
grant execute on function public.auth_location_id() to authenticated;
grant execute on function public.auth_employee_owner_id() to authenticated;
grant execute on function public.auth_employee_id() to authenticated;
grant execute on function public.has_permission(text) to authenticated;

-- -----------------------------------------------------------------------------
-- 2. OWNERS, LOCATIONS AND EMPLOYEES
-- -----------------------------------------------------------------------------

create table public.owners (
  id uuid primary key references auth.users(id) on delete cascade,
  display_name text not null default '',
  created_at timestamptz not null default now()
);

create table public.locations (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null references public.owners(id) on delete cascade,
  code text not null check (length(trim(code)) between 1 and 20),
  name text not null check (length(trim(name)) between 1 and 120),
  address text,
  timezone text not null default 'Europe/Belgrade',
  is_active boolean not null default true,
  employee_permissions text[] not null default
    array['inventory.view','camera.view','camera.use','sales.confirm'],
  settings jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now(),
  unique (id, owner_id),
  unique (owner_id, code)
);

create or replace function private.enforce_location_limit()
returns trigger
language plpgsql
security definer
set search_path = public, pg_temp
as $$
begin
  perform 1 from public.owners where id = new.owner_id for update;
  if not found then
    raise exception 'owner does not exist';
  end if;

  if (select count(*) from public.locations where owner_id = new.owner_id) >= 14 then
    raise exception 'location limit reached (14 per owner)'
      using errcode = 'check_violation';
  end if;

  return new;
end;
$$;

create trigger locations_limit
before insert on public.locations
for each row execute function private.enforce_location_limit();

create table public.employees (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null,
  location_id uuid not null,
  display_name text not null check (length(trim(display_name)) between 1 and 80),
  role text not null default 'employee'
    check (role in ('employee','manager')),
  extra_permissions text[] not null default '{}',
  is_active boolean not null default true,
  pin_hash text,
  pin_lookup text,
  created_at timestamptz not null default now(),
  foreign key (location_id, owner_id)
    references public.locations(id, owner_id) on delete cascade,
  unique (id, owner_id),
  unique (id, location_id)
);

create unique index employees_pin_unique
on public.employees(location_id, pin_lookup)
where pin_lookup is not null;

-- PIN hashes and PIN lookup values are service-role-only.
create table public.location_pins (
  location_id uuid primary key references public.locations(id) on delete cascade,
  pin_hash text not null,
  updated_at timestamptz not null default now()
);

create table public.pin_attempts (
  id bigint generated always as identity primary key,
  location_id uuid not null references public.locations(id) on delete cascade,
  client_key text not null,
  success boolean not null,
  attempted_at timestamptz not null default now()
);

create index pin_attempts_lookup
on public.pin_attempts(location_id, client_key, attempted_at desc);

-- -----------------------------------------------------------------------------
-- 3. PRODUCT CATALOGUE, VARIANTS AND LOCATION CONFIGURATION
-- -----------------------------------------------------------------------------

create table public.products (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null references public.owners(id) on delete cascade,
  name text not null check (length(trim(name)) between 1 and 120),
  brand text,
  category text,
  barcode text,
  is_active boolean not null default true,
  created_at timestamptz not null default now(),
  unique (id, owner_id)
);

create index products_owner_name
on public.products(owner_id, name);

-- A product can have variants such as 250 ml, 500 ml, single, double,
-- bottle, can, package size, etc. Variants are shared across owner's locations.
create table public.product_variants (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null,
  product_id uuid not null,
  name text not null check (length(trim(name)) between 1 and 120),
  barcode text,
  volume_ml integer check (volume_ml is null or volume_ml > 0),
  packaging text,
  unit_of_measure text not null default 'unit',
  is_active boolean not null default true,
  metadata jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now(),
  foreign key (product_id, owner_id)
    references public.products(id, owner_id) on delete cascade,
  unique (id, owner_id),
  unique (id, product_id, owner_id)
);

create index variants_product
on public.product_variants(product_id, name);

create unique index variants_owner_barcode_unique
on public.product_variants(owner_id, barcode)
where barcode is not null and barcode <> '';

-- Per-location pricing, supplier, minimum stock and activation.
create table public.location_products (
  owner_id uuid not null,
  location_id uuid not null,
  product_id uuid not null,
  variant_id uuid not null,
  purchase_price numeric(12,2) check (purchase_price is null or purchase_price >= 0),
  selling_price numeric(12,2) check (selling_price is null or selling_price >= 0),
  min_stock numeric(12,3) not null default 0 check (min_stock >= 0),
  supplier text,
  is_active boolean not null default true,
  created_at timestamptz not null default now(),
  primary key (location_id, variant_id),
  foreign key (location_id, owner_id)
    references public.locations(id, owner_id) on delete cascade,
  foreign key (product_id, owner_id)
    references public.products(id, owner_id) on delete cascade,
  foreign key (variant_id, product_id, owner_id)
    references public.product_variants(id, product_id, owner_id) on delete cascade
);

create index location_products_product
on public.location_products(location_id, product_id);

create table public.product_reference_images (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null,
  product_id uuid not null,
  variant_id uuid,
  storage_path text not null,
  sha256 text,
  angle text,
  embedding real[],
  embedding_model text,
  created_by_employee uuid,
  created_at timestamptz not null default now(),
  foreign key (product_id, owner_id)
    references public.products(id, owner_id) on delete cascade,
  foreign key (variant_id, product_id, owner_id)
    references public.product_variants(id, product_id, owner_id) on delete cascade,
  foreign key (created_by_employee, owner_id)
    references public.employees(id, owner_id)
);

create index reference_images_product
on public.product_reference_images(product_id);

-- -----------------------------------------------------------------------------
-- 4. CAMERAS, ZONES AND POS IMPORTS
-- -----------------------------------------------------------------------------

create table public.cameras (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null,
  location_id uuid not null,
  name text not null check (length(trim(name)) between 1 and 80),
  kind text not null check (kind in ('phone','rtsp','onvif')),
  status text not null default 'unknown'
    check (status in ('online','offline','unknown')),
  last_seen_at timestamptz,
  gateway_id text,
  credential_ref text,
  config jsonb not null default '{}'::jsonb,
  is_active boolean not null default true,
  created_at timestamptz not null default now(),
  foreign key (location_id, owner_id)
    references public.locations(id, owner_id) on delete cascade,
  unique (id, owner_id),
  unique (id, location_id)
);

create index cameras_location on public.cameras(location_id);

create table public.camera_zones (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null,
  location_id uuid not null,
  camera_id uuid not null,
  name text not null,
  kind text not null check (kind in
    ('counter','cashier','fridge','shelf','preparation','pickup','restricted')),
  polygon jsonb not null
    check (jsonb_typeof(polygon) = 'array' and jsonb_array_length(polygon) >= 3),
  monitored boolean not null default false,
  rules jsonb not null default '{}'::jsonb,
  priority integer not null default 0,
  foreign key (camera_id, location_id)
    references public.cameras(id, location_id) on delete cascade,
  foreign key (location_id, owner_id)
    references public.locations(id, owner_id) on delete cascade,
  unique (id, location_id)
);

create index camera_zones_camera on public.camera_zones(camera_id);

create table public.pos_transactions (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null,
  location_id uuid not null,
  external_ref text not null,
  occurred_at timestamptz not null,
  lines jsonb not null default '[]'::jsonb,
  raw jsonb,
  created_at timestamptz not null default now(),
  foreign key (location_id, owner_id)
    references public.locations(id, owner_id) on delete cascade,
  unique (location_id, external_ref),
  unique (id, location_id, owner_id)
);

-- -----------------------------------------------------------------------------
-- 5. INVENTORY EVENT LEDGER AND DERIVED STOCK
-- -----------------------------------------------------------------------------

create table public.inventory_events (
  id uuid primary key, -- client-generated UUID makes retries idempotent
  owner_id uuid not null,
  location_id uuid not null,
  product_id uuid,
  variant_id uuid,
  event_type text not null check (event_type in
    ('placed','picked_up','moved','returned','removed_unverified',
     'unknown_product','sold','wasted','delivery','adjustment')),
  quantity numeric(12,3) not null default 1,
  occurred_at timestamptz not null,
  camera_id uuid,
  zone_id uuid,
  from_zone_id uuid,
  track_id text,
  employee_id uuid,
  confirmed_by_owner uuid,
  ai_confidence real check (ai_confidence is null or ai_confidence between 0 and 1),
  pos_transaction_id uuid,
  verification_status text not null default 'unverified'
    check (verification_status in ('unverified','needs_confirmation','estimated','confirmed')),
  resolution text check (resolution in ('sale','returned','wasted','dismissed')),
  snapshot_path text,
  note text,
  created_at timestamptz not null default now(),
  foreign key (location_id, owner_id)
    references public.locations(id, owner_id) on delete cascade,
  foreign key (product_id, owner_id)
    references public.products(id, owner_id),
  foreign key (variant_id, product_id, owner_id)
    references public.product_variants(id, product_id, owner_id),
  foreign key (camera_id, location_id)
    references public.cameras(id, location_id),
  foreign key (zone_id, location_id)
    references public.camera_zones(id, location_id),
  foreign key (from_zone_id, location_id)
    references public.camera_zones(id, location_id),
  foreign key (employee_id, owner_id)
    references public.employees(id, owner_id),
  foreign key (pos_transaction_id, location_id, owner_id)
    references public.pos_transactions(id, location_id, owner_id),
  check (event_type = 'adjustment' or quantity > 0),
  check (event_type <> 'sold' or (
    verification_status = 'confirmed'
    and (pos_transaction_id is not null or employee_id is not null or confirmed_by_owner is not null)
  )),
  check (verification_status <> 'confirmed' or (
    pos_transaction_id is not null or employee_id is not null or confirmed_by_owner is not null
  ))
);

create index events_location_time
on public.inventory_events(location_id, occurred_at desc);

create index events_variant
on public.inventory_events(location_id, variant_id)
where variant_id is not null;

create index events_pending_removals
on public.inventory_events(location_id, variant_id)
where resolution is null
  and event_type in ('picked_up','removed_unverified');

create or replace function private.guard_event_update()
returns trigger
language plpgsql
as $$
begin
  if (new.id, new.owner_id, new.location_id, new.product_id, new.variant_id,
      new.event_type, new.quantity, new.occurred_at, new.camera_id, new.zone_id,
      new.from_zone_id, new.track_id, new.ai_confidence, new.pos_transaction_id,
      new.snapshot_path, new.created_at)
     is distinct from
     (old.id, old.owner_id, old.location_id, old.product_id, old.variant_id,
      old.event_type, old.quantity, old.occurred_at, old.camera_id, old.zone_id,
      old.from_zone_id, old.track_id, old.ai_confidence, old.pos_transaction_id,
      old.snapshot_path, old.created_at) then
    raise exception 'inventory event source data is immutable';
  end if;
  return new;
end;
$$;

create trigger events_guard
before update on public.inventory_events
for each row execute function private.guard_event_update();

create table public.stock_levels (
  owner_id uuid not null,
  location_id uuid not null,
  product_id uuid not null,
  variant_id uuid not null,
  confirmed_qty numeric(12,3) not null default 0,
  pending_removal_qty numeric(12,3) not null default 0,
  estimated_qty numeric(12,3)
    generated always as (confirmed_qty - pending_removal_qty) stored,
  updated_at timestamptz not null default now(),
  primary key (location_id, variant_id),
  foreign key (location_id, owner_id)
    references public.locations(id, owner_id) on delete cascade,
  foreign key (product_id, owner_id)
    references public.products(id, owner_id) on delete cascade,
  foreign key (variant_id, product_id, owner_id)
    references public.product_variants(id, product_id, owner_id) on delete cascade
);

create or replace function private.refresh_stock(p_location uuid, p_variant uuid)
returns void
language plpgsql
security definer
set search_path = public, private, pg_temp
as $$
declare
  v_owner uuid;
  v_product uuid;
begin
  if p_variant is null then return; end if;

  select l.owner_id, pv.product_id
    into v_owner, v_product
  from public.locations l
  join public.product_variants pv on pv.owner_id = l.owner_id
  where l.id = p_location and pv.id = p_variant;

  if v_owner is null then return; end if;

  insert into public.stock_levels
    (owner_id, location_id, product_id, variant_id, confirmed_qty, pending_removal_qty)
  select
    v_owner,
    p_location,
    v_product,
    p_variant,
    coalesce(sum(case
      when e.verification_status = 'confirmed' and e.event_type in ('delivery','adjustment')
        then e.quantity
      when e.verification_status = 'confirmed' and e.event_type in ('sold','wasted')
        then -e.quantity
      else 0
    end), 0),
    coalesce(sum(case
      when e.event_type in ('picked_up','removed_unverified')
       and e.resolution is null
       and e.verification_status <> 'confirmed'
        then e.quantity
      else 0
    end), 0)
  from public.inventory_events e
  where e.location_id = p_location and e.variant_id = p_variant
  on conflict (location_id, variant_id) do update
    set confirmed_qty = excluded.confirmed_qty,
        pending_removal_qty = excluded.pending_removal_qty,
        updated_at = now();
end;
$$;

create or replace function private.on_event_change()
returns trigger
language plpgsql
security definer
set search_path = public, private, pg_temp
as $$
begin
  perform private.refresh_stock(new.location_id, new.variant_id);
  if tg_op = 'UPDATE'
     and (old.location_id, old.variant_id) is distinct from
         (new.location_id, new.variant_id) then
    perform private.refresh_stock(old.location_id, old.variant_id);
  end if;
  return null;
end;
$$;

create trigger events_stock
after insert or update on public.inventory_events
for each row execute function private.on_event_change();

-- Compatibility/read model: old inventory and stock_movements are views, not
-- independently writable duplicate tables. Stock is always ledger-derived.
create view public.inventory
with (security_invoker = true)
as
select
  sl.variant_id as id,
  sl.owner_id,
  sl.location_id,
  sl.product_id,
  sl.variant_id,
  sl.confirmed_qty as quantity,
  pv.unit_of_measure as unit,
  lp.min_stock as minimum_quantity,
  sl.updated_at,
  sl.confirmed_qty,
  sl.pending_removal_qty,
  sl.estimated_qty
from public.stock_levels sl
join public.product_variants pv
  on pv.id = sl.variant_id and pv.owner_id = sl.owner_id
left join public.location_products lp
  on lp.location_id = sl.location_id and lp.variant_id = sl.variant_id;

create view public.stock_movements
with (security_invoker = true)
as
select
  e.id,
  e.owner_id,
  e.location_id,
  e.product_id,
  e.variant_id,
  e.quantity,
  case
    when e.verification_status <> 'confirmed' then 0::numeric
    when e.event_type in ('delivery','adjustment') then e.quantity
    when e.event_type in ('sold','wasted') then -e.quantity
    else 0::numeric
  end as difference,
  e.event_type as reason,
  case
    when e.camera_id is not null then 'camera'
    when e.pos_transaction_id is not null then 'pos'
    when e.employee_id is not null then 'employee_pin'
    when e.confirmed_by_owner is not null then 'owner'
    else 'system'
  end as source,
  e.employee_id as user_id,
  e.occurred_at as created_at,
  e.verification_status,
  e.resolution
from public.inventory_events e;

-- -----------------------------------------------------------------------------
-- 6. SALES
-- -----------------------------------------------------------------------------

create table public.sales (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null,
  location_id uuid not null,
  product_id uuid not null,
  variant_id uuid not null,
  quantity numeric(12,3) not null check (quantity > 0),
  unit_price numeric(12,2) check (unit_price is null or unit_price >= 0),
  source text not null check (source in ('pos','employee_pin','owner')),
  pos_transaction_id uuid,
  confirmed_by_employee uuid,
  confirmed_by_owner uuid,
  matched_event_id uuid references public.inventory_events(id),
  occurred_at timestamptz not null default now(),
  created_at timestamptz not null default now(),
  foreign key (location_id, owner_id)
    references public.locations(id, owner_id) on delete cascade,
  foreign key (product_id, owner_id)
    references public.products(id, owner_id),
  foreign key (variant_id, product_id, owner_id)
    references public.product_variants(id, product_id, owner_id),
  foreign key (confirmed_by_employee, owner_id)
    references public.employees(id, owner_id),
  foreign key (pos_transaction_id, location_id, owner_id)
    references public.pos_transactions(id, location_id, owner_id),
  check (pos_transaction_id is not null
      or confirmed_by_employee is not null
      or confirmed_by_owner is not null)
);

create index sales_location_time
on public.sales(location_id, occurred_at desc);

-- -----------------------------------------------------------------------------
-- 7. AI DETECTIONS AND TRACKING
-- -----------------------------------------------------------------------------

create table public.object_tracks (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null,
  location_id uuid not null,
  camera_id uuid not null,
  product_id uuid,
  variant_id uuid,
  track_key text not null,
  first_seen_at timestamptz not null,
  last_seen_at timestamptz not null,
  label_confidence real check (label_confidence is null or label_confidence between 0 and 1),
  foreign key (camera_id, location_id)
    references public.cameras(id, location_id) on delete cascade,
  foreign key (location_id, owner_id)
    references public.locations(id, owner_id) on delete cascade,
  foreign key (product_id, owner_id)
    references public.products(id, owner_id),
  foreign key (variant_id, product_id, owner_id)
    references public.product_variants(id, product_id, owner_id),
  unique (camera_id, track_key, first_seen_at)
);

create table public.ai_detections (
  id bigint generated always as identity primary key,
  owner_id uuid not null,
  location_id uuid not null,
  camera_id uuid not null,
  track_id uuid references public.object_tracks(id) on delete set null,
  product_id uuid,
  variant_id uuid,
  label text,
  confidence real check (confidence is null or confidence between 0 and 1),
  box jsonb,
  detected_at timestamptz not null default now(),
  foreign key (camera_id, location_id)
    references public.cameras(id, location_id) on delete cascade,
  foreign key (location_id, owner_id)
    references public.locations(id, owner_id) on delete cascade,
  foreign key (product_id, owner_id)
    references public.products(id, owner_id),
  foreign key (variant_id, product_id, owner_id)
    references public.product_variants(id, product_id, owner_id)
);

create index detections_camera_time
on public.ai_detections(camera_id, detected_at desc);

-- -----------------------------------------------------------------------------
-- 8. RECORDINGS, ALERTS, PUSH AND AUDIT
-- -----------------------------------------------------------------------------

create table public.recordings (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null,
  location_id uuid not null,
  camera_id uuid,
  event_id uuid references public.inventory_events(id) on delete set null,
  storage_path text not null,
  started_at timestamptz not null,
  ended_at timestamptz,
  size_bytes bigint check (size_bytes is null or size_bytes >= 0),
  encryption_key_id text,
  created_at timestamptz not null default now(),
  expires_at timestamptz not null,
  preserved boolean not null default false,
  preserved_by uuid,
  preserved_at timestamptz,
  preserved_reason text,
  deleted_at timestamptz,
  deletion_status text not null default 'scheduled'
    check (deletion_status in ('scheduled','deleted','failed','preserved')),
  foreign key (location_id, owner_id)
    references public.locations(id, owner_id) on delete cascade,
  foreign key (camera_id, location_id)
    references public.cameras(id, location_id),
  foreign key (preserved_by)
    references auth.users(id)
);

create index recordings_due
on public.recordings(expires_at)
where deleted_at is null and not preserved;

create or replace function private.set_recording_expiry()
returns trigger
language plpgsql
security definer
set search_path = public, private, pg_temp
as $$
declare
  v_hours integer;
begin
  select coalesce(nullif(settings ->> 'recording_retention_hours','')::integer, 48)
    into v_hours
  from public.locations
  where id = new.location_id and owner_id = new.owner_id;

  new.created_at := coalesce(new.created_at, now());
  new.expires_at := new.created_at
    + make_interval(hours => greatest(1, least(coalesce(v_hours,48),168)));
  return new;
end;
$$;

create trigger recordings_expiry
before insert on public.recordings
for each row execute function private.set_recording_expiry();

create table public.alerts (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null,
  location_id uuid not null,
  camera_id uuid,
  product_id uuid,
  variant_id uuid,
  event_id uuid references public.inventory_events(id) on delete set null,
  recording_id uuid references public.recordings(id) on delete set null,
  type text not null check (type in
    ('product_removed','camera_offline','low_stock','unknown_product',
     'unusual_activity','restricted_zone')),
  priority text not null default 'medium'
    check (priority in ('low','medium','high','critical')),
  status text not null default 'open'
    check (status in ('open','acknowledged','resolved','dismissed')),
  confidence real check (confidence is null or confidence between 0 and 1),
  snapshot_path text,
  message text,
  dedupe_key text,
  created_at timestamptz not null default now(),
  acknowledged_by uuid,
  acknowledged_at timestamptz,
  resolved_by uuid,
  resolved_at timestamptz,
  unique (id, owner_id),
  foreign key (location_id, owner_id)
    references public.locations(id, owner_id) on delete cascade,
  foreign key (camera_id, location_id)
    references public.cameras(id, location_id),
  foreign key (product_id, owner_id)
    references public.products(id, owner_id),
  foreign key (variant_id, product_id, owner_id)
    references public.product_variants(id, product_id, owner_id),
  unique (owner_id, dedupe_key)
);

create index alerts_owner_status
on public.alerts(owner_id, status, created_at desc);

create table public.push_tokens (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null references public.owners(id) on delete cascade,
  token text not null unique,
  platform text not null default 'ios'
    check (platform in ('ios','android','web')),
  created_at timestamptz not null default now()
);

create table public.notification_deliveries (
  id uuid primary key default gen_random_uuid(),
  alert_id uuid not null references public.alerts(id) on delete cascade,
  owner_id uuid not null,
  channel text not null check (channel in ('push','in_app')),
  status text not null check (status in ('queued','sent','failed')),
  error text,
  created_at timestamptz not null default now(),
  foreign key (alert_id, owner_id)
    references public.alerts(id, owner_id) on delete cascade
);

create index notification_deliveries_owner
on public.notification_deliveries(owner_id, created_at desc);

create table public.audit_log (
  id bigint generated always as identity primary key,
  owner_id uuid not null,
  location_id uuid,
  actor_type text not null check (actor_type in ('owner','employee','system')),
  actor_id uuid,
  action text not null,
  entity text,
  entity_id text,
  details jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now(),
  foreign key (owner_id) references public.owners(id) on delete cascade,
  foreign key (location_id, owner_id)
    references public.locations(id, owner_id) on delete cascade
);

create index audit_owner_time
on public.audit_log(owner_id, created_at desc);

create or replace function private.audit_immutable()
returns trigger
language plpgsql
as $$
begin
  raise exception 'audit_log is append-only';
end;
$$;

create trigger audit_no_update
before update or delete on public.audit_log
for each row execute function private.audit_immutable();

-- -----------------------------------------------------------------------------
-- 9. SECURE SERVER-SIDE FUNCTIONS
-- -----------------------------------------------------------------------------

create or replace function public.log_audit(
  p_action text,
  p_entity text default null,
  p_entity_id text default null,
  p_details jsonb default '{}'::jsonb,
  p_location uuid default null
)
returns void
language plpgsql
security definer
set search_path = public, private, pg_temp
as $$
declare
  v_owner uuid;
  v_location uuid;
  v_actor_type text;
  v_actor uuid;
begin
  if public.is_employee_session() then
    v_owner := public.auth_employee_owner_id();
    v_location := public.auth_location_id();
    v_actor_type := 'employee';
    v_actor := public.auth_employee_id();

    if v_owner is null or v_location is null then
      raise exception 'invalid employee session';
    end if;
  elsif auth.uid() is not null then
    v_owner := auth.uid();
    v_location := p_location;
    v_actor_type := 'owner';
    v_actor := auth.uid();

    if v_location is not null and not exists (
      select 1 from public.locations
      where id = v_location and owner_id = v_owner
    ) then
      raise exception 'unknown location';
    end if;
  else
    raise exception 'not authenticated';
  end if;

  insert into public.audit_log
    (owner_id, location_id, actor_type, actor_id, action, entity, entity_id, details)
  values
    (v_owner, v_location, v_actor_type, v_actor,
     p_action, p_entity, p_entity_id, coalesce(p_details,'{}'::jsonb));
end;
$$;

create or replace function public.preserve_recording(
  p_recording uuid,
  p_reason text
)
returns void
language plpgsql
security definer
set search_path = public, private, pg_temp
as $$
declare
  r public.recordings%rowtype;
begin
  if public.auth_owner_id() is null then
    raise exception 'only owners may preserve recordings';
  end if;

  if coalesce(length(trim(p_reason)),0) < 3 then
    raise exception 'a reason is required';
  end if;

  select * into r
  from public.recordings
  where id = p_recording and owner_id = public.auth_owner_id()
  for update;

  if not found then raise exception 'recording not found'; end if;
  if r.deleted_at is not null then raise exception 'recording was already deleted'; end if;

  update public.recordings
  set preserved = true,
      preserved_by = auth.uid(),
      preserved_at = now(),
      preserved_reason = p_reason,
      deletion_status = 'preserved'
  where id = p_recording;

  insert into public.audit_log
    (owner_id, location_id, actor_type, actor_id, action, entity, entity_id, details)
  values
    (r.owner_id, r.location_id, 'owner', auth.uid(),
     'recording.preserved', 'recording', p_recording::text,
     jsonb_build_object('reason',p_reason));
end;
$$;

-- The trusted actor is taken from the verified JWT. A camera event cannot
-- become a confirmed sale merely because a client labels it as one.
create or replace function public.resolve_removal(
  p_event uuid,
  p_resolution text,
  p_unit_price numeric default null
)
returns void
language plpgsql
security definer
set search_path = public, private, pg_temp
as $$
declare
  e public.inventory_events%rowtype;
  v_owner uuid;
  v_employee uuid;
  v_owner_actor uuid;
  v_location uuid;
  v_new_event uuid;
begin
  if p_resolution not in ('sale','returned','wasted','dismissed') then
    raise exception 'invalid resolution';
  end if;

  if p_unit_price is not null and p_unit_price < 0 then
    raise exception 'unit price cannot be negative';
  end if;

  if public.is_employee_session() then
    if not public.has_permission('sales.confirm') then
      raise exception 'not permitted';
    end if;

    v_owner := public.auth_employee_owner_id();
    v_employee := public.auth_employee_id();
    v_location := public.auth_location_id();

    if v_employee is null then
      raise exception 'a personal employee PIN is required to confirm';
    end if;

    select * into e
    from public.inventory_events
    where id = p_event and owner_id = v_owner and location_id = v_location
    for update;
  elsif auth.uid() is not null then
    v_owner := auth.uid();
    v_owner_actor := auth.uid();

    select * into e
    from public.inventory_events
    where id = p_event and owner_id = v_owner
    for update;
  else
    raise exception 'not authenticated';
  end if;

  if not found then raise exception 'event not found'; end if;

  if e.event_type not in ('picked_up','removed_unverified')
     or e.resolution is not null then
    raise exception 'event cannot be resolved';
  end if;

  if p_resolution in ('sale','wasted')
     and (e.product_id is null or e.variant_id is null) then
    raise exception 'assign a product variant first';
  end if;

  update public.inventory_events
  set resolution = p_resolution,
      verification_status = 'confirmed',
      employee_id = v_employee,
      confirmed_by_owner = v_owner_actor
  where id = p_event;

  if p_resolution in ('sale','wasted') then
    v_new_event := gen_random_uuid();

    insert into public.inventory_events (
      id, owner_id, location_id, product_id, variant_id, event_type,
      quantity, occurred_at, camera_id, zone_id, employee_id,
      confirmed_by_owner, verification_status, note
    )
    values (
      v_new_event, e.owner_id, e.location_id, e.product_id, e.variant_id,
      case when p_resolution = 'sale' then 'sold' else 'wasted' end,
      e.quantity, e.occurred_at, e.camera_id, e.zone_id, v_employee,
      v_owner_actor, 'confirmed', 'resolved from event ' || p_event::text
    );

    if p_resolution = 'sale' then
      insert into public.sales (
        owner_id, location_id, product_id, variant_id, quantity,
        unit_price, source, confirmed_by_employee, confirmed_by_owner,
        matched_event_id, occurred_at
      )
      values (
        e.owner_id, e.location_id, e.product_id, e.variant_id, e.quantity,
        p_unit_price,
        case when v_employee is not null then 'employee_pin' else 'owner' end,
        v_employee, v_owner_actor, p_event, e.occurred_at
      );
    end if;
  end if;

  insert into public.audit_log (
    owner_id, location_id, actor_type, actor_id,
    action, entity, entity_id, details
  )
  values (
    e.owner_id, e.location_id,
    case when v_employee is not null then 'employee' else 'owner' end,
    coalesce(v_employee,v_owner_actor),
    'event.resolved', 'inventory_event', p_event::text,
    jsonb_build_object('resolution',p_resolution)
  );
end;
$$;

-- -----------------------------------------------------------------------------
-- 10. ROW LEVEL SECURITY — ENABLE ON EVERY BASE TABLE
-- -----------------------------------------------------------------------------

alter table public.owners enable row level security;
alter table public.locations enable row level security;
alter table public.employees enable row level security;
alter table public.location_pins enable row level security;
alter table public.pin_attempts enable row level security;
alter table public.products enable row level security;
alter table public.product_variants enable row level security;
alter table public.location_products enable row level security;
alter table public.product_reference_images enable row level security;
alter table public.cameras enable row level security;
alter table public.camera_zones enable row level security;
alter table public.pos_transactions enable row level security;
alter table public.inventory_events enable row level security;
alter table public.stock_levels enable row level security;
alter table public.sales enable row level security;
alter table public.object_tracks enable row level security;
alter table public.ai_detections enable row level security;
alter table public.recordings enable row level security;
alter table public.alerts enable row level security;
alter table public.push_tokens enable row level security;
alter table public.notification_deliveries enable row level security;
alter table public.audit_log enable row level security;

-- Owners
create policy owners_self
on public.owners for all to authenticated
using (id = public.auth_owner_id())
with check (id = public.auth_owner_id());

-- Locations
create policy locations_owner
on public.locations for all to authenticated
using (owner_id = public.auth_owner_id())
with check (owner_id = public.auth_owner_id());

create policy locations_employee_read
on public.locations for select to authenticated
using (id = public.auth_location_id());

-- Employees: PIN/hash columns are never granted to authenticated clients.
create policy employees_owner_read
on public.employees for select to authenticated
using (owner_id = public.auth_owner_id());

create policy employees_self_read
on public.employees for select to authenticated
using (
  location_id = public.auth_location_id()
  and id = public.auth_employee_id()
);

-- Products and variants
create policy products_owner
on public.products for all to authenticated
using (owner_id = public.auth_owner_id())
with check (owner_id = public.auth_owner_id());

create policy products_employee_read
on public.products for select to authenticated
using (
  public.has_permission('inventory.view')
  and exists (
    select 1 from public.location_products lp
    where lp.product_id = products.id
      and lp.location_id = public.auth_location_id()
      and lp.is_active
  )
);

create policy variants_owner
on public.product_variants for all to authenticated
using (owner_id = public.auth_owner_id())
with check (owner_id = public.auth_owner_id());

create policy variants_employee_read
on public.product_variants for select to authenticated
using (
  public.has_permission('inventory.view')
  and exists (
    select 1 from public.location_products lp
    where lp.variant_id = product_variants.id
      and lp.location_id = public.auth_location_id()
      and lp.is_active
  )
);

create policy location_products_owner
on public.location_products for all to authenticated
using (owner_id = public.auth_owner_id())
with check (owner_id = public.auth_owner_id());

create policy location_products_employee_read
on public.location_products for select to authenticated
using (
  location_id = public.auth_location_id()
  and public.has_permission('inventory.view')
);

create policy reference_images_owner
on public.product_reference_images for all to authenticated
using (owner_id = public.auth_owner_id())
with check (owner_id = public.auth_owner_id());

create policy reference_images_employee_read
on public.product_reference_images for select to authenticated
using (
  public.has_permission('inventory.view')
  and exists (
    select 1 from public.location_products lp
    where lp.product_id = product_reference_images.product_id
      and lp.location_id = public.auth_location_id()
  )
);

create policy reference_images_employee_add
on public.product_reference_images for insert to authenticated
with check (
  public.has_permission('products.register')
  and owner_id = public.auth_employee_owner_id()
  and exists (
    select 1 from public.location_products lp
    where lp.product_id = product_reference_images.product_id
      and lp.location_id = public.auth_location_id()
  )
);

-- Cameras and zones
create policy cameras_owner
on public.cameras for all to authenticated
using (owner_id = public.auth_owner_id())
with check (owner_id = public.auth_owner_id());

create policy cameras_employee_read
on public.cameras for select to authenticated
using (
  location_id = public.auth_location_id()
  and public.has_permission('camera.view')
);

create policy zones_owner
on public.camera_zones for all to authenticated
using (owner_id = public.auth_owner_id())
with check (owner_id = public.auth_owner_id());

create policy zones_employee_read
on public.camera_zones for select to authenticated
using (
  location_id = public.auth_location_id()
  and public.has_permission('camera.view')
);

-- POS transactions: owner only; imports use service role.
create policy pos_owner
on public.pos_transactions for all to authenticated
using (owner_id = public.auth_owner_id())
with check (owner_id = public.auth_owner_id());

-- Inventory ledger
create policy events_owner
on public.inventory_events for select to authenticated
using (owner_id = public.auth_owner_id());

create policy events_owner_insert
on public.inventory_events for insert to authenticated
with check (owner_id = public.auth_owner_id());

create policy events_employee_read
on public.inventory_events for select to authenticated
using (
  location_id = public.auth_location_id()
  and public.has_permission('inventory.view')
);

create policy events_employee_camera_insert
on public.inventory_events for insert to authenticated
with check (
  location_id = public.auth_location_id()
  and owner_id = public.auth_employee_owner_id()
  and public.has_permission('camera.use')
  and event_type in
    ('placed','picked_up','moved','returned','removed_unverified','unknown_product')
  and verification_status <> 'confirmed'
  and (employee_id is null or employee_id = public.auth_employee_id())
);

-- Derived stock is read-only to clients.
create policy stock_owner_read
on public.stock_levels for select to authenticated
using (owner_id = public.auth_owner_id());

create policy stock_employee_read
on public.stock_levels for select to authenticated
using (
  location_id = public.auth_location_id()
  and public.has_permission('inventory.view')
);

-- Sales
create policy sales_owner_read
on public.sales for select to authenticated
using (owner_id = public.auth_owner_id());

create policy sales_employee_read
on public.sales for select to authenticated
using (
  location_id = public.auth_location_id()
  and public.has_permission('inventory.view')
);

-- POS/service role or resolve_removal writes sales; clients cannot insert sales.
-- Camera diagnostics
create policy tracks_owner
on public.object_tracks for all to authenticated
using (owner_id = public.auth_owner_id())
with check (owner_id = public.auth_owner_id());

create policy tracks_employee_read
on public.object_tracks for select to authenticated
using (
  location_id = public.auth_location_id()
  and public.has_permission('camera.view')
);

create policy detections_owner_read
on public.ai_detections for select to authenticated
using (owner_id = public.auth_owner_id());

create policy detections_employee_read
on public.ai_detections for select to authenticated
using (
  location_id = public.auth_location_id()
  and public.has_permission('camera.view')
);

-- Recordings: metadata owner-read only; playback via signed-URL Edge Function.
create policy recordings_owner_read
on public.recordings for select to authenticated
using (owner_id = public.auth_owner_id());

-- Alerts
create policy alerts_owner
on public.alerts for all to authenticated
using (owner_id = public.auth_owner_id())
with check (owner_id = public.auth_owner_id());

create policy alerts_employee_read
on public.alerts for select to authenticated
using (
  location_id = public.auth_location_id()
  and public.has_permission('inventory.view')
);

-- Push tokens
create policy push_tokens_owner
on public.push_tokens for all to authenticated
using (owner_id = public.auth_owner_id())
with check (owner_id = public.auth_owner_id());

-- Notification delivery records are server-managed; owner can read.
create policy deliveries_owner_read
on public.notification_deliveries for select to authenticated
using (owner_id = public.auth_owner_id());

-- Audit log is immutable; owner can read their own.
create policy audit_owner_read
on public.audit_log for select to authenticated
using (owner_id = public.auth_owner_id());

-- location_pins and pin_attempts intentionally have NO client policies.

-- -----------------------------------------------------------------------------
-- 11. GRANTS — MINIMUM CLIENT ACCESS
-- -----------------------------------------------------------------------------

revoke all on all tables in schema public from anon, authenticated;
revoke all on all sequences in schema public from anon, authenticated;
revoke execute on all functions in schema public from public, anon;

grant usage on schema public to authenticated;

grant select, insert, update, delete
on public.owners, public.locations, public.products,
   public.product_variants, public.location_products,
   public.product_reference_images, public.cameras,
   public.camera_zones, public.object_tracks,
   public.alerts, public.push_tokens
to authenticated;

grant select
on public.employees
to authenticated;

-- Explicit column grant: PIN hashes and lookup material are not exposed.
revoke all on public.employees from anon, authenticated;
grant select (
  id, owner_id, location_id, display_name, role,
  extra_permissions, is_active, created_at
) on public.employees to authenticated;

grant select, insert
on public.inventory_events
to authenticated;

grant select
on public.stock_levels, public.sales, public.ai_detections,
   public.recordings, public.notification_deliveries,
   public.audit_log, public.inventory, public.stock_movements
to authenticated;

-- No direct client writes to sales, stock_levels, recordings, audit,
-- notification deliveries, PIN tables or POS imports.
grant usage, select on all sequences in schema public to service_role;
grant all privileges on all tables in schema public to service_role;
grant all privileges on all sequences in schema public to service_role;
grant usage on schema private to service_role;

grant execute on function public.log_audit(text,text,text,jsonb,uuid)
to authenticated;
grant execute on function public.preserve_recording(uuid,text)
to authenticated;
grant execute on function public.resolve_removal(uuid,text,numeric)
to authenticated;

-- -----------------------------------------------------------------------------
-- 12. PRIVATE STORAGE BUCKETS AND POLICIES
-- -----------------------------------------------------------------------------

insert into storage.buckets(id, name, public)
values
  ('reference-images','reference-images',false),
  ('event-snapshots','event-snapshots',false),
  ('event-recordings','event-recordings',false)
on conflict (id) do update set public = false;

-- Storage path: {owner_id}/{location_id}/...
-- Recording bucket intentionally has no client policy.
create policy stockvision_storage_owner
on storage.objects for all to authenticated
using (
  bucket_id in ('reference-images','event-snapshots')
  and (storage.foldername(name))[1] = public.auth_owner_id()::text
)
with check (
  bucket_id in ('reference-images','event-snapshots')
  and (storage.foldername(name))[1] = public.auth_owner_id()::text
);

create policy stockvision_storage_employee
on storage.objects for all to authenticated
using (
  bucket_id in ('reference-images','event-snapshots')
  and (storage.foldername(name))[1] = public.auth_employee_owner_id()::text
  and (storage.foldername(name))[2] = public.auth_location_id()::text
  and (
    public.has_permission('camera.use')
    or (
      bucket_id = 'reference-images'
      and public.has_permission('products.register')
    )
  )
)
with check (
  bucket_id in ('reference-images','event-snapshots')
  and (storage.foldername(name))[1] = public.auth_employee_owner_id()::text
  and (storage.foldername(name))[2] = public.auth_location_id()::text
  and (
    public.has_permission('camera.use')
    or (
      bucket_id = 'reference-images'
      and public.has_permission('products.register')
    )
  )
);

-- -----------------------------------------------------------------------------
-- 13. REALTIME
-- -----------------------------------------------------------------------------

do $$
begin
  begin
    alter publication supabase_realtime add table public.alerts;
  exception when duplicate_object then null;
  end;

  begin
    alter publication supabase_realtime add table public.inventory_events;
  exception when duplicate_object then null;
  end;

  begin
    alter publication supabase_realtime add table public.cameras;
  exception when duplicate_object then null;
  end;

  begin
    alter publication supabase_realtime add table public.stock_levels;
  exception when duplicate_object then null;
  end;
end;
$$;

-- -----------------------------------------------------------------------------
-- 14. FUNCTION EXECUTION PERMISSIONS / PRIVATE FUNCTION HARDENING
-- -----------------------------------------------------------------------------

revoke all on function private.enforce_location_limit() from public, anon, authenticated;
revoke all on function private.guard_event_update() from public, anon, authenticated;
revoke all on function private.refresh_stock(uuid,uuid) from public, anon, authenticated;
revoke all on function private.on_event_change() from public, anon, authenticated;
revoke all on function private.set_recording_expiry() from public, anon, authenticated;
revoke all on function private.audit_immutable() from public, anon, authenticated;

commit;

-- =============================================================================
-- POST-INSTALL NOTES
-- =============================================================================
-- A. Create the owner row after Supabase Auth signup:
--    INSERT INTO public.owners(id, display_name) VALUES (auth.uid(), 'Owner name');
--    This must be done in a trusted signup trigger/function or server-side flow.
--
-- B. Employee PIN login must run in a trusted Edge Function:
--    * rate-limit using pin_attempts;
--    * verify PIN against a strong password hash;
--    * verify employee and location are active;
--    * mint a short-lived signed JWT with:
--        app_role = "employee"
--        owner_id, location_id, employee_id
--        permissions = effective permission array
--    * never expose service_role or JWT signing secrets to the app.
--
-- C. Effective employee permissions should be the intersection of the
--    location's employee_permissions and the employee's extra_permissions
--    policy chosen by your application. The signed JWT is authoritative.
--
-- D. Product setup:
--    create products -> product_variants -> location_products for each
--    location that stocks that variant.
--
-- E. Stock:
--    confirmed deliveries/adjustments increase confirmed_qty;
--    confirmed sales/waste decrease confirmed_qty;
--    unresolved camera removals reduce estimated_qty only;
--    stock_levels and inventory are read models, not client-write tables.
--
-- F. Use the service role only in trusted server-side code / Edge Functions.
--    Never ship it in the iOS app, web frontend, or any client bundle.
--
-- G. This script intentionally does not create a venue_members table:
--    owner ownership is represented by owners.id and locations.owner_id.
--    Employees are location-scoped and do not become Supabase Auth owners.
-- =============================================================================
