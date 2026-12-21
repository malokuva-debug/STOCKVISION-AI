# STOCKVISION GO camera gateway — Phase 5.16

Linux-side venue gateway for RTSP/NVR streams. It records MPEG-TS segments with FFmpeg, retries streams, sends health heartbeats, uploads closed segments to private Supabase Storage, retains acknowledged segments locally for a bounded window, and assembles event-specific MP4 clips from a trusted local event queue.

## Event queue

A trusted local AI/activity service may write a JSON file into `event_queue_dir` (default `<recording_dir>/event-queue`). Required fields: `activity_record_id` (UUID), `camera_id` (configured camera UUID), and UTC `occurred_at`. Optional `pre_seconds` and `post_seconds` are clamped to 0–120 seconds. The gateway retries requests until clip creation and cloud acknowledgement succeed. Only trusted local services should have write access to this directory; do not expose it to the public internet.

## Retention and storage

Successfully uploaded continuous segments are moved into `archive_dir` so an event clip can be assembled later. Local copies are pruned after `local_archive_retention_hours` (default 48; maximum 168). Event MP4 files are deleted locally only after the ingest endpoint confirms acceptance. Cloud objects remain in the private bucket and are subject to the configured venue retention sweeper.

## Install / security

Use Python 3.11+ and FFmpeg with `libx264`. Keep config and camera secret store private (`chmod 600`), run as a dedicated unprivileged account, and inject `STOCKVISION_GATEWAY_TOKEN` from a secret manager. Never store Supabase service-role keys or camera passwords in the iOS app or source control.

See `backend/README_PHASE_5_16.md` for the event request contract, migration and deployment notes.

## Automatic AI activity polling (Phase 5.17)

The gateway now polls the trusted `camera-event-poll` Edge Function and writes matching camera activities into the private event queue. Set `event_cursor_file` to persistent writable storage; `event_pre_seconds` and `event_post_seconds` control the evidence window. The backend activity producer must populate `activity_records.camera_id`; rows without a camera association are intentionally ignored. See `backend/README_PHASE_5_17.md` for deployment and security details.
