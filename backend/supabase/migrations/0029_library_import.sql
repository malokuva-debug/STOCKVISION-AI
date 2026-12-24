-- Every venue starts with the default products of the library: the owner enters a price for what is sold and deletes the rest. Without a price nothing is
-- counted and the cameras do not look for it. What was deleted does not come back by itself. Safe to run twice.

/* A new name of the owner's own choice keeps the pictures. Only the name of another library product changes what it is. */
create or replace function private.product_library() returns trigger language plpgsql security definer set search_path = public, pg_temp as $$
begin new.library_id := coalesce(private.library_of(new.name), new.library_id, case when tg_op = 'UPDATE' then old.library_id end); return new; end $$;

create or replace function private.library_ready(p_id uuid) returns boolean language sql stable security definer set search_path = public, pg_temp as $$
  select exists (select 1 from public.library_products where id = p_id and is_active) and (select private.taught(count(*) filter (where state = 'full'), count(*) filter (where state = 'empty')) from public.library_pictures where library_id = p_id) $$;

/* Adds what this customer has never had: neither now nor deleted, under none of its names. */
create or replace function private.import_library(p_owner uuid) returns integer language plpgsql security definer set search_path = public, pg_temp as $$
declare l public.library_products; v uuid; n integer := 0;
begin
  perform pg_advisory_xact_lock(hashtext('library import ' || p_owner));
  for l in select * from public.library_products x where private.library_ready(x.id) order by lower(x.name) loop
    continue when exists (select 1 from public.products p where p.owner_id = p_owner and (p.library_id = l.id or private.plain_name(p.name) = any (select private.plain_name(o) from unnest(array_append(l.other_names, l.name)) o)));
    if to_regclass('public.product_variants') is not null then
      insert into public.products (owner_id, name, category, library_id) values (p_owner, l.name, 'General Supplies', l.id) returning id into v;
      execute 'insert into public.product_variants (owner_id, product_id, name) values ($1, $2, ''Standard'')' using p_owner, v;
    else insert into public.products (owner_id, name, library_id) values (p_owner, l.name, l.id); end if;
    n := n + 1;
  end loop;
  return n;
end $$;
create or replace function private.import_for_venue() returns trigger language plpgsql security definer set search_path = public, pg_temp as $$ begin perform private.import_library(new.owner_id); return null; end $$;
drop trigger if exists import_library on public.locations;
create trigger import_library after insert on public.locations for each row execute function private.import_for_venue();

/* The moment a library product has enough pictures, every customer gets it. */
create or replace function private.import_when_ready() returns trigger language plpgsql security definer set search_path = public, pg_temp as $$
declare f bigint; e bigint; o uuid;
begin
  select count(*) filter (where state = 'full'), count(*) filter (where state = 'empty') into f, e from public.library_pictures where library_id = new.library_id;
  if private.taught(f, e) and not private.taught(f - (new.state = 'full')::int, e - (new.state = 'empty')::int) then
    for o in select distinct owner_id from public.locations loop perform private.import_library(o); end loop; end if;
  return null;
end $$;
drop trigger if exists import_when_ready on public.library_pictures;
create trigger import_when_ready after insert on public.library_pictures for each row execute function private.import_when_ready();
revoke all on function private.product_library(), private.library_ready(uuid), private.import_library(uuid), private.import_for_venue(), private.import_when_ready() from public, anon, authenticated;

/* Employees may read it too: products without an own photo show the one of the library. */
create or replace function public.library_list() returns jsonb language plpgsql stable security definer set search_path = public, pg_temp as $$
declare staff boolean := public.is_platform_admin();
begin
  if auth.uid() is null then raise exception 'not allowed' using errcode = '42501'; end if;
  return (select coalesce(jsonb_agg(jsonb_build_object('id', l.id, 'name', l.name, 'other_names', l.other_names, 'ready', private.taught(x.f, x.e))
      || case when staff then jsonb_build_object('full', x.f, 'half', x.h, 'empty', x.e, 'used', (select count(distinct p.owner_id) from public.products p join public.location_products lp on lp.product_id = p.id and lp.selling_price is not null where p.library_id = l.id and p.is_active)) else '{}' end order by lower(l.name)), '[]')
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
  update public.products p set library_id = v where p.library_id is null and private.library_of(p.name) = v;       -- products the customers already have
  return v;
end $$;
do $$ declare o uuid; begin
  revoke all on function public.library_list(), public.library_save(uuid, text, text[]) from public, anon; grant execute on function public.library_list(), public.library_save(uuid, text, text[]) to authenticated;
  for o in select distinct owner_id from public.locations loop perform private.import_library(o); end loop;
end $$;

/* Products belong to all venues of an owner. What another venue sells must not be deleted just because it has no price here. */
create or replace function public.sold_elsewhere(p_location uuid) returns jsonb language plpgsql stable security definer set search_path = public, pg_temp as $$
declare o uuid := (select owner_id from public.locations where id = p_location);
begin
  if o is null or not public.is_platform_admin() then perform private.require_owner_of(p_location); end if;
  return (select coalesce(jsonb_agg(distinct product_id), '[]') from public.location_products where owner_id = o and location_id <> p_location and selling_price is not null);
end $$;
revoke all on function public.sold_elsewhere(uuid) from public, anon; grant execute on function public.sold_elsewhere(uuid) to authenticated;
