# Phase 3.9 — On-device few-shot product matching

## Delivered source
- Android: `FewShotVisualMatcher` builds a deterministic spatial HSV histogram descriptor from each enrolled image and ranks a cropped camera region against verified reference images, grouped by variant.
- iOS: `FewShotFeaturePrintMatcher` uses Apple's Vision `VNGenerateImageFeaturePrintRequest` to compare a cropped candidate with enrolled reference images and ranks variants by feature-print distance.
- Android catalogue repository exposes `rankLearnedExamples`; it loads only SHA-256-verified reference images from private storage.
- Matchers return rankings only. They do not write stock, accept a count, or silently assign a SKU.

## Critical limitations
- Android descriptor is a handcrafted colour-distribution descriptor, not a pretrained neural embedding. It is sensitive to lighting, backgrounds, packaging changes and similar colours. It is an experimental ranking aid only.
- iOS Vision feature prints are general visual similarity features, not product-specific trained weights. Distance thresholds are not calibrated.
- These functions expect a cropped candidate product region. The current camera pipeline's generic object proposals are not yet connected end-to-end to the matcher on both platforms.
- No automatic stock update is allowed. Low-confidence/ambiguous results must go to operator review.
- There is no online gradient training or modification of pretrained model weights. New photos expand the per-product reference set; confirmed examples can be added to that set.

## Validation still required
- Android Gradle build and device profiling; iOS Xcode build and device profiling.
- Wire camera candidate crops into matchers and show ranked SKU candidates in the review UI.
- Collect held-out photos across lighting, rotation, distance, occlusion and packaging variants; calibrate thresholds and hard-negative rejection per shop.
- Test false-positive rate, top-1/top-3 accuracy, count error, latency, memory and battery before enabling any automatic proposal.

## Safety / inventory invariant
A matcher only ranks candidate identities. Existing explicit operator confirmation remains the only path that commits inventory and an audit movement.
