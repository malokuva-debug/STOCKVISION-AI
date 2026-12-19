package ai.stockvision.vision

import kotlin.math.max
import kotlin.math.min

/** Normalized image coordinates. All values must be finite and within [0, 1]. */
data class NormalizedBox(val left: Float, val top: Float, val right: Float, val bottom: Float) {
    init {
        require(listOf(left, top, right, bottom).all { it.isFinite() && it in 0f..1f })
        require(right > left && bottom > top) { "Detection box must have positive area" }
    }

    val area: Float get() = (right - left) * (bottom - top)

    fun intersectionOverUnion(other: NormalizedBox): Float {
        val x1 = max(left, other.left)
        val y1 = max(top, other.top)
        val x2 = min(right, other.right)
        val y2 = min(bottom, other.bottom)
        val intersection = max(0f, x2 - x1) * max(0f, y2 - y1)
        val union = area + other.area - intersection
        return if (union <= 0f) 0f else intersection / union
    }
}

data class CatalogReference(
    val variantId: String,
    val productName: String,
    val variantName: String,
    val imagePath: String,
    val sha256: String
)

data class Detection(
    val label: String,
    val confidence: Float,
    val box: NormalizedBox,
    val matchedVariantId: String? = null,
    val matchConfidence: Float? = null,
    val unknownReason: String? = null,
    val id: String = java.util.UUID.randomUUID().toString()
) {
    init {
        require(label.isNotBlank())
        require(confidence.isFinite() && confidence in 0f..1f)
        require(matchConfidence == null || (matchConfidence.isFinite() && matchConfidence in 0f..1f))
    }
}

data class VariantCountProposal(
    val variantId: String,
    val productLabel: String,
    val detectedCount: Int,
    val confidence: Float,
    val detectionIds: List<String>,
    val status: ReviewStatus = ReviewStatus.PENDING
) {
    init {
        require(variantId.isNotBlank() && productLabel.isNotBlank())
        require(detectedCount >= 0)
        require(confidence.isFinite() && confidence in 0f..1f)
    }
}

enum class ReviewStatus { PENDING, ACCEPTED, CORRECTED, REJECTED }

/** No detector implementation is bundled until a licensed, product-appropriate model is selected. */
interface OnDeviceProductDetector {
    suspend fun detect(imageBytes: ByteArray, references: List<CatalogReference>): List<Detection>
}


/** Removes duplicate same-label boxes caused by repeated/overlapping proposals. */
object DetectionDeduplicator {
    fun suppress(detections: List<Detection>, iouThreshold: Float = 0.65f): List<Detection> {
        require(iouThreshold.isFinite() && iouThreshold in 0f..1f)
        val kept = mutableListOf<Detection>()
        detections.sortedByDescending { it.confidence }.forEach { candidate ->
            val duplicate = kept.any { existing ->
                existing.label.equals(candidate.label, ignoreCase = true) &&
                    existing.box.intersectionOverUnion(candidate.box) >= iouThreshold
            }
            if (!duplicate) kept += candidate
        }
        return kept
    }
}

/** Pure domain layer: turns model output into reviewable proposals; it never writes stock. */
object InventoryProposalBuilder {
    const val MIN_OBJECT_CONFIDENCE = 0.45f
    const val MIN_PRODUCT_MATCH_CONFIDENCE = 0.70f

    fun build(detections: List<Detection>, variantNames: Map<String, String>): List<VariantCountProposal> {
        val matched = detections.filter { detection ->
            detection.confidence >= MIN_OBJECT_CONFIDENCE &&
                detection.matchedVariantId != null &&
                (detection.matchConfidence ?: 0f) >= MIN_PRODUCT_MATCH_CONFIDENCE &&
                variantNames.containsKey(detection.matchedVariantId)
        }
        return matched.groupBy { it.matchedVariantId!! }.map { (variantId, group) ->
            val stableIds = group.map { it.id }
            VariantCountProposal(
                variantId = variantId,
                productLabel = variantNames.getValue(variantId),
                detectedCount = group.size,
                confidence = group.map { it.confidence * (it.matchConfidence ?: 0f) }.average().toFloat().coerceIn(0f, 1f),
                detectionIds = stableIds
            )
        }.sortedBy { it.productLabel.lowercase() }
    }
}

/** Review changes are immutable and must be explicitly confirmed by the operator. */
object InventoryProposalReview {
    fun accept(proposal: VariantCountProposal): VariantCountProposal {
        require(proposal.status == ReviewStatus.PENDING)
        return proposal.copy(status = ReviewStatus.ACCEPTED)
    }

    fun correct(proposal: VariantCountProposal, quantity: Int): VariantCountProposal {
        require(proposal.status == ReviewStatus.PENDING)
        require(quantity >= 0)
        return proposal.copy(detectedCount = quantity, detectionIds = emptyList(), status = ReviewStatus.CORRECTED)
    }

    fun reject(proposal: VariantCountProposal): VariantCountProposal {
        require(proposal.status == ReviewStatus.PENDING)
        return proposal.copy(status = ReviewStatus.REJECTED)
    }
}
