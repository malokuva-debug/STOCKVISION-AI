# Phase 5.3 — JOIN CODE foundation

Migration `0004_join_codes.sql` adds owner-scoped, expiring and revocable invitation records. It stores only a SHA-256 code hash, selected venue IDs, permission claims, expiry and use limits. Redemption is atomic and service-role-only; each selected venue receives a separate employee membership because the current employee JWT/session model is venue-scoped.

## Important integration boundary

This phase adds the database contract, RLS visibility, audit records and atomic redemption RPC. It does **not** yet ship the customer-facing create/revoke/redeem Edge Functions or the iOS invitation UI. Do not expose `redeem_join_code` to a mobile client. A trusted Edge Function must:

1. For creation/revocation, validate the caller JWT, reject employee/platform-admin sessions, and verify every `location_id` belongs to `auth.uid()`.
2. Generate at least 128 bits of cryptographically random code entropy, display the raw code once, store only `SHA-256(code)` in `join_codes`, and validate `expires_at`/`max_uses`.
3. For redemption, normalize and hash the submitted code, validate a worker PIN (4–8 digits, non-sequential/non-repeating), derive salted PBKDF2 hashes and per-location HMAC lookups using `PIN_PEPPER`, then call `redeem_join_code` with the service role.
4. Rate-limit redemption by IP/device and code hash. Never log raw codes or PINs.

## Current limitation: permission inheritance

The existing PIN-login implementation merges venue-wide `locations.employee_permissions` with per-employee `extra_permissions`. That is additive, not a deny/allow intersection. Until a follow-up migration changes this to an explicit effective-permissions model, invitation permissions must not be treated as a reliable restriction mechanism. The Edge Function/UI must not claim granular per-worker restriction is fully enforced yet.

Business-wide invitations create one employee record per selected venue, preserving the current venue-specific JWT design. The owner must explicitly select the venues; there is no implicit access to all current or future venues.

## Apply and validate

```bash
supabase db push
```

Then verify in a staging project that authenticated owners can list only their own invitations/redemptions, employees cannot read them, and direct client execution of `redeem_join_code` is denied. The migration has not been deployed to a customer Supabase project as part of this source update.
