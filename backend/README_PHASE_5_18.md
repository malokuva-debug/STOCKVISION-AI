# Phase 5.18 — on-device AI activity ingestion

This increment connects movement events emitted by the existing iOS `MovementEngine` to the trusted Supabase activity feed.

## Flow

1. The iOS camera pipeline emits a `MovementEvent`.
2. `EventOutbox` persists it locally and captures the selected registered phone-camera ID when available.
3. `BackendAPI` sends unsynced events to `camera-activity-ingest` with the signed-in owner's access token.
4. The Edge Function validates the user with GoTrue, looks up the camera using the service role, and derives `owner_id`, `location_id`, and camera name from that row. Client-supplied owner IDs are never accepted.
5. The function inserts an idempotent `activity_records` row. The existing camera event poller can then dispatch the activity to the assigned venue gateway.
6. The local outbox marks an event synced only after a successful response; failed events remain queued.

## Classification boundary

- `picked_up`, `removed_unverified`, and `unknown_product` become `action_required`.
- `placed`, `moved`, and `returned` become `suspicious` pending human/POS verification.
- No visual movement event is ever labeled `confirmed_sale`. A sale must come from a trusted POS reconciliation path.

## Deployment

1. Review and apply `backend/supabase/migrations/0013_on_device_activity_ingest.sql` after migrations 0001–0012.
2. Deploy `camera-activity-ingest` with the project's standard `SUPABASE_URL`, `SUPABASE_ANON_KEY`, and `SUPABASE_SERVICE_ROLE_KEY` environment.
3. Keep `verify_jwt = false` for this function because it performs explicit `auth.getUser()` validation itself. Do not remove the bearer-token validation.
4. Ensure each venue has an active `kind='phone'` camera row for this device-camera workflow. The iOS UI lists only phone cameras visible to the signed-in owner for the active location.
5. Build and test on an iOS device, then verify owner isolation, duplicate retry behavior, offline queue recovery, and gateway event polling.

## Important limitations

- This sync applies to the on-device iPhone camera, not the RTSP/ONVIF gateway stream. Gateway-originated events should continue to be created by trusted gateway/backend services.
- The app does not automatically create camera registration rows in this phase. If no phone camera is registered, events remain local and the UI explains why.
- Event classification is deliberately conservative; this is not proof of theft or a completed sale.
- This source increment has not been deployed to a live Supabase project or built with Xcode in this environment.
