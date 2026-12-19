# Phase 3 test plan

## Automated domain tests
- Reject normalized boxes with NaN/infinite/out-of-range coordinates or zero/negative area.
- Validate IoU for disjoint, identical, and partially overlapping boxes.
- Ignore object detections below 0.45 confidence.
- Ignore product matches below 0.70 confidence and unknown variant IDs.
- Keep proposals pending until an explicit operator action.
- Reject negative corrected quantities and repeated review actions.
- Refuse database confirmation for pending/rejected proposals.
- Verify a successful confirmation changes one inventory row and inserts exactly one movement in the same transaction.
- Force an insert failure and verify the inventory update rolls back.

## Device scenarios
- First-run camera permission grant/deny/revoke.
- Landscape/portrait and EXIF-rotated images.
- Glare, transparent bottles, reflective cans, occlusion, stacked products, mixed brands, and near-identical sizes.
- Offline/airplane mode; no network dependency.
- Model digest mismatch, unsupported model version, missing/corrupt reference image.
- App backgrounded during inference; low memory; camera unavailable/in use by another app.
- Manual correction, rejection, cancellation, and app restart before confirmation.

## Dataset metrics
Report per-SKU precision, recall, F1, mean absolute count error, exact-count accuracy, unknown-SKU false assignment rate, and latency on the minimum supported devices. Split by physical capture session and date to avoid leakage. Do not publish a single aggregate accuracy number without per-SKU results and confidence intervals.
