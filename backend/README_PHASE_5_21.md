# Phase 5.21 — guided product photo enrollment

The existing product-variant reference-photo workflow now records structured capture conditions without introducing a schema migration.

## Capture flow
- Select a product and one of its variants in the local catalogue.
- Choose a view: front, back, left, right, top, or angled.
- Choose lighting: normal indoor, bright, or low light.
- Capture with the in-app native camera. The selected view and lighting are stored alongside the private image and SHA-256 digest.
- Imported images are tagged `imported` / `unknown`; their camera angle and lighting are not guessed.

## Data handling
- Uses the existing `reference_images.viewAngle` and `reference_images.lighting` fields.
- Images remain in the app-private `Documents/ReferenceImages/<variant-id>/` directory.
- Existing path validation, image-size checks, atomic write and SHA-256 integrity verification remain in place.
- No image is uploaded by this workflow and no customer camera footage is used for training.

## Important limitations
This phase adds capture guidance and metadata only. It does not train a model, label object bounding boxes, export a dataset, or improve measured recognition accuracy. Before training, collect multiple independent sessions per SKU, cover real packaging variants and lighting, and keep separate validation/test capture sessions. Never treat reference-image similarity as a calibrated probability or a confirmed sale.

## Validation
Swift source syntax parsing and archive integrity are checked for this phase. A full Xcode build, iOS simulator run, and physical-device camera test remain outstanding.
