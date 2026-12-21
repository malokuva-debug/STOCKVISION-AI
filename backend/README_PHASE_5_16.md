# Phase 5.16 — Event evidence clips

This phase adds a gateway-side event clip pipeline. A trusted local process writes a JSON request into the configured `event_queue_dir`; the gateway selects retained uploaded/local TS segments around the event time, uses FFmpeg to create a bounded MP4 clip, and uploads it through the existing gateway-authenticated `camera-recording-ingest` function. The ingest function validates gateway assignment and camera ownership, stores the MP4 in the private bucket, and associates it with the exact activity row only when owner, venue, and camera all match.

## Event request format

Create a uniquely named `*.json` file in the gateway's `event_queue_dir`:

```json
{
  "activity_record_id": "00000000-0000-0000-0000-000000000000",
  "camera_id": "00000000-0000-0000-0000-000000000000",
  "occurred_at": "2026-12-21T12:30:00Z",
  "pre_seconds": 15,
  "post_seconds": 15
}
```

The activity must already exist in `activity_records` and have the same `camera_id`. The event request directory must be writable only by trusted local services. This release provides the queue contract; it does not yet wire every AI activity producer to emit these files.

## Configuration additions

- `archive_dir`: local copies of segments retained after acknowledged cloud upload for event clip assembly.
- `event_queue_dir`: local trusted event request spool.
- `event_clip_dir`: temporary MP4 output directory.
- `local_archive_retention_hours`: 48 by default, clamped to 1–168 hours.
- `clip_timeout_seconds`: FFmpeg clip assembly timeout.

The gateway requires FFmpeg with `libx264` support. Event clips are limited to 120 seconds before and after the event. The ingest endpoint accepts TS segments and MP4 event clips; event clips are limited to five minutes and remain private. Playback continues through `recording-url` signed URLs.

## Deploy

Apply migration `0012_event_clip_evidence.sql` after `0011`, deploy the updated `camera-recording-ingest` function, and ensure the private `event-recordings` bucket and per-gateway token configuration are already set up. Do not apply migrations blindly to a divergent/manual schema; inspect migration history first.

## Not yet verified / limitations

No real NVR, FFmpeg stream, or Supabase project was available. Unit tests use generated temporary files and mocked HTTP; they do not prove real clip timing, H.264 compatibility, or deployment. Timestamp selection still depends on segment file modification times and configured segment duration. Event producers must supply the correct camera ID and UTC occurrence timestamp. The gateway archive consumes disk space; retention pruning is included but disk quota/low-space alerting remains future work.
