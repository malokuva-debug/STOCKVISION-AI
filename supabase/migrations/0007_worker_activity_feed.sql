-- Worker activity feed: additive migration. Activity metadata expires after 48h.
create table if not exists public.activity_records (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null references public.owners(id) on delete cascade,
  location_id uuid not null,
  camera_name text,
  product_name text,
  classification text not null check (classification in ('confirmed_sale','suspicious','action_required')),
  title text not null,
  description text not null default '',
  occurred_at timestamptz not null default now(),
  confidence numeric(5,4) check (confidence is null or confidence between 0 and 1),
  resolution_status text not null default 'open' check (resolution_status in ('open','acknowledged','resolved')),
  resolved_at timestamptz,
  expires_at timestamptz not null default (now() + interval '48 hours'),
  created_at timestamptz not null default now(),
  foreign key (location_id, owner_id) references public.locations(id, owner_id) on delete cascade
);


-- Compute the 48-hour expiry in UTC. PostgreSQL does not allow the original
-- timestamptz generated expression because it is not immutable.
create or replace function public.set_activity_record_expiry()
returns trigger
language plpgsql
set search_path = pg_catalog, public
set timezone = 'UTC'
as $$
begin
  new.expires_at := new.occurred_at + interval '48 hours';
  return new;
end;
$$;

drop trigger if exists activity_records_set_expiry
on public.activity_records;

create trigger activity_records_set_expiry
before insert or update of occurred_at
on public.activity_records
for each row
execute function public.set_activity_record_expiry();

create index if not exists activity_records_location_time on public.activity_records(location_id, occurred_at desc);
create index if not exists activity_records_expiry on public.activity_records(expires_at);
alter table public.activity_records enable row level security;

-- Owners can only read activity for their own locations. Employee JWTs must carry
-- location_id and activity permissions; the Edge Function remains responsible for
-- validating active employee sessions before issuing such JWTs.
drop policy if exists activity_owner_read on public.activity_records;
create policy activity_owner_read on public.activity_records for select to authenticated
using (owner_id = auth.uid() and occurred_at > now() - interval '48 hours');
drop policy if exists activity_employee_read on public.activity_records;
create policy activity_employee_read on public.activity_records for select to authenticated
using (
  coalesce(auth.jwt()->>'app_role','') = 'employee'
  and location_id::text = coalesce(auth.jwt()->>'location_id','')
  and coalesce(auth.jwt()->'permissions','[]'::jsonb) ? 'activities.view'
  and occurred_at > now() - interval '48 hours'
);
revoke all on public.activity_records from anon;
grant select on public.activity_records to authenticated;

-- Only trusted backend/service-role ingestion may create events. No client insert/update/delete.
revoke insert, update, delete on public.activity_records from authenticated, anon;

create or replace function public.prune_expired_activity_records()
returns bigint language plpgsql security definer set search_path = public
as $$
declare removed bigint;
begin
  delete from public.activity_records where expires_at <= now();
  get diagnostics removed = row_count;
  return removed;
end;
$$;
revoke all on function public.prune_expired_activity_records() from public, anon, authenticated;
