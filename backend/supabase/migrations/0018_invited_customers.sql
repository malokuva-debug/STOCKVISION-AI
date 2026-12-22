-- Customers are only created by the Super Admin: invited by email, then set up step by step. Nobody can register.

-- Fail closed: if an account ever appears another way, it stays shut. platform-admin activates the ones it invites.
update public.platform_settings set new_account_status = 'pending';
alter table public.platform_settings alter column new_account_status set default 'pending';
drop function if exists public.admin_set_new_accounts(text);
alter table public.tenant_accounts add column if not exists setup_done boolean not null default true;

create or replace function public.admin_tenants() returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
begin
  perform private.require_admin();
  return coalesce((select jsonb_agg(jsonb_build_object('id', o.id, 'name', o.display_name, 'email', u.email, 'status', t.status, 'confirmed', to_jsonb(u) ->> 'email_confirmed_at' is not null, 'setup_done', t.setup_done, 'services', t.services,
      'created_at', t.created_at, 'last_sign_in_at', to_jsonb(u) ->> 'last_sign_in_at',
      'venues', (select count(*) from public.locations l where l.owner_id = o.id),
      'workers', (select count(*) from public.employees e where e.owner_id = o.id and e.is_active),
      'cameras_total', (select count(*) from public.cameras c where c.owner_id = o.id and c.is_active and c.kind <> 'phone'),
      'cameras_online', (select count(*) from public.cameras c where c.owner_id = o.id and c.kind <> 'phone' and public.camera_is_online(c)),
      'open_risks', (select count(*) from public.activity_records a where a.owner_id = o.id and a.classification <> 'confirmed_sale'
        and a.resolution_status <> 'resolved' and a.occurred_at > now() - interval '48 hours'))
      order by (t.status = 'pending') desc, lower(o.display_name), o.id)
    from public.owners o join public.tenant_accounts t on t.owner_id = o.id join auth.users u on u.id = o.id
    where coalesce(u.raw_app_meta_data ->> 'platform_role', '') <> 'super_admin'), '[]'::jsonb);
end $$;
create or replace function public.admin_tenant(p_owner uuid) returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare v jsonb;
begin
  perform private.require_admin();
  select jsonb_build_object('id', o.id, 'name', o.display_name, 'email', u.email, 'status', t.status, 'confirmed', to_jsonb(u) ->> 'email_confirmed_at' is not null, 'setup_done', t.setup_done, 'services', t.services, 'max_venues', t.max_venues,
    'note', t.note, 'ai', public.ai_settings(o.id), 'ai_custom', t.ai <> '{}'::jsonb,
    'venues', (select coalesce(jsonb_agg(jsonb_build_object('id', l.id, 'name', l.name, 'address', l.address, 'is_active', l.is_active,
      'state', private.sub_state(l.id), 'products', (select count(*) from public.location_products lp join public.products p on p.id = lp.product_id where lp.location_id = l.id and p.is_active),
      'has_pin', exists (select 1 from public.venue_pins p where p.location_id = l.id),
      'gateways', (select coalesce(jsonb_agg(jsonb_build_object('id', g.id, 'name', g.name, 'online', private.gateway_online(g), 'last_seen_at', g.last_seen_at, 'version', g.version) order by g.created_at), '[]')
        from public.camera_gateways g where g.location_id = l.id),
      'cameras', (select coalesce(jsonb_agg(jsonb_build_object('id', c.id, 'name', c.name, 'kind', c.kind, 'gateway_id', c.gateway_id, 'has_address', c.credential_ref like 'vault:%',
        'online', public.camera_is_online(c), 'state', c.connection_state, 'last_error', c.last_error_code, 'last_seen_at', c.last_seen_at) order by c.created_at), '[]')
        from public.cameras c where c.location_id = l.id and c.is_active and c.kind <> 'phone')) order by l.created_at), '[]') from public.locations l where l.owner_id = o.id),
    'workers', (select coalesce(jsonb_agg(jsonb_build_object('id', e.id, 'name', e.display_name, 'venue', l.name, 'active', e.is_active) order by e.created_at), '[]')
      from public.employees e join public.locations l on l.id = e.location_id where e.owner_id = o.id)) into v
  from public.owners o join public.tenant_accounts t on t.owner_id = o.id join auth.users u on u.id = o.id where o.id = p_owner;
  if v is null then raise exception 'tenant not found' using errcode = 'P0002'; end if;
  return v;
end $$;

create or replace function public.my_account() returns jsonb
language sql stable security definer set search_path = public, pg_temp as $$
  select case
    when auth.uid() is null or coalesce(auth.jwt()->>'app_role','') = 'employee' then null
    when public.is_platform_admin() then jsonb_build_object('role', 'super_admin', 'status', 'active', 'services', '[]'::jsonb, 'must_change_password', m.must, 'invited', false)
    else jsonb_build_object('role', 'owner', 'status', coalesce(t.status, 'pending'), 'services', coalesce(to_jsonb(t.services), '[]'), 'must_change_password', m.must, 'invited', m.invited) end
  from (select coalesce(bool_or(raw_user_meta_data ->> 'must_change_password' = 'true'), false) must, coalesce(bool_or(raw_user_meta_data ->> 'invited' = 'true'), false) invited from auth.users where id = auth.uid()) m
  left join public.tenant_accounts t on t.owner_id = auth.uid() $$;

create or replace function public.admin_create_venue(p_owner uuid, p_name text, p_address text, p_timezone text) returns uuid
language plpgsql security definer set search_path = public, pg_temp as $$
declare v_id uuid := gen_random_uuid();
begin
  perform private.require_admin();
  if length(trim(coalesce(p_name, ''))) not between 1 and 120 or not exists (select 1 from pg_timezone_names where name = p_timezone) then raise exception 'invalid venue' using errcode = '22023'; end if;
  insert into public.locations (id, owner_id, code, name, address, timezone) values (v_id, p_owner, upper(left(replace(v_id::text, '-', ''), 8)), trim(p_name), nullif(trim(p_address), ''), p_timezone);
  perform private.admin_log(p_owner, 'venue.added', jsonb_build_object('venue', trim(p_name)));
  return v_id;
end $$;

-- The product list of a venue (name and price). What was sold stays closed to the Super Admin.
create or replace function public.admin_products(p_location uuid) returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
begin
  perform private.require_admin();
  return coalesce((select jsonb_agg(jsonb_build_object('id', p.id, 'name', p.name, 'price', (select lp.selling_price from public.location_products lp where lp.product_id = p.id and lp.location_id = l.id and lp.selling_price is not null limit 1)) order by lower(p.name))
    from public.locations l join public.products p on p.owner_id = l.owner_id and p.is_active where l.id = p_location), '[]'::jsonb);
end $$;
create or replace function public.admin_save_product(p_location uuid, p_name text, p_price numeric, p_id uuid default null) returns uuid
language plpgsql security definer set search_path = public, pg_temp as $$
declare l public.locations; v_id uuid := p_id; v_name text := trim(coalesce(p_name, ''));
begin
  perform private.require_admin();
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
  perform private.admin_log(l.owner_id, 'product.saved', jsonb_build_object('product', v_name, 'venue', l.name));
  return v_id;
end $$;
create or replace function public.admin_remove_product(p_id uuid) returns void
language plpgsql security definer set search_path = public, pg_temp as $$
declare p public.products;
begin
  perform private.require_admin();
  update public.products set is_active = false where id = p_id and is_active returning * into p;
  if p.id is null then raise exception 'product not found' using errcode = 'P0002'; end if;
  perform private.admin_log(p.owner_id, 'product.removed', jsonb_build_object('product', p.name));
end $$;
create or replace function public.user_id_by_email(p_email text) returns uuid
language sql stable security definer set search_path = public, pg_temp as $$ select id from auth.users where lower(email) = lower(trim(p_email)) limit 1 $$;
revoke all on function public.user_id_by_email(text) from public, anon, authenticated;
grant execute on function public.user_id_by_email(text) to service_role;
create or replace function public.admin_finish_setup(p_owner uuid, p_done boolean default true) returns void
language plpgsql security definer set search_path = public, pg_temp as $$
begin
  perform private.require_admin();
  update public.tenant_accounts set setup_done = p_done where owner_id = p_owner;
  if not found then raise exception 'tenant not found' using errcode = 'P0002'; end if;
end $$;
do $$ declare f text; begin
  foreach f in array array['my_account()','admin_tenants()','admin_tenant(uuid)','admin_create_venue(uuid,text,text,text)','admin_products(uuid)','admin_save_product(uuid,text,numeric,uuid)','admin_remove_product(uuid)','admin_finish_setup(uuid,boolean)'] loop
    execute format('revoke all on function public.%s from public, anon', f);
    execute format('grant execute on function public.%s to authenticated', f);
  end loop;
end $$;
