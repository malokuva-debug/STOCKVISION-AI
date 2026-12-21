# Phase 3.2 — on-device shelf region detection

## Implemented in source

- Android uses the bundled Google ML Kit object-detection model (`object-detection:17.0.2`) in single-image mode, with multiple objects and classification enabled. It runs on-device and does not require a network request.
- iOS uses Apple Vision `VNDetectRectanglesRequest` on-device to propose package-shaped regions.
- Both camera review screens run region detection after capture and show candidate count/confidence labels.
- Both implementations normalize bounding boxes and suppress highly overlapping same-class/region proposals (IoU threshold 0.65).
- Detection output deliberately sets `matchedVariantId` and `matchConfidence` to nil. Generic region detection is not SKU recognition. It cannot produce a stock proposal or change inventory.
- Captured images remain temporary and are deleted/removed when retaken or the review screen is closed.

## Critical accuracy limitation

The bundled ML Kit default model identifies broad object categories, not exact drink brands, package sizes, flavors, or StockVision variants. Apple Vision rectangle detection only proposes geometric regions. Neither is a trained StockVision product classifier. Do not interpret candidate counts as inventory quantities.

## Required next step for SKU recognition

Build and validate a licensed product dataset with per-SKU images across lighting, angles, occlusion, shelf density, package redesigns and similar variants. Train/evaluate a detector with product-specific labels and export compatible mobile models (TFLite for Android and Core ML for iOS), with model version, SHA-256, label map, input shape, preprocessing and license recorded in a signed manifest. Only then implement catalog matching and confidence calibration. Unknown/ambiguous objects must remain unmatched and require operator review.

## Verification status

- Pure Kotlin detection-domain source compiled with `kotlinc`.
- Swift source syntax parsed with `swiftc -frontend -parse` where available; this is not an iOS SDK type-check or Xcode build.
- Gradle dependency resolution, ML Kit Android app compilation, iOS Vision type-check, physical-device latency, offline behavior and accuracy were not verified in this environment.
