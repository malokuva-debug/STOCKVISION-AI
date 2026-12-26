-- Every product belongs to one venue: another venue of the same owner neither sees, changes nor deletes it. The default dataset is imported per venue, only
-- with products measured at 93% or better. A product can be taken out of the recognition without deleting it. Safe to run twice.

-- ===== 1. One venue per product =====
alter table public.products add column if not exists location_id uuid references public.locations(id) on delete cascade;
alter table public.products add column if not exists recognise boolean not null default true;
create index if not exists products_location on public.products (location_id, name);

create or replace function private.product_venue() returns trigger language plpgsql security definer set search_path = public, pg_temp as $$
begin
  if tg_op = 'UPDATE' and old.location_id is not null then new.location_id := old.location_id; end if;
  if new.location_id is not null and not exists (select 1 from public.locations where id = new.location_id and owner_id = new.owner_id) then raise exception 'not your venue' using errcode = '42501'; end if;
  return new;
end $$;
drop trigger if exists product_venue on public.products;
create trigger product_venue before insert or update on public.products for each row execute function private.product_venue();
/* An app that is not updated yet sends a product without its venue; the price says where it is sold. A price at another venue is left out. */
create or replace function private.price_venue() returns trigger language plpgsql security definer set search_path = public, pg_temp as $$
declare v uuid := (select location_id from public.products where id = new.product_id);
begin
  if v is null then update public.products set location_id = new.location_id where id = new.product_id and location_id is null; return new; end if;
  if v <> new.location_id then return null; end if;
  return new;
end $$;

-- products that exist: the venue with a price keeps the product, every further venue gets its own copy
update public.products p set location_id = coalesce((select lp.location_id from public.location_products lp join public.locations l on l.id = lp.location_id where lp.product_id = p.id order by lp.selling_price is null, l.created_at, l.id limit 1),
  (select l.id from public.locations l where l.owner_id = p.owner_id order by l.created_at, l.id limit 1)) where p.location_id is null;
do $$ declare r record; v_product uuid; v_variant uuid; begin
  if to_regclass('public.product_variants') is null then return; end if;
  drop trigger if exists price_venue on public.location_products;
  for r in execute 'select distinct lp.location_id, p.id, p.owner_id, p.name, p.category, p.library_id, p.is_active from public.location_products lp join public.products p on p.id = lp.product_id where lp.location_id <> p.location_id' loop
    insert into public.products (owner_id, location_id, name, category, library_id, is_active) values (r.owner_id, r.location_id, r.name, r.category, r.library_id, r.is_active) returning id into v_product;
    execute 'insert into public.product_variants (owner_id, product_id, name) values ($1, $2, ''Standard'') returning id' into v_variant using r.owner_id, v_product;
    execute 'insert into public.location_products (owner_id, location_id, product_id, variant_id, selling_price) select owner_id, location_id, $1, $2, selling_price from public.location_products where location_id = $3 and product_id = $4 order by selling_price nulls last limit 1' using v_product, v_variant, r.location_id, r.id;
    delete from public.location_products where location_id = r.location_id and product_id = r.id;
  end loop;
end $$;
drop trigger if exists price_venue on public.location_products;
create trigger price_venue before insert or update on public.location_products for each row execute function private.price_venue();
revoke all on function private.product_venue(), private.price_venue() from public, anon, authenticated;

create or replace function private.save_product(p_location uuid, p_name text, p_price numeric, p_id uuid) returns uuid language plpgsql security definer set search_path = public, pg_temp as $$
declare l public.locations; v_id uuid := p_id; v_name text := trim(coalesce(p_name, ''));
begin
  select * into l from public.locations where id = p_location;
  if l.id is null then raise exception 'venue not found' using errcode = 'P0002'; end if;
  if length(v_name) not between 1 and 120 or p_price is null or p_price not between 0 and 9999999 then raise exception 'invalid product' using errcode = '22023'; end if;
  if exists (select 1 from public.products where location_id = l.id and is_active and lower(name) = lower(v_name) and id is distinct from p_id) then raise exception 'product exists' using errcode = '23505'; end if;
  if v_id is null then
    insert into public.products (owner_id, location_id, name, category) values (l.owner_id, l.id, v_name, 'General Supplies') returning id into v_id;
    insert into public.product_variants (owner_id, product_id, name) values (l.owner_id, v_id, 'Standard');
  else
    update public.products set name = v_name where id = v_id and location_id = l.id and is_active;
    if not found then raise exception 'product not found' using errcode = 'P0002'; end if;
  end if;
  insert into public.location_products (owner_id, location_id, product_id, variant_id, selling_price) select l.owner_id, l.id, v_id, v.id, p_price from public.product_variants v where v.product_id = v_id and v.is_active
  on conflict (location_id, variant_id) do update set selling_price = excluded.selling_price, is_active = true;
  return v_id;
end $$;
create or replace function private.products_at(p_location uuid) returns jsonb language sql stable security definer set search_path = public, pg_temp as $$
  select coalesce(jsonb_agg(jsonb_build_object('id', p.id, 'name', p.name, 'price', (select lp.selling_price from public.location_products lp where lp.product_id = p.id and lp.location_id = p_location and lp.selling_price is not null limit 1)) order by lower(p.name)), '[]')
    from public.products p where p.location_id = p_location and p.is_active $$;
create or replace function public.owner_products(p_location uuid) returns jsonb language plpgsql stable security definer set search_path = public, pg_temp as $$
begin perform private.require_owner_of(p_location); return private.products_at(p_location); end $$;
create or replace function public.admin_products(p_location uuid) returns jsonb language plpgsql stable security definer set search_path = public, pg_temp as $$
begin perform private.require_admin(); return private.products_at(p_location); end $$;
create or replace function public.owner_remove_product(p_location uuid, p_id uuid) returns void language plpgsql security definer set search_path = public, pg_temp as $$
begin
  perform private.require_owner_of(p_location);
  update public.products set is_active = false where id = p_id and location_id = p_location and is_active;
  if not found then raise exception 'product not found' using errcode = 'P0002'; end if;
end $$;
-- for apps that are not updated yet: nothing is shared any more, and what belongs to other venues is not shown
create or replace function public.sold_elsewhere(p_location uuid) returns jsonb language plpgsql stable security definer set search_path = public, pg_temp as $$
begin if not public.is_platform_admin() then perform private.require_owner_of(p_location); end if; return '[]'; end $$;
create or replace function public.hidden_products(p_location uuid) returns jsonb language plpgsql stable security definer set search_path = public, pg_temp as $$
begin
  if not public.is_platform_admin() then perform private.require_owner_of(p_location); end if;
  return (select coalesce(jsonb_agg(p.id), '[]') from public.products p join public.locations l on l.id = p_location where p.owner_id = l.owner_id and p.location_id <> l.id);
end $$;
/* A sale without a product id gets the one of its venue. */
create or replace function private.activity_product() returns trigger language plpgsql security definer set search_path = public, pg_temp as $$
begin
  if new.product_id is null and new.product_name is not null then
    new.product_id := (select p.id from public.products p where p.owner_id = new.owner_id and coalesce(p.location_id, new.location_id) = new.location_id and lower(trim(p.name)) = lower(trim(new.product_name)) order by p.is_active desc, p.created_at desc limit 1);
  elsif new.product_id is not null and not exists (select 1 from public.products p where p.id = new.product_id and p.owner_id = new.owner_id) then new.product_id := null; end if;
  return new;
end $$;

-- ===== 2. The default dataset, venue by venue, measured =====
-- measured: how many of 100 looks at pictures it has never seen were recognised correctly (0 to 1). Written by the measuring tool, never by hand in the app.
alter table public.library_products add column if not exists measured real check (measured between 0 and 1);
create or replace function private.library_ready(p_id uuid) returns boolean language sql stable security definer set search_path = public, pg_temp as $$
  select exists (select 1 from public.library_products where id = p_id and is_active and measured >= 0.93) and (select private.taught(count(*) filter (where state = 'full'), count(*) filter (where state = 'empty')) from public.library_pictures where library_id = p_id) $$;
/* Other pictures of the default dataset, another measurement. */
create or replace function private.library_changed() returns trigger language plpgsql security definer set search_path = public, pg_temp as $$
begin
  if tg_op = 'UPDATE' and new.state = old.state then return null; end if;
  update public.library_products set measured = null where id = coalesce(new.library_id, old.library_id) and measured is not null; return null; end $$;
drop trigger if exists library_changed on public.library_pictures;
create trigger library_changed after insert or delete or update of state on public.library_pictures for each row execute function private.library_changed();
create or replace function private.dataset_measured(p_id uuid, p_measured real) returns void language sql security definer set search_path = public, pg_temp as $$
  update public.library_products set measured = p_measured where id = p_id $$;

drop trigger if exists import_library on public.locations;                -- a venue gets the default dataset when the Super Admin presses the button
drop function if exists private.import_for_venue();
drop function if exists public.admin_import_library(uuid[], boolean); drop function if exists public.admin_library_tenants();
create or replace function private.library_state_at(p_location uuid) returns table (library_id uuid, name text, state text) language sql stable security definer set search_path = public, pg_temp as $$
  select l.id, l.name, case when bool_or(p.is_active) then 'have' when count(p.id) > 0 then 'deleted' else 'missing' end
    from public.library_products l left join public.products p on p.location_id = p_location and (p.library_id = l.id or private.plain_name(p.name) = any (select private.plain_name(o) from unnest(array_append(l.other_names, l.name)) o))
    where private.library_ready(l.id) group by l.id, l.name $$;
drop function if exists private.import_library(uuid, boolean); drop function if exists private.library_state(uuid); drop function if exists private.hidden_at(uuid, uuid); drop table if exists public.venue_hidden_products;
create or replace function private.import_dataset(p_location uuid, p_deleted boolean) returns integer language plpgsql security definer set search_path = public, pg_temp as $$
declare o uuid := (select owner_id from public.locations where id = p_location); l record; v uuid; n integer := 0;
begin
  if o is null then return 0; end if;
  perform pg_advisory_xact_lock(hashtext('import ' || p_location));
  for l in select * from private.library_state_at(p_location) s where s.state = 'missing' or (p_deleted and s.state = 'deleted') order by lower(s.name) loop
    if l.state = 'deleted' then
      update public.products set is_active = true, recognise = true, library_id = l.library_id where id = (select p.id from public.products p where p.location_id = p_location and (p.library_id = l.library_id or private.library_of(p.name) = l.library_id) order by p.created_at desc limit 1);
    elsif to_regclass('public.product_variants') is not null then
      insert into public.products (owner_id, location_id, name, category, library_id) values (o, p_location, l.name, 'General Supplies', l.library_id) returning id into v;
      execute 'insert into public.product_variants (owner_id, product_id, name) values ($1, $2, ''Standard'')' using o, v;
    else insert into public.products (owner_id, location_id, name, library_id) values (o, p_location, l.name, l.library_id); end if;
    n := n + 1;
  end loop;
  return n;
end $$;
create or replace function public.admin_import_dataset(p_venues uuid[], p_deleted boolean default false) returns jsonb language plpgsql security definer set search_path = public, pg_temp as $$
declare v record; n integer; venues integer := 0; products integer := 0;
begin
  perform private.require_admin();
  if coalesce(cardinality(p_venues), 0) not between 1 and 500 then raise exception 'choose venues' using errcode = '22023'; end if;
  for v in select id, owner_id, name from public.locations where id = any (p_venues) order by id loop
    n := private.import_dataset(v.id, coalesce(p_deleted, false));
    if n > 0 then venues := venues + 1; products := products + n; perform private.admin_log(v.owner_id, 'library.imported', jsonb_build_object('venue', v.name, 'products', n)); end if;
  end loop;
  return jsonb_build_object('venues', venues, 'products', products);
end $$;

-- ===== 3. What the cameras of one venue know =====
create or replace function private.teach_list(p_location uuid) returns table (item uuid, product_id uuid, name text, pictures jsonb) language plpgsql stable security definer set search_path = public, pg_temp as $$
begin
  if to_regclass('public.product_variants') is not null then
    return query execute 'select distinct on (p.id) lp.variant_id, p.id, p.name, x.pictures from public.location_products lp join public.products p on p.id = lp.product_id and p.is_active and p.recognise
      join lateral (select jsonb_agg(jsonb_build_object(''id'', r.id, ''path'', r.path, ''state'', r.state) order by r.id) pictures from private.pictures_of(p.id) r) x on x.pictures is not null
      where lp.location_id = $1 and lp.variant_id is not null order by p.id, lp.selling_price nulls last, lp.variant_id' using p_location;
  else
    return query select distinct on (p.id) p.id, p.id, p.name, x.pictures from public.location_products lp join public.products p on p.id = lp.product_id and p.is_active and p.recognise
      join lateral (select jsonb_agg(jsonb_build_object('id', r.id, 'path', r.path, 'state', r.state) order by r.id) pictures from private.pictures_of(p.id) r) x on x.pictures is not null
      where lp.location_id = p_location order by p.id;
  end if;
end $$;
alter table public.camera_gateways add column if not exists taught_quality jsonb not null default '{}';
/* The box measures itself after learning: {item: {right, wrong}}, each 0 to 1. */
create or replace function public.gateway_quality(p_gateway text, p_quality jsonb) returns void language plpgsql security definer set search_path = public, pg_temp as $$
begin
  if auth.role() is distinct from 'service_role' then raise exception 'trusted only' using errcode = '42501'; end if;
  if jsonb_typeof(p_quality) <> 'object' or length(p_quality::text) > 100000 then return; end if;
  update public.camera_gateways set taught_quality = p_quality where id = p_gateway and taught_quality is distinct from p_quality;
end $$;
create or replace function public.admin_venue_dataset(p_location uuid) returns jsonb language plpgsql stable security definer set search_path = public, pg_temp as $$
declare o uuid := (select owner_id from public.locations where id = p_location); q jsonb;
begin
  perform private.require_admin();
  if o is null then raise exception 'venue not found' using errcode = 'P0002'; end if;
  q := coalesce((select taught_quality from public.camera_gateways where location_id = p_location order by last_seen_at desc nulls last limit 1), '{}');
  return jsonb_build_object('owner', o, 'missing', (select count(*) from private.library_state_at(p_location) where state = 'missing'), 'deleted', (select count(*) from private.library_state_at(p_location) where state = 'deleted'),
    'products', (select coalesce(jsonb_agg(jsonb_build_object('id', p.id, 'name', p.name, 'default', p.library_id is not null, 'recognise', p.recognise, 'full', x.f, 'half', x.h, 'empty', x.e, 'ready', private.taught(x.f, x.e),
        'priced', exists (select 1 from public.location_products lp where lp.product_id = p.id and lp.location_id = p_location and lp.selling_price is not null),
        'measured', coalesce((select (q -> (lp ->> 'variant_id') ->> 'right')::real from (select to_jsonb(y) lp from public.location_products y where y.product_id = p.id) z where q ? (lp ->> 'variant_id') limit 1), (q -> p.id::text ->> 'right')::real, l.measured)) order by not p.recognise, lower(p.name)), '[]')
      from public.products p left join public.library_products l on l.id = p.library_id
        cross join lateral (select count(*) filter (where state = 'full') f, count(*) filter (where state = 'half') h, count(*) filter (where state = 'empty') e from private.pictures_of(p.id)) x
      where p.location_id = p_location and p.is_active and (p.library_id is not null or x.f + x.h + x.e > 0)));
end $$;
create or replace function public.admin_set_recognised(p_product uuid, p_on boolean) returns void language plpgsql security definer set search_path = public, pg_temp as $$
declare p public.products;
begin
  perform private.require_admin();
  update public.products set recognise = coalesce(p_on, false) where id = p_product and is_active returning * into p;
  if p.id is null then raise exception 'product not found' using errcode = 'P0002'; end if;
  perform private.admin_log(p.owner_id, 'product.recognise', jsonb_build_object('product', p.name, 'on', p.recognise));
end $$;
create or replace function public.admin_own_products() returns jsonb language plpgsql stable security definer set search_path = public, pg_temp as $$
begin
  perform private.require_admin();
  return (select coalesce(jsonb_agg(jsonb_build_object('id', p.id, 'name', p.name, 'owner_id', p.owner_id, 'tenant', concat_ws(' · ', coalesce(nullif(o.display_name, ''), u.email), v.name), 'full', x.f, 'half', x.h, 'empty', x.e, 'ready', private.taught(x.f, x.e)) order by private.taught(x.f, x.e), lower(p.name)), '[]')
    from public.products p join public.owners o on o.id = p.owner_id join auth.users u on u.id = o.id left join public.locations v on v.id = p.location_id
      cross join lateral (select count(*) filter (where state = 'full') f, count(*) filter (where state = 'half') h, count(*) filter (where state = 'empty') e from public.product_reference_images r where r.product_id = p.id) x
    where p.is_active and p.library_id is null);
end $$;
create or replace function public.library_list() returns jsonb language plpgsql stable security definer set search_path = public, pg_temp as $$
declare staff boolean := public.is_platform_admin();
begin
  if auth.uid() is null then raise exception 'not allowed' using errcode = '42501'; end if;
  return (select coalesce(jsonb_agg(jsonb_build_object('id', l.id, 'name', l.name, 'other_names', l.other_names, 'ready', private.taught(x.f, x.e) and (not staff or coalesce(l.measured >= 0.93, false)))
      || case when staff then jsonb_build_object('full', x.f, 'half', x.h, 'empty', x.e, 'measured', l.measured, 'used', (select count(*) from public.products p where p.library_id = l.id and p.is_active)) else '{}' end order by lower(l.name)), '[]')
    from public.library_products l cross join lateral (select count(*) filter (where state = 'full') f, count(*) filter (where state = 'half') h, count(*) filter (where state = 'empty') e from public.library_pictures where library_id = l.id) x where l.is_active);
end $$;

-- ===== 4. Owners take pictures of their own drinks. The Super Admin can switch it off for a customer. =====
do $$ begin
  if (select column_default from information_schema.columns where table_schema = 'public' and table_name = 'tenant_accounts' and column_name = 'teaches') = 'false' then
    alter table public.tenant_accounts alter column teaches set default true; update public.tenant_accounts set teaches = true where not teaches; end if;
end $$;

revoke all on function private.products_at(uuid), private.library_ready(uuid), private.library_changed(), private.dataset_measured(uuid, real), private.library_state_at(uuid), private.import_dataset(uuid, boolean) from public, anon, authenticated;
revoke all on function public.gateway_quality(text, jsonb) from public, anon, authenticated; grant execute on function public.gateway_quality(text, jsonb) to service_role;
revoke all on function public.admin_venue_dataset(uuid), public.admin_set_recognised(uuid, boolean) from public, anon; grant execute on function public.admin_venue_dataset(uuid), public.admin_set_recognised(uuid, boolean) to authenticated;
