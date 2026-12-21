-- Phase 5.3: expiring, revocable JOIN CODE invitations.
-- Raw codes are never stored. A trusted Edge Function generates them and stores only SHA-256 hashes.
create table public.join_codes (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null references public.owners(id) on delete cascade,
  code_hash text not null unique check (code_hash ~ '^[0-9a-f]{64}$'),
  label text not null default 'Venue invitation' check (length(label) between 1 and 100),
  scope text not null check (scope in ('venue','business')),
  location_ids uuid[] not null check (cardinality(location_ids) between 1 and 14),
  permissions text[] not null default array['activities.view','camera.view'],
  expires_at timestamptz not null,
  max_uses integer not null default 1 check (max_uses between 1 and 100),
  uses integer not null default 0 check (uses >= 0 and uses <= max_uses),
  revoked_at timestamptz,
  created_at timestamptz not null default now(),
  created_by uuid not null references auth.users(id),
  unique (id, owner_id)
);
create index join_codes_owner_recent on public.join_codes(owner_id, created_at desc);

create table public.join_code_redemptions (
  id uuid primary key default gen_random_uuid(),
  join_code_id uuid not null references public.join_codes(id) on delete cascade,
  owner_id uuid not null references public.owners(id) on delete cascade,
  location_id uuid not null,
  employee_id uuid not null,
  redeemed_at timestamptz not null default now(),
  foreign key (location_id, owner_id) references public.locations(id, owner_id) on delete cascade,
  foreign key (employee_id, owner_id) references public.employees(id, owner_id) on delete cascade,
  unique (join_code_id, location_id, employee_id)
);
create index join_redemptions_owner_recent on public.join_code_redemptions(owner_id, redeemed_at desc);

alter table public.join_codes enable row level security;
alter table public.join_code_redemptions enable row level security;
create policy join_codes_owner_read on public.join_codes for select to authenticated
  using (owner_id = auth.uid() and not public.is_employee_session() and not public.is_platform_admin());
create policy join_redemptions_owner_read on public.join_code_redemptions for select to authenticated
  using (owner_id = auth.uid() and not public.is_employee_session() and not public.is_platform_admin());
revoke all on public.join_codes, public.join_code_redemptions from anon, authenticated;
grant select (id, owner_id, label, scope, location_ids, permissions, expires_at, max_uses, uses, revoked_at, created_at, created_by)
  on public.join_codes to authenticated;
grant select on public.join_code_redemptions to authenticated;

-- Owner-controlled code creation/revocation is intentionally performed by a trusted Edge Function
-- after verifying the caller's Supabase JWT and ownership of every selected location.
-- Redemption is also service-role-only; this prevents clients from incrementing usage or forging memberships.
create or replace function public.redeem_join_code(
  p_code_hash text, p_display_name text, p_pin_hashes jsonb, p_pin_lookups jsonb
) returns jsonb
language plpgsql security definer set search_path = public, private as $$
declare
  c public.join_codes;
  v_location uuid;
  v_employee uuid;
  v_ids uuid[] := '{}';
  v_hash text;
  v_lookup text;
begin
  if auth.role() <> 'service_role' then raise exception 'trusted redemption only'; end if;
  if p_code_hash !~ '^[0-9a-f]{64}$' or length(trim(coalesce(p_display_name,''))) not between 1 and 80 then
    raise exception 'invalid invitation';
  end if;
  select * into c from public.join_codes where code_hash = p_code_hash for update;
  if not found or c.revoked_at is not null or c.expires_at <= now() or c.uses >= c.max_uses then
    raise exception 'invitation is invalid, expired, revoked, or exhausted';
  end if;
  if jsonb_typeof(p_pin_hashes) <> 'object' or jsonb_typeof(p_pin_lookups) <> 'object' then
    raise exception 'invalid worker credentials';
  end if;
  foreach v_location in array c.location_ids loop
    v_hash := p_pin_hashes ->> v_location::text;
    v_lookup := p_pin_lookups ->> v_location::text;
    if coalesce(v_hash,'') = '' or coalesce(v_lookup,'') = '' then raise exception 'missing venue PIN material'; end if;
    insert into public.employees(owner_id, location_id, display_name, role, extra_permissions, pin_hash, pin_lookup)
      values (c.owner_id, v_location, trim(p_display_name), 'employee', c.permissions, v_hash, v_lookup)
      returning id into v_employee;
    insert into public.join_code_redemptions(join_code_id, owner_id, location_id, employee_id)
      values (c.id, c.owner_id, v_location, v_employee);
    v_ids := array_append(v_ids, v_employee);
    insert into public.audit_log(owner_id, location_id, actor_type, action, entity, entity_id, details)
      values (c.owner_id, v_location, 'system', 'join_code.redeemed', 'employee', v_employee::text,
        jsonb_build_object('join_code_id', c.id, 'scope', c.scope));
  end loop;
  update public.join_codes set uses = uses + 1 where id = c.id;
  return jsonb_build_object('employee_ids', to_jsonb(v_ids), 'location_ids', to_jsonb(c.location_ids));
end $$;
revoke all on function public.redeem_join_code(text,text,jsonb,jsonb) from public, anon, authenticated;
grant execute on function public.redeem_join_code(text,text,jsonb,jsonb) to service_role;

comment on table public.join_codes is 'Only SHA-256 hashes of invitation codes are stored. Creation, revocation and redemption are trusted-server operations.';
comment on table public.join_code_redemptions is 'Append-only invitation redemption history, one employee membership per invited venue.';
