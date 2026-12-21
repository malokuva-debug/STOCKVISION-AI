package ai.stockvision.vision

import android.content.Context
import ai.stockvision.data.StockVisionDatabase
import ai.stockvision.data.ReferenceImageStore

/** Loads active SKU identities and only reference photos whose private-file SHA-256 verifies. */
class CatalogRecognitionRepository(private val context: Context) {
    suspend fun load(): CatalogSnapshot {
        val rows = StockVisionDatabase.get(context).dao().activeCatalogReferenceRows()
        val names = linkedMapOf<String, String>()
        val references = mutableListOf<CatalogReference>()
        val activeIds = rows.map { it.variantId }.toSet()
        rows.forEach { row ->
            names[row.variantId] = "${row.productName} — ${row.variantName}"
            val path = row.relativePath
            val hash = row.sha256
            if (path != null && hash != null) {
                val entity = ai.stockvision.data.ProductReferenceImageEntity(
                    id = "catalog-${row.variantId}-${hash.take(12)}", variantId = row.variantId,
                    relativePath = path, viewAngle = null, lighting = null, sha256 = hash
                )
                if (ReferenceImageStore.verify(context, entity)) {
                    references += CatalogReference(row.variantId, row.productName, row.variantName, path, hash)
                }
            }
        }
        return CatalogSnapshot(activeIds, names, references, rows.map { it.variantId }.distinct().size)
    }
    /** Ranks a cropped region against verified, locally enrolled product examples. */
    fun rankLearnedExamples(region: android.graphics.Bitmap, snapshot: CatalogSnapshot, limit: Int = 5): List<FewShotVisualMatcher.Match> {
        val examples = snapshot.verifiedReferences.mapNotNull { reference ->
            val entity = ai.stockvision.data.ProductReferenceImageEntity(
                id = "catalog-${reference.variantId}-${reference.sha256.take(12)}", variantId = reference.variantId,
                relativePath = reference.imagePath, viewAngle = null, lighting = null, sha256 = reference.sha256
            )
            if (!ReferenceImageStore.verify(context, entity)) null
            else FewShotVisualMatcher.Example(reference.variantId, ReferenceImageStore.file(context, reference.imagePath))
        }
        return FewShotVisualMatcher.rank(region, examples, limit)
    }

}

data class CatalogSnapshot(
    val activeVariantIds: Set<String>,
    val variantNames: Map<String, String>,
    val verifiedReferences: List<CatalogReference>,
    val activeVariantCount: Int
)

