# STOCKVISION GO: architecture, status and decisions

This document is the Phase 1 (inspection) and Phase 2 (architecture) deliverable, plus an honest status table.
Update the table whenever something changes. A feature is "tested" only when a test that really runs covers it.

## 1. Status

| Area | State | How it is verified |
|---|---|---|
| Tracking, zone and movement engine (TypeScript reference) | Done | `engine/` unit tests, 17 scenarios + rules (Node, CI job `engine`) |
| Same engine in Swift | Written, **not compiled by the author** | `MovementEngineTests` replays the same `engine/test/scenarios.json`; run it in CI / Xcode |
| Sale matching, alert rules (grace period, restricted zones, "returned cancels removal") | Done in TS and Swift | TS tests; Swift tests for matching |
| PIN hashing (PBKDF2-SHA256), keyed lookup, lockout policy | Done | 7 Node tests |
| Multi-tenant schema, RLS, ledger rules, derived stock, audit log, 48 h retention fields | Written, **not run by the author** | `backend/supabase/tests/isolation.sql` against a real Supabase stack (CI job `database`) |
| Edge Functions: `employee-pin-login`, `recording-url`, `retention-sweeper` | Written, **not deployed or run** | needs a Supabase project (see `backend/README.md`) |
| Live AI camera (iOS): frame capture, detection, tracking, zone overlay, movement feed, local event queue | Written, **not compiled or run on a device** | must be tested on a real iPhone |
| Reference-photo recognition on live frames | Written, uncalibrated | similarity only, see section 5 |
| Owner dashboard, location switcher, PIN login screens, alerts UI, reports | **Not started** | |
| Backend sync of camera events, push notifications | **Not started** | |
| RTSP / ONVIF camera gateway, event recording, secure playback | **Not started** (schema, retention and signed-URL function exist) | |
| Visual zone drawing | Counter rectangle only (drag corners) | polygon editor and per-camera zones not built |
| Trained product model | **None exists.** Needs your labelled photos | `ml-training/` pipeline exists |

## 2. What the existing ZIP contained (Phase 1)

- iOS app (SwiftUI): encrypted local SQLite (SQLCipher-style key store), products with variants and reference photos,
  inventory with "confirm before stock changes", Supabase auth + realtime sync, a still-photo scan flow.
- Android app (Kotlin, Compose, Room, ML Kit, TFLite): similar domain model, no login.
- `ml-training/`: dataset validation, group-aware split and YOLO training/export scripts. No data, no trained model.
- GitHub Actions workflow that builds an unsigned IPA and optionally exports a generic YOLO detector.
- Supabase schema for a single "venue" model (not owner / location / employee).

**Reused:** the catalogue and reference-photo model, the "a person confirms" rule, the feature-print matcher, sync, the build.
**Replaced:** the single-venue tenancy (now owner -> up to 14 locations -> employees), the one-shot scan screen as the main
experience (now a live pipeline), the brass theme (now the graphite/lime palette).
**Unsafe or broken, fixed this round:** shutter crash after Retake, analysis on the main thread, detector reloaded per photo.
**Still open:** the old Supabase schema is not migrated; `0001_stockvision_go_foundation.sql` is a clean new schema.

## 3. Architecture

```
iPhone (native, SwiftUI)                     Supabase                         Services (independently deployable)
 AI camera: AVCapture -> detector ->          Auth (owners)                    AI vision service   (future: server-side
 reference-photo similarity -> tracker ->     Postgres + RLS (tenant isolation)  embeddings / heavier models)
 zone + movement engine -> event queue --->   Edge Functions:                  Camera gateway      (future: RTSP/ONVIF,
 (offline-safe, idempotent ids)                 employee-pin-login                 frame extraction, event clips,
 Dashboard / Inventory / Alerts (to build)      recording-url (60 s signed URL)    health checks; holds camera credentials)
                                                retention-sweeper (48 h)
                                              Storage (private buckets)
```

Why this split: phones cannot process 14 sites of RTSP streams, and camera passwords must never reach a phone. The phone
runs the on-device camera; fixed cameras go through a gateway that pushes events and clips to the same tables.

## 4. Tenancy and security model (enforced in Postgres, not in the app)

- **Owner** = Supabase Auth user; sees rows with `owner_id = auth.uid()`.
- **Employee** = JWT minted by `employee-pin-login` after a server-side PIN check. Claims: `app_role=employee`, `owner_id`,
  `location_id`, optional `employee_id`, `permissions[]`. RLS limits it to one location and to its permissions.
- Composite foreign keys `(location_id, owner_id)`, `(product_id, owner_id)`, ... make it impossible to attach a row to another
  owner's location or product, even with a valid ID.
- PIN hashes, PIN attempts, stock levels and the audit log have **no client write path**. The audit log and the ledger are append-only
  (triggers). `log_audit()` takes the actor from the JWT, never from the caller.
- PINs: PBKDF2-SHA256 (600k iterations), constant-time compare, per-device lockout (5 failures: 1 min, 8: 15 min, 10: 1 h, 15: 24 h) and a
  per-location ceiling across all devices. A keyed HMAC lookup gives "one PIN per employee per location" without storing the PIN.
  Four-digit PINs remain weak by nature: lockouts are the real protection.
- Recordings bucket has no client policy. Playback = owner check under RLS, then a 60-second signed URL, audited.
- Max 14 locations per owner (trigger, race-safe). The "at least 5" in the brief is a business rule, not enforced.

## 5. Events, stock, and what "AI" means here

- The engine emits only: `placed`, `picked_up`, `moved`, `returned`, `removed_unverified`, `unknown_product`.
  **It never emits a sale.** A vanishing product is `picked_up` (left the zone visibly) or `removed_unverified` (vanished in place after a
  4 s occlusion grace, which absorbs hands and re-detections).
- Products already in view at start are the **baseline**, not placements (no phantom stock on app start).
- Stock is **derived from the ledger**: `confirmed_qty` only from confirmed deliveries, adjustments, sales and waste;
  `pending_removal_qty` from unexplained removals; `estimated_qty = confirmed - pending`. A `sold` row must be confirmed and carry a POS
  transaction or a person (database constraint). `resolve_removal()` is the single audited path from a camera event to a sale.
- Recognition: detector (COCO "bottle / cup / glass ...", generic, bundled by CI) + **visual similarity** against the owner's reference
  photos (Apple feature prints). It is **not trained** and **not calibrated**: the live engine marks results "estimated" only at >= 0.95
  and otherwise "needs confirmation". A trained SKU model is a later, separate step (`ml-training/`).
- If the detector is not bundled, live detection is **off** and the screen says so. No fake detections, no fake streams.

## 6. Decisions

1. Engine written once in TypeScript with shared JSON scenarios, then ported to Swift: the environment could run Node but not Xcode.
2. Camera movement logic on the device (works offline); server-side vision is an extension, not a dependency.
3. Event ids are client-generated UUIDs: retries are idempotent, nothing is lost or duplicated.
4. Embeddings stored as `real[]` + `embedding_model`: models can be swapped without a schema change.
5. Employee sessions are JWTs signed with the project secret so the same RLS policies serve owners and employees.
6. Recordings expire exactly 48 h after server-assigned creation time; no override or preservation path exists, and the sweeper permanently removes expired Storage objects
   and every preservation is audited with a reason.

## 7. Configuration still needed

Supabase project; secrets `PIN_PEPPER` and `SUPABASE_JWT_SECRET`; scheduled retention sweeper; Apple Push (APNs) key for notifications;
for fixed cameras a gateway host on the same network; a POS API if you want automatic sale matching; labelled photos to train a SKU model.

## 8. Next phases (in order)

1. Run the CI jobs, fix whatever the Swift build / SQL tests report.
2. Backend sync: upload the local event queue, create alerts from `removalsNeedingAlert`, owner/employee login screens.
3. Owner dashboard and the 8-tab navigation; locations, products per location, stock deliveries and adjustments.
4. Alerts + push; event snapshots.
5. Camera gateway + recording + playback.
6. Hardening on real hardware.
