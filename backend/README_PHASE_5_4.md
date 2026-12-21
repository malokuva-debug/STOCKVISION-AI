# Phase 5.4 — Worker permissions and JOIN CODE Edge Functions

## Implemented in source

- Employee PIN sessions now use the intersection of the venue's owner-controlled `employee_permissions` allow-list and the employee's `extra_permissions` grants. A worker cannot grant themselves permissions by editing client data.
- `join-code-create`: authenticated owner-only creation, verifies every selected venue belongs to the caller, caps expiry at 90 days and uses at 100, generates a high-entropy one-time-displayed code, stores only SHA-256.
- `join-code-revoke`: authenticated owner-only revocation scoped to the caller's owner ID.
- `join-code-redeem`: public invitation redemption, validates worker PIN format, derives PBKDF2 hashes and per-venue HMAC lookups, and calls the service-role-only atomic redemption RPC.
- Audit events are written for create, revoke and redemption.

## Required deployment

Apply migrations in order through `0005_worker_permission_intersection.sql`, then deploy the three Edge Functions. Configure `SUPABASE_URL`, `SUPABASE_ANON_KEY`, `SUPABASE_SERVICE_ROLE_KEY`, `SUPABASE_JWT_SECRET` (for the existing employee PIN login) and `PIN_PEPPER` (32+ random bytes). Never put service-role credentials or `PIN_PEPPER` in the iOS app.

## Important limitations before production

- No live Supabase deployment or end-to-end staging test was possible in this source-only update.
- Redemption needs an edge/API gateway rate limit (IP + normalized code hash) before public production exposure. The atomic RPC enforces expiry, revocation and max uses, but it is not a substitute for network-level rate limiting.
- The current venue-scoped JWT means a business-wide invite creates one employee membership per selected venue. A worker signs in separately to each venue using the same PIN.
- Worker management UI, membership removal/session revocation, and granular permission editor are not included in this increment.
- Employee session tokens already issued before deployment remain valid until expiry (8 hours); revoke active sessions or wait for expiry when rolling out the changed permission calculation.
