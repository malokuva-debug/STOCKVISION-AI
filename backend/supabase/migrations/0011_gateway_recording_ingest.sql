-- Phase 5.15: authenticated gateway segment ingestion and activity/evidence linking.
-- Gateway segments are idempotent; storage remains private and playback remains signed-url only.
alter table public.recordings
  add column if not exists gateway_segment_id uuid;
create unique index if not exists recordings_gateway_segment_id_unique
  on public.recordings(gateway_segment_id) where gateway_segment_id is not null;

alter table public.activity_records
  add column if not exists camera_id uuid;
do $$ begin
  if not exists (select 1 from pg_constraint where conname = 'activity_records_camera_location_fk') then
    alter table public.activity_records add constraint activity_records_camera_location_fk
      foreign key (camera_id, location_id) references public.cameras(id, location_id) on delete set null (camera_id);
  end if;
end $$;

create or replace function private.link_recording_to_activity() returns trigger
language plpgsql security definer set search_path = public, private as $$
begin
  update public.activity_records a
    set evidence_recording_id = new.id
    where a.camera_id = new.camera_id
      and a.location_id = new.location_id
      and a.owner_id = new.owner_id
      and a.evidence_recording_id is null
      and a.occurred_at between new.started_at and coalesce(new.ended_at, new.started_at);
  return new;
end $$;
drop trigger if exists recordings_link_activity on public.recordings;
create trigger recordings_link_activity after insert on public.recordings
  for each row execute function private.link_recording_to_activity();

create or replace function private.link_activity_to_recording() returns trigger
language plpgsql security definer set search_path = public, private as $$
declare match_id uuid;
begin
  if new.camera_id is null or new.evidence_recording_id is not null then return new; end if;
  select r.id into match_id from public.recordings r
    where r.camera_id = new.camera_id and r.location_id = new.location_id and r.owner_id = new.owner_id
      and r.deleted_at is null and r.expires_at > now()
      and new.occurred_at between r.started_at and coalesce(r.ended_at, r.started_at)
    order by r.started_at desc limit 1;
  if match_id is not null then new.evidence_recording_id := match_id; end if;
  return new;
end $$;
drop trigger if exists activity_link_recording on public.activity_records;
create trigger activity_link_recording before insert or update of camera_id, occurred_at on public.activity_records
  for each row execute function private.link_activity_to_recording();

comment on column public.recordings.gateway_segment_id is 'Idempotency key assigned by the trusted venue gateway.';
comment on column public.activity_records.camera_id is 'Source camera used to associate nearby timestamped recording evidence.';
