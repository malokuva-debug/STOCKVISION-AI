# Phase 2 completion increment — reference-image lifecycle

This increment adds the remaining reference-image lifecycle foundations and database safeguards.

## Included
- Android SHA-256 re-verification before trusting a stored reference image.
- Android canonical-path containment checks to prevent path traversal outside app-private storage.
- Android orphan-file cleanup helper based on the database's referenced paths.
- Android reference-photo thumbnail display, integrity status, and delete action.
- iOS SHA-256 re-verification, path containment checks, orphan-file cleanup, and photo delete/preview UI.
- Unique nullable barcode index for products on both platforms (Room migration 1→2; GRDB migration v2).
- Android DAO and iOS database methods for soft-archiving variants and updating variant names/volume.
- Database uniqueness constraints remain the final guard against duplicate product and variant barcodes; UI-level barcode scanning/entry is not yet implemented.

## Important behavior
- Deleting a reference photo removes its database row and then its private file. If file removal fails, the orphan cleanup helper can remove the unreferenced file on a later maintenance pass.
- Integrity verification is explicit and returns false for missing or modified files. It does not silently rewrite the stored digest.
- Orphan cleanup must be invoked deliberately by a maintenance workflow; it is not automatically run at app launch.
- The Android cleanup helper only traverses the app-private `reference-images` directory. iOS cleanup only traverses the app's `Documents/ReferenceImages` directory.

## Not yet included
- Replace-photo workflow in the UI.
- Variant edit/archive controls in the UI (database operations are present).
- Barcode camera scanner and product/variant barcode-entry UI.
- Automated platform unit/UI tests and device builds.
