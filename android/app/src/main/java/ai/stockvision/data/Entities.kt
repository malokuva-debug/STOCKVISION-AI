package ai.stockvision.data

import androidx.room.*

@Entity(tableName = "categories", indices = [Index(value = ["name"], unique = true)])
data class CategoryEntity(@PrimaryKey val id: String, val name: String, val parentId: String? = null, val isActive: Boolean = true, val createdAt: Long = System.currentTimeMillis())

@Entity(tableName = "products", indices = [Index("categoryId"), Index("name"), Index(value = ["barcode"], unique = true)])
data class ProductEntity(@PrimaryKey val id: String, val name: String, val brand: String?, val categoryId: String, val manufacturer: String?, val barcode: String?, val notes: String?, val isActive: Boolean = true, val createdAt: Long = System.currentTimeMillis(), val updatedAt: Long = System.currentTimeMillis())

@Entity(tableName = "product_variants", indices = [Index("productId"), Index(value = ["barcode"], unique = true)])
data class ProductVariantEntity(@PrimaryKey val id: String, val productId: String, val name: String, val volumeMl: Int?, val packagingType: String?, val barcode: String?, val unitOfMeasure: String = "unit", val isActive: Boolean = true)

@Entity(tableName = "reference_images", indices = [Index("variantId")])
data class ProductReferenceImageEntity(@PrimaryKey val id: String, val variantId: String, val relativePath: String, val viewAngle: String?, val lighting: String?, val sha256: String, val createdAt: Long = System.currentTimeMillis())

@Entity(tableName = "inventory", indices = [Index("variantId")])
data class InventoryEntity(@PrimaryKey val id: String, val variantId: String, val locationId: String?, val quantity: Double, val unit: String, val minimumQuantity: Double?, val maximumQuantity: Double?, val purchaseCost: Double?, val sellingPrice: Double?, val expirationDate: Long?, val lastCountedAt: Long?)

@Entity(tableName = "stock_movements", indices = [Index("variantId"), Index("createdAt")])
data class StockMovementEntity(@PrimaryKey val id: String, val variantId: String, val previousQuantity: Double, val newQuantity: Double, val difference: Double, val reason: String, val source: String, val userId: String?, val createdAt: Long = System.currentTimeMillis())
