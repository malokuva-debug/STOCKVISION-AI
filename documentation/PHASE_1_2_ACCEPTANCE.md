# Phase 1–2 acceptance checklist

## Catalogue
- [x] Create a product with a category and optional brand.
- [x] Edit a product name and brand.
- [x] Archive a product without physically deleting its record.
- [x] Create and list multiple variants under a product.
- [x] Add a reference image to a selected variant.

## Reference-image input controls
- Android: allow JPEG, PNG, WebP and HEIC; reject unknown MIME types, files over 20 MB, undecodable images, and dimensions outside 1–12,000 pixels. Copy to app-private files; save SHA-256 in the database.
- iOS: decode as UIImage; reject invalid, over-20-MB, or over-12,000-pixel images; normalize to JPEG; atomically save with complete file protection; save SHA-256 in the database.
- Both: the selected image is linked to a variant, not merely to the product name. The source URI / Photos library asset is not retained as the stored reference path.

## Still required before release
- Build and run on supported physical devices.
- Confirm SQLCipher is the SQLite implementation actually linked on each platform; wrong-key open must fail.
- Add authenticated user/session handling and role-based permissions.
- Add photo preview, replacement, deletion, integrity re-check and orphan cleanup.
- Add automated validation, migration, uniqueness, backup/restore and transaction tests.
- Confirm Android photo-file encryption at rest; app-private storage alone is not equivalent to encrypted storage.
