package ai.stockvision.vision

import ai.stockvision.data.StockVisionDao

/** The only bridge from AI review to stock mutation. Pending/rejected proposals cannot be committed. */
class InventoryConfirmationService(private val dao: StockVisionDao) {
    suspend fun confirm(proposal: VariantCountProposal, userId: String?) {
        require(proposal.status == ReviewStatus.ACCEPTED || proposal.status == ReviewStatus.CORRECTED) {
            "Only an accepted or manually corrected proposal can update stock"
        }
        val current = dao.inventoryForVariant(proposal.variantId)
            ?: throw IllegalStateException("No inventory record exists for ${proposal.productLabel}; create opening stock first")
        dao.confirmAdjustment(
            current = current,
            newQuantity = proposal.detectedCount.toDouble(),
            reason = "Camera count reviewed by operator",
            source = "camera_ai_review",
            userId = userId
        )
    }
}
