import XCTest
@testable import StockVision

final class FeaturePrintMatchPolicyTests: XCTestCase {
    func testClearWinnerIsAccepted() {
        let result = FeaturePrintMatchPolicy.decide([
            .init(variantId: "cola-330", distance: 0.20),
            .init(variantId: "cola-zero-330", distance: 0.34)
        ])
        XCTAssertEqual(result?.variantId, "cola-330")
        XCTAssertGreaterThan(result?.quality ?? 0, 0)
    }

    func testNearTieRemainsUnknown() {
        let result = FeaturePrintMatchPolicy.decide([
            .init(variantId: "cola", distance: 0.30),
            .init(variantId: "fanta", distance: 0.34)
        ])
        XCTAssertNil(result)
    }

    func testSingleSkuRequiresVeryCloseMatch() {
        XCTAssertNil(FeaturePrintMatchPolicy.decide([.init(variantId: "water", distance: 0.50)]))
        XCTAssertEqual(FeaturePrintMatchPolicy.decide([.init(variantId: "water", distance: 0.20)])?.variantId, "water")
    }

    func testInvalidDistancesAreIgnored() {
        XCTAssertNil(FeaturePrintMatchPolicy.decide([.init(variantId: "water", distance: .nan)]))
        XCTAssertNil(FeaturePrintMatchPolicy.decide([.init(variantId: "", distance: 0.1)]))
    }
}
