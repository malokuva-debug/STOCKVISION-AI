package ai.stockvision.data

val starterCategories = listOf("Drinks & Beverages", "Coffee & Hot Drinks", "Milk & Dairy", "Food", "Bar Supplies", "Cleaning & Consumables", "General Supplies")

suspend fun seedStarterCategories(dao: StockVisionDao) {
    starterCategories.forEach { name ->
        try { dao.insertCategory(CategoryEntity(java.util.UUID.randomUUID().toString(), name)) }
        catch (_: androidx.sqlite.db.SupportSQLiteConstraintException) { /* already seeded */ }
    }
}
