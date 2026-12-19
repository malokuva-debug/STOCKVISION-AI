# Phase 3.3 — SKU model contract and safe recognition gate

## Delivered in this source increment

- Cross-platform manifest contracts for model identity/version, format, artifact filename, SHA-256, input dimensions, label-to-variant mapping, and confidence thresholds.
- Manifest validation rejects malformed hashes, unsafe artifact paths, empty mappings, invalid dimensions, and out-of-range thresholds.
- SHA-256 artifact verification helpers on Android (JVM) and iOS (CryptoKit).
- SKU match gate maps a model label to a catalog variant only when the label is explicitly mapped, the mapped variant is active, and confidence meets the configured threshold.
- Unknown labels, inactive/missing variants, and low-confidence outputs remain `Unknown`; they do not become count proposals.
- Example manifest template under `models/`.

## Deliberate limitations

- No SKU-specific model weights are included. The example manifest is a template and is intentionally invalid until real IDs, a real exported artifact, and its actual SHA-256 are supplied.
- The `minimumTopTwoMargin` field is recorded and validated for the future classifier adapter. This increment does not calculate class probabilities or enforce the margin because the generic candidate contract currently supplies only one class score per candidate.
- No reference-image embedding model is claimed. Reference images are catalog assets, not automatically a trained classifier.
- The platform model runners (TFLite/Core ML), model signature/trust-root distribution, bounding-box overlays, and dataset evaluation remain future work.

## Dataset requirements before model training

Capture real photos of every active variant in the actual shop environment: front/back/side views, differing distances, shelves/fridges, mixed products, partial occlusion, glare, low light, reflections, and clutter. Label each visible package with the exact variant ID and bounding box. Include hard negatives and visually similar package sizes/flavours. Split train/validation/test by capture session or day (not random adjacent frames) to reduce leakage. Track per-variant precision/recall, false-positive rate, count error, unknown rate, and performance under occlusion. Do not promote a model based only on aggregate mAP.

## Activation checklist

1. Export a licensed model for each supported runtime (TFLite Android, Core ML iOS) and record exact tensor names, shapes, quantization, and label ordering.
2. Generate a manifest from the exported artifact; calculate SHA-256 from the final bytes.
3. Verify the artifact hash before loading. A hash mismatch must disable AI and leave manual counting available.
4. Resolve every manifest variant ID against the active local catalog. Unmapped labels stay unknown.
5. Run golden-image and physical-device tests in airplane mode; compare predicted boxes/counts with reviewed ground truth.
6. Keep operator confirmation as the only route to inventory mutation.

## Verification status

Pure Kotlin manifest/gate/verifier sources can be compiled independently. iOS source can be syntax-parsed; full CryptoKit/Vision/GRDB type-checking requires Xcode and the iOS SDK. This is a contract layer, not a running SKU model.
