-- Idempotent source identifier for trusted ingestion of on-device movement events.
ALTER TABLE public.activity_records
  ADD COLUMN IF NOT EXISTS source_event_id uuid;
CREATE UNIQUE INDEX IF NOT EXISTS activity_records_source_event_id_unique
  ON public.activity_records(source_event_id);
COMMENT ON COLUMN public.activity_records.source_event_id IS
  'Client-generated UUID used only as an idempotency key by camera-activity-ingest.';
