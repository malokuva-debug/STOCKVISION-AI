# Phase 3.5 — Live catalogue, reference-photo integrity, and operator review

## Implemented

### Android
- Reads active products and variants from the encrypted Room catalogue using a joined query.
- Loads reference-photo records for active variants and includes only files whose SHA-256 matches the database record.
- Supplies active variant IDs and verified reference metadata to the TensorFlow Lite SKU adapter.
- Attempts SKU inference only when a valid bundled manifest and `.tflite` artifact are present. Missing or invalid model assets fall back to generic ML Kit region proposals; these are explicitly not SKU matches.
- Displays detection overlays, match/unknown state, confidence, catalogue variant selection, editable count quantities, and per-variant confirmation.
- A manually assigned unknown detection is recorded as a corrected proposal. A model-mapped detection is accepted as detected. Both require the operator to tap the individual confirmation button.
- Confirmation uses the existing inventory service and writes inventory plus an audit movement through the Room transaction. A missing opening-stock row is an error, not an implicit stock creation.

### iOS
- Reads active products, variants, and reference-photo records from the encrypted GRDB catalogue.
- Verifies reference-photo SHA-256 values before passing the catalogue snapshot to the Core ML adapter.
- Attempts Core ML inference when the model manifest and artifact are bundled. If they are absent or invalid, it falls back to generic Vision region proposals and labels them as non-SKU candidates.
- Adds manual variant assignment, editable counts, and an explicit per-variant confirmation action.
- Confirmation uses the existing GRDB transaction to update inventory and append a stock movement. An absent opening-stock record is rejected.

## Important model/reference distinction

Reference photos are connected as verified catalogue assets and operator/training evidence. They are **not** dynamically converted into embeddings or compared against each camera frame by these adapters. The TensorFlow Lite/Core ML model must have been trained to recognize the SKU labels in its manifest. Merely adding a reference photo does not teach the model a new product. This release therefore does not claim few-shot recognition or automatic learning from catalogue photos.

## Model asset contract

- Android expects `android/app/src/main/assets/models/sku-model-manifest.json` and the `.tflite` artifact named by its manifest.
- iOS expects `sku-model-manifest-coreml.json` and the `.mlmodel` artifact in the app bundle.
- The model's output labels must map to real active variant IDs in the local catalogue.
- SHA-256, manifest validation, tensor/input dimensions, confidence thresholds, and top-two ambiguity margin are enforced by the adapters.
- No trained model weights are included in this source archive. Generic region detection remains the honest fallback.

## Stock-safety rules
- Unknown/unmapped detections never enter automatic count proposals.
- Manual assignment creates a corrected review path; it does not silently convert the model's unknown label into a model match.
- No stock write occurs on capture or inference.
- Each variant count requires an explicit operator confirmation.
- Confirmation fails if opening inventory does not exist.

## Verification status

- Kotlin pure-domain compilation and source-level tests added for unknown/manual correction behavior.
- Swift source syntax parsing performed.
- Android Room/Compose and TensorFlow Lite integration has not been Gradle-built in this environment.
- iOS GRDB/SwiftUI/Core ML integration has not been Xcode-built in this environment.
- No physical-device tests, model accuracy evaluation, or real SKU inference tests have been performed.
