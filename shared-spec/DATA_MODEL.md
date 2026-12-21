# Data model

UUID primary keys; UTC timestamps; explicit units.

- Category(id, name, parentId?, isActive, createdAt)
- Product(id, name, brand?, categoryId, manufacturer?, barcode?, notes?, isActive, createdAt, updatedAt)
- ProductVariant(id, productId, name, volumeMl?, packagingType?, barcode?, unitOfMeasure, isActive)
- ProductReferenceImage(id, variantId, relativePath, viewAngle?, lighting?, sha256, createdAt)
- InventoryItem(id, variantId, locationId?, quantity, unit, minimumQuantity?, maximumQuantity?, purchaseCost?, sellingPrice?, expirationDate?, lastCountedAt?)
- StockMovement(id, variantId, previousQuantity, newQuantity, difference, reason, source, userId?, createdAt)

Reference images belong to a variant. Image bytes live in private app storage; the DB stores relative paths and hashes. Product removal is soft deletion. Inventory adjustments must create a movement record in the same transaction. A future AI scan is only a proposal until an authorized person confirms it.
