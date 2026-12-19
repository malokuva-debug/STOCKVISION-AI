# Phase 4.0 — Live camera to learned product suggestions

## What changed

The camera count review now connects generic on-device region proposals to the product examples enrolled from the catalogue. Each proposed region is cropped from the captured shelf image and compared locally with the SHA-256-verified reference images for active variants.

### Android
- `CameraCountScreen` runs the few-shot matcher against each generic region crop after ML Kit region detection.
- Up to three candidate variants are shown with the handcrafted spatial-HSV descriptor similarity.
- The operator can explicitly choose a candidate; the UI does not silently assign it.

### iOS
- `CameraCountModel` crops Vision generic-region proposals and ranks verified reference photos using `VNGenerateImageFeaturePrintRequest`.
- Up to three candidate variants are shown with the Vision feature-print distance (lower is closer).
- The operator can explicitly choose a candidate; the UI does not silently assign it.

## Important limitations

- These are reference-image similarity suggestions, not product-specific neural model inference. Android uses a handcrafted colour/texture descriptor; iOS uses Apple's general-purpose Vision feature prints.
- Similarity and distance values are not probabilities, confidence scores, or calibrated acceptance thresholds.
- Generic region proposals may miss products, merge adjacent products, or include background. A good image match cannot repair a poor crop.
- The SKU-specific TFLite/Core ML model path remains separate and still requires compatible trained artifacts.
- New reference photos expand the comparison set; the app does not update neural-network weights or perform gradient training on the phone.
- No stock is changed by matching. The operator must select/confirm the reviewed count through the existing transaction path.

## Verification status

Swift source syntax parsing and repository Python tests are run for this source increment. Android Gradle and iOS Xcode builds, camera permission/capture tests, physical-device inference, performance measurements, and accuracy validation have not been completed in this environment.
