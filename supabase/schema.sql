-- STOCKVISION AI – Supabase schema (venues, members, catalogue, stock, realtime)
-- Run once in: Supabase dashboard → SQL Editor → New query → paste → Run.

create extension if not exists pgcrypto;

-- ───────────── Venues & membership ─────────────
create table if not exists public.venues (
  id          uuid primary key default gen_random_uuid(),
  name        text not null check (char_length(trim(name)) between 1 and 80),
  join_code   text not null unique default upper(substr(replace(gen_random_uuid()::text, '-', ''), 1, 8)),
  created_by  uuid not null default auth.uid() references auth.users(id),
  created_at  timestamptz not null default now()
);

create table if not exists public.venue_members (
  venue_id   uuid not null references public.venues(id) on delete cascade,
  user_id    uuid not null references auth.users(id) on delete cascade,
  role       text not null default 'staff' check (role in ('owner', 'staff')),
  joined_at  timestamptz not null default now(),
  primary key (venue_id, user_id)
);

create or replace function public.is_member(v uuid)
returns boolean language sql security definer set search_path = public stable as $$
  select exists (select 1 from public.venue_members where venue_id = v and user_id = auth.uid());
$$;

alter table public.venues enable row level security;
alter table public.venue_members enable row level security;

drop policy if exists venues_select on public.venues;
create policy venues_select on public.venues for select to authenticated using (public.is_member(id));

drop policy if exists members_select on public.venue_members;
create policy members_select on public.venue_members for select to authenticated
  using (user_id = auth.uid() or public.is_member(venue_id));

-- Venues are created / joined only through these functions.
create or replace function public.create_venue(venue_name text)
returns uuid language plpgsql security definer set search_path = public as $$
declare v uuid;
begin
  if auth.uid() is null then raise exception 'Not authenticated'; end if;
  insert into public.venues (name, created_by) values (trim(venue_name), auth.uid()) returning id into v;
  insert into public.venue_members (venue_id, user_id, role) values (v, auth.uid(), 'owner');
  return v;
end $$;

create or replace function public.join_venue(code text)
returns uuid language plpgsql security definer set search_path = public as $$
declare v uuid;
begin
  if auth.uid() is null then raise exception 'Not authenticated'; end if;
  select id into v from public.venues where join_code = upper(trim(code));
  if v is null then raise exception 'Invalid join code'; end if;
  insert into public.venue_members (venue_id, user_id, role) values (v, auth.uid(), 'staff')
  on conflict do nothing;
  return v;
end $$;

revoke all on function public.create_venue(text) from public, anon;
revoke all on function public.join_venue(text) from public, anon;
grant execute on function public.create_venue(text) to authenticated;
grant execute on function public.join_venue(text) to authenticated;

-- ───────────── Data (ids are client-generated text so devices can work offline) ─────────────
create or replace function public.touch_updated_at() returns trigger language plpgsql as $$
begin new.updated_at = now(); return new; end $$;

create table if not exists public.products (
  id            text primary key,
  venue_id      uuid not null references public.venues(id) on delete cascade,
  name          text not null,
  brand         text,
  category_name text,
  is_active     boolean not null default true,
  updated_at    timestamptz not null default now()
);

create table if not exists public.product_variants (
  id              text primary key,
  venue_id        uuid not null references public.venues(id) on delete cascade,
  product_id      text not null,
  name            text not null,
  volume_ml       integer,
  unit_of_measure text not null default 'unit',
  is_active       boolean not null default true,
  updated_at      timestamptz not null default now()
);

create table if not exists public.inventory (
  id               text primary key,
  venue_id         uuid not null references public.venues(id) on delete cascade,
  variant_id       text not null,
  quantity         double precision not null,
  unit             text not null default 'unit',
  minimum_quantity double precision,
  last_counted_at  timestamptz,
  updated_at       timestamptz not null default now()
);

create table if not exists public.stock_movements (
  id                text primary key,
  venue_id          uuid not null references public.venues(id) on delete cascade,
  variant_id        text not null,
  previous_quantity double precision not null,
  new_quantity      double precision not null,
  difference        double precision not null,
  reason            text not null,
  source            text not null,
  user_id           uuid,
  created_at        timestamptz not null default now()
);

create index if not exists products_venue_idx         on public.products (venue_id);
create index if not exists variants_venue_idx         on public.product_variants (venue_id);
create index if not exists inventory_venue_idx        on public.inventory (venue_id);
create index if not exists movements_venue_time_idx   on public.stock_movements (venue_id, created_at desc);

drop trigger if exists products_touch on public.products;
create trigger products_touch before update on public.products for each row execute function public.touch_updated_at();
drop trigger if exists variants_touch on public.product_variants;
create trigger variants_touch before update on public.product_variants for each row execute function public.touch_updated_at();
drop trigger if exists inventory_touch on public.inventory;
create trigger inventory_touch before update on public.inventory for each row execute function public.touch_updated_at();

alter table public.products          enable row level security;
alter table public.product_variants  enable row level security;
alter table public.inventory         enable row level security;
alter table public.stock_movements   enable row level security;

drop policy if exists products_all on public.products;
create policy products_all on public.products for all to authenticated
  using (public.is_member(venue_id)) with check (public.is_member(venue_id));

drop policy if exists variants_all on public.product_variants;
create policy variants_all on public.product_variants for all to authenticated
  using (public.is_member(venue_id)) with check (public.is_member(venue_id));

drop policy if exists inventory_all on public.inventory;
create policy inventory_all on public.inventory for all to authenticated
  using (public.is_member(venue_id)) with check (public.is_member(venue_id));

-- Movements are an append-only audit log: members can read and add, never edit or delete.
drop policy if exists movements_select on public.stock_movements;
create policy movements_select on public.stock_movements for select to authenticated using (public.is_member(venue_id));
drop policy if exists movements_insert on public.stock_movements;
create policy movements_insert on public.stock_movements for insert to authenticated with check (public.is_member(venue_id));

-- ───────────── Realtime ─────────────
do $$
begin
  begin alter publication supabase_realtime add table public.products;         exception when duplicate_object then null; end;
  begin alter publication supabase_realtime add table public.product_variants; exception when duplicate_object then null; end;
  begin alter publication supabase_realtime add table public.inventory;        exception when duplicate_object then null; end;
  begin alter publication supabase_realtime add table public.stock_movements;  exception when duplicate_object then null; end;
end $$;
