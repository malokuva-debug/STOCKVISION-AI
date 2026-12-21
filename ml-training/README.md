# STOCKVISION AI — SKU detector training pipeline (Phase 3.6)

This is a reproducible dataset preparation and training/export scaffold. It does **not** contain a trained coffee-shop model or claim that reference photos alone provide SKU recognition.

## 1. Prepare real product imagery

1. Create a private dataset with permission to photograph the shop's stock.
2. Capture each SKU across multiple physical examples, camera distances, angles, shelf positions, lighting conditions, partial occlusion and realistic clutter.
3. Keep separate capture-session IDs for each physical scene/burst. Do not split adjacent video frames across train/validation/test.
4. Annotate every visible target package with a tight YOLO bounding box and exact class ID. Do not label a partly hidden item unless its identity is visually unambiguous; add a difficult/unknown evaluation set.
5. Aim initially for at least 200–500 varied labeled instances per SKU and 30+ independent capture groups per SKU. These are starting targets, not guarantees of adequate accuracy. Rare SKUs need more coverage.
6. Use `config/classes.example.json` as a template, save it as `config/classes.json`, replace every placeholder with the actual active variant ID from the app, and keep keys alphabetically sorted. YOLO class IDs are the zero-based alphabetical key order.

Raw layout:

```text
raw/
  images/       # jpg/png/webp source photos
  labels/       # same basename .txt, YOLO xywh normalized annotations
  groups.csv   # image,group_id; group_id is a physical scene/capture session
```

Example label row: `0 0.512 0.481 0.220 0.610` (class ID, center-x, center-y, width, height). Coordinates are normalized to 0..1. One row per visible package. Empty annotations are rejected in this initial pipeline; do not silently treat unlabeled objects as background.

## 2. Validate and split without scene leakage

```bash
cd ml-training
cp config/classes.example.json config/classes.json
# edit classes.json and populate raw/ and raw/groups.csv
python scripts/dataset_pipeline.py validate --raw raw --classes config/classes.json
python scripts/dataset_pipeline.py prepare --raw raw --classes config/classes.json --output prepared --train 0.70 --val 0.20 --test 0.10 --seed 2026
python -m unittest discover -s tests -v
```

All photos sharing a `group_id` are assigned to one split. At least three distinct capture groups are required. Keep test data untouched until final evaluation. Dataset output refuses to overwrite a non-empty directory.

## 3. Train with a separately obtained, licensed local checkpoint

Create an isolated Python environment and install `requirements.txt`. Obtain a pretrained Ultralytics YOLO detection checkpoint (`.pt`) under a license compatible with your intended use; put it locally and record its source/license. The script requires an explicit local path and does not silently download weights.

```bash
python scripts/train_export.py --data prepared/data.yaml --weights /absolute/path/to/licensed-yolo-checkpoint.pt --epochs 100 --imgsz 640 --batch 8 --device 0 --export both
```

Training, validation and export require compatible Python/PyTorch/Ultralytics dependencies and sufficient hardware. Export can fail on unsupported host platforms; run each target export in its supported environment. Preserve the run directory, checkpoint provenance, metrics and class-map with each model release.

## 4. Create the runtime manifest

After choosing an actual exported artifact, create a manifest:

```bash
python scripts/create_model_manifest.py --artifact /path/to/model.tflite --class-map prepared/class-map.json --format tflite --model-id coffee-shop-sku-detector --version 1.0.0 --width 640 --height 640 --output release/sku-model-manifest.json
```

For Core ML, point `--artifact` at the model file/package supported by the release process and set `--format coreml`. The generated SHA-256 is an integrity value, not a signature or proof of model quality. Protect releases with a signed provenance record before production use.

## 5. Critical native runtime compatibility gate

The current Android TFLite adapter expects **float32 NHWC RGB input [1,H,W,3] scaled to [0,1]**, and exactly two float32 outputs: normalized `xyxy` boxes `[1,N,4]` and probabilities `[1,N,C]`. Standard Ultralytics exports commonly use a different output tensor layout (often combined/transposed detection tensors, and potentially quantized inputs). **Do not bundle an Ultralytics TFLite export into the current adapter without inspecting tensors and implementing/testing a matching decoder.**

The iOS adapter expects a Core ML object detector that Vision can expose as `VNRecognizedObjectObservation`. Confirm this with the exact exported model on the target iOS version. A Core ML package that returns raw tensors is not automatically compatible.

Before activation, add golden-image tests that compare Python reference inference with Android/iOS outputs, including coordinate transforms, NMS, class order, scores and per-class IDs. Verify model hash, dimensions, output signature, active variant IDs and confidence calibration. Any mismatch must fail closed to manual review.

## 6. Evaluation gates for inventory use

Report per-SKU precision, recall, false positives per shelf image, missed-item rate, count MAE, exact-count accuracy, unknown rate and performance under occlusion. Evaluate on held-out capture sessions and different days/lighting. Calibrate thresholds on validation data, never on the final test set. A good aggregate mAP does not prove accurate stock counts. Require operator confirmation until each SKU passes agreed acceptance thresholds.

## Privacy and safety

Keep datasets on controlled storage; avoid faces, customer records, POS/payment displays and other personal information. Do not upload shop imagery to third-party services without explicit authorization. No model, dataset or actual SKU performance is bundled by this phase.


## Phase 5.20 dataset integrity notes

The splitter is class-aware but cannot manufacture diversity: if a SKU appears in too few independent scenes, collect more images rather than weakening the split. SHA-256 catches byte-identical duplicates only; resized or recompressed near-duplicates still require careful capture-session IDs and manual review. A clean split is not proof of model accuracy.
