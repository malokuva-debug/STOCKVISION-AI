-- Phase 5.6: centrally revocable employee sessions and owner-managed membership grants.
create table if not exists public.employee_sessions (
  id uuid primary key,
  employee_id uuid,
  owner_id uuid not null references public.owners(id) on delete cascade,
  location_id uuid not null references public.locations(id) on delete cascade,
  issued_at timestamptz not null default now(),
  expires_at timestamptz not null,
  revoked_at timestamptz,
  foreign key (employee_id, owner_id) references public.employees(id, owner_id) on delete cascade,
  check (expires_at > issued_at)
);
create index if not exists employee_sessions_active_idx on public.employee_sessions(id, expires_at) where revoked_at is null;
revoke all on public.employee_sessions from public, anon, authenticated;
grant select, insert, update, delete on public.employee_sessions to service_role;

create or replace function public.is_employee_session() returns boolean
language sql stable security definer set search_path = public, pg_temp as $$
  select coalesce(auth.jwt()->>'app_role','') = 'employee'
    and exists (
      select 1 from public.employee_sessions s
      where s.id = nullif(auth.jwt()->>'session_id','')::uuid
        and s.location_id = nullif(auth.jwt()->>'location_id','')::uuid
        and s.owner_id = nullif(auth.jwt()->>'owner_id','')::uuid
        and s.expires_at > now() and s.revoked_at is null
    )
$$;
revoke all on function public.is_employee_session() from public, anon;
grant execute on function public.is_employee_session() to authenticated, service_role;

-- Owner-only view of their own employee memberships. PIN hashes/lookups are never returned.
create or replace function public.owner_list_workers()
returns table(employee_id uuid, location_id uuid, display_name text, role text, permissions text[], active boolean, created_at timestamptz)
language sql stable security invoker set search_path = public as $$
  select e.id,e.location_id,e.display_name,e.role,
    coalesce(array(select g from unnest(coalesce(e.extra_permissions,'{}'::text[])) g where g=any(coalesce(l.employee_permissions,'{}'::text[])) order by g),'{}'::text[]),e.is_active,e.created_at
  from public.employees e join public.locations l on l.id=e.location_id and l.owner_id=e.owner_id
  where e.owner_id = auth.uid() and not public.is_employee_session()
  order by e.created_at desc
$$;
revoke all on function public.owner_list_workers() from public, anon;
grant execute on function public.owner_list_workers() to authenticated;

-- Revoke all sessions immediately when an owner disables/removes a worker.
create or replace function public.owner_set_worker_active(p_employee_id uuid,p_active boolean)
returns void language plpgsql security invoker set search_path = public as $$
declare v_owner uuid;
begin
  if public.is_employee_session() or auth.uid() is null then raise exception 'owner access required' using errcode='42501'; end if;
  update public.employees set is_active=p_active
   where id=p_employee_id and owner_id=auth.uid() returning owner_id into v_owner;
  if v_owner is null then raise exception 'worker not found' using errcode='P0002'; end if;
  if not p_active then update public.employee_sessions set revoked_at=now() where employee_id=p_employee_id and revoked_at is null; end if;
  insert into public.audit_log(owner_id,actor_type,actor_id,action,details)
  values(v_owner,'owner',auth.uid(),case when p_active then 'worker.enabled' else 'worker.removed' end,jsonb_build_object('employee_id',p_employee_id));
end $$;
revoke all on function public.owner_set_worker_active(uuid,boolean) from public, anon;
grant execute on function public.owner_set_worker_active(uuid,boolean) to authenticated;

create or replace function public.owner_update_worker_permissions(p_employee_id uuid,p_location_id uuid,p_permissions text[])
returns void language plpgsql security invoker set search_path = public as $$
declare v_owner uuid; v_allowed text[];
begin
  if public.is_employee_session() or auth.uid() is null then raise exception 'owner access required' using errcode='42501'; end if;
  select l.employee_permissions into v_allowed from public.locations l where l.id=p_location_id and l.owner_id=auth.uid() and l.is_active;
  if v_allowed is null then raise exception 'venue not found' using errcode='42501'; end if;
  if exists(select 1 from unnest(coalesce(p_permissions,'{}'::text[])) p where not (p=any(v_allowed))) then raise exception 'permission exceeds venue allow-list' using errcode='42501'; end if;
  update public.employees set extra_permissions=coalesce(p_permissions,'{}'::text[])
   where id=p_employee_id and location_id=p_location_id and owner_id=auth.uid() returning owner_id into v_owner;
  if v_owner is null then raise exception 'worker not found' using errcode='P0002'; end if;
  update public.employee_sessions set revoked_at=now() where employee_id=p_employee_id and location_id=p_location_id and revoked_at is null;
  insert into public.audit_log(owner_id,location_id,actor_type,actor_id,action,details)
  values(v_owner,p_location_id,'owner',auth.uid(),'worker.permissions_changed',jsonb_build_object('employee_id',p_employee_id,'permissions',p_permissions));
end $$;
revoke all on function public.owner_update_worker_permissions(uuid,uuid,text[]) from public, anon;
grant execute on function public.owner_update_worker_permissions(uuid,uuid,text[]) to authenticated;
