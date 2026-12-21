# Phase 5.6 — Worker membership administration and revocable sessions

## Included
- `0006_worker_sessions_and_management.sql` adds server-side employee session records.
- Every employee JWT now carries a random `session_id`; `public.is_employee_session()` validates that record on each RLS authorization path. Revoking a session therefore invalidates the JWT for subsequent database requests, even before its eight-hour JWT expiry.
- `owner_list_workers()` returns safe membership fields only (never PIN hashes/lookups).
- `owner_set_worker_active()` disables/removes a worker and revokes all their sessions.
- `owner_update_worker_permissions()` restricts grants to the venue allow-list, revokes existing sessions so new permissions take effect at next login, and audits the change.

## Deployment
1. Apply migrations `0001` through `0006` in order in a staging Supabase project.
2. Deploy the updated `employee-pin-login` Edge Function.
3. Test owner RPCs with two distinct owner accounts and employee JWTs.
4. Verify an employee token fails RLS immediately after `owner_set_worker_active(..., false)`.
5. Re-enable a worker only after verifying their PIN remains valid and permissions are correct.

## Important compatibility note
Existing employee JWTs minted before Phase 5.6 have no `session_id` and will stop authorizing after migration. This is intentional fail-closed behavior; employees must sign in again after deployment.

## Not claimed as complete
The iOS worker directory/editor screens and multi-venue employee identity consolidation are not included in this increment. The current schema models an employee row per venue; a future schema migration is required to unify one person across multiple venues without duplicating PIN identities.
