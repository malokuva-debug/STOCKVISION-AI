# STOCKVISION AI — Phase 1 + 2 native source foundation

Native Android (Kotlin/Jetpack Compose) and iOS (SwiftUI) foundations for local product cataloguing, variants, reference-image metadata, inventory records and encrypted local persistence.

**Important:** This is source code, not a signed or device-tested release. No successful build is claimed. Review `BUILD_STATUS.md` before use.

## Android
Open `android/` in Android Studio. Requires JDK 17 and Android SDK 35. Gradle sync and build on a physical Android device. Room is configured with SQLCipher via `SupportFactory`.

## iOS
On macOS, create an iOS 17+ SwiftUI app project named StockVision and add `ios/StockVision/*.swift`. Add GRDB.swift configured and linked against SQLCipher (not system SQLite). See `ios/README.md`.

## Scope
Phase 1: native foundation, local database, OS-protected database key, schema.
Phase 2: categories, products, variants, reference-image metadata and private image storage foundations.

No cloud service, web UI, remote AI, or pre-confirmed business stock is included. Camera/AI is a later phase.

## Current Phase 2 workflows
Both native source implementations now include product editing and soft archiving, variant creation/listing, and attaching reference photos to variants. Android copies accepted images into app-private storage and stores a SHA-256 digest. iOS normalizes photos to JPEG and writes them with complete file protection. These are development foundations. Reference-photo preview, deletion and explicit integrity checks are now included. See `BUILD_STATUS.md` and `documentation/PHASE_2_COMPLETION.md` for remaining work and verification limits.

## Phase 3 — vision pipeline foundation (in progress)
The `android/.../vision/` and `ios/StockVision/Vision/` folders define normalized detections, confidence-gated variant proposals, and explicit operator review states. Stock writes are permitted only after acceptance/correction and create an audit movement in the same database transaction. See `documentation/phase3/` for the model integration contract and test plan.

**Important:** no trained product model, camera capture UI, model binary, or end-to-end camera counting flow is included yet. The detector interface is an integration boundary. Exact SKU recognition requires a validated dataset of the coffee shop's actual products and packaging. See `BUILD_STATUS.md` for verified and outstanding work.


## Current development milestone
Phase 3.1 adds native still-camera capture foundations on Android (CameraX) and iOS (AVFoundation). It does not yet include a trained detector or AI stock counting. See `documentation/phase3/PHASE_3_CAMERA_CAPTURE.md` and `BUILD_STATUS.md`.

## Phase 3.2 — generic on-device region proposals
Android now has a bundled ML Kit generic object detector; iOS uses Apple Vision rectangle proposals. Both run locally after a shelf photo is captured and show candidate regions. These are not exact product/brand/variant recognition. Catalog matching remains disabled and inventory is never changed by these generic detections. See `documentation/phase3/PHASE_3_2_REGION_DETECTION.md`.

## Phase 3.3 model integration contract

See `documentation/phase3/PHASE_3_3_SKU_MODEL_CONTRACT.md` and `models/sku-model-manifest.example.json`. The manifest is a template; a real exported and licensed SKU model is not included. Unknown, inactive, low-confidence, or ambiguous classes must remain unknown and require operator review.

## Phase 3.4 — model runner adapters and overlays
- Android has a TensorFlow Lite adapter for a documented float32 NHWC object-detector tensor contract; it verifies the model SHA-256 before loading.
- iOS has a Core ML/Vision adapter for Vision-compatible object-detection models and verifies the bundled `.mlmodel` hash.
- Both camera review screens draw normalized region boxes over the captured image.
- Platform-specific manifest templates are in `models/`.

**No trained SKU weights are bundled.** The camera screens now attempt the SKU adapters when valid model assets are present; without them, they fall back to generic region proposals. See `documentation/phase3/PHASE_3_4_ON_DEVICE_MODEL_RUNNERS.md` and `PHASE_3_5_CATALOG_REVIEW.md`.


### Phase 3.5 operator review

The camera flow now reads the active catalogue and verifies stored reference photos, attempts a SKU-specific on-device model when its real model assets are installed, and otherwise clearly labels detections as generic regions. Unknown detections can be manually assigned to a product variant, counts can be corrected, and each variant requires explicit confirmation before inventory and audit movement are written. See `documentation/phase3/PHASE_3_5_CATALOG_REVIEW.md`. No trained drink/SKU weights are included.

## Phase 3.6 — SKU model training pipeline
See `ml-training/README.md` for the dataset layout, capture-group leakage-safe split, YOLO label format, validation commands, explicit local-checkpoint training/export scaffold, manifest generation and native tensor compatibility gates. No training images, weights or SKU model are bundled.

## Phase 3.7 model compatibility
See `documentation/phase3/PHASE_3_7_NATIVE_MODEL_CONTRACT.md` for the strict TFLite/Core ML output contracts and pre-stock-use evaluation requirements. No model weights are bundled.


### Phase 3.8 — product photo enrollment
Use **Take product photo** on a catalogue variant to collect real product examples inside the native app. See `documentation/phase3/PHASE_3_8_IN_APP_PRODUCT_ENROLLMENT.md`. Collection is implemented; on-device few-shot SKU recognition remains a separate pending milestone.


## Experimental live learned-photo review (Phase 4.0)
The camera review now ranks generic object-region crops against locally enrolled product photos on Android and iOS. Suggestions are advisory and require operator selection and count confirmation. Similarity scores are not calibrated confidence, and this is not online neural-network training. See `documentation/phase3/PHASE_4_0_LIVE_CAMERA_LEARNED_REVIEW.md`.


## Phase 5 — accounts, venues and live team sync (Supabase)
iOS now has Google / email sign-in, venues with join codes, an encrypted per-venue local database and live sync (outbox + Supabase Realtime) via the `ios/StockVision/Backend/` files. A bundled generic COCO object detector (`GenericObjectDetector`) is used when present. Setup: `documentation/SUPABASE_SETUP.md`, schema: `supabase/schema.sql`. Offline "this device only" mode still works. Android is unchanged. Reference photos are not synced.


## Backend security increment (Phase 5.1)

The latest backend migration enforces an immutable 48-hour recording lifetime with no owner or venue override, removes indefinite preservation, and blocks platform Super Admin and employee sessions from reading customer sales rows. Apply all Supabase migrations before using these policies. See `backend/README.md` and `BUILD_STATUS.md`.
