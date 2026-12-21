# Phase 5.19 — conservative SKU recognition and dataset quality gates

## Changes

- `FeaturePrintMatchPolicy` rejects weak and ambiguous Vision feature-print matches. A multi-SKU match must be under the maximum distance and separated from the runner-up by a minimum margin. A single-SKU catalogue requires a substantially closer match because an unregistered product cannot otherwise be distinguished from the only enrolled SKU.
- `FeaturePrintIndex` now aggregates up to the three closest reference examples per SKU instead of trusting one nearest reference image. This reduces sensitivity to a single unusually similar photo.
- The returned `confidence` field remains a bounded ranking-quality score for existing UI compatibility. It is **not** a calibrated probability, model accuracy, or proof of product identity. Unknown/ambiguous crops remain unlabelled and require operator review.
- Dataset validation now requires every SKU class to occur in at least three independent capture groups. Group-based splitting then keeps each capture session entirely within one of train/validation/test, reducing near-duplicate leakage.

## Validation

Run from repository root:

```bash
python3 -m unittest discover -s ml-training/tests -v
python3 -m py_compile ml-training/scripts/dataset_pipeline.py
```

The iOS XCTest suite includes `FeaturePrintMatchPolicyTests.swift`; run it with the generated Xcode workspace on macOS. This Linux environment cannot execute Vision/Core ML or perform an Xcode build.

## Operator guidance

- Enroll several reference photos per SKU: front, side, label, different lighting and realistic shelf distance.
- Do not reuse burst frames or the same capture session across dataset splits. Use a new capture group for each independent session/location/lighting setup.
- Treat all AI matches as reviewable suggestions until a labelled Kosovo venue dataset has been trained and evaluated on a held-out test set.
- Never create a sale or decrement stock from a visual match alone. Inventory changes still require the existing explicit review/POS workflow.

## Not included

No pretrained model weights were added, no model was trained in this phase, and no real-world SKU accuracy is claimed. No customer photos are uploaded for training. The recognition path remains on-device.
