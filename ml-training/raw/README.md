# Raw dataset input

Place original photos in `images/` and YOLO detection label files in `labels/` using the same basename.
Each label line: `class_id x_center y_center width height` where coordinates are normalized to 0..1.
Create `groups.csv` in this directory with columns `image,group_id`. `group_id` must identify a capture session/burst/physical scene. All images from the same scene must share a group ID so near-duplicate frames cannot leak across train/validation/test.

Do not put customer faces, payment screens, receipts, or unrelated personal data in the dataset. Obtain permission for photos and use only product/stock imagery. Keep original images private.
