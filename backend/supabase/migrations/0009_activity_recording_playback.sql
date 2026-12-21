-- Phase 5.12: connect activity evidence to private recordings without exposing Storage objects.
-- Employees may read a recording only when they have an active, non-revoked venue session
-- AND the recording is linked to an activity visible to that venue session. Playback URLs
-- are minted by the recording-url Edge Function for 60 seconds maximum.

alter table public.activity_records
  add column if not exists evidence_recording_id uuid references public.recordings(id) on delete set null;

create index if not exists activity_records_evidence_recording
  on public.activity_records(evidence_recording_id) where evidence_recording_id is not null;

-- Tighten the earlier feed policy: JWT permission claims alone are not sufficient;
-- every employee feed read must also pass the central session/revocation check.
drop policy if exists activity_employee_read on public.activity_records;
create policy activity_employee_read on public.activity_records for select to authenticated
using (
  coalesce(auth.jwt()->>'app_role','') = 'employee'
  and public.is_employee_session()
  and location_id::text = coalesce(auth.jwt()->>'location_id','')
  and coalesce(auth.jwt()->'permissions','[]'::jsonb) ? 'activities.view'
  and occurred_at > now() - interval '48 hours'
);

alter table public.recordings enable row level security;
drop policy if exists recordings_employee_activity_read on public.recordings;
create policy recordings_employee_activity_read on public.recordings
  for select to authenticated
  using (
    coalesce(auth.jwt()->>'app_role','') = 'employee'
    and public.is_employee_session()
    and location_id::text = coalesce(auth.jwt()->>'location_id','')
    and deleted_at is null
    and expires_at > now()
    and exists (
      select 1 from public.activity_records a
      where a.evidence_recording_id = recordings.id
        and a.location_id = recordings.location_id
        and a.occurred_at > now() - interval '48 hours'
    )
  );

comment on column public.activity_records.evidence_recording_id is
  'Optional private event recording; playback is authorized through recording-url and never via a public bucket.';
