-- The Gastro Smart library: default drinks with their photo and the pictures the cameras compare with, made once by the Super Admin and used by every venue.
-- A customer's product belongs to a library product when it has one of its names. New products of a customer work as before, with own pictures. Safe to run twice.

create table if not exists public.library_products (id uuid primary key default gen_random_uuid(), name text not null check (length(trim(name)) between 1 and 120),
  other_names text[] not null default '{}' check (cardinality(other_names) <= 30), is_active boolean not null default true, created_at timestamptz not null default now());
create table if not exists public.library_pictures (id uuid primary key default gen_random_uuid(), library_id uuid not null references public.library_products(id) on delete cascade,
  storage_path text not null unique, state text not null check (state in ('full', 'half', 'empty')), created_at timestamptz not null default now());
create index if not exists library_pictures_of on public.library_pictures (library_id);
alter table public.library_products enable row level security; alter table public.library_pictures enable row level security;       -- only through the functions below
revoke all on public.library_products, public.library_pictures from public, anon, authenticated;
alter table public.products add column if not exists library_id uuid references public.library_products(id) on delete set null;
create index if not exists products_library on public.products (library_id) where library_id is not null;

create or replace function private.plain_name(t text) returns text language sql immutable as $$ select lower(regexp_replace(trim(t), '\s+', ' ', 'g')) $$;
create or replace function private.library_of(t text) returns uuid language sql stable security definer set search_path = public, pg_temp as $$
  select id from public.library_products l where l.is_active and private.plain_name(t) = any (select private.plain_name(n) from unnest(array_append(l.other_names, l.name)) n) order by created_at limit 1 $$;
/* Works for products from the app, the web, the Super Admin and phones that were offline. */
create or replace function private.product_library() returns trigger language plpgsql security definer set search_path = public, pg_temp as $$
begin
  if tg_op = 'INSERT' or private.plain_name(new.name) is distinct from private.plain_name(old.name) then new.library_id := private.library_of(new.name); else new.library_id := coalesce(old.library_id, private.library_of(new.name)); end if;
  return new;
end $$;
drop trigger if exists product_library on public.products;
create trigger product_library before insert or update of name on public.products for each row execute function private.product_library();
revoke all on function private.plain_name(text), private.library_of(text), private.product_library() from public, anon, authenticated;

/* To choose from. How many pictures there are is only for the Super Admin. */
create or replace function public.library_list() returns jsonb language plpgsql stable security definer set search_path = public, pg_temp as $$
declare staff boolean := public.is_platform_admin();
begin
  if auth.uid() is null or coalesce(auth.jwt() ->> 'app_role', '') = 'employee' then raise exception 'not allowed' using errcode = '42501'; end if;
  return (select coalesce(jsonb_agg(jsonb_build_object('id', l.id, 'name', l.name, 'other_names', l.other_names, 'ready', private.taught(x.f, x.e))
      || case when staff then jsonb_build_object('full', x.f, 'half', x.h, 'empty', x.e, 'used', (select count(*) from public.products p where p.library_id = l.id and p.is_active)) else '{}' end order by lower(l.name)), '[]')
    from public.library_products l cross join lateral (select count(*) filter (where state = 'full') f, count(*) filter (where state = 'half') h, count(*) filter (where state = 'empty') e from public.library_pictures where library_id = l.id) x where l.is_active);
end $$;
create or replace function public.library_save(p_id uuid, p_name text, p_other_names text[] default '{}') returns uuid language plpgsql security definer set search_path = public, pg_temp as $$
declare v uuid := p_id; names text[];
begin
  perform private.require_admin();
  perform pg_advisory_xact_lock(hashtext('library'));
  if length(trim(coalesce(p_name, ''))) not between 1 and 120 then raise exception 'invalid name' using errcode = '22023'; end if;
  select coalesce(array_agg(distinct left(trim(n), 120)), '{}') into names from unnest(p_other_names) n where trim(n) <> '' and private.plain_name(n) <> private.plain_name(p_name);
  if exists (select 1 from public.library_products l, unnest(array_append(l.other_names, l.name)) o, unnest(array_append(names, p_name)) n where l.is_active and l.id is distinct from p_id and private.plain_name(o) = private.plain_name(n)) then
    raise exception 'this name is already in the library' using errcode = '23505'; end if;
  if v is null then insert into public.library_products (name, other_names) values (trim(p_name), names) returning id into v;
  else update public.library_products set name = trim(p_name), other_names = names where id = v and is_active; if not found then raise exception 'not found' using errcode = 'P0002'; end if; end if;
  -- products the customers already have
  update public.products p set library_id = private.library_of(p.name) where (p.library_id is null or p.library_id = v) and p.library_id is distinct from private.library_of(p.name);
  return v;
end $$;
/* Can no longer be chosen. Venues that use it keep it. */
create or replace function public.library_remove(p_id uuid) returns void language plpgsql security definer set search_path = public, pg_temp as $$
begin perform private.require_admin(); update public.library_products set is_active = false where id = p_id; end $$;

/* The pictures of a customer's product: those of the library and the own ones. */
create or replace function private.pictures_of(p_product uuid) returns table (id uuid, path text, state text) language sql stable security definer set search_path = public, pg_temp as $$
  select r.id, r.storage_path, r.state from public.product_reference_images r where r.product_id = p_product
  union all select x.id, x.storage_path, x.state from public.library_pictures x join public.products p on p.library_id = x.library_id where p.id = p_product $$;
revoke all on function private.pictures_of(uuid) from public, anon, authenticated;
create or replace function private.teach_list(p_location uuid) returns table (item uuid, product_id uuid, name text, pictures jsonb) language plpgsql stable security definer set search_path = public, pg_temp as $$
begin
  if to_regclass('public.product_variants') is not null then
    return query execute 'select distinct on (p.id) lp.variant_id, p.id, p.name, x.pictures from public.location_products lp join public.products p on p.id = lp.product_id and p.is_active
      join lateral (select jsonb_agg(jsonb_build_object(''id'', r.id, ''path'', r.path, ''state'', r.state) order by r.id) pictures from private.pictures_of(p.id) r) x on x.pictures is not null
      where lp.location_id = $1 and lp.variant_id is not null order by p.id, lp.selling_price nulls last, lp.variant_id' using p_location;
  else
    return query select distinct on (p.id) p.id, p.id, p.name, x.pictures from public.location_products lp join public.products p on p.id = lp.product_id and p.is_active
      join lateral (select jsonb_agg(jsonb_build_object('id', r.id, 'path', r.path, 'state', r.state) order by r.id) pictures from private.pictures_of(p.id) r) x on x.pictures is not null
      where lp.location_id = p_location order by p.id;
  end if;
end $$;
create or replace function public.teach_overview(p_owner uuid default auth.uid()) returns jsonb language plpgsql stable security definer set search_path = public, pg_temp as $$
begin
  if not private.may_teach(p_owner) then return jsonb_build_object('allowed', false); end if;
  return jsonb_build_object('allowed', true,
    'products', (select coalesce(jsonb_object_agg(id, jsonb_build_object('full', f, 'half', h, 'empty', e, 'ready', private.taught(f, e), 'library', library_id is not null)), '{}') from (select p.id, p.library_id, count(*) filter (where r.state = 'full') f, count(*) filter (where r.state = 'half') h, count(*) filter (where r.state = 'empty') e
      from public.products p cross join lateral private.pictures_of(p.id) r where p.owner_id = p_owner and p.is_active group by 1, 2) x),
    'boxes', (select count(*) from public.camera_gateways where owner_id = p_owner and location_id is not null),
    'boxes_ready', (select count(*) from public.camera_gateways g where g.owner_id = p_owner and g.location_id is not null and g.taught_version = private.teach_version(g.location_id)));
end $$;

/* The three functions for pictures also take a library product, from the Super Admin only. */
create or replace function public.teach_pictures(p_product uuid) returns jsonb language plpgsql stable security definer set search_path = public, pg_temp as $$
declare p public.products := (select x from public.products x where x.id = p_product);
begin
  if p.id is null and public.is_platform_admin() and exists (select 1 from public.library_products where id = p_product) then
    return coalesce((select jsonb_agg(jsonb_build_object('id', id, 'path', storage_path, 'state', state) order by created_at, id) from public.library_pictures where library_id = p_product), '[]'); end if;
  if p.id is null or not private.may_teach(p.owner_id) then raise exception 'not allowed' using errcode = '42501'; end if;
  return coalesce((select jsonb_agg(jsonb_build_object('id', id, 'path', storage_path, 'state', state) order by created_at, id) from public.product_reference_images where product_id = p.id), '[]');
end $$;
create or replace function public.teach_add(p_product uuid, p_path text, p_state text) returns uuid language plpgsql security definer set search_path = public, pg_temp as $$
declare p public.products; l public.library_products; v uuid; folder text;
begin
  select * into p from public.products where id = p_product and is_active for update;       -- one after the other, so the limit holds
  if p.id is null and public.is_platform_admin() then select * into l from public.library_products where id = p_product and is_active for update; end if;
  if l.id is null and (p.id is null or not private.may_teach(p.owner_id)) then raise exception 'not allowed' using errcode = '42501'; end if;
  folder := coalesce(p.owner_id::text, 'library') || '/products/' || p_product || '/';
  if p_state is null or p_state not in ('full', 'half', 'empty') or p_path is null or p_path !~ ('^' || folder || '[0-9a-f-]{36}\.jpg$')
    or not exists (select 1 from storage.objects where bucket_id = 'reference-images' and name = p_path) then raise exception 'invalid picture' using errcode = '22023'; end if;
  if (select count(*) from public.product_reference_images where product_id = p_product and state = p_state) + (select count(*) from public.library_pictures where library_id = p_product and state = p_state) >= 40 then raise exception 'enough pictures' using errcode = '23514'; end if;
  if l.id is not null then insert into public.library_pictures (library_id, storage_path, state) values (l.id, p_path, p_state) returning id into v;
  else insert into public.product_reference_images (owner_id, product_id, storage_path, state) values (p.owner_id, p.id, p_path, p_state) returning id into v; end if;
  return v;
end $$;
create or replace function public.teach_remove(p_id uuid) returns void language plpgsql security definer set search_path = public, pg_temp as $$
declare v uuid := (select owner_id from public.product_reference_images where id = p_id);
begin
  if v is null and public.is_platform_admin() then delete from public.library_pictures where id = p_id; return; end if;
  if v is null then return; end if;
  if not private.may_teach(v) then raise exception 'not allowed' using errcode = '42501'; end if;
  delete from public.product_reference_images where id = p_id;
end $$;

-- everybody who signs in may see how a library product looks; the pictures for the cameras stay with the Super Admin
drop policy if exists gastro_library_photos on storage.objects;
create policy gastro_library_photos on storage.objects for select to authenticated using (bucket_id = 'reference-images' and name ~ '^library/products/[0-9a-f-]{36}\.jpg$');

do $$ declare f text; begin
  foreach f in array array['library_list()', 'library_save(uuid,text,text[])', 'library_remove(uuid)', 'teach_overview(uuid)', 'teach_pictures(uuid)', 'teach_add(uuid,text,text)', 'teach_remove(uuid)'] loop
    execute format('revoke all on function public.%s from public, anon', f); execute format('grant execute on function public.%s to authenticated', f);
  end loop;
end $$;
