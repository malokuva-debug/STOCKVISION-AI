-- Phase 5.2: structured monitoring activities, correlation, review workflow and 48h visibility.
-- AI ingestion is service-role only. Client users cannot manufacture classifications or evidence.

create table public.monitoring_activities (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null references public.owners(id) on delete cascade,
  location_id uuid not null,
  camera_id uuid,
  product_id uuid,
  classification text not null check (classification in ('confirmed_sale','suspicious','action_required')),
  pattern_key text,
  title text not null check (length(title) between 1 and 160),
  description text not null default '',
  ai_confidence real check (ai_confidence between 0 and 1),
  evidence_recording_id uuid references public.recordings(id) on delete set null,
  related_activity_ids uuid[] not null default '{}',
  status text not null default 'open' check (status in ('open','acknowledged','resolved')),
  resolution_note text,
  acknowledged_by uuid,
  acknowledged_at timestamptz,
  resolved_by uuid,
  resolved_at timestamptz,
  created_at timestamptz not null default now(),
  foreign key (location_id, owner_id) references public.locations(id, owner_id) on delete cascade,
  foreign key (camera_id, location_id) references public.cameras(id, location_id) on delete set null (camera_id)
);
create index monitoring_activities_owner_recent on public.monitoring_activities(owner_id, created_at desc);
create index monitoring_activities_location_recent on public.monitoring_activities(location_id, created_at desc);
create index monitoring_activities_pattern on public.monitoring_activities(location_id, camera_id, pattern_key, created_at desc)
  where classification in ('suspicious','action_required');

alter table public.monitoring_activities enable row level security;
create policy monitoring_activity_owner_read on public.monitoring_activities
  for select to authenticated
  using (owner_id = public.auth_owner_id() and created_at >= now() - interval '48 hours');
create policy monitoring_activity_employee_read on public.monitoring_activities
  for select to authenticated
  using (location_id = public.auth_location_id()
    and created_at >= now() - interval '48 hours'
    and (public.has_permission('activities.view') or public.has_permission('inventory.view') or public.has_permission('camera.view')));
revoke all on public.monitoring_activities from anon, authenticated;
grant select on public.monitoring_activities to authenticated;

-- Trusted AI/gateway ingestion only. A fourth matching suspicious occurrence (more than three)
-- becomes Action Required and links the preceding matching incidents.
create or replace function public.ingest_monitoring_activity(
  p_owner uuid, p_location uuid, p_camera uuid, p_product uuid,
  p_classification text, p_pattern_key text, p_title text, p_description text,
  p_confidence real default null, p_recording uuid default null
) returns uuid
language plpgsql security definer set search_path = public, private as $$
declare
  v_id uuid := gen_random_uuid();
  v_related uuid[] := '{}';
  v_class text := p_classification;
begin
  if auth.role() <> 'service_role' then raise exception 'trusted ingestion only'; end if;
  if v_class not in ('confirmed_sale','suspicious','action_required') then raise exception 'invalid classification'; end if;
  if p_classification = 'suspicious' and nullif(trim(p_pattern_key), '') is not null then
    select coalesce(array_agg(id order by created_at desc), '{}') into v_related
      from (select id, created_at from public.monitoring_activities
        where owner_id = p_owner and location_id = p_location
          and camera_id is not distinct from p_camera and pattern_key = p_pattern_key
          and classification in ('suspicious','action_required')
          and created_at >= now() - interval '48 hours'
        order by created_at desc limit 3) prior;
    if cardinality(v_related) >= 3 then v_class := 'action_required'; end if;
  end if;
  insert into public.monitoring_activities
    (id, owner_id, location_id, camera_id, product_id, classification, pattern_key,
     title, description, ai_confidence, evidence_recording_id, related_activity_ids)
  values (v_id, p_owner, p_location, p_camera, p_product, v_class, p_pattern_key,
    p_title, p_description, p_confidence, p_recording, v_related);
  return v_id;
end $$;
revoke all on function public.ingest_monitoring_activity(uuid,uuid,uuid,uuid,text,text,text,text,real,uuid) from public, anon, authenticated;
grant execute on function public.ingest_monitoring_activity(uuid,uuid,uuid,uuid,text,text,text,text,real,uuid) to service_role;

create or replace function public.review_monitoring_activity(p_activity uuid, p_action text, p_note text default null)
returns void language plpgsql security definer set search_path = public as $$
declare
  a public.monitoring_activities;
  v_owner uuid;
  v_actor uuid;
  v_actor_type text;
begin
  if public.is_platform_admin() then raise exception 'platform administrators cannot review customer activities'; end if;
  select * into a from public.monitoring_activities where id = p_activity
    and created_at >= now() - interval '48 hours' for update;
  if not found then raise exception 'activity not found or expired'; end if;
  if public.is_employee_session() then
    v_owner := public.auth_employee_owner_id();
    v_actor := public.auth_employee_id();
    v_actor_type := 'employee';
    if a.owner_id <> v_owner or a.location_id <> public.auth_location_id() then raise exception 'not authorized'; end if;
    if p_action = 'acknowledge' and not public.has_permission('activities.acknowledge') then raise exception 'not permitted'; end if;
    if p_action = 'resolve' and not public.has_permission('activities.resolve') then raise exception 'not permitted'; end if;
  else
    v_owner := auth.uid(); v_actor := auth.uid(); v_actor_type := 'owner';
    if a.owner_id <> v_owner then raise exception 'not authorized'; end if;
  end if;
  if p_action = 'acknowledge' then
    update public.monitoring_activities set status = 'acknowledged', acknowledged_by = v_actor,
      acknowledged_at = now() where id = p_activity and status <> 'resolved';
  elsif p_action = 'resolve' then
    if length(coalesce(trim(p_note),'')) < 3 then raise exception 'resolution note is required'; end if;
    update public.monitoring_activities set status = 'resolved', resolved_by = v_actor,
      resolved_at = now(), resolution_note = left(trim(p_note), 2000) where id = p_activity;
  else raise exception 'invalid review action'; end if;
  insert into public.audit_log(owner_id, location_id, actor_type, actor_id, action, entity, entity_id, details)
  values (a.owner_id, a.location_id, v_actor_type, v_actor, 'activity.' || p_action,
    'monitoring_activity', p_activity::text, jsonb_build_object('note', case when p_action = 'resolve' then left(trim(p_note),2000) else null end));
end $$;
revoke all on function public.review_monitoring_activity(uuid,text,text) from public, anon;
grant execute on function public.review_monitoring_activity(uuid,text,text) to authenticated;

-- Called by a scheduled trusted job. Active activity metadata is also hidden by RLS after 48h.
create or replace function public.prune_expired_monitoring_activities()
returns bigint language plpgsql security definer set search_path = public as $$
declare v_count bigint;
begin
  if auth.role() <> 'service_role' then raise exception 'service role required'; end if;
  delete from public.monitoring_activities where created_at <= now() - interval '48 hours';
  get diagnostics v_count = row_count;
  return v_count;
end $$;
revoke all on function public.prune_expired_monitoring_activities() from public, anon, authenticated;
grant execute on function public.prune_expired_monitoring_activities() to service_role;

comment on table public.monitoring_activities is 'AI-generated operational activity classifications; customer visibility is limited to the latest 48 hours.';
comment on function public.ingest_monitoring_activity(uuid,uuid,uuid,uuid,text,text,text,text,real,uuid) is 'Service-role-only trusted AI ingestion; fourth matching suspicious occurrence escalates to action_required.';
