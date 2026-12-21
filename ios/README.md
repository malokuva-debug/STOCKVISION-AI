# iOS setup

Requires macOS and Xcode 16+. Create a SwiftUI iOS application (deployment target iOS 17) named StockVision and add all Swift files in `StockVision/`.

Add GRDB.swift as a Swift Package and configure it to link SQLCipher. The `PRAGMA key` calls are not proof of encryption if GRDB is linked to ordinary SQLite; the SQLCipher library must be linked and verified by a wrong-key integration test. Do not ship if that test fails.


## Camera capture (Phase 3.1)

- Add `NSCameraUsageDescription` to the app target Info.plist: `STOCKVISION AI uses the camera only when you capture a shelf count or add a product reference photo on this device.`
- Add `Camera/CameraCountView.swift` to the iOS app target.
- Camera permission is requested only when Count Stock is opened. The first increment captures one still image and holds it in the review screen; it does not run inference or change inventory.
- Confirm the camera session stops when the screen is dismissed and test permission denial on a physical device.

## Phase 3.4 — Core ML SKU adapter
- Add `Vision/Runtime/CoreMLSkuDetector.swift` to the app target.
- Add `sku-model-manifest-coreml.json` and the corresponding `.mlmodel` to Copy Bundle Resources.
- The model must be a Vision-compatible object detector. The manifest's SHA-256 must match the exact `.mlmodel` file before Core ML compilation.
- The adapter is not activated by the camera screen until real model weights and active catalog variant IDs are provided.


## Phase 3.5 — catalogue review flow
- `CameraCountView(db:)` receives the app's `LocalDatabase` instance. The active product/variant catalogue and SHA-256-verified reference-photo records are loaded for each camera analysis.
- The camera attempts `CoreMLSkuDetector` only when the manifest and `.mlmodel` resource are present. Otherwise it uses generic Vision region proposals and keeps them unmatched.
- Unknown detections can be manually assigned to a catalogue variant. The operator edits the quantity and confirms each variant separately. Confirmation requires an existing inventory row and writes the stock movement in the same GRDB transaction.
- Reference photos are integrity-checked catalog/training evidence. They are not dynamically used as few-shot image embeddings; a model trained on the relevant SKU labels is still required.
- Add `Vision/Runtime/CoreMLSkuDetector.swift` to the app target. No Xcode project is included in this source package, so target membership, Info.plist camera usage text, SQLCipher linkage, and actual builds must be completed and tested in Xcode.


## Phase 3.8 — in-app product photo enrollment
- Product variants expose **Take product photo** from the catalogue. This opens the native camera (photo library fallback if a camera is unavailable), saves the image in app-private storage with file protection, and stores its SHA-256 digest in the local database.
- A per-variant photo count and collection hint encourage 3–5 examples from different angles. Existing imported photos remain supported.
- These photos are enrollment/training examples only. They do not fine-tune Core ML weights or create a live SKU classifier. Until a compatible, validated SKU model is installed, Count Stock continues to show generic regions as unknown. Do not label a variant as AI-recognized merely because reference photos exist.
- Add `NSCameraUsageDescription` as described above. Verify camera capture, permission denial, file protection, and database/file cleanup on a physical device.

## Languages

The first launch shows a language picker (every language the OS knows a name for) before the login form.
UI strings go through `tr("English text")` (`StockVision/Localization/`). A language without a translation
falls back to English. To add a language, add a `[String: String]` to `Translations.swift` (English text -> translation)
and list it in `Translations.table`. Right-to-left languages are handled automatically.

## Design

Colours, type and components live in `StockVision/Design/Theme.swift` (`SV.*`, `svCard()`, `SVPrimaryButtonStyle`).

## Phase 5.11 — Activity review actions

This increment adds a worker activity detail screen and the `0008_activity_review_and_audit.sql` migration.

Before enabling review actions, apply migrations in order through `0008` to a staging Supabase project and verify that employee JWTs contain `app_role=employee`, `location_id`, and the explicit `activities.acknowledge`, `activities.resolve`, and `activities.note` grants. The database RPC independently checks those grants and the venue scope. Owner calls are restricted to rows owned by the authenticated owner. Super-admin calls are rejected.

The detail screen intentionally reports video evidence as unavailable: migration `0007` does not provide a recording reference or signed playback endpoint. Do not expose storage paths or create a simulated player. A backend evidence service with per-request authorization and expiry enforcement is still required.

The audit and note tables are write-only to clients; read access should be added through a separately authorized owner/worker detail endpoint before showing historical notes or audit timelines. The 48-hour activity feed policy remains in force.
