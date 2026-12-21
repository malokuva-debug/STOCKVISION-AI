# Phase 5.17 — AI activity to event evidence automation

This phase closes the event hand-off between trusted activity creation and the gateway event clip queue.

## Flow

1. A trusted AI/backend producer creates a row in `public.activity_records` with its source `camera_id` and UTC `occurred_at`. Existing client grants intentionally prevent iOS clients from manufacturing activity rows.
2. The gateway calls `camera-event-poll` using its gateway ID and per-gateway token.
3. The Edge Function returns only unexpired activity rows whose cameras are active and assigned to that gateway. It does not return product/customer information.
4. The gateway durably writes one JSON file per activity into its private `event_queue_dir`, then advances its local cursor.
5. The existing event clip worker waits for the post-event segment window, assembles the bounded MP4, uploads it through `camera-recording-ingest`, and deletes the queue item only after acknowledgement.
6. The ingest function and migration `0012_event_clip_evidence.sql` link the clip to the same activity after owner/location/camera validation.

## Deploy

- Deploy `camera-event-poll` and `camera-recording-ingest`.
- Set `CAMERA_GATEWAY_TOKENS_JSON` to a JSON map of gateway IDs to unique high-entropy tokens (or the legacy shared token only for a single gateway).
- Ensure `gateway_id` is provisioned on each camera and `activity_records.camera_id` is populated by the trusted AI activity producer.
- Configure `event_cursor_file` on persistent local storage. Keep the gateway config, secret store, cursor, and event queue private to the gateway service account.
- Keep `event_pre_seconds` and `event_post_seconds` within 0–120. The event clip is capped by the ingest endpoint at five minutes.

The first poll starts from the latest 48-hour activity window and paginates in batches of 100. The cursor advances only after all returned rows have been durably spooled. Repeated polling is idempotent because queue filenames are activity UUIDs.

## Important boundary

This does not create AI activity rows by itself. It automatically consumes activity rows once the trusted AI/backend producer has created them. The existing on-device MovementEngine currently produces local movement events; it does not yet submit a camera-bound trusted activity to Supabase. A real integration must supply a real configured camera UUID and must not promote an unverified pickup into a confirmed sale. The gateway token is not an AI producer credential and must not be embedded in iOS.

## Validation

Gateway tests cover poll success, durable queue creation, cursor persistence, and failure without cursor advancement. They mock the HTTP response and do not prove a deployed Edge Function, live Supabase data, FFmpeg/NVR timing, or a physical camera installation.
