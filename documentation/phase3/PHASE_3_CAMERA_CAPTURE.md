# Phase 3.1 — native camera still capture

## Implemented source

### Android
- CameraX preview and still capture (`CameraCountScreen`).
- Camera permission requested only after opening Count Stock.
- Capture is written to app cache, displayed for review, and deleted on retake/finish/disposal.
- CameraX use cases are unbound when the screen leaves composition.
- Camera permission and optional camera hardware declarations are present in the manifest.

### iOS
- AVFoundation back-camera preview and still-photo capture (`Camera/CameraCountView.swift`).
- Camera permission requested only when Count Stock is opened.
- Captured image remains in the in-memory review screen; no inventory write or upload occurs.
- Capture session is stopped when the camera controller disappears.
- App target must include `NSCameraUsageDescription` as documented in `ios/README.md`.

## Explicit limitations
- Captured images are not yet passed to a detector. There is no trained SKU model, bounding-box overlay, matching, or AI count proposal in this increment.
- The Android still is temporarily stored in app cache; stale cache cleanup after process termination is not yet implemented.
- The iOS project is source-only; add the new Swift file to the Xcode target and set the camera usage description.
- Camera behavior has not been tested on physical devices.

## Manual acceptance tests
1. Fresh install: open catalogue; verify no camera permission prompt appears.
2. Open Count Stock: verify permission prompt and live rear-camera preview.
3. Deny permission: verify explanatory state and ability to return to manual catalogue.
4. Grant permission: capture a shelf image; verify preview and no stock changes.
5. Retake and finish; verify temporary image is removed.
6. Background/dismiss the screen; verify camera session stops.
7. Repeat in airplane mode to verify camera preview/capture requires no network.
