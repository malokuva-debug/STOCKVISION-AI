# Phase 5.15 — Private recording delivery

This phase adds the missing gateway-to-cloud recording path. The gateway uploads only closed MPEG-TS segments to `camera-recording-ingest`; the Edge Function authenticates the gateway, checks the camera-to-gateway assignment, writes to the private `event-recordings` bucket, and creates a `recordings` row. Segment IDs are deterministic from camera, filename, and content, so retries are idempotent. The gateway deletes its local segment only after an explicit successful response; network errors retain the file for retry.

## Apply migrations

Use the configured backend Supabase project directory. Migrations `0007` and `0008` were copied into `backend/supabase/migrations` so the configured migration tree is sequential through `0011`. Review the target project and its migration history before applying; do not blindly re-run migrations on a project with manually applied or divergent schema.

```sh
cd backend
supabase db push
```

## Edge Function secrets and deploy

Set `SUPABASE_URL` and `SUPABASE_SERVICE_ROLE_KEY` as normal Supabase Edge Function secrets. Prefer a distinct token per gateway using `CAMERA_GATEWAY_TOKENS_JSON`, a JSON object keyed by gateway ID, for example:

```json
{"venue-gateway-01":"replace-with-a-long-random-secret"}
```

The older `CAMERA_GATEWAY_SHARED_TOKEN` remains a compatibility fallback; migrate to per-gateway tokens before production. Deploy both `camera-gateway-heartbeat` and `camera-recording-ingest` after setting secrets. The ingest function has JWT verification disabled because it authenticates using the gateway-specific header token and verifies the camera assignment server-side.

## Gateway

Set `STOCKVISION_GATEWAY_TOKEN` in a root-owned environment file or secret manager. It must match the token for the configured `gateway_id` in `CAMERA_GATEWAY_TOKENS_JSON`. Keep the gateway config and camera secret store private (`chmod 600`). The agent uploads only segments older than the configured segment duration plus a stability delay, and retains them locally if the upload fails.

## Activity linking and playback

Migration `0011` adds `camera_id` to `activity_records` and links an activity to a recording when the event timestamp falls inside the recording interval for the same camera, location, and owner. Existing activity producers must populate `camera_id` for this automatic association to work. Playback continues through `recording-url`, which checks caller RLS and mints a short-lived signed URL. The existing `retention-sweeper` removes expired private objects; the recordings expiry trigger applies the venue retention setting (48 hours by default, within the existing 1–168 hour bounds). Schedule the sweeper every five minutes.

## Boundaries / not yet verified

- No real camera/NVR stream or live Supabase project was available here; deploy and hardware acceptance tests remain required.
- Segment boundaries and timestamps are inferred from the local file modification time and configured segment duration; validate timestamp alignment on each camera/NVR.
- This phase stores continuous segments. It does not yet produce a tightly trimmed pre/post-event clip; activity playback may point to the segment containing the event.
- Existing activity producers must write `camera_id`; the schema supports it, but all producer integrations are not wired in this phase.
- Local segments are removed only after cloud acknowledgement. Disk quota/oldest-file alerting is still an operational requirement.
