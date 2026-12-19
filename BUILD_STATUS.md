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
