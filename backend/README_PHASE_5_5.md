# Phase 5.5 — iOS worker invitation management

Added an owner-facing SwiftUI screen from Settings > Team > Workers & JOIN CODE.
It loads the caller's venues and unrevoked/unexpired invitations through the authenticated PostgREST client; creates invitations through `join-code-create`; displays the plaintext code only once in transient view state; supports iOS Share Sheet and copy; and revokes invitations through `join-code-revoke`.

Before production: deploy migrations through 0005 and all three JOIN CODE Edge Functions. Confirm `join_codes` owner SELECT policy is active. Public redemption rate limiting remains a deployment requirement. Worker member removal/session revocation and a post-redemption membership roster are not included because the current schema/API does not yet expose a safe management contract for them. This UI does not claim to manage active workers or change permissions on existing memberships.
