# STOCKVISION GO — Phase 5.20: dataset integrity and stratified evaluation splits

This phase hardens the offline SKU detector training dataset pipeline. It does not include trained weights or claim product recognition accuracy.

## Changes

- Dataset splitting now accepts per-capture-group class presence and reserves independent groups so every SKU class appears in train, validation and test whenever the supplied group coverage permits it.
- Rare classes are prioritized during group assignment. Capture groups remain indivisible; images from the same physical scene/session cannot cross splits.
- Dataset validation hashes source image bytes and rejects exact duplicate image content assigned to different capture groups. This prevents simple duplicate-file leakage between train/validation/test.
- `dataset-report.json` now includes `classCaptureGroupsBySplit`, making class coverage visible before training.
- Added regression tests for per-class split coverage and cross-group exact duplicate rejection.

## Run

```bash
cd ml-training
python -m unittest discover -s tests -v
python scripts/dataset_pipeline.py validate --raw raw --classes config/classes.json
python scripts/dataset_pipeline.py prepare --raw raw --classes config/classes.json --output prepared --train 0.70 --val 0.20 --test 0.10 --seed 2026
```

If the split cannot place every SKU in every split without reusing a capture group, preparation fails with a message asking for more independent capture sessions. Do not weaken this check just to make a small dataset train.

## Limitations

- Duplicate detection is exact SHA-256 only; resized, recompressed or near-identical frames still require capture-session discipline and optional perceptual duplicate review.
- This is a dataset quality gate, not an image annotator or a model trainer by itself.
- Actual SKU precision/recall, false positives, count error and Core ML compatibility must be measured on a separate, untouched test set and a real iPhone before production use.
- Do not put customer faces, payment screens or personal data in training images. Keep venue datasets private and obtain permission from the venue owner.
