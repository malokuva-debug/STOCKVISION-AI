-- A product is taught to the cameras with a few pictures, at any time and per customer: no common dataset, no training.
-- The recorder box compares what it sees with these pictures. Safe to run twice.

-- The Super Admin teaches for every customer. An owner only when this is switched on for the account.
alter table public.tenant_accounts add column if not exists teaches boolean not null default false;
alter table public.product_reference_images add column if not exists state text not null default 'full';
alter table public.product_reference_images drop constraint if exists product_reference_images_state_check, add constraint product_reference_images_state_check check (state in ('full', 'half', 'empty'));
create unique index if not exists product_reference_images_path on public.product_reference_images (storage_path);
-- which pictures a box has loaded
alter table public.camera_gateways add column if not exists taught_version text;

-- pictures are only added and removed through the functions below
drop policy if exists reference_images_owner on public.product_reference_images;
create policy reference_images_owner on public.product_reference_images for select to authenticated using (owner_id = public.auth_owner_id());
drop policy if exists reference_images_employee_add on public.product_reference_images;

create or replace function private.may_teach(p_owner uuid) returns boolean language sql stable security definer set search_path = public, pg_temp as $$
  select public.is_platform_admin() or (auth.uid() = p_owner and coalesce(auth.jwt() ->> 'app_role', '') <> 'employee' and exists (select 1 from public.tenant_accounts where owner_id = p_owner and status = 'active' and teaches)) $$;
/* Without a picture of the empty one, an empty bottle that comes back would look like a new sale. */
create or replace function private.taught(p_full bigint, p_empty bigint) returns boolean language sql immutable as $$ select p_full >= 5 and p_empty >= 3 $$;

/* What this venue sells and has pictures. `item` is what the box reports back: the variant where there are variants, otherwise the product. */
create or replace function private.teach_list(p_location uuid) returns table (item uuid, product_id uuid, name text, pictures jsonb) language plpgsql stable security definer set search_path = public, pg_temp as $$
begin
  if to_regclass('public.product_variants') is not null then
    return query execute 'select distinct on (p.id) lp.variant_id, p.id, p.name, x.pictures from public.location_products lp join public.products p on p.id = lp.product_id and p.is_active
      join lateral (select jsonb_agg(jsonb_build_object(''id'', r.id, ''path'', r.storage_path, ''state'', r.state) order by r.id) pictures from public.product_reference_images r where r.product_id = p.id) x on x.pictures is not null
      where lp.location_id = $1 and lp.variant_id is not null order by p.id, lp.selling_price nulls last, lp.variant_id' using p_location;
  else
    return query select distinct on (p.id) p.id, p.id, p.name, x.pictures from public.location_products lp join public.products p on p.id = lp.product_id and p.is_active
      join lateral (select jsonb_agg(jsonb_build_object('id', r.id, 'path', r.storage_path, 'state', r.state) order by r.id) pictures from public.product_reference_images r where r.product_id = p.id) x on x.pictures is not null
      where lp.location_id = p_location order by p.id;
  end if;
end $$;
create or replace function private.teach_version(p_location uuid) returns text language sql stable security definer set search_path = public, pg_temp as $$
  select case when p_location is null or not public.venue_allows(p_location, 'recognition') then 'none' else
    (select coalesce(md5(string_agg(item || name || pictures::text, '|' order by item)), 'none') from private.teach_list(p_location)) end $$;
revoke all on function private.may_teach(uuid), private.taught(bigint, bigint), private.teach_list(uuid), private.teach_version(uuid) from public, anon, authenticated;

/* For the product list: may I teach, how many pictures has each product, and do the boxes know the latest ones? */
create or replace function public.teach_overview(p_owner uuid default auth.uid()) returns jsonb language plpgsql stable security definer set search_path = public, pg_temp as $$
begin
  if not private.may_teach(p_owner) then return jsonb_build_object('allowed', false); end if;
  return jsonb_build_object('allowed', true,
    'products', (select coalesce(jsonb_object_agg(product_id, jsonb_build_object('full', f, 'half', h, 'empty', e, 'ready', private.taught(f, e))), '{}') from (select r.product_id, count(*) filter (where state = 'full') f, count(*) filter (where state = 'half') h, count(*) filter (where state = 'empty') e
      from public.product_reference_images r where r.owner_id = p_owner group by 1) x),
    'boxes', (select count(*) from public.camera_gateways where owner_id = p_owner and location_id is not null),
    'boxes_ready', (select count(*) from public.camera_gateways g where g.owner_id = p_owner and g.location_id is not null and g.taught_version = private.teach_version(g.location_id)));
end $$;
create or replace function public.teach_pictures(p_product uuid) returns jsonb language plpgsql stable security definer set search_path = public, pg_temp as $$
declare p public.products := (select x from public.products x where x.id = p_product);
begin
  if p.id is null or not private.may_teach(p.owner_id) then raise exception 'not allowed' using errcode = '42501'; end if;
  return coalesce((select jsonb_agg(jsonb_build_object('id', id, 'path', storage_path, 'state', state) order by created_at, id) from public.product_reference_images where product_id = p.id), '[]');
end $$;
create or replace function public.teach_add(p_product uuid, p_path text, p_state text) returns uuid language plpgsql security definer set search_path = public, pg_temp as $$
declare p public.products; v uuid;
begin
  select * into p from public.products where id = p_product and is_active for update;       -- one after the other, so the limit holds
  if p.id is null or not private.may_teach(p.owner_id) then raise exception 'not allowed' using errcode = '42501'; end if;
  if p_state is null or p_state not in ('full', 'half', 'empty') or p_path is null or p_path !~ ('^' || p.owner_id || '/products/' || p.id || '/[0-9a-f-]{36}\.jpg$')
    or not exists (select 1 from storage.objects where bucket_id = 'reference-images' and name = p_path) then raise exception 'invalid picture' using errcode = '22023'; end if;
  if (select count(*) from public.product_reference_images where product_id = p.id and state = p_state) >= 40 then raise exception 'enough pictures' using errcode = '23514'; end if;
  insert into public.product_reference_images (owner_id, product_id, storage_path, state) values (p.owner_id, p.id, p_path, p_state) returning id into v;
  return v;
end $$;
create or replace function public.teach_remove(p_id uuid) returns void language plpgsql security definer set search_path = public, pg_temp as $$
declare v uuid := (select owner_id from public.product_reference_images where id = p_id);
begin
  if v is null then return; end if;
  if not private.may_teach(v) then raise exception 'not allowed' using errcode = '42501'; end if;
  delete from public.product_reference_images where id = p_id;
end $$;
create or replace function public.admin_set_teaching(p_owner uuid, p_on boolean) returns void language plpgsql security definer set search_path = public, pg_temp as $$
begin
  perform private.require_admin();
  update public.tenant_accounts set teaches = coalesce(p_on, false) where owner_id = p_owner;
  perform private.admin_log(p_owner, 'tenant.teaching', jsonb_build_object('on', coalesce(p_on, false)));
end $$;
/* For the box, only when the version has changed. */
create or replace function public.gateway_examples(p_gateway text) returns jsonb language plpgsql stable security definer set search_path = public, pg_temp as $$
declare g public.camera_gateways := (select x from public.camera_gateways x where x.id = p_gateway); v text;
begin
  if auth.role() is distinct from 'service_role' then raise exception 'trusted only' using errcode = '42501'; end if;
  v := private.teach_version(g.location_id);
  return jsonb_build_object('version', v, 'stable_ms', (public.ai_settings(g.owner_id) ->> 'stable_ms')::int, 'products', case when v = 'none' then '[]'::jsonb else
    (select coalesce(jsonb_agg(jsonb_build_object('item', item, 'name', name, 'pictures', pictures)), '[]') from private.teach_list(g.location_id)) end);
end $$;
CREATE OR REPLACE FUNCTION public.gateway_config(p_id text)
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
  select jsonb_build_object('server_time', extract(epoch from clock_timestamp()), 'recordings', g.location_id is null or public.venue_allows(g.location_id, 'recordings'),
    'teach', private.teach_version(g.location_id),
    'cameras', (select coalesce(jsonb_agg(jsonb_build_object('camera_id', c.id, 'protocol', c.kind, 'url', s.decrypted_secret) order by c.created_at), '[]')
      from public.cameras c join vault.decrypted_secrets s on c.credential_ref = 'vault:' || s.id where c.gateway_id = g.id and c.is_active and public.venue_allows(c.location_id, 'cameras')))
  from public.camera_gateways g where g.id = p_id $function$;

CREATE OR REPLACE FUNCTION public.admin_tenant(p_owner uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
declare v jsonb;
begin
  perform private.require_admin();
  select jsonb_build_object('id', o.id, 'name', o.display_name, 'email', u.email, 'status', t.status, 'confirmed', to_jsonb(u) ->> 'email_confirmed_at' is not null, 'setup_done', t.setup_done, 'language', t.language, 'announcements', t.announcements, 'services', t.services, 'max_venues', t.max_venues, 'teaches', t.teaches,
    'note', t.note, 'ai', public.ai_settings(o.id), 'ai_custom', t.ai <> '{}'::jsonb, 'encrypted', exists (select 1 from public.owner_keys k where k.owner_id = o.id),
    'venues', (select coalesce(jsonb_agg(jsonb_build_object('id', l.id, 'name', l.name, 'address', l.address, 'is_active', l.is_active,
      'state', private.sub_state(l.id), 'products', (select count(*) from public.location_products lp join public.products p on p.id = lp.product_id where lp.location_id = l.id and p.is_active),
      'has_pin', exists (select 1 from public.venue_pins p where p.location_id = l.id),
      'gateways', (select coalesce(jsonb_agg(jsonb_build_object('id', g.id, 'name', g.name, 'online', private.gateway_online(g), 'last_seen_at', g.last_seen_at, 'version', g.version) order by g.created_at), '[]') from public.camera_gateways g where g.location_id = l.id),
      'cameras', (select coalesce(jsonb_agg(jsonb_build_object('id', c.id, 'name', c.name, 'kind', c.kind, 'gateway_id', c.gateway_id, 'has_address', c.credential_ref like 'vault:%',
        'online', public.camera_is_online(c), 'state', c.connection_state, 'last_error', c.last_error_code, 'last_seen_at', c.last_seen_at) order by c.created_at), '[]')
        from public.cameras c where c.location_id = l.id and c.is_active and c.kind <> 'phone')) order by l.created_at), '[]') from public.locations l where l.owner_id = o.id),
    'workers', (select coalesce(jsonb_agg(jsonb_build_object('id', e.id, 'name', '', 'venue', l.name, 'active', e.is_active) order by l.created_at, e.created_at), '[]')
      from public.employees e join public.locations l on l.id = e.location_id where e.owner_id = o.id)) into v
  from public.owners o join public.tenant_accounts t on t.owner_id = o.id join auth.users u on u.id = o.id where o.id = p_owner;
  if v is null then raise exception 'tenant not found' using errcode = 'P0002'; end if;
  return v;
end $function$;

do $$ declare f text; begin
  foreach f in array array['teach_overview(uuid)', 'teach_pictures(uuid)', 'teach_add(uuid,text,text)', 'teach_remove(uuid)', 'admin_set_teaching(uuid,boolean)', 'admin_tenant(uuid)'] loop
    execute format('revoke all on function public.%s from public, anon', f); execute format('grant execute on function public.%s to authenticated', f);
  end loop;
end $$;
revoke all on function public.gateway_examples(text), public.gateway_config(text) from public, anon, authenticated;
grant execute on function public.gateway_examples(text), public.gateway_config(text) to service_role;
