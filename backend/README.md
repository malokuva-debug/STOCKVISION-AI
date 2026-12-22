# STOCKVISION GO backend (Supabase)

## Deploy

Everything goes through one button: **GitHub > Actions > Deploy to Supabase > Run workflow** (`backend/deploy/deploy.sh`).

Repository secrets it reads:

| Secret | Needed | Where it comes from |
|---|---|---|
| `SUPABASE_ACCESS_TOKEN` | yes | supabase.com > Account > Access Tokens |
| `EMPLOYEE_JWT_SECRET` | only for worker PIN sign-in | Supabase > Project Settings > JWT Keys > Legacy JWT secret |

What it does: installs `supabase/schema.sql` **only when the database has no `locations` table** (that file drops tables), applies the
migrations that are not applied yet (recorded in `deploy.applied`), creates `PIN_PEPPER` once, deploys all Edge Functions, and schedules
the 48-hour cleanup every 5 minutes. Running it again is safe.

A complete database is `supabase/schema.sql` **plus** `backend/supabase/migrations/0002` onwards. `0001` is the older base without
product variants; the iOS app cannot sync with it.

## Tests

`PGHOST=... PGUSER=postgres backend/supabase/tests/run.sh` runs the role, rule, retention and isolation tests on plain PostgreSQL 15+
against both bases. CI runs them on every push, together with a Deno type-check and a real Supabase start.

## Activity rules (`ingest_camera_event`, migration 0014)

| Result | When |
|---|---|
| Confirmed sale (green) | placed, **full**, item found in the owner's catalogue, confidence >= 0.90, stable >= 3 s, once per tracked object |
| Suspicious (yellow) | an item vanished in view; a full order left with no sale; a detection that needs review |
| Action required (red) | the same behaviour on the same camera more than three times within 24 h. Later ones attach to the open red |
| nothing | normal movement, outside the recognition hours, or recognition switched off |

The phone scanner cannot tell whether an order is complete, so it never creates a sale. Automatic sales need a camera pipeline that
sends `fillState` and a stable `trackKey`.

## Creating owners, locations and PINs

Owners sign up through Supabase Auth and get an `owners` row. Locations are inserted by the owner (RLS applies).
PIN hashes are written only with the service role: hash with `hashPin()` from `functions/_shared/pin.ts` and store it in
`location_pins.pin_hash` (shared PIN) or `employees.pin_hash` + `employees.pin_lookup` (personal PIN). A management Edge Function
for this is the next backend task.

## Monitoring activity workflow (migration 0003)

Apply with `supabase db push`. Trusted AI/gateway ingestion calls `ingest_monitoring_activity` using the service role only. The stable `pattern_key` must identify one behavior pattern (not merely a venue-wide count); escalation is scoped to owner + location + camera + pattern and the rolling 48-hour window. The fourth matching suspicious occurrence is classified as `action_required` and links up to three preceding occurrences.

Authenticated owners can read their own venue activity. Employee sessions require one of `activities.view`, `inventory.view`, or `camera.view` to read the assigned venue; acknowledge and resolve separately require `activities.acknowledge` and `activities.resolve`. Review actions go through `review_monitoring_activity`, and resolutions require a human-entered note. Direct client writes are revoked. The service-role job should call `prune_expired_monitoring_activities()` on a schedule; RLS also hides metadata older than 48 hours immediately.

This migration creates operational activity metadata only. It does not create a sale, prove a sale, generate video evidence, or connect an AI model. `confirmed_sale` ingestion must only occur after the trusted recognition/POS business rules have independently verified the sale.


## Phase 5.12 — private activity evidence playback

Migration `0009_activity_recording_playback.sql` adds the optional `activity_records.evidence_recording_id` link. It does not create recordings or connect a DVR by itself. The private `event-recordings` bucket must already exist from migration 0001 and must remain non-public with no client Storage read policy.

The iOS activity detail requests `POST /functions/v1/recording-url` with `{ "activityId": "<activity-uuid>" }`. The Edge Function first reads the activity under the caller JWT, then reads the linked recording under RLS. Employee playback requires `activities.view`, the same assigned `location_id`, and a live `employee_sessions` row; a revoked or expired employee session therefore cannot mint a new playback URL. Owners remain limited to their own activity/recording rows. The returned signed URL is capped at 60 seconds and never exceeds the recording's remaining 48-hour lifetime. Each successful mint is audited.

Deploy after applying migrations:

```bash
supabase db push
supabase functions deploy recording-url
```

The camera/DVR ingestion gateway, RTSP/ONVIF connection management, recording segment creation, and automatic activity-to-recording linking are still separate implementation work. Until those services write a valid `recordings` row and set `activity_records.evidence_recording_id`, the app correctly displays that evidence is not linked.
