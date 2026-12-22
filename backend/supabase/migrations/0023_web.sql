-- The web version: products without the phone's own database, and the address that links in emails lead to.
alter table public.platform_settings add column if not exists web_url text;

create or replace function public.admin_set_web_url(p_url text) returns void
language plpgsql security definer set search_path = public, pg_temp as $$
declare v text := nullif(regexp_replace(lower(trim(coalesce(p_url, ''))), '/+$', ''), '');
begin
  perform private.require_admin();
  if v is not null and (length(v) > 200 or v !~ '^https://([a-z0-9-]+[.])+[a-z]{2,}$') then raise exception 'invalid address' using errcode = '22023'; end if;
  update public.platform_settings set web_url = v where true;
  perform private.admin_log(null, 'web_address.changed', jsonb_build_object('url', v));
end $$;
create or replace function public.admin_web_url() returns text
language plpgsql stable security definer set search_path = public, pg_temp as $$ begin perform private.require_admin(); return (select web_url from public.platform_settings); end $$;
create or replace function public.web_url() returns text language sql stable security definer set search_path = public, pg_temp as $$ select web_url from public.platform_settings $$;

create or replace function private.save_product(p_location uuid, p_name text, p_price numeric, p_id uuid) returns uuid
language plpgsql security definer set search_path = public, pg_temp as $$
declare l public.locations; v_id uuid := p_id; v_name text := trim(coalesce(p_name, ''));
begin
  select * into l from public.locations where id = p_location;
  if l.id is null then raise exception 'venue not found' using errcode = 'P0002'; end if;
  if length(v_name) not between 1 and 120 or p_price is null or p_price not between 0 and 9999999 then raise exception 'invalid product' using errcode = '22023'; end if;
  if exists (select 1 from public.products where owner_id = l.owner_id and is_active and lower(name) = lower(v_name) and id is distinct from p_id) then raise exception 'product exists' using errcode = '23505'; end if;
  if v_id is null then
    insert into public.products (owner_id, name, category) values (l.owner_id, v_name, 'General Supplies') returning id into v_id;
    insert into public.product_variants (owner_id, product_id, name) values (l.owner_id, v_id, 'Standard');
  else
    update public.products set name = v_name where id = v_id and owner_id = l.owner_id and is_active;
    if not found then raise exception 'product not found' using errcode = 'P0002'; end if;
  end if;
  insert into public.location_products (owner_id, location_id, product_id, variant_id, selling_price) select l.owner_id, l.id, v_id, v.id, p_price from public.product_variants v where v.product_id = v_id and v.is_active
  on conflict (location_id, variant_id) do update set selling_price = excluded.selling_price, is_active = true;
  return v_id;
end $$;
create or replace function public.admin_save_product(p_location uuid, p_name text, p_price numeric, p_id uuid default null) returns uuid
language plpgsql security definer set search_path = public, pg_temp as $$
declare v_id uuid;
begin
  perform private.require_admin();
  v_id := private.save_product(p_location, p_name, p_price, p_id);
  perform private.admin_log((select owner_id from public.locations where id = p_location), 'product.saved', jsonb_build_object('product', trim(p_name), 'venue', (select name from public.locations where id = p_location)));
  return v_id;
end $$;

-- The owner, for an own venue whose subscription runs.
create or replace function private.require_owner_of(p_location uuid) returns void
language plpgsql stable security definer set search_path = public, pg_temp as $$
begin
  if auth.uid() is null or coalesce(auth.jwt() ->> 'app_role', '') = 'employee' or not exists (select 1 from public.locations where id = p_location and owner_id = auth.uid() and private.sub_state(id) = 'active')
    or not exists (select 1 from public.tenant_accounts where owner_id = auth.uid() and status = 'active') then raise exception 'not allowed' using errcode = '42501'; end if;
end $$;
create or replace function public.owner_products(p_location uuid) returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
begin
  perform private.require_owner_of(p_location);
  return coalesce((select jsonb_agg(jsonb_build_object('id', p.id, 'name', p.name, 'price', (select lp.selling_price from public.location_products lp where lp.product_id = p.id and lp.location_id = p_location and lp.selling_price is not null limit 1)) order by lower(p.name))
    from public.products p where p.owner_id = auth.uid() and p.is_active), '[]'::jsonb);
end $$;
create or replace function public.owner_save_product(p_location uuid, p_name text, p_price numeric, p_id uuid default null) returns uuid
language plpgsql security definer set search_path = public, pg_temp as $$ begin perform private.require_owner_of(p_location); return private.save_product(p_location, p_name, p_price, p_id); end $$;
create or replace function public.owner_remove_product(p_location uuid, p_id uuid) returns void
language plpgsql security definer set search_path = public, pg_temp as $$
begin
  perform private.require_owner_of(p_location);
  update public.products set is_active = false where id = p_id and owner_id = auth.uid() and is_active;
  if not found then raise exception 'product not found' using errcode = 'P0002'; end if;
end $$;

revoke all on function private.save_product(uuid,text,numeric,uuid), private.require_owner_of(uuid), public.web_url() from public, anon, authenticated;
grant execute on function public.web_url() to service_role;
do $$ declare f text; begin
  foreach f in array array['admin_set_web_url(text)','admin_web_url()','admin_save_product(uuid,text,numeric,uuid)','owner_products(uuid)','owner_save_product(uuid,text,numeric,uuid)','owner_remove_product(uuid,uuid)'] loop
    execute format('revoke all on function public.%s from public, anon', f);
    execute format('grant execute on function public.%s to authenticated', f);
  end loop;
end $$;
