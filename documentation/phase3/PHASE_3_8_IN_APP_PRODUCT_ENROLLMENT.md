# Phase 3.8 — In-app product photo enrollment

## Implemented
- Android catalogue variants now offer a native CameraX **Take product photo** flow, alongside importing an existing image.
- iOS catalogue variants now offer a native camera capture flow, with photo-library fallback when a camera is unavailable, alongside PhotosPicker import.
- Captured images are persisted under the app's private files/documents directory and linked to the selected variant with a SHA-256 digest.
- Variant screens show the number of examples and recommend collecting 3–5 views. The UI explicitly distinguishes collecting examples from a validated recognition model.
- Android model manifest loading now reads the explicit `classOrder` and `outputContract`, rather than silently relying on alphabetical label ordering.

## Important limitation
This phase implements in-app image collection, not live self-training. The current TFLite and Core ML runners execute a fixed exported object-detection model. Their `references` argument is currently integrity/provenance validation; it is not a few-shot embedding classifier or an online weight update. Without a compatible feature-embedding model/runtime or a newly trained and validated detector, reference photos cannot honestly be used to identify SKUs during stock count.

The next recognition phase must add a genuine on-device embedding extractor on both platforms, build per-variant prototypes from these captured examples, compare detections/crops to those prototypes, calibrate thresholds using a held-out set, and require operator confirmation for uncertain matches. It must not train on unreviewed predictions or allow one bad sample to poison a product profile.

## Verification boundary
Source edits were made. No Android Gradle build, Xcode build, physical-device camera test, SQLCipher integration test, embedding inference, or recognition-accuracy test is claimed in this phase. Camera usage strings and target membership must be configured in the native IDE project; this repository has no complete Xcode project file.
