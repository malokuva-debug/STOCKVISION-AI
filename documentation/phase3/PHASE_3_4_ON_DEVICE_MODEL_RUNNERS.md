# Phase 3.4 — on-device model runners and visual proposals

## What is implemented

### Android
- TensorFlow Lite runtime dependency and `TFLiteSkuDetector` adapter.
- Loads a JSON manifest and `.tflite` model from app assets, copies the model to app-private no-backup storage, and verifies SHA-256 before interpreter creation.
- Inference is dispatched off the main thread and serialized through a mutex.
- Validates tensor types/shapes before inference.
- Draws normalized candidate boxes over the captured image.

### iOS
- `CoreMLSkuDetector` adapter using Core ML + Vision.
- Verifies the bundled `.mlmodel` bytes against the manifest SHA-256 before compiling/loading.
- Converts Vision object observations into normalized boxes and applies the shared SKU confidence/catalog gate.
- Draws candidate boxes over the captured image.

## Required model contracts

### Android TFLite adapter
- Input: float32 NHWC `[1,H,W,3]`, RGB channel order, values normalized to `[0,1]`.
- Output tensor 0: float32 `[1,N,4]`, normalized `xyxy` boxes.
- Output tensor 1: float32 `[1,N,C]`, class probabilities.
- `C` must equal the number of manifest labels; labels are ordered alphabetically by key.
- Input is resized to the declared dimensions. Models needing letterbox preprocessing, quantized tensors, logits, SSD output decoding, or a different output signature require a dedicated adapter; they are rejected rather than guessed.

### iOS Core ML adapter
- Artifact: a single `.mlmodel` file compiled at runtime by Core ML.
- The model must expose a Vision-compatible object-detection output (`VNRecognizedObjectObservation`).
- The top two recognized labels are used for the ambiguity margin.

## Model packaging

- Android: place `sku-model-manifest.json` and the matching `.tflite` file under `android/app/src/main/assets/models/`.
- iOS: add `sku-model-manifest-coreml.json` and the matching `.mlmodel` file to the app target's Copy Bundle Resources.
- Each platform manifest must use the platform-specific artifact extension and the SHA-256 of the exact shipped model file.
- Replace every placeholder variant ID with an existing active catalog variant ID.
- Never ship the example manifest unchanged.

## Important limits

No model weights are included. The sample manifest is deliberately invalid until the model hash and catalog IDs are supplied. The runtime adapters are not automatically activated by the camera screens because the app still needs a real model, actual catalog variant IDs, and a catalog-loading integration. The current screens continue to show generic local region proposals, now with box overlays. This is not a claim of product recognition.

No stock is written by either detector. Detections must pass catalog matching, be shown to the operator, and be accepted/corrected before the existing inventory confirmation transaction is called.

## Validation still required

- Android Gradle build and TFLite execution on supported physical devices.
- Xcode build and Core ML execution on supported iPhones.
- Verify exact exported model tensor signatures and preprocessing against this contract.
- Test SHA mismatch, missing artifact, unknown label, inactive variant, low confidence, close top-two scores, occlusion, duplicate boxes, and rotated camera images.
- Measure per-image latency, memory, battery, and SKU-level precision/recall on a held-out set from the actual coffee shop.
