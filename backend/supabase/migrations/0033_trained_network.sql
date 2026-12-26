-- The network trained from the default dataset (training/train.py, on a PC or Google Colab). It lies in the source code; the deploy uploads it, every box loads it.
-- Safe to run twice.
alter table public.platform_settings add column if not exists network text check (network ~ '^[0-9a-f]{64}$');
/* sha256 of the file library/network/<sha256>.onnx, or null for none. Gives back the files that are no longer needed. */
create or replace function private.dataset_network(p_sha text) returns jsonb language plpgsql security definer set search_path = public, pg_temp as $$
begin
  if p_sha is not null and not exists (select 1 from storage.objects where bucket_id = 'reference-images' and name = 'library/network/' || p_sha || '.onnx') then raise exception 'not uploaded' using errcode = '22023'; end if;
  update public.platform_settings set network = p_sha where network is distinct from p_sha;
  return (select coalesce(jsonb_agg(name), '[]') from storage.objects where bucket_id = 'reference-images' and name like 'library/network/%' and name <> 'library/network/' || coalesce(p_sha, '') || '.onnx');
end $$;
create or replace function private.has_network(p_sha text) returns boolean language sql stable security definer set search_path = public, pg_temp as $$
  select exists (select 1 from storage.objects where bucket_id = 'reference-images' and name = 'library/network/' || p_sha || '.onnx') $$;
/* Another network, another version: every box learns again. */
create or replace function private.teach_version(p_location uuid) returns text language sql stable security definer set search_path = public, pg_temp as $$
  select case when p_location is null or not public.venue_allows(p_location, 'recognition') then 'none' else
    (select coalesce(md5(string_agg(item || name || pictures::text, '|' order by item) || coalesce((select network from public.platform_settings limit 1), '')), 'none') from private.teach_list(p_location)) end $$;
create or replace function public.gateway_examples(p_gateway text) returns jsonb language plpgsql stable security definer set search_path = public, pg_temp as $$
declare g public.camera_gateways := (select x from public.camera_gateways x where x.id = p_gateway); v text; n text := (select network from public.platform_settings limit 1);
begin
  if auth.role() is distinct from 'service_role' then raise exception 'trusted only' using errcode = '42501'; end if;
  v := private.teach_version(g.location_id);
  return jsonb_build_object('version', v, 'stable_ms', (public.ai_settings(g.owner_id) ->> 'stable_ms')::int, 'products', case when v = 'none' then '[]'::jsonb else
    (select coalesce(jsonb_agg(jsonb_build_object('item', item, 'name', name, 'pictures', pictures)), '[]') from private.teach_list(g.location_id)) end)
    || case when n is null or v = 'none' then '{}' else jsonb_build_object('model', jsonb_build_object('sha', n, 'path', 'library/network/' || n || '.onnx')) end;
end $$;
revoke all on function private.dataset_network(text), private.has_network(text), private.teach_version(uuid) from public, anon, authenticated;
revoke all on function public.gateway_examples(text) from public, anon, authenticated; grant execute on function public.gateway_examples(text) to service_role;
