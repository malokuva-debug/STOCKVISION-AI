# STOCKVISION GO backend (Supabase)

## Deploy

```bash
supabase login
supabase link --project-ref <your-project-ref>
supabase db push                                   # applies all migrations, including strict retention / sales privacy

supabase secrets set PIN_PEPPER="$(openssl rand -base64 48)"
supabase secrets set SUPABASE_JWT_SECRET="<Project Settings > API > JWT secret (legacy HS256)>"
supabase functions deploy employee-pin-login recording-url retention-sweeper
```

`employee-pin-login` signs employee tokens with the project's HS256 JWT secret. If your project only uses the newer asymmetric
signing keys, employee tokens will not be accepted by the API until the legacy secret is enabled; check this first.

## Schedule the 48-hour retention sweeper (every 5 minutes)

Enable `pg_cron` and `pg_net`, then run in the SQL editor (replace the placeholders; store the key in Vault, not in plain text):

```sql
select cron.schedule('recording-retention', '*/5 * * * *', $$
  select net.http_post(
    url := 'https://<project-ref>.supabase.co/functions/v1/retention-sweeper',
    headers := jsonb_build_object('Authorization', 'Bearer <service-role-key>'),
    body := '{}'::jsonb);
$$);
```

Every recording expires exactly 48 hours after the server assigns `created_at`. This is a hard maximum: there is no preservation or venue override. The database rejects attempts to change the expiry clock or mark a recording preserved. The sweeper physically removes expired objects on its next run (normally within 5 minutes); signed playback URLs are refused as soon as the 48-hour deadline passes, and a URL minted near expiry is capped to the remaining lifetime so it cannot outlive the recording deadline.

## Tests

```bash
cd engine && npm test                                           # engine + PIN logic (Node 22)
supabase start --workdir backend                                # local stack
psql "postgresql://postgres:postgres@127.0.0.1:54322/postgres" -v ON_ERROR_STOP=1 -f backend/supabase/tests/isolation.sql
```

GitHub Actions runs both on every push (`.github/workflows/backend-tests.yml`). The SQL test tries to read, write and forge across tenants
and checks the ledger rules, the 14-location limit, derived stock, and the 48-hour default.

## Platform operator and sales privacy

Platform operators must be assigned the trusted Supabase Auth `app_metadata.platform_role = super_admin` claim by server-side administration. Never accept this claim from user-editable metadata. Such sessions have no owner tenant identity and therefore cannot read owner-scoped customer data. Sales RLS is owner-only; employees can submit a sale only through the explicit `sales.confirm` insert workflow and cannot select sales rows, even when they have `inventory.view`. Never use the service-role key in the mobile client or expose service-role query results to platform operators.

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
