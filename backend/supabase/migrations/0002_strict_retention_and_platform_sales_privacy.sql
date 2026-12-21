-- STOCKVISION GO security hardening.
-- 1) Recordings expire exactly 48 hours after server-assigned creation time. No preservation path exists.
-- 2) Platform operators (app_metadata.platform_role=super_admin) cannot assume an owner identity.
-- 3) Employees may record an authorized sale through the existing controlled workflow, but cannot read sales.

-- Platform role must be assigned only by trusted server-side admin tooling (Supabase app_metadata).
create or replace function public.is_platform_admin()
returns boolean
language sql stable
as $$
  select coalesce(auth.jwt() -> 'app_metadata' ->> 'platform_role', '') = 'super_admin'
$$;

-- A platform operator never receives an owner tenant identity, even if the same Auth user
-- also happens to have an owners row. This closes owner-scoped RLS policies consistently.
create or replace function public.auth_owner_id()
returns uuid
language sql stable
as $$
  select case
    when public.is_employee_session() or public.is_platform_admin() then null
    else auth.uid()
  end
$$;

-- Sales are private financial records. No employee session, including one with inventory.view,
-- may select sales. The employee INSERT policy remains available only for the explicit
-- sales.confirm workflow; INSERT does not grant read access.
drop policy if exists sales_employee_read on public.sales;

-- Remove the indefinite-retention escape hatch entirely.
revoke all on function public.preserve_recording(uuid, text) from public, anon, authenticated;
drop function if exists public.preserve_recording(uuid, text);

-- Existing preserved recordings are brought back under the mandatory expiry rule.
update public.recordings
   set preserved = false,
       preserved_by = null,
       preserved_at = null,
       preserved_reason = null,
       expires_at = created_at + interval '48 hours',
       deletion_status = case when deleted_at is null then 'scheduled' else 'deleted' end;

-- Location-level overrides are no longer accepted.
update public.locations
   set settings = settings - 'recording_retention_hours'
 where settings ? 'recording_retention_hours';

create or replace function private.set_recording_expiry()
returns trigger
language plpgsql
security definer
set search_path = public, private
as $$
begin
  if tg_op = 'INSERT' then
    -- Never trust a client-supplied timestamp or expiry.
    new.created_at := clock_timestamp();
    new.expires_at := new.created_at + interval '48 hours';
    new.preserved := false;
    new.preserved_by := null;
    new.preserved_at := null;
    new.preserved_reason := null;
    new.deleted_at := null;
    new.deletion_status := 'scheduled';
    return new;
  end if;

  -- Immutable retention metadata. The sweeper may only set deletion metadata after removing
  -- the storage object; no update may extend or reset the 48-hour clock.
  if new.created_at is distinct from old.created_at
     or new.expires_at is distinct from old.expires_at then
    raise exception 'recording retention timestamps are immutable';
  end if;
  if new.preserved is distinct from false
     or new.preserved_by is not null
     or new.preserved_at is not null
     or new.preserved_reason is not null
     or new.deletion_status = 'preserved' then
    raise exception 'recording preservation is disabled; retention is fixed at 48 hours';
  end if;
  if old.deleted_at is not null and new.deleted_at is distinct from old.deleted_at then
    raise exception 'deleted recordings cannot be restored';
  end if;
  if old.deleted_at is not null and new.storage_path is distinct from old.storage_path then
    raise exception 'deleted recording storage path is immutable';
  end if;
  return new;
end
$$;

revoke all on function private.set_recording_expiry() from public, anon, authenticated;
drop trigger if exists recordings_expiry on public.recordings;
create trigger recordings_expiry
before insert or update on public.recordings
for each row execute function private.set_recording_expiry();

-- Explicitly document the trusted claim helper's callable scope.
revoke all on function public.is_platform_admin() from public, anon;
grant execute on function public.is_platform_admin() to authenticated;

comment on function public.is_platform_admin() is
  'True only for JWTs with trusted app_metadata.platform_role=super_admin.';
comment on function private.set_recording_expiry() is
  'Forces server-created recordings to expire 48 hours after creation; preservation and expiry edits are forbidden.';

-- SECURITY DEFINER sale-resolution RPCs must not fall back to auth.uid() for a platform operator.
-- This is necessary even when the platform account also happens to own a customer tenant.
create or replace function public.resolve_removal(p_event uuid, p_resolution text, p_unit_price numeric default null)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  e public.inventory_events;
  v_owner uuid;
  v_emp uuid;
  v_actor_owner uuid;
  v_new uuid;
  v_loc uuid;
begin
  if public.is_platform_admin() then
    raise exception 'platform administrators cannot access customer sale workflows';
  end if;
  if p_resolution not in ('sale', 'returned', 'wasted', 'dismissed') then
    raise exception 'invalid resolution';
  end if;
  if public.is_employee_session() then
    if not public.has_permission('sales.confirm') then raise exception 'not permitted'; end if;
    v_owner := public.auth_employee_owner_id();
    v_emp := public.auth_employee_id();
    v_loc := public.auth_location_id();
    if v_emp is null then raise exception 'a personal employee PIN is required to confirm'; end if;
    select * into e from public.inventory_events
      where id = p_event and owner_id = v_owner and location_id = v_loc for update;
  elsif auth.uid() is not null then
    v_owner := auth.uid();
    v_actor_owner := auth.uid();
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
     set resolution = p_resolution,
         verification_status = 'confirmed',
         employee_id = v_emp,
         confirmed_by_owner = v_actor_owner
   where id = p_event;

  if p_resolution in ('sale', 'wasted') then
    v_new := gen_random_uuid();
    insert into public.inventory_events
      (id, owner_id, location_id, product_id, event_type, quantity, occurred_at, camera_id, zone_id,
       employee_id, confirmed_by_owner, verification_status, note)
    values
      (v_new, e.owner_id, e.location_id, e.product_id,
       case when p_resolution = 'sale' then 'sold' else 'wasted' end,
       e.quantity, e.occurred_at, e.camera_id, e.zone_id, v_emp, v_actor_owner, 'confirmed',
       'resolved from event ' || p_event);
    if p_resolution = 'sale' then
      insert into public.sales
        (owner_id, location_id, product_id, quantity, unit_price, source, confirmed_by_employee,
         confirmed_by_owner, matched_event_id, occurred_at)
      values
        (e.owner_id, e.location_id, e.product_id, e.quantity, p_unit_price,
         case when v_emp is not null then 'employee_pin' else 'owner' end,
         v_emp, v_actor_owner, p_event, e.occurred_at);
    end if;
  end if;

  insert into public.audit_log
    (owner_id, location_id, actor_type, actor_id, action, entity, entity_id, details)
  values
    (e.owner_id, e.location_id, case when v_emp is not null then 'employee' else 'owner' end,
     coalesce(v_emp, v_actor_owner), 'event.resolved', 'inventory_event', p_event::text,
     jsonb_build_object('resolution', p_resolution));
end
$$;

revoke all on function public.resolve_removal(uuid, text, numeric) from public, anon;
grant execute on function public.resolve_removal(uuid, text, numeric) to authenticated;
