-- Phase 5.13: camera gateway registration and health telemetry.
-- RTSP/ONVIF credentials stay in the gateway secret store, never in Postgres or the iOS app.
alter table public.cameras
  add column if not exists protocol text not null default 'managed'
    check (protocol in ('managed','rtsp','onvif')),
  add column if not exists connection_state text not null default 'unconfigured'
    check (connection_state in ('unconfigured','connecting','online','offline','error')),
  add column if not exists last_error_code text,
  add column if not exists gateway_version text,
  add column if not exists last_health_check_at timestamptz;

create table if not exists public.camera_connection_events (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null,
  location_id uuid not null,
  camera_id uuid not null,
  gateway_id text not null,
  state text not null check (state in ('connecting','online','offline','error')),
  error_code text,
  gateway_version text,
  observed_at timestamptz not null default now(),
  foreign key (camera_id, location_id) references public.cameras(id, location_id) on delete cascade,
  foreign key (location_id, owner_id) references public.locations(id, owner_id) on delete cascade
);
create index if not exists camera_connection_events_recent
  on public.camera_connection_events(location_id, camera_id, observed_at desc);

alter table public.camera_connection_events enable row level security;
drop policy if exists camera_connection_events_owner_read on public.camera_connection_events;
create policy camera_connection_events_owner_read on public.camera_connection_events
  for select to authenticated using (owner_id = auth.uid() and not public.is_employee_session());
drop policy if exists camera_connection_events_employee_read on public.camera_connection_events;
create policy camera_connection_events_employee_read on public.camera_connection_events
  for select to authenticated using (
    public.is_employee_session()
    and location_id = public.auth_location_id()
    and public.has_permission('camera.view')
  );
revoke insert, update, delete on public.camera_connection_events from anon, authenticated;
grant select on public.camera_connection_events to authenticated;

-- Preserve existing owner CRUD, but prevent client JWTs from forging gateway health or secret refs.
create or replace function private.protect_camera_gateway_fields() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if coalesce(auth.role(), '') <> 'service_role' and (
    new.gateway_id is distinct from old.gateway_id
    or new.credential_ref is distinct from old.credential_ref
    or new.status is distinct from old.status
    or new.connection_state is distinct from old.connection_state
    or new.last_seen_at is distinct from old.last_seen_at
    or new.last_health_check_at is distinct from old.last_health_check_at
    or new.last_error_code is distinct from old.last_error_code
    or new.gateway_version is distinct from old.gateway_version
  ) then
    raise exception 'camera gateway fields are server-managed' using errcode = '42501';
  end if;
  return new;
end $$;
drop trigger if exists protect_camera_gateway_fields on public.cameras;
create trigger protect_camera_gateway_fields before update on public.cameras
  for each row execute function private.protect_camera_gateway_fields();
comment on column public.cameras.credential_ref is
  'Opaque reference into the camera gateway secret store. Never store RTSP URLs, usernames, or passwords here.';
comment on column public.cameras.gateway_id is
  'Trusted gateway identity assigned by server-side provisioning; not client supplied.';
