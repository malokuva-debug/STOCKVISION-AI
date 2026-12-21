-- Phase 5.16: explicit event clips linked to the originating activity.
alter table public.recordings
  add column if not exists recording_kind text not null default 'segment',
  add column if not exists activity_record_id uuid;

do $$ begin
  if not exists (select 1 from pg_constraint where conname = 'recordings_activity_record_fk') then
    alter table public.recordings add constraint recordings_activity_record_fk
      foreign key (activity_record_id) references public.activity_records(id) on delete set null;
  end if;
end $$;

alter table public.recordings drop constraint if exists recordings_recording_kind_check;
alter table public.recordings add constraint recordings_recording_kind_check
  check (recording_kind in ('segment','event_clip'));
create index if not exists recordings_activity_record_id_idx
  on public.recordings(activity_record_id) where activity_record_id is not null;

-- A trusted gateway may link only an event clip to its supplied activity.
create or replace function private.link_event_clip_to_activity() returns trigger
language plpgsql security definer set search_path = public, private as $$
begin
  if new.recording_kind = 'event_clip' and new.activity_record_id is not null then
    update public.activity_records a
      set evidence_recording_id = new.id
      where a.id = new.activity_record_id
        and a.owner_id = new.owner_id and a.location_id = new.location_id
        and a.camera_id = new.camera_id;
  end if;
  return new;
end $$;
drop trigger if exists recordings_link_event_clip on public.recordings;
create trigger recordings_link_event_clip after insert on public.recordings
  for each row execute function private.link_event_clip_to_activity();

comment on column public.recordings.recording_kind is 'segment is continuous gateway footage; event_clip is a bounded pre/post-event MP4.';
comment on column public.recordings.activity_record_id is 'Activity row that caused this event clip; set only by the trusted gateway ingest function.';
