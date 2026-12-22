-- Back to a recorder box at every venue: it records without internet, which a server on the internet cannot.
-- Takes back 0021. Cameras and their stored links stay; each goes to the box of its venue, or to the first one that is created there.
drop function if exists public.admin_save_camera_link(uuid,text,text,uuid);
drop function if exists private.save_camera_link(uuid,text,text,uuid);
drop function if exists public.admin_recorder();
drop function if exists private.link_host(text);
-- the guard on these fields is for app requests; this is the database owner
alter table public.cameras disable trigger protect_camera_gateway_fields;
update public.cameras c set gateway_id = (select g.id from public.camera_gateways g where g.location_id = c.location_id order by g.created_at limit 1), connection_state = 'unconfigured', status = 'unknown', last_error_code = null
  where c.gateway_id = 'cloud-recorder';
alter table public.cameras enable trigger protect_camera_gateway_fields;
delete from public.camera_gateways where id = 'cloud-recorder' or location_id is null;
alter table public.camera_gateways alter column owner_id set not null;
alter table public.camera_gateways alter column location_id set not null;
