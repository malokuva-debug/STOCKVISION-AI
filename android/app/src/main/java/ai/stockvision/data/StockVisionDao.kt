package ai.stockvision.data

import androidx.room.*
import kotlinx.coroutines.flow.Flow

@Dao
data class CatalogReferenceRow(
    val variantId: String,
    val productName: String,
    val variantName: String,
    val relativePath: String?,
    val sha256: String?
)

interface StockVisionDao {
    @Query("SELECT * FROM categories WHERE isActive=1 ORDER BY name") fun observeCategories(): Flow<List<CategoryEntity>>
    @Insert(onConflict = OnConflictStrategy.ABORT) suspend fun insertCategory(value: CategoryEntity)
    @Query("SELECT * FROM products WHERE isActive=1 ORDER BY name") fun observeProducts(): Flow<List<ProductEntity>>
    @Insert(onConflict = OnConflictStrategy.ABORT) suspend fun insertProduct(value: ProductEntity)
    @Update suspend fun updateProduct(value: ProductEntity)
    @Query("SELECT * FROM products WHERE id=:id LIMIT 1") suspend fun product(id: String): ProductEntity?
    @Query("UPDATE products SET isActive=0, updatedAt=:now WHERE id=:id") suspend fun archiveProduct(id: String, now: Long = System.currentTimeMillis())
    @Insert(onConflict = OnConflictStrategy.ABORT) suspend fun insertVariant(value: ProductVariantEntity)
    @Update suspend fun updateVariant(value: ProductVariantEntity)
    @Query("SELECT * FROM product_variants WHERE id=:id LIMIT 1") suspend fun variant(id: String): ProductVariantEntity?
    @Query("SELECT * FROM product_variants WHERE productId=:productId AND isActive=1") fun observeVariants(productId: String): Flow<List<ProductVariantEntity>>
    @Insert(onConflict = OnConflictStrategy.ABORT) suspend fun insertReferenceImage(value: ProductReferenceImageEntity)
    @Query("SELECT * FROM reference_images WHERE id=:id LIMIT 1") suspend fun referenceImage(id: String): ProductReferenceImageEntity?
    @Query("SELECT * FROM reference_images WHERE variantId=:variantId ORDER BY createdAt DESC") fun observeImages(variantId: String): Flow<List<ProductReferenceImageEntity>>
    @Query("DELETE FROM reference_images WHERE id=:id") suspend fun deleteImageRecord(id: String)
    @Query("SELECT * FROM reference_images ORDER BY createdAt") suspend fun allReferenceImages(): List<ProductReferenceImageEntity>
    @Query("""SELECT v.id AS variantId, p.name AS productName, v.name AS variantName,
        r.relativePath AS relativePath, r.sha256 AS sha256
        FROM product_variants v JOIN products p ON p.id=v.productId
        LEFT JOIN reference_images r ON r.variantId=v.id
        WHERE v.isActive=1 AND p.isActive=1 ORDER BY p.name, v.name, r.createdAt DESC""")
    suspend fun activeCatalogReferenceRows(): List<CatalogReferenceRow>
    @Query("SELECT COUNT(*) FROM products WHERE barcode=:barcode AND (:excludeId IS NULL OR id != :excludeId)") suspend fun productBarcodeCount(barcode: String, excludeId: String? = null): Int
    @Query("SELECT COUNT(*) FROM product_variants WHERE barcode=:barcode AND (:excludeId IS NULL OR id != :excludeId)") suspend fun variantBarcodeCount(barcode: String, excludeId: String? = null): Int
    @Query("UPDATE product_variants SET isActive=0 WHERE id=:id") suspend fun archiveVariant(id: String)
    @Query("SELECT * FROM inventory WHERE variantId=:variantId ORDER BY lastCountedAt DESC LIMIT 1") suspend fun inventoryForVariant(variantId: String): InventoryEntity?
    @Insert(onConflict = OnConflictStrategy.ABORT) suspend fun insertInventory(value: InventoryEntity)
    @Insert(onConflict = OnConflictStrategy.ABORT) suspend fun insertMovement(value: StockMovementEntity)
    @Update suspend fun updateInventory(value: InventoryEntity)

    @Transaction
    suspend fun confirmAdjustment(current: InventoryEntity, newQuantity: Double, reason: String, source: String, userId: String?) {
        require(newQuantity >= 0.0) { "Quantity cannot be negative" }
        updateInventory(current.copy(quantity = newQuantity, lastCountedAt = System.currentTimeMillis()))
        insertMovement(StockMovementEntity(java.util.UUID.randomUUID().toString(), current.variantId, current.quantity, newQuantity, newQuantity-current.quantity, reason, source, userId))
    }
}
