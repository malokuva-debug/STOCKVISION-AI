# Phase 3 — on-device camera counting pipeline (foundation)

## What this increment delivers

- Platform-neutral detection contracts on Android and iOS: normalized bounding boxes, confidence validation, catalog-reference metadata, matched variant IDs, and count proposals.
- Conservative proposal builder. Object confidence below 0.45 or catalog-match confidence below 0.70 is excluded from count proposals. These are initial engineering gates, not validated model accuracy claims; tune them only after a labelled cafe-specific test set exists.
- Review state machine: pending → accepted, corrected, or rejected. A proposal cannot be reviewed twice.
- Explicit persistence boundary. The Android `InventoryConfirmationService` and iOS `LocalDatabase.confirmInventoryCount` accept only accepted/corrected proposals. They update the inventory row and insert a `stock_movements` audit row in one database transaction.
- Unit-test source for bounding-box validation/IoU, confidence filtering, correction, and review state.

## Deliberate limitation

This increment does **not** include a trained product detector, a camera preview/capture screen, a model binary, or a device-tested end-to-end flow. The `OnDeviceProductDetector` protocol/interface is the adapter boundary, not a working AI model. Generic pretrained object detectors cannot reliably distinguish a shop's exact drink brands, package sizes, flavours, or look-alike SKUs without domain validation and usually fine-tuning.

## Required model integration before real counting

1. Select a redistribution-licensed, quantized on-device model format per platform (TFLite on Android; Core ML on iOS), or use a single portable runtime if the model license and device performance justify it.
2. Train/fine-tune against real images of this shop's actual SKUs: front/side views, fridge shelves, overlapping items, reflections, low light, empty spaces, and packaging changes. Keep separate train/validation/test sets by capture session, not near-duplicate frames.
3. Store model version, label-map version, input dimensions, normalization, orientation handling, and SHA-256 in a signed model manifest. Do not download or execute an unverified model file.
4. Load only from app-private storage; verify digest before load; fail closed on mismatch. Inference must stay on-device and work in airplane mode.
5. Apply non-maximum suppression in the model adapter using the model's documented class-aware policy. Avoid counting adjacent video frames as separate objects; count from one frozen still or implement track IDs and temporal deduplication.
6. Map detections to a specific variant only when SKU match confidence meets the configured threshold. Ambiguous/unmatched objects remain visible as “Needs review”; they must never be silently assigned to the closest SKU.
7. Present the captured image with boxes and labels, allow add/remove/correct actions, then show the proposed absolute count and current recorded count before the operator confirms.
8. Persist only the reviewed count. A successful commit writes inventory and an audit movement atomically; failed commits leave both unchanged.

## Camera UX contract

- Ask for camera permission only when the user opens Count Stock.
- Explain the purpose; no background capture, audio, cloud upload, or remote analytics.
- Capture a still frame after the operator taps the shutter. The first production implementation should not continuously record video.
- Normalize EXIF orientation and record image dimensions/orientation with the inference run.
- Delete temporary captures after the review session unless the operator explicitly chooses to retain an evidence photo under a retention policy.
- If permission is denied, offer a clear settings path and preserve manual count entry.

## Data integrity / operational rules

- Counts are non-negative integer units for packaged items. Bulk products require a separate unit-aware quantity flow.
- AI confidence is not a probability of count correctness until calibrated on a representative held-out set.
- Keep original on-hand quantity, proposed quantity, delta, timestamp, user identity, source (`camera_ai_review`), and model version in the audit event. The current stock movement schema records the core delta/source/user/time; model-version and capture-session columns remain a follow-up migration.
- Multiple inventory locations for one variant must be explicitly selected. The current confirmation helper uses the most recently counted inventory row; replace this with a required location selection before multi-location production use.
- Add idempotency keys before enabling retries from a UI or background task to prevent duplicate stock movements.

## Acceptance criteria for closing Phase 3

- A real on-device model detects/counts the agreed SKU test set with documented per-SKU precision/recall and count error.
- No network traffic is generated during inference; airplane-mode test passes.
- All low-confidence/unknown detections are surfaced for manual review.
- Camera permission denial, rotation, interruption, low-memory, corrupt model, missing reference photo, and database failure are handled safely.
- Operator correction is reflected in the committed count and movement audit.
- Android and iOS release builds and physical-device tests pass; model/license/security review is complete.
