-- The default dataset can be imported into single venues. Products still belong to the owner; what was not chosen for a venue is not listed there until
-- it has a price. Safe to run twice.
create table if not exists public.venue_hidden_products (location_id uuid not null references public.locations(id) on delete cascade, product_id uuid not null references public.products(id) on delete cascade, primary key (location_id, product_id));
alter table public.venue_hidden_products enable row level security;
revoke all on public.venue_hidden_products from public, anon, authenticated;

create or replace function private.hidden_at(p_location uuid, p_product uuid) returns boolean language sql stable security definer set search_path = public, pg_temp as $$
  select exists (select 1 from public.venue_hidden_products where location_id = p_location and product_id = p_product)
    and not exists (select 1 from public.location_products where location_id = p_location and product_id = p_product and selling_price is not null) $$;
/* For the phone, which has all products of the owner: these are not listed at this venue. */
create or replace function public.hidden_products(p_location uuid) returns jsonb language plpgsql stable security definer set search_path = public, pg_temp as $$
begin
  if not public.is_platform_admin() then perform private.require_owner_of(p_location); end if;
  return (select coalesce(jsonb_agg(product_id), '[]') from public.venue_hidden_products where location_id = p_location and private.hidden_at(location_id, product_id));
end $$;
create or replace function public.owner_products(p_location uuid) returns jsonb language plpgsql stable security definer set search_path = public, pg_temp as $$
begin
  perform private.require_owner_of(p_location);
  return coalesce((select jsonb_agg(jsonb_build_object('id', p.id, 'name', p.name, 'price', (select lp.selling_price from public.location_products lp where lp.product_id = p.id and lp.location_id = p_location and lp.selling_price is not null limit 1)) order by lower(p.name))
    from public.products p where p.owner_id = auth.uid() and p.is_active and not private.hidden_at(p_location, p.id)), '[]'::jsonb);
end $$;
create or replace function public.admin_products(p_location uuid) returns jsonb language plpgsql stable security definer set search_path = public, pg_temp as $$
begin
  perform private.require_admin();
  return coalesce((select jsonb_agg(jsonb_build_object('id', p.id, 'name', p.name, 'price', (select lp.selling_price from public.location_products lp where lp.product_id = p.id and lp.location_id = l.id and lp.selling_price is not null limit 1)) order by lower(p.name))
    from public.locations l join public.products p on p.owner_id = l.owner_id and p.is_active and not private.hidden_at(l.id, p.id) where l.id = p_location), '[]'::jsonb);
end $$;

/* As private.library_state, but for one venue: what the owner has and this venue does not list is missing here. */
create or replace function private.library_state_at(p_location uuid) returns table (library_id uuid, name text, state text) language sql stable security definer set search_path = public, pg_temp as $$
  select l.id, l.name, case when bool_or(p.is_active and not private.hidden_at(v.id, p.id)) then 'have' when bool_or(p.is_active) then 'missing' when count(p.id) > 0 then 'deleted' else 'missing' end
    from public.locations v cross join public.library_products l
      left join public.products p on p.owner_id = v.owner_id and (p.library_id = l.id or private.plain_name(p.name) = any (select private.plain_name(o) from unnest(array_append(l.other_names, l.name)) o))
    where v.id = p_location and private.library_ready(l.id) group by l.id, l.name $$;
create or replace function public.admin_dataset_venues() returns jsonb language plpgsql stable security definer set search_path = public, pg_temp as $$
begin
  perform private.require_admin();
  return jsonb_build_object('ready', (select count(*) from public.library_products l where private.library_ready(l.id)),
    'tenants', (select coalesce(jsonb_agg(jsonb_build_object('id', o.id, 'name', o.display_name, 'email', u.email, 'venues', v.list) order by lower(coalesce(o.display_name, u.email))), '[]')
      from public.owners o join auth.users u on u.id = o.id
      join lateral (select jsonb_agg(jsonb_build_object('id', l.id, 'name', l.name, 'have', s.have, 'missing', s.missing, 'deleted', s.deleted) order by l.created_at) list from public.locations l
        cross join lateral (select count(*) filter (where state = 'have') have, count(*) filter (where state = 'missing') missing, count(*) filter (where state = 'deleted') deleted from private.library_state_at(l.id)) s where l.owner_id = o.id) v on v.list is not null));
end $$;
create or replace function public.admin_import_dataset(p_venues uuid[], p_deleted boolean default false) returns jsonb language plpgsql security definer set search_path = public, pg_temp as $$
declare o uuid; mine uuid[]; before uuid[]; venues integer := 0; products integer := 0; had integer; v uuid;
begin
  perform private.require_admin();
  if coalesce(cardinality(p_venues), 0) not between 1 and 500 then raise exception 'choose venues' using errcode = '22023'; end if;
  for o in select distinct owner_id from public.locations where id = any (p_venues) order by owner_id loop
    select array_agg(id) into mine from public.locations where owner_id = o and id = any (p_venues);
    foreach v in array mine loop
      select count(*) into had from private.library_state_at(v) where state = 'missing' or (p_deleted and state = 'deleted');
      if had > 0 then venues := venues + 1; products := products + had; end if;
    end loop;
    select coalesce(array_agg(id), '{}') into before from public.products where owner_id = o and is_active;
    perform private.import_library(o, coalesce(p_deleted, false));
    -- new for this customer: not listed at the venues that were not chosen
    insert into public.venue_hidden_products (location_id, product_id) select l.id, p.id from public.locations l join public.products p on p.owner_id = o and p.is_active and p.library_id is not null and p.id <> all (before)
      where l.owner_id = o and l.id <> all (mine) on conflict do nothing;
    delete from public.venue_hidden_products h using public.products p where p.id = h.product_id and p.library_id is not null and p.is_active and h.location_id = any (mine);
    perform private.admin_log(o, 'library.imported', jsonb_build_object('venues', cardinality(mine)));
  end loop;
  return jsonb_build_object('venues', venues, 'products', products);
end $$;

/* The drinks the venues added themselves: not in the default dataset, known by the pictures taken for them. */
create or replace function public.admin_own_products() returns jsonb language plpgsql stable security definer set search_path = public, pg_temp as $$
begin
  perform private.require_admin();
  return (select coalesce(jsonb_agg(jsonb_build_object('id', p.id, 'name', p.name, 'owner_id', p.owner_id, 'tenant', coalesce(nullif(o.display_name, ''), u.email), 'full', x.f, 'half', x.h, 'empty', x.e, 'ready', private.taught(x.f, x.e)) order by private.taught(x.f, x.e), lower(p.name)), '[]')
    from public.products p join public.owners o on o.id = p.owner_id join auth.users u on u.id = o.id
      cross join lateral (select count(*) filter (where state = 'full') f, count(*) filter (where state = 'half') h, count(*) filter (where state = 'empty') e from public.product_reference_images r where r.product_id = p.id) x
    where p.is_active and p.library_id is null);
end $$;
revoke all on function private.hidden_at(uuid, uuid), private.library_state_at(uuid) from public, anon, authenticated;
do $$ declare f text; begin
  foreach f in array array['hidden_products(uuid)', 'owner_products(uuid)', 'admin_products(uuid)', 'admin_dataset_venues()', 'admin_import_dataset(uuid[],boolean)', 'admin_own_products()'] loop
    execute format('revoke all on function public.%s from public, anon', f); execute format('grant execute on function public.%s to authenticated', f);
  end loop;
end $$;

-- The default dataset lies in the source code (dataset/products). backend/deploy/dataset.py loads it with these two functions; nobody else can call them.
-- Its pictures have version 5 ids, made from the file itself; those taken in the app have version 4 ids and are never touched.
create or replace function private.dataset_product(p_id uuid, p_name text, p_names text[]) returns jsonb language plpgsql security definer set search_path = public, pg_temp as $$
declare l public.library_products;
begin
  perform pg_advisory_xact_lock(hashtext('library'));
  select * into l from public.library_products where id = p_id;
  if l.id is null then select * into l from public.library_products where id = private.library_of(p_name); end if;
  if l.id is null then insert into public.library_products (id, name, other_names) values (p_id, trim(p_name), p_names) returning * into l;
  elsif not l.is_active then return null;      -- the Super Admin removed it
  else update public.library_products set other_names = (select coalesce(array_agg(distinct n), '{}') from unnest(l.other_names || p_names) n where private.plain_name(n) <> private.plain_name(l.name)) where id = l.id; end if;
  return jsonb_build_object('id', l.id, 'pictures', (select coalesce(jsonb_agg(id), '[]') from public.library_pictures where library_id = l.id),
    'photo', exists (select 1 from storage.objects where bucket_id = 'reference-images' and name = 'library/products/' || l.id || '.jpg'));
end $$;
/* p_pictures: [{id, state}], all of them already uploaded. Gives back the files that are no longer needed. */
create or replace function private.dataset_pictures(p_id uuid, p_pictures jsonb) returns jsonb language plpgsql security definer set search_path = public, pg_temp as $$
declare gone jsonb;
begin
  insert into public.library_pictures (id, library_id, storage_path, state) select (x ->> 'id')::uuid, p_id, 'library/products/' || p_id || '/' || (x ->> 'id') || '.jpg', x ->> 'state' from jsonb_array_elements(p_pictures) x
    on conflict (id) do update set state = excluded.state;
  with d as (delete from public.library_pictures where library_id = p_id and substr(id::text, 15, 1) = '5' and id not in (select (x ->> 'id')::uuid from jsonb_array_elements(p_pictures) x) returning storage_path) select coalesce(jsonb_agg(storage_path), '[]') into gone from d;
  update public.products p set library_id = private.library_of(p.name) where p.library_id is null and private.library_of(p.name) is not null;
  return gone;
end $$;
revoke all on function private.dataset_product(uuid, text, text[]), private.dataset_pictures(uuid, jsonb) from public, anon, authenticated;
