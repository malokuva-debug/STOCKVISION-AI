-- Phase 5.4: employee grants are a subset of the venue's owner-controlled allow-list.
-- The JWT issuer applies the same intersection. This DB helper is available to policies/RPCs.
create or replace function public.employee_effective_permissions(p_location_id uuid, p_employee_id uuid)
returns text[] language sql stable security definer set search_path = public, private as $$
  select coalesce(array(
    select distinct granted
    from public.employees e
    join public.locations l on l.id = e.location_id and l.owner_id = e.owner_id
    cross join lateral unnest(coalesce(e.extra_permissions, '{}'::text[])) granted
    where e.id = p_employee_id and e.location_id = p_location_id
      and e.is_active and l.is_active
      and granted = any(coalesce(l.employee_permissions, '{}'::text[]))
    order by granted
  ), '{}'::text[])
$$;
revoke all on function public.employee_effective_permissions(uuid,uuid) from public, anon;
grant execute on function public.employee_effective_permissions(uuid,uuid) to service_role;

-- Prevent direct employee mutation of their own grants or memberships.
revoke insert, update, delete on public.employees from authenticated;

comment on function public.employee_effective_permissions(uuid,uuid) is
'Effective worker permissions = intersection of employee grants and owner-controlled venue allow-list.';
