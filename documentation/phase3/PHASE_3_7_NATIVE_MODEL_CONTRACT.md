# Phase 3.7 — Native model output contract and evaluation gate

## What changed
- Manifest now carries `classOrder` explicitly in numeric training class-ID order; runtime never guesses class indices by alphabetically sorting labels.
- Android preprocessing uses aspect-preserving letterbox padding and maps output boxes back to the original image coordinates.
- Android TFLite adapter now accepts only `yolo_nms_xyxy_v1`: one float32 output `[1,N,6]`, each row `x1,y1,x2,y2,confidence,classIndex`, coordinates in model-input pixels, class index zero-based.
- The adapter rejects malformed rows, invalid class indices, non-finite values, invalid confidence, and degenerate boxes. It normalizes coordinates before the SKU confidence/catalog gate.
- Android manifest validates the output contract and requires `minimumTopTwoMargin=0` because NMS output contains only the winning class confidence; runner-up scores are not available.
- iOS manifest now explicitly requires `vision_object_detector_v1`; Vision inference must return `VNRecognizedObjectObservation` results or the detection set is empty/unknown.
- Ultralytics exports request NMS (`nms=True`) and manifest generation records the corresponding platform contract.

## Important compatibility caveat
Ultralytics exporter versions and target runtimes can vary in output tensor layout, coordinate scale, and Core ML metadata. The contract is intentionally strict. Inspect the actual exported artifact and run the included native smoke tests before bundling. Do not change the manifest to make an incompatible model appear compatible.

## Evaluation requirements before stock use
- Keep test capture sessions separate from training/validation sessions.
- Report per-class precision/recall, confusion matrix, missed-instance rate, duplicate count rate, and exact-count accuracy by shelf scene.
- Test partial occlusion, reflective cans, different lighting, mixed brands, and multiple package sizes.
- A SKU match remains a proposal. Operator review and explicit confirmation remain mandatory.

## Not claimed
No real SKU weights, training run, model export, Android Gradle build, iOS Xcode build, physical-device inference, or accuracy result is included in this phase.
