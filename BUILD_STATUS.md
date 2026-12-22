# BUILD_STATUS

## Phase 1 — native foundation
- [x] Android Kotlin/Jetpack Compose project foundation
- [x] iOS SwiftUI source foundation
- [x] Shared product / variant / inventory data model specification
- [x] SQLCipher integration points (Android dependency + Room SupportFactory; iOS GRDB SQLCipher configuration)
- [x] OS-protected database-key storage patterns
- [ ] Compile Android in Android Studio
- [ ] Compile iOS in Xcode with GRDB built against SQLCipher
- [ ] Verify encrypted database with wrong-key test on devices
- [ ] Complete authentication, Argon2id password hashing and role enforcement
- [ ] Backup/restore and security tests

## Phase 2 — product catalogue and visual references
- [x] Starter categories
- [x] Product and variant models
- [x] Reference image metadata model with SHA-256 digest
- [x] Product creation and listing on both platforms
- [x] Product editing and soft-archive workflows on both platforms
- [x] Variant creation and listing on both platforms
- [x] Android private app-files reference-image storage, MIME/size/dimension validation and SHA-256 metadata
- [x] iOS private reference-image storage with image validation, complete file protection and SHA-256 metadata
- [x] Attach reference photos to a product variant on both platforms
- [x] Add reference-photo preview and delete workflows; replace-photo UI remains outstanding
- [x] Add explicit image re-hash verification and orphan-file cleanup helpers
- [x] Enforce unique product barcode values at database level; barcode scan/entry UI remains outstanding
- [x] Add variant edit/archive database operations; UI controls remain outstanding
- [ ] Add UI and database automated tests

## Phase 2 completion increment
- Added Android and iOS image digest verification and orphan cleanup helpers.
- Added reference photo preview, integrity status and deletion UI on both platforms.
- Added unique product-barcode database indexes with schema migrations.
- Added variant edit/archive database operations; corresponding UI controls remain outstanding.
- See `documentation/PHASE_2_COMPLETION.md` for exact behavior and limitations.

## Phase 2 completion increment
- Added Android and iOS image digest verification and orphan cleanup helpers.
- Added reference photo preview, integrity status and deletion UI on both platforms.
- Added unique product-barcode database indexes with schema migrations.
- Added variant edit/archive database operations; corresponding UI controls remain outstanding.
- See `documentation/PHASE_2_COMPLETION.md` for exact behavior and limitations.

## Verification performed in this continuation
- Android manifest XML parsed successfully.
- Kotlin source delimiter sanity checks passed; Android compilation was not run because Gradle/Android SDK are not installed.
- Swift source syntax parsing passed with `swiftc -frontend -parse`; this is not an iOS type-check or Xcode build.
- ZIP archive integrity test passed.
- No physical-device tests, SQLCipher wrong-key test, or security certification has been performed.

**Release status: development source only. Not production-ready.** SQLCipher must be confirmed in the actual platform builds; the Android reference photos currently reside in app-private storage but are not independently encrypted. Do not treat the photo files as encrypted-at-rest until file encryption is implemented and tested.

## Phase 3 — camera counting / on-device vision foundation (in progress)
- [x] Android + iOS normalized detection contracts and bounding-box validation
- [x] Catalog variant matching fields and confidence-gated proposal builder
- [x] Explicit pending / accepted / corrected / rejected review states
- [x] Android inventory confirmation service blocks pending/rejected proposals
- [x] iOS inventory confirmation transaction blocks pending/rejected proposals
- [x] Atomic inventory quantity + stock movement audit writes on both platforms
- [x] Android vision-domain JUnit test source and iOS XCTest source
- [x] Phase 3 model integration, privacy, camera UX, dataset and acceptance documentation
- [x] Camera permission, preview and still-capture UI integrated on Android
- [x] Camera permission, preview and still-capture UI integrated on iOS
- [ ] Select, license, train and bundle a real SKU-specific detector model
- [x] Model manifest/hash verification and safe model loading (signature verification remains outstanding)
- [x] Detection overlay, unknown-SKU review, and duplicate/overlap handling
- [ ] Persist model version and capture-session ID in inventory movement audit
- [ ] Location selection and idempotent stock-confirmation keys
- [ ] Run full Android Gradle/JUnit and iOS Xcode/XCTest builds

### Phase 3 verification performed in this continuation
- Kotlin detection/review domain compiled with `kotlinc`; standalone smoke tests passed.
- Swift sources and XCTest source passed `swiftc -frontend -parse` syntax parsing; this is not type-checking or an Xcode build.
- Android app/Room integration and iOS GRDB integration were not compiled because Android Gradle/SDK and Xcode project/build environment are unavailable here.
- No camera hardware, on-device model, dataset accuracy, offline network capture, or end-to-end inventory adjustment test has been performed.

**Phase 3 status: domain foundation only. No working AI detector or camera-counting screen is claimed.**


## Phase 3.1 — native camera capture (source increment)
- [x] Android CameraX preview and still-capture screen source
- [x] Android runtime camera permission requested only on Count Stock entry
- [x] Android temporary capture review and cleanup on retake/finish/composable disposal
- [x] iOS AVFoundation preview and still-capture screen source
- [x] iOS runtime camera permission requested only on Count Stock entry
- [x] iOS in-memory capture review; no inventory mutation
- [x] Camera privacy and manual acceptance documentation
- [ ] Add iOS `NSCameraUsageDescription` to the Xcode target Info.plist and include CameraCountView.swift in target membership
- [ ] Build Android app with Gradle/Android SDK and run on physical device
- [ ] Build iOS app with Xcode and run on physical device
- [ ] Implement stale Android cache cleanup after process termination
- [ ] Integrate real SKU-specific on-device detector and visual review overlay

### Phase 3.1 verification
- Android/iOS platform builds were not run: this environment has no Gradle wrapper/Android SDK or Xcode project/build environment.
- No camera hardware test was run. Camera integration is source-level only.
- This increment captures still images only; it does not perform AI recognition or change stock.

**Phase 3 remains incomplete and is not production-ready.**

## Phase 3.2 — on-device generic region detection (source increment)
- [x] Add bundled ML Kit object-detection dependency for Android (generic pretrained object model)
- [x] Add Android single-image multi-object region detector with normalized boxes
- [x] Add Apple Vision rectangle-region detector on iOS
- [x] Run detection after still capture on both camera review screens
- [x] Add same-label/high-overlap suppression (IoU 0.65)
- [x] Keep all generic regions unmatched to catalog SKUs; no stock mutation path added
- [ ] Add product-specific labeled dataset and train/evaluate SKU detector
- [ ] Export, sign, hash-verify and bundle product-specific TFLite/Core ML models
- [ ] Implement reference-image embedding or classifier matching and unknown-SKU review
- [ ] Add visible bounding-box overlays and physical-device performance tests
- [ ] Complete Android Gradle build and iOS Xcode build on supported developer machines

### Phase 3.2 verification
- Kotlin pure domain source compiled with kotlinc; platform detector source depends on ML Kit/Android SDK and was not compiled here.
- Swift source passed syntax parsing only; Vision API type-checking requires an iOS SDK/Xcode build and was not performed here.
- No accuracy claims: current models identify generic objects/rectangular regions, not exact drink SKUs. They are not allowed to change stock.

**Status: generic on-device region proposals implemented in source; product-specific AI remains outstanding.**

## Phase 3.3 — SKU model contract and verification gate (source increment)
- [x] Add Android/iOS SKU model manifest contracts and structural validation
- [x] Add SHA-256 artifact integrity helpers on Android and iOS
- [x] Add explicit model-label -> active catalog-variant mapping gate
- [x] Keep unmapped, inactive, low-confidence, and ambiguous outputs as unknown
- [x] Add example manifest template and dataset/training activation requirements
- [x] Add Android unit-test source for manifest, gate, and hash behavior
- [ ] Supply and license actual SKU-specific model weights (none are bundled)
- [x] Implement Android TFLite and iOS Core ML model runner source adapters (platform builds remain outstanding)
- [ ] Generate manifest from exported model metadata and enforce verified artifact loading
- [ ] Collect labeled shop imagery and evaluate per-SKU precision/recall/count error

### Phase 3.3 verification
- Manifest validation, hash verification, label mapping and ambiguity handling are source-level implementations.
- No trained SKU model, model weights, model runner, or reference-image embedding model is included.
- Android app Gradle/JUnit execution and iOS Xcode/XCTest execution remain unverified in this environment.

**Status: model contract and safe recognition gate only; no product-specific AI recognition is claimed.**

## Phase 3.4 — native model runner adapters and detection overlays (source increment)
- [x] Add TensorFlow Lite runtime dependency and Android float32 NHWC object-detector adapter
- [x] Validate model input/output tensor shapes and reject unsupported quantized/alternate tensor contracts
- [x] Load Android model from app assets, copy into private no-backup storage, verify SHA-256 before interpreter creation
- [x] Serialize inference and execute it away from the Android main thread
- [x] Add iOS Core ML + Vision object-detector adapter for Vision-compatible `.mlmodel` artifacts
- [x] Verify iOS model artifact SHA-256 before compilation/loading
- [x] Add normalized bounding-box overlays to Android and iOS camera review screens
- [x] Add platform-specific model packaging and tensor-contract documentation
- [ ] Bundle actual coffee-shop SKU model weights and replace example manifests with valid catalog IDs and hashes
- [x] Connect active catalog variants, verified reference metadata, and optional SKU detector invocation into both camera-screen flows
- [x] Surface unknown-SKU reasons and add manual product assignment in the camera review UI
- [ ] Build Android with Gradle/SDK, run TFLite on device, build iOS with Xcode, and run Core ML on device
- [ ] Measure accuracy, latency, memory and battery using held-out real shop images

### Phase 3.4 verification
- Source-level implementation only. This environment does not contain Android SDK/Gradle build tooling or Xcode/iOS SDK, so platform compilation and model execution were not performed.
- Kotlin domain/manifest tests and Swift syntax parsing are run where toolchains permit; they do not validate Android or Apple framework API linkage.
- No `.tflite` or `.mlmodel` weights are bundled. The current camera screens still execute generic region proposals; box overlays are visual proposals, not SKU identification.
- TFLite adapter currently supports only float32 NHWC RGB input `[1,H,W,3]` normalized to `[0,1]`, with output tensors `[1,N,4]` normalized `xyxy` boxes and `[1,N,C]` class probabilities. A model with another signature must use a separate decoder.
- Core ML adapter requires a Vision-compatible object detector that emits `VNRecognizedObjectObservation` results.

**Status: adapters are now invoked by the camera flows when a valid model bundle is present; no trained SKU model weights are included, so current default behavior remains generic region proposals plus manual operator review. Device validation is outstanding.**


## Phase 3.5 — Catalogue-connected operator review

Implemented Android and iOS live-catalogue loading, SHA-256 verification of reference photos, SKU-model invocation when valid model assets are bundled, honest generic-region fallback when no SKU model is available, manual variant assignment for unknown detections, editable count quantities, and per-variant operator confirmation. Stock updates remain behind explicit confirmation and require an existing opening-stock record. Reference photos are catalog/training evidence and are not dynamically used as a few-shot classifier; a trained SKU model is still required. See `documentation/phase3/PHASE_3_5_CATALOG_REVIEW.md`.

Verification: Kotlin pure-domain compilation passed; Swift syntax parsing passed. Full Android Gradle build, iOS Xcode build, device tests, and SKU model accuracy tests remain outstanding.

## Phase 3.6 — SKU dataset and training pipeline
- [x] Add YOLO annotation dataset layout and labeling guidance
- [x] Validate image/label pairs, class IDs, normalized bounding boxes and real catalog variant IDs
- [x] Enforce alphabetic class ordering to keep YOLO class IDs deterministic
- [x] Add capture-group-aware train/validation/test splitting to reduce near-duplicate leakage
- [x] Generate dataset YAML, class-map and split report
- [x] Add explicit-local-checkpoint training, test evaluation and export scaffold
- [x] Add SHA-256 model-manifest generation from actual exported artifact
- [x] Document model licensing, privacy, per-SKU evaluation and native tensor compatibility gates
- [ ] Collect and label real coffee-shop SKU images
- [ ] Obtain and record a compatible licensed pretrained checkpoint
- [ ] Train and evaluate model on held-out capture sessions
- [ ] Implement/verify an Ultralytics-export-compatible TFLite output decoder or export to the existing adapter contract
- [ ] Verify Core ML artifact emits Vision-compatible object observations
- [ ] Bundle signed model artifacts and test on Android/iOS devices

### Phase 3.6 verification
- Python pipeline unit tests and CLI syntax checks run in this increment; see release notes.
- No training, model export, model accuracy evaluation or native inference was performed because no labeled shop dataset, licensed checkpoint, or platform build environment is included.

**Status: dataset/training pipeline source delivered; no trained SKU model exists yet.**

## Phase 3.7 — Native output contract (source implemented; runtime verification pending)
- Added strict TFLite NMS output contract `[1,N,6]` decoder for xyxy pixel boxes, confidence and class index.
- Added manifest output-contract validation and disabled runner-up margin for NMS outputs that do not expose second-class scores.
- Core ML manifest now requires Vision object-detector contract; Vision observations remain the accepted runtime output.
- Training exports request NMS and manifests record platform-specific output contracts.
- No trained SKU weights, export, app build, device run or accuracy claim.


## Phase 3.8 — in-app product photo enrollment
- [x] Add native Android CameraX capture directly from each catalogue variant.
- [x] Add native iOS camera capture directly from each catalogue variant (photo-library fallback when camera is unavailable).
- [x] Persist captured images in app-private storage and register SHA-256 references against the selected variant.
- [x] Show per-variant learning-photo counts and a 3–5-example collection hint.
- [x] Keep existing photo import paths available.
- [x] Correct Android manifest parsing to honor explicit training `classOrder` and `outputContract`.
- [ ] Implement a genuine on-device few-shot embedding engine on Android and iOS.
- [ ] Calibrate per-SKU match thresholds with held-out real product photos and hard-negative products.
- [ ] Verify capture and storage on physical devices; complete Gradle/Xcode builds.

### Phase 3.8 verification and limitation
- Source changes add camera-based enrollment. Photos are stored as variant-linked examples; they do not update model weights.
- Existing TFLite/Core ML adapters still use fixed exported models. Their `references` inputs remain integrity/provenance evidence, not live visual-embedding matching.
- No Android Gradle build, Xcode build, physical camera test, few-shot recognition, or accuracy evaluation is claimed. See `documentation/phase3/PHASE_3_8_IN_APP_PRODUCT_ENROLLMENT.md`.

**Status: in-app product photo capture is implemented in source; dynamic SKU recognition from those photos is not yet implemented.**


## Phase 3.9 — few-shot visual matching (experimental source)
- [x] Add Android offline per-variant visual-example ranking over SHA-256-verified private reference images (spatial HSV descriptor).
- [x] Add iOS Vision feature-print similarity matcher for enrolled reference images.
- [x] Expose Android repository API to rank verified examples against a cropped candidate region.
- [x] Keep matching separate from inventory writes; human review remains mandatory.
- [ ] Connect live camera object-region crops to the matcher and display ranked SKU candidates in the review UI on both platforms.
- [ ] Calibrate thresholds using held-out shop photos and hard negatives; measure accuracy, latency, battery and false-positive rate.
- [ ] Complete Android Gradle / iOS Xcode builds and physical-device testing.

**Status: experimental few-shot similarity source added, not end-to-end live SKU recognition. Android uses a handcrafted colour descriptor (not a neural embedding); iOS uses Apple's general Vision feature-print descriptor. No product-specific model training or accuracy claim is made.** See `documentation/phase3/PHASE_3_9_FEW_SHOT_LEARNING.md`.


## Phase 4.0 — live camera-to-learned-candidate review (source implemented; device validation pending)
- [x] Android: crop each generic on-device object-region proposal from the captured shelf image and rank it against SHA-256-verified product reference photos.
- [x] Android: display up to three per-region learned-photo suggestions with descriptor similarity and an explicit operator action to use a suggestion.
- [x] iOS: crop each Vision generic-region proposal and rank it against verified catalogue reference photos using Vision feature prints.
- [x] iOS: display ranked candidates with feature-print distance and an explicit operator action to use a suggestion.
- [x] Keep learned candidates advisory only; selecting one is a manual review action and inventory changes still require the existing confirmation step.
- [ ] Validate crop coordinate/orientation behavior on physical Android/iOS devices.
- [ ] Calibrate matching with real shop images, hard negatives and held-out capture sessions; no similarity threshold is treated as calibrated confidence.
- [ ] Complete Android Gradle and iOS Xcode builds, then measure latency, memory, battery, top-1/top-3 accuracy and false-positive rate.

**Status: live camera region proposals are now connected to the per-product reference matchers in source on both platforms. This is experimental similarity-assisted review, not online neural-network training and not a validated autonomous SKU detector. No trained weights or accuracy claims are included.**


## UI navigation and dashboard increment — 2026-12-21

- [x] Replaced the previous Scan / Inventory / Products / Activity / Settings primary tab bar with Dashboard / Activities / Camera / Venues / Settings.
- [x] Added a visually emphasized central Camera navigation control.
- [x] Added a dark graphite dashboard with a time-based greeting, active-workspace card, live local inventory counts, and recent stock movements.
- [x] Kept existing Inventory and Products screens reachable from Dashboard shortcuts.
- [x] Reused the existing on-device AI camera screen behind a clearly distinguished manual/device-camera entry point.
- [x] Added explicit unavailable-state messaging for external DVR/IP camera connectivity and multi-venue administration; neither integration exists in this source increment.
- [x] Activities now includes search and applies a 48-hour visibility filter to locally available stock movements.
- [ ] Implement actual sales data, sale/suspicious/action-required event schema, event evidence playback, activity resolution workflow, and server-side retention.
- [ ] Implement RTSP/ONVIF camera gateway, camera status APIs, secure stream playback, and per-camera recognition schedules.
- [ ] Implement multi-venue owner API, JOIN CODE invitations, and backend-enforced Super Admin/Admin/Worker RBAC.
- [ ] Add role-aware API/database tests, retention sweeper tests, and end-to-end realtime tests.
- [ ] Run iOS Xcode build and physical-device validation; this environment does not include Xcode/iOS SDK.

**Scope note:** This increment is a real SwiftUI navigation/dashboard source change, not completion of the broader venue-monitoring platform. It deliberately does not fabricate sales, camera feeds, AI events, venue images, or role permissions. Existing inventory, product, stock movement, authentication, sync, and device-camera source is retained.


## Phase 5.1 — strict recording retention and sales privacy hardening
- [x] Add migration `0002_strict_retention_and_platform_sales_privacy.sql`.
- [x] Force server-assigned recording creation time and exactly 48-hour expiry.
- [x] Remove indefinite recording preservation function and location retention overrides.
- [x] Reject retention timestamp edits, preservation flags, and restoration of deleted recordings.
- [x] Ensure expired recordings are denied by the signed-URL endpoint immediately at the deadline.
- [x] Cap signed playback URL lifetime to the remaining recording retention time, so a URL minted near expiry cannot outlive 48 hours.
- [x] Block Super Admin from the SECURITY DEFINER sale-resolution RPC, including when its Auth ID also owns a customer business.
- [x] Prevent trusted Super Admin sessions from inheriting an owner tenant identity via RLS helper.
- [x] Remove employee sales read policy; retain only the explicit permission-gated sale insert workflow.
- [x] Extend database isolation tests for employee sales privacy, Super Admin sales denial, and immutable recording expiry.
- [ ] Run Supabase migration and SQL isolation suite against local PostgreSQL/Supabase.
- [ ] Verify physical Storage deletion, scheduled sweeper execution, and signed-URL expiry in a deployed test project.

**Status: security hardening is implemented as a database migration and Edge Function guard update. It has not been deployed or executed against a Supabase instance in this environment.**

## Phase 5.2 — structured monitoring activity workflow
- [x] Add `monitoring_activities` with exactly three classifications: `confirmed_sale`, `suspicious`, and `action_required`.
- [x] Restrict activity ingestion to the trusted service role; clients cannot fabricate AI classifications or evidence links.
- [x] Correlate suspicious activity by owner, venue, camera and stable pattern key within the 48-hour window.
- [x] Escalate the fourth matching occurrence (more than three) to `action_required` and retain references to up to three preceding incidents.
- [x] Add owner/employee read policies and hide records older than 48 hours.
- [x] Add permission-gated acknowledge/resolve RPC with mandatory resolution note and immutable audit-log entry.
- [x] Add service-role-only metadata pruning function for records older than 48 hours.
- [ ] Wire AI gateway ingestion to `ingest_monitoring_activity` after evidence and confidence checks.
- [ ] Wire iOS Activities list/detail/review UI to this table and RPC.
- [ ] Schedule and verify metadata pruning in the deployed Supabase project.
- [ ] Execute migration and role/RLS/escalation tests against local PostgreSQL/Supabase.

**Status: database workflow source implemented; deployment, integration and runtime tests remain outstanding.**

## Phase 5.3 — JOIN CODE database foundation (2026-12-21)

- Added `backend/supabase/migrations/0004_join_codes.sql`.
- Added owner-scoped invitation records with hashed codes, venue/business scope, explicit venue assignments, expiration, max-use limits, revocation, and use counters.
- Added redemption history and a service-role-only atomic redemption RPC that creates a venue-specific employee record for each selected venue and writes audit events.
- Added owner-only RLS visibility and revoked client writes/execution.
- Added `backend/README_JOIN_CODES.md` documenting the Edge Function contract and security boundaries.
- **Not complete:** create/revoke/redeem Edge Functions, rate limiting for JOIN CODE redemption, iOS UI, and effective per-worker permission enforcement. Existing employee PIN login currently adds venue permissions to employee permissions; this must be corrected before granular worker permissions can be considered secure.
- **Not deployed:** migration requires review and execution against a staging Supabase project before production.


## Phase 5.4 — Worker permissions and invitation Edge Functions
- Employee PIN login now calculates effective permissions as intersection of venue allow-list and employee grants.
- Added migration `0005_worker_permission_intersection.sql`.
- Added owner-authenticated JOIN CODE create/revoke and public redemption Edge Functions.
- Added deployment and production limitations in `backend/README_PHASE_5_4.md`.
- Not deployed or end-to-end tested against Supabase. Public redemption requires gateway rate limiting before production.

## Phase 5.6 — Worker membership administration (2026-12-21)

- Added migration `0006_worker_sessions_and_management.sql` for server-validated, revocable employee sessions.
- Updated employee PIN login to persist a session row and include its ID in the signed JWT. RLS checks now fail closed when the session is expired or revoked.
- Added owner-only RPCs to list safe worker membership fields, disable/re-enable a worker, and update venue-scoped permissions. Permission updates and disable actions revoke active sessions and write audit entries.
- Extended the iOS Worker Management screen with a team-members section and remove/restore access controls.
- Added deployment and compatibility notes in `backend/README_PHASE_5_6.md`.
- Validation: archive integrity and source-level checks performed; Supabase migration/deployment and Xcode build not run in this environment.

## Phase 5.7 — Worker invitation acceptance UI
- Added `WorkerJoinView` to the iOS app. It accepts an owner-issued JOIN CODE, display name, and matching 4–8 digit PIN, then calls the existing `join-code-redeem` Supabase Edge Function over HTTPS.
- Added a JOIN CODE entry point to the online sign-in screen.
- The UI reports server errors and does not treat a failed redemption as success.
- Important limitation: the existing redemption Edge Function creates the employee membership/PIN records but does not create a Supabase Auth account or issue an authenticated worker session. The UI therefore explicitly tells the worker that owner-provisioned sign-in details/access are still required. Do not deploy this as complete self-service worker login until the employee PIN login/session issuance flow is connected and tested.
- Validation in this environment: source-level checks and archive integrity only; no Xcode/iOS SDK or live Supabase project available for a full build or integration test.

## Phase 5.8 — Worker PIN session client foundation (2026-12-21)

- Added `WorkerSession` and `WorkerSessionStore`, storing employee JWTs separately from the owner's GoTrue session in Keychain.
- Added a client for the existing `employee-pin-login` Edge Function. It validates the returned venue ID against the selected venue, records the server-provided permissions, and respects the server expiry.
- Added `WorkerPINLoginView` as a reusable venue-scoped PIN entry screen.
- Important integration boundary: this increment does **not** switch `RootView`/`BackendAPI` into worker mode, nor does it grant workers access to the owner's workspace. The main app shell must consume the worker session and use its token for all worker requests before this can be considered end-to-end worker login.
- Deployment prerequisites remain: apply migrations 0001–0006 in order, deploy `employee-pin-login`, and configure its documented secrets. Validate JWT signing compatibility with the Supabase project's JWT verification configuration before production use.


## Phase 5.12 — private activity evidence playback (source increment)
- [x] Add optional activity-to-recording foreign key and index
- [x] Permit employee recording reads only for linked activity evidence in the active assigned venue session
- [x] Update recording-url Edge Function to authorize through caller RLS and mint 60-second signed URLs
- [x] Record playback-link issuance in audit_log with owner/employee actor classification
- [x] Add iOS evidence-link request and AVKit playback UI; no fake/demo footage
- [x] Document migration, deployment, and remaining DVR ingestion dependencies
- [ ] Apply migration 0009 to the Supabase project and deploy updated recording-url function
- [ ] Run live owner/employee/venue-isolation/revocation/expiry playback tests
- [ ] Implement and validate the RTSP/ONVIF DVR ingestion gateway and automatic evidence linking

### Phase 5.12 verification
- Swift source syntax parsing and ZIP integrity are checked for this source increment; this is not an iOS SDK type-check or device playback test.
- No Supabase migration or Edge Function deployment is performed from this workspace.
- No DVR is connected and no recordings are fabricated. Playback appears only when trusted ingestion links a real private recording to an activity.

**Status: secure playback authorization and iOS playback client source added; camera ingestion remains outstanding.**


## Phase 5.15 — private recording delivery (2026-12-21)
- Added gateway authenticated segment uploader with retry-safe local retention and idempotent segment IDs.
- Added `camera-recording-ingest` Edge Function: validates per-gateway token (with legacy shared-token fallback), checks camera assignment, uploads to private Storage, inserts recording metadata.
- Added migration `0011_gateway_recording_ingest.sql`: idempotency key, activity camera association, and recording/activity timestamp linking triggers.
- Reconciled missing `0007` and `0008` migrations into the configured `backend/supabase/migrations` tree; existing 0009/0010 retained.
- Existing retention sweeper and expiry trigger provide server-side expiry/deletion (default 48 hours).
- Verified: Python unit tests (4), Python compile, archive integrity. Not verified: Deno typecheck/deploy, SQL execution against a live project, physical RTSP/NVR, end-to-end Storage/playback.


## Phase 5.16 — event-based evidence clips (2026-12-21)
- Added trusted local event queue contract using activity UUID, camera UUID, UTC event time, and bounded pre/post windows.
- Gateway now retains acknowledged continuous segments in a bounded local archive, creates MP4 event clips with FFmpeg after the post-event window is available, retries failed event uploads, and prunes local archive files by configured retention.
- Extended `camera-recording-ingest` to accept MP4 event clips separately from MPEG-TS segments, validate matching content type, verify the activity belongs to the assigned camera/owner/venue, and persist event metadata.
- Added migration `0012_event_clip_evidence.sql` to identify event clips and link the exact activity evidence row.
- Added event queue, retention, and deployment documentation.
- Verified: 6 Python unit tests, Python compilation, and ZIP integrity.
- Not verified: live FFmpeg/NVR output, Deno typecheck, Supabase migration/deployment, real activity producer integration, and iOS playback on device. Timestamp alignment remains dependent on FFmpeg segment mtime and must be calibrated against each camera.


## Phase 5.17 — AI activity event dispatch (2026-12-21)

- Added `camera-event-poll` Edge Function. It authenticates per-gateway tokens and returns only recent activity rows whose active cameras are assigned to that gateway.
- Gateway now polls the activity feed, durably spools each activity as a unique event request, and persists a pagination cursor only after queue writes succeed.
- Added gateway configuration for cursor persistence, poll timeout, and pre/post event seconds.
- Added deployment and security documentation in `backend/README_PHASE_5_17.md`.
- Validation: 8 gateway unit tests pass; Python compilation passes; archive integrity checked. Edge Function deployment, Deno type-check, live Supabase, physical NVR and end-to-end playback remain unverified.
- Boundary: the existing on-device MovementEngine still emits local movement events and does not itself create trusted `activity_records`. The trusted activity producer must populate `camera_id`; this phase automatically dispatches those server-side records to the assigned gateway.

## Phase 5.18 — on-device AI activity ingestion (2026-12-21)

- Added `camera-activity-ingest`, which validates the signed-in owner with GoTrue, verifies that the selected phone camera belongs to that owner and venue, and derives tenant fields from the trusted camera row.
- Added migration `0013_on_device_activity_ingest.sql` for an idempotent source event UUID.
- iOS camera UI now lists active phone cameras for the selected venue, attaches the chosen camera ID to locally queued events, and retries uploads without discarding failed events.
- Movement classification is conservative: visual pickup/unknown events are action-required; other movements are suspicious; no camera movement is auto-classified as a confirmed sale.
- Verified in this environment: Swift parser check, Python gateway unit tests and compilation, migration/function source review, ZIP integrity.
- Not verified: Deno type-check/deployment, SQL execution, live Supabase owner-isolation tests, Xcode SDK build, physical iPhone camera operation, NVR integration, or full event-to-video playback.

## Phase 5.19 — recognition reliability

- Added conservative feature-print decision policy: rejects near-ties, weak distances and uncertain single-class matches.
- Feature-print references are aggregated using the mean of up to three nearest examples per SKU rather than a single nearest photo.
- Added XCTest coverage for clear winners, near ties, single-class unknown handling and invalid distances.
- Strengthened YOLO dataset validation: every SKU must appear in at least three independent capture groups before leakage-safe train/validation/test preparation.
- Added `backend/README_PHASE_5_19.md` with operator guidance and limitations.
- This phase does not include trained model weights or claim real-world SKU accuracy; all visual matches remain reviewable suggestions.


## Phase 5.20 — leakage-resistant SKU dataset splits (2026-12-21)

- Added class-aware capture-group assignment so each SKU is represented in train, validation and test splits when enough independent groups exist.
- Added exact SHA-256 duplicate-image detection across capture groups to catch straightforward dataset leakage.
- Dataset report now records per-class independent capture-group coverage for each split.
- Added regression tests for class coverage and cross-group duplicate rejection.
- This is dataset preparation hardening only; no trained weights, model accuracy claims, Core ML export validation, or iOS capture UI are included.

## Phase 5.21 — guided on-device SKU photo enrollment (2026-12-21)
- Extended the existing native product reference-photo workflow with guided capture metadata: front/back/left/right/top/angled view and normal/bright/low-light conditions.
- Reference metadata is saved in the existing `reference_images.viewAngle` and `reference_images.lighting` columns; no destructive schema change or migration is required.
- Imported Photos are explicitly tagged `imported` / `unknown` rather than pretending their capture conditions are known.
- The product variant screen now shows the angle/lighting tag and basic front/side coverage counts, with practical capture guidance.
- Images continue to be normalized, stored in the app's private Documents/ReferenceImages directory, and SHA-256 verified by the existing integrity check.
- Validation: Swift frontend parse and ZIP integrity checked. Full iOS SDK/Xcode build and physical-device camera permission/capture behavior are not verified in this environment.
- Limitation: this is structured local data collection, not model training. Captures do not become a trained detector until exported, labeled/quality-checked, trained, evaluated and packaged as a compatible Core ML model.


## Owner app (2026-12-22, branch `go-owner-app`)

| Part | State |
|---|---|
| Five tabs for owners: dashboard, activities, camera, venues, settings | Built, real server data only; opened in the iOS simulator by CI |
| Roles, activity rules, escalation, schedule, 48 h limits | Tested on PostgreSQL (`backend/supabase/tests`) |
| Deploy to Supabase | Database complete on the live project (base + 0002-0014, applied by hand on 2026-12-22 and recorded in `deploy.applied`, so the deploy button continues from there). Functions live: join-code-create, join-code-revoke, join-code-redeem, recording-url, camera-activity-ingest, retention-sweeper. Still needs the deploy button: function secrets, employee-pin-login, camera gateway functions, 48-hour cleanup schedule |
| Live camera picture in the app | **Not built.** The gateway records; there is no stream relay |
| Automatic sales from venue cameras | Rules ready and tested; **no camera pipeline sends fill state yet**, and there is no trained product model |
| Push notifications when the app is closed | **Not built** (needs an Apple push key). In-app notifications work |
| Super Admin screens | **Not built.** The database side (`platform_overview`, no sales) is ready and tested |
| Worker screens | From the earlier phase, English only |
| Physical iPhone, DVR/NVR | Not tested |

## Three shells (migration 0016)

| Shell | Who | Decided by |
|---|---|---|
| Super Admin | Gastro Smart team | `app_metadata.platform_role = super_admin`; granted by the database owner with `select private.make_super_admin('email')` |
| Owner | customer (tenant) | every other account; closed on the server while pending or suspended |
| Employee | invited with a join code | short-lived token from `employee-pin-login`, limited to one venue and the owner's permissions |

Working on the server and tested in `backend/supabase/tests/platform_admin.sql`: tenant status, services, venue limit, gateways, camera addresses in Vault, AI rules, venue PIN reset, audit, no sales for Super Admin.
Not built: live picture, product model (upload or training), online payment (cash only), instant push. Never run with a real camera.

## Subscriptions and camera box (migration 0017)

- One subscription per venue: 150 EUR a month with everything and 1 camera, each further camera 50 EUR. Cash, confirmed by the Super Admin. Renews hourly by `cron` job `stockvision-subscriptions`, closes by itself after 7 unpaid days, opens when the cash is confirmed. Enforced by restrictive row level security policies (`venue_subscription`) and `venue_allows`.
- Camera box 0.6 (`gateway/`): records and analyses offline, sends afterwards. Tested with ffmpeg test pictures through a power cut, a wrong clock, missing internet and lost answers; not with a real camera, and no analyser (product model) exists yet.

## Accounts (migration 0018)

Nobody can register and there is no Google sign-in or use without an account. The Super Admin adds a customer (name, email); the customer confirms the email and chooses a password in the app.
The email link goes through the function `open`, which only forwards to `stockvision://account`, so mail scanners do not use it up. The app exchanges it once in the function `account-link`. Invitations work for 7 days, password links for 60 minutes.
More Super Admins: Supabase > Authentication > Add user, then `select private.make_super_admin('email')`.

## Emails (migration 0019)

- Supabase's mailer is not used. The Super Admin enters an SMTP server (Account > Email sender); the password is in Vault. Any port with SSL/TLS or STARTTLS; Supabase blocks 25 and 587 for functions.
- Three templates in `functions/_shared/mail-templates.ts` (invitation, password, announcement), all texts in Albanian and English in `mail-texts.ts`. The language is chosen per customer.
- Announcements: Super Admin > Account > Announcements. Own text per language, no automatic translation. The app asks the server to send 5 at a time; nobody gets one twice.
- Tested against a small TLS mail server in the Backend Tests, not yet with a real provider.

Migration 0022: a central recorder reading public links (0021) was tried and taken back. Every venue has its own recorder box, because only that records through an internet outage. Through a power cut it records as long as a UPS feeds the cameras, their switch, the DVR and the box.

## Web version (migration 0023, `web/`)

Same areas and languages as the app, see `web/README.md`. Functions called from the browser use `_shared/web.ts` (CORS). With a web address set, links in emails open the web version, which also offers the app on an iPhone. Tested in a real browser against a stand-in server, not yet against the live one. Stock counting stays in the app.

## Languages

Albanian first, then English, everywhere: app, web version, emails and Super Admin (migration 0024). English is the key in the code, Albanian is in `Translations.swift`. Announcement texts are written by the team in each language.

## Private data, reports, deleting a customer (migration 0025)

- **Encrypted for the owner only:** employee names, internal notes and labels of join codes. Key pair per owner; the private key is locked with the owner's password and with a recovery code, on the owner's device. Formats: `_shared/seal.ts`, `web/js/vault.js`, `ios/StockVision/Privacy/PrivateText.swift`; the builds check them against each other (`ios/Checks`).
- **Not end-to-end encrypted**, because the server works with it: account email and business name, venue names and addresses, products, prices, sales, activities, photos and videos (48 hours). Sales are refused for the Super Admin role; whoever holds the Supabase project itself could still open them. Names typed when joining pass through the join function once before they are stored encrypted.
- **Lost password and lost recovery code:** the old names and notes are gone for good.
- **Reports:** `owner_report` / `admin_report`, PDF by the function `report` with an own small PDF writer (`_shared/pdf.ts`, Inter font, SIL OFL).
- **Deleting a customer:** files first, then everything in one database transaction. Paid and waived amounts stay without the customer's name (the venue name stays).
