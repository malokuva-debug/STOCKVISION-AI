import XCTest
@testable import StockVision

final class DetectionContractsTests: XCTestCase {
    func testRejectsInvalidNormalizedBox() {
        XCTAssertThrowsError(try NormalizedDetectionBox(left: 0.8, top: 0.1, right: 0.2, bottom: 0.9))
    }

    func testLowConfidenceDetectionsDoNotCreateCount() throws {
        let box = try NormalizedDetectionBox(left: 0, top: 0, right: 0.2, bottom: 0.2)
        let good = try ProductDetection(label: "bottle", confidence: 0.9, box: box, matchedVariantId: "cola", matchConfidence: 0.95)
        let weak = try ProductDetection(label: "bottle", confidence: 0.2, box: box, matchedVariantId: "cola", matchConfidence: 0.95)
        let proposals = try InventoryProposalBuilder.build([good, weak], variantNames: ["cola": "Cola 330 ml"])
        XCTAssertEqual(proposals.count, 1)
        XCTAssertEqual(proposals[0].detectedCount, 1)
        XCTAssertEqual(proposals[0].status, .pending)
    }

    func testUnknownDetectionIsNotCountedUntilManualCorrection() throws {
        let box = try NormalizedDetectionBox(left: 0, top: 0, right: 0.2, bottom: 0.2)
        let unknown = try ProductDetection(label: "generic-object", confidence: 0.94, box: box)
        let automatic = try InventoryProposalBuilder.build([unknown], variantNames: ["cola": "Cola 330 ml"])
        XCTAssertTrue(automatic.isEmpty)
        let corrected = try VariantCountProposal(variantId: "cola", productLabel: "Cola 330 ml", detectedCount: 1, confidence: 0.94, status: .corrected)
        XCTAssertEqual(corrected.status, .corrected)
    }

    func testOnlyExplicitReviewChangesProposalStatus() throws {
        let proposal = try VariantCountProposal(variantId: "water", productLabel: "Water 500 ml", detectedCount: 3, confidence: 0.8)
        let accepted = try InventoryProposalReview.accept(proposal)
        XCTAssertEqual(accepted.status, .accepted)
        XCTAssertThrowsError(try InventoryProposalReview.accept(accepted))
    }
}
