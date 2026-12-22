-- Cameras need only their stream link. One recorder server of ours reads all links; no computer is installed at the venue.
-- The recorder is an ordinary gateway without a venue. Until backend/deploy/recorder.sh sets its key, nobody can sign in as it.
alter table public.camera_gateways alter column owner_id drop not null;
alter table public.camera_gateways alter column location_id drop not null;
insert into public.camera_gateways (id, name, token_hash) values ('cloud-recorder', 'Recorder', 'not set up') on conflict (id) do nothing;

-- The machine a link points to. Everything up to the last @ is user and password.
create or replace function private.link_host(p_url text) returns text language sql immutable as $$
  select lower(regexp_replace(regexp_replace(substring(p_url from '^[a-z]+://([^/?#]*)'), '^.*@', ''), ':[0-9]*$', '')) $$;

create or replace function public.admin_save_camera_link(p_location uuid, p_name text, p_url text default null, p_id uuid default null) returns uuid
language plpgsql security definer set search_path = public, pg_temp as $$
declare v_url text := nullif(trim(p_url), ''); v_host text;
begin
  perform private.require_admin();
  if v_url is null and p_id is null then raise exception 'link missing' using errcode = '22023'; end if;
  if v_url is not null then
    v_url := regexp_replace(v_url, '^[A-Za-z]+', lower(substring(v_url from '^[A-Za-z]+')));
    if length(v_url) > 500 or v_url !~ '^(rtsps?|https)://[^[:space:]"<>\\]+$' then raise exception 'link not supported' using errcode = '22023'; end if;
    v_host := private.link_host(v_url);
    -- the recorder is on the internet: addresses of the venue's own network cannot work, and it must never be pointed at its own network
    if v_host is null or v_host !~ '^[a-z0-9.-]+[.][a-z0-9-]+$' or v_host ~ '[.](local|lan|home|internal|localhost|localdomain|arpa)$'
      or v_host ~ '^(0|10|127|169[.]254|192[.]168|172[.](1[6-9]|2[0-9]|3[01])|100[.](6[4-9]|[7-9][0-9]|1[01][0-9]|12[0-7]))[.]' then raise exception 'link is local' using errcode = '22023'; end if;
  end if;
  return private.save_camera_link(p_location, p_name, v_url, p_id);
end $$;
create or replace function private.save_camera_link(p_location uuid, p_name text, p_url text, p_id uuid) returns uuid
language plpgsql security definer set search_path = public, pg_temp as $$
declare l public.locations; c public.cameras; v_id uuid := p_id; v_ref text;
begin
  perform private.require_admin();
  select * into l from public.locations where id = p_location;
  if l.id is null then raise exception 'venue not found' using errcode = 'P0002'; end if;
  if length(trim(coalesce(p_name, ''))) not between 1 and 80 then raise exception 'name missing' using errcode = '22023'; end if;
  if v_id is null then
    insert into public.cameras (owner_id, location_id, name, kind, protocol, gateway_id) values (l.owner_id, l.id, trim(p_name), 'rtsp', 'rtsp', 'cloud-recorder') returning * into c;
    v_id := c.id;
  else
    update public.cameras set name = trim(p_name), gateway_id = case when p_url is null then gateway_id else 'cloud-recorder' end where id = v_id and location_id = l.id and kind <> 'phone' and is_active returning * into c;
    if c.id is null then raise exception 'camera not found' using errcode = 'P0002'; end if;
  end if;
  if p_url is not null then
    if c.credential_ref like 'vault:%' then perform vault.update_secret(substr(c.credential_ref, 7)::uuid, p_url);
    else v_ref := 'vault:' || vault.create_secret(p_url, 'camera-' || v_id); update public.cameras set credential_ref = v_ref where id = v_id; end if;
  end if;
  perform private.admin_log(l.owner_id, case when p_id is null then 'camera.added' else 'camera.changed' end, jsonb_build_object('camera', trim(p_name), 'venue', l.name, 'address_changed', p_url is not null));
  return v_id;
end $$;

create or replace function public.admin_recorder() returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
begin
  perform private.require_admin();
  return (select jsonb_build_object('set_up', g.token_hash <> 'not set up', 'online', private.gateway_online(g), 'last_seen_at', g.last_seen_at, 'version', g.version) from public.camera_gateways g where g.id = 'cloud-recorder');
end $$;

-- The recorder gets the cameras of every venue whose subscription runs; a gateway at a venue still gets only its own.
create or replace function public.gateway_config(p_id text) returns jsonb
language sql stable security definer set search_path = public, pg_temp as $$
  select jsonb_build_object('server_time', extract(epoch from clock_timestamp()), 'recordings', g.location_id is null or public.venue_allows(g.location_id, 'recordings'),
    'cameras', (select coalesce(jsonb_agg(jsonb_build_object('camera_id', c.id, 'protocol', c.kind, 'url', s.decrypted_secret) order by c.created_at), '[]')
      from public.cameras c join vault.decrypted_secrets s on c.credential_ref = 'vault:' || s.id where c.gateway_id = g.id and c.is_active and public.venue_allows(c.location_id, 'cameras')))
  from public.camera_gateways g where g.id = p_id $$;

revoke all on function private.link_host(text), private.save_camera_link(uuid,text,text,uuid), public.gateway_config(text) from public, anon, authenticated;
grant execute on function public.gateway_config(text) to service_role;
do $$ declare f text; begin
  foreach f in array array['admin_save_camera_link(uuid,text,text,uuid)','admin_recorder()'] loop
    execute format('revoke all on function public.%s from public, anon', f);
    execute format('grant execute on function public.%s to authenticated', f);
  end loop;
end $$;
