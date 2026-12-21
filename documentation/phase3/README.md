# Phase 3 package

- `PHASE_3_VISION_PIPELINE.md` — architecture, trust boundaries, and what is/isn't implemented.
- `PHASE_3_TEST_PLAN.md` — automated, device, and model-evaluation acceptance plan.

Source adapters:
- Android: `android/app/src/main/java/ai/stockvision/vision/`
- iOS: `ios/StockVision/Vision/`

The detector protocols are intentionally unimplemented until a SKU-specific model and its license are selected. Do not interpret a proposal as a verified stock count until an operator confirms it.
