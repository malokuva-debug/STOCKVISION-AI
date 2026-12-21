package ai.stockvision.vision

import org.junit.Assert.*
import org.junit.Test

class DetectionContractsTest {
    @Test fun overlappingBoxesHaveExpectedIou() {
        val a = NormalizedBox(0f, 0f, 0.5f, 0.5f)
        val b = NormalizedBox(0.25f, 0.25f, 0.75f, 0.75f)
        assertEquals(1f / 7f, a.intersectionOverUnion(b), 0.0001f)
    }

    @Test fun lowConfidenceAndUnmatchedDetectionsAreNotCounted() {
        val detections = listOf(
            Detection("bottle", 0.9f, NormalizedBox(0f, 0f, 0.2f, 0.2f), "cola-330", 0.95f),
            Detection("bottle", 0.3f, NormalizedBox(0.3f, 0f, 0.5f, 0.2f), "cola-330", 0.95f),
            Detection("bottle", 0.9f, NormalizedBox(0.6f, 0f, 0.8f, 0.2f), null, null)
        )
        val result = InventoryProposalBuilder.build(detections, mapOf("cola-330" to "Cola 330 ml"))
        assertEquals(1, result.size)
        assertEquals(1, result.single().detectedCount)
        assertEquals(ReviewStatus.PENDING, result.single().status)
    }

    @Test fun unknownDetectionCannotBecomeAutomaticProposalButCanBeManuallyCorrected() {
        val unknown = Detection("generic-object", 0.94f, NormalizedBox(0f, 0f, 0.2f, 0.2f), unknownReason = "Unmapped label")
        assertTrue(InventoryProposalBuilder.build(listOf(unknown), mapOf("cola-330" to "Cola 330 ml")).isEmpty())
        val manual = VariantCountProposal("cola-330", "Cola 330 ml", 1, 0.94f, listOf(unknown.id))
        val corrected = InventoryProposalReview.correct(manual, 1)
        assertEquals(ReviewStatus.CORRECTED, corrected.status)
        assertEquals(1, corrected.detectedCount)
    }

    @Test fun correctionRequiresNonNegativeQuantityAndDoesNotAutoCommit() {
        val proposal = VariantCountProposal("water-500", "Water 500 ml", 4, 0.82f, listOf("a", "b", "c", "d"))
        val corrected = InventoryProposalReview.correct(proposal, 3)
        assertEquals(3, corrected.detectedCount)
        assertEquals(ReviewStatus.CORRECTED, corrected.status)
        assertThrows(IllegalArgumentException::class.java) { InventoryProposalReview.correct(proposal, -1) }
    }
}
