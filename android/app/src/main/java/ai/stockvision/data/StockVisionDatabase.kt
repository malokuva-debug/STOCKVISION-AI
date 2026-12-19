package ai.stockvision.data

import android.content.Context
import androidx.room.Database
import androidx.room.Room
import androidx.room.RoomDatabase
import net.sqlcipher.database.SQLiteDatabase
import net.sqlcipher.database.SupportFactory
import ai.stockvision.security.DatabaseKeyStore

@Database(entities=[CategoryEntity::class, ProductEntity::class, ProductVariantEntity::class, ProductReferenceImageEntity::class, InventoryEntity::class, StockMovementEntity::class], version=2, exportSchema=true)
abstract class StockVisionDatabase : RoomDatabase() {
    abstract fun dao(): StockVisionDao
    companion object {
        private val MIGRATION_1_2 = object : androidx.room.migration.Migration(1, 2) {
            override fun migrate(db: androidx.sqlite.db.SupportSQLiteDatabase) {
                db.execSQL("CREATE UNIQUE INDEX IF NOT EXISTS index_products_barcode ON products(barcode)")
            }
        }
        @Volatile private var instance: StockVisionDatabase? = null
        fun get(context: Context): StockVisionDatabase = instance ?: synchronized(this) {
            instance ?: run {
                SQLiteDatabase.loadLibs(context)
                Room.databaseBuilder(context, StockVisionDatabase::class.java, "stockvision.db")
                    .addMigrations(MIGRATION_1_2)
                    .openHelperFactory(SupportFactory(DatabaseKeyStore.getOrCreate(context))).build().also { instance = it }
            }
        }
    }
}
