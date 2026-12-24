-- The Super Admin decides which existing customers get the default products (AI > Import default dataset). A new customer still starts with them.
-- Safe to run twice.
drop trigger if exists import_when_ready on public.library_pictures;
drop function if exists private.import_when_ready();

/* For every trained library product: does this customer have it, was it deleted there, or is it missing? */
create or replace function private.library_state(p_owner uuid) returns table (library_id uuid, name text, state text) language sql stable security definer set search_path = public, pg_temp as $$
  select l.id, l.name, case when bool_or(p.is_active) then 'have' when count(p.id) > 0 then 'deleted' else 'missing' end
    from public.library_products l left join public.products p on p.owner_id = p_owner and (p.library_id = l.id or private.plain_name(p.name) = any (select private.plain_name(o) from unnest(array_append(l.other_names, l.name)) o))
    where private.library_ready(l.id) group by l.id, l.name $$;
drop function if exists private.import_library(uuid);
create or replace function private.import_library(p_owner uuid, p_deleted boolean default false) returns integer language plpgsql security definer set search_path = public, pg_temp as $$
declare l record; v uuid; n integer := 0;
begin
  perform pg_advisory_xact_lock(hashtext('library import ' || p_owner));
  for l in select * from private.library_state(p_owner) s where s.state = 'missing' or (p_deleted and s.state = 'deleted') order by lower(s.name) loop
    if l.state = 'deleted' then
      update public.products set is_active = true, library_id = l.library_id where id = (select p.id from public.products p where p.owner_id = p_owner and (p.library_id = l.library_id or private.library_of(p.name) = l.library_id) order by p.created_at desc limit 1);
    elsif to_regclass('public.product_variants') is not null then
      insert into public.products (owner_id, name, category, library_id) values (p_owner, l.name, 'General Supplies', l.library_id) returning id into v;
      execute 'insert into public.product_variants (owner_id, product_id, name) values ($1, $2, ''Standard'')' using p_owner, v;
    else insert into public.products (owner_id, name, library_id) values (p_owner, l.name, l.library_id); end if;
    n := n + 1;
  end loop;
  return n;
end $$;
/* Only with the first venue: an existing customer gets nothing new just by opening another one. */
create or replace function private.import_for_venue() returns trigger language plpgsql security definer set search_path = public, pg_temp as $$
begin if not exists (select 1 from public.locations where owner_id = new.owner_id and id <> new.id) then perform private.import_library(new.owner_id); end if; return null; end $$;
revoke all on function private.library_state(uuid), private.import_library(uuid, boolean), private.import_for_venue() from public, anon, authenticated;

create or replace function public.admin_library_tenants() returns jsonb language plpgsql stable security definer set search_path = public, pg_temp as $$
begin
  perform private.require_admin();
  return jsonb_build_object('ready', (select count(*) from public.library_products l where private.library_ready(l.id)),
    'tenants', (select coalesce(jsonb_agg(jsonb_build_object('id', o.id, 'name', o.display_name, 'email', u.email, 'venues', v.names, 'have', s.have, 'missing', s.missing, 'deleted', s.deleted) order by lower(coalesce(o.display_name, u.email))), '[]')
      from public.owners o join auth.users u on u.id = o.id
      join lateral (select jsonb_agg(l.name order by l.created_at) names from public.locations l where l.owner_id = o.id) v on v.names is not null
      cross join lateral (select count(*) filter (where state = 'have') have, count(*) filter (where state = 'missing') missing, count(*) filter (where state = 'deleted') deleted from private.library_state(o.id)) s));
end $$;
create or replace function public.admin_import_library(p_owners uuid[], p_deleted boolean default false) returns jsonb language plpgsql security definer set search_path = public, pg_temp as $$
declare o uuid; n integer; tenants integer := 0; products integer := 0;
begin
  perform private.require_admin();
  if coalesce(cardinality(p_owners), 0) not between 1 and 500 then raise exception 'choose customers' using errcode = '22023'; end if;
  for o in select distinct x from unnest(p_owners) x where exists (select 1 from public.locations where owner_id = x) order by x loop
    n := private.import_library(o, coalesce(p_deleted, false));
    if n > 0 then tenants := tenants + 1; products := products + n; perform private.admin_log(o, 'library.imported', jsonb_build_object('products', n)); end if;
  end loop;
  return jsonb_build_object('tenants', tenants, 'products', products);
end $$;
do $$ declare f text; begin
  foreach f in array array['admin_library_tenants()', 'admin_import_library(uuid[],boolean)'] loop
    execute format('revoke all on function public.%s from public, anon', f); execute format('grant execute on function public.%s to authenticated', f);
  end loop;
end $$;
