# Phase 3.6 — SKU dataset and training pipeline

## Delivered
- YOLO dataset validator for image/label pairs, class IDs, normalized boxes and catalog variant mappings.
- Capture-group-based train/validation/test splitter to keep frames from one scene together.
- Dataset report and class-map generation.
- Explicit-local-checkpoint training, held-out test evaluation and TFLite/Core ML export scaffold using Ultralytics.
- Runtime manifest generator with SHA-256 and catalog variant mapping.
- Annotation, privacy, licensing, evaluation and native tensor-compatibility guidance.
- Unit tests for group isolation, ratio validation and placeholder rejection.

## Not delivered / not claimed
- No coffee-shop images, annotations, class IDs tied to the user's real database, pretrained weights, trained weights or exported `.tflite`/`.mlmodel` are included.
- No training or model export was run; no dataset exists yet.
- Exported Ultralytics output is not assumed compatible with the current TFLite adapter. That adapter's exact tensor contract must be met by a dedicated decoder or a model exported to that contract.
- No SKU accuracy, latency, battery, or production-readiness claim is made.

## Verification in this increment
Run the Python unit tests and CLI syntax checks in the project environment. Full training requires a real labeled dataset, a licensed local checkpoint and supported ML dependencies/hardware. Native app builds remain separate outstanding gates.
