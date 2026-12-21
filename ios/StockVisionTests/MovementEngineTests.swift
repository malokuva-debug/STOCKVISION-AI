import XCTest
@testable import StockVision

/// Runs the same scenarios as engine/test/engine.test.ts (shared file engine/test/scenarios.json).
final class MovementEngineTests: XCTestCase {
    private struct Fixtures: Decodable {
        struct Frame: Decodable { var t: Double; var dets: [EngineDetection] }
        struct Expect: Decodable { var type: MovementType; var label: String?; var zoneId: String?; var fromZoneId: String?; var verification: Verification }
        struct Scenario: Decodable { var name: String; var frames: [Frame]; var expect: [Expect] }
        var zones: [EngineZone]
        var scenarios: [Scenario]
    }

    private func loadFixtures() throws -> Fixtures {
        // .../ios/StockVisionTests/MovementEngineTests.swift -> repo root
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let data = try Data(contentsOf: root.appendingPathComponent("engine/test/scenarios.json"))
        return try JSONDecoder().decode(Fixtures.self, from: data)
    }

    func testSharedScenarios() throws {
        let fixtures = try loadFixtures()
        XCTAssertFalse(fixtures.scenarios.isEmpty)
        for sc in fixtures.scenarios {
            let tracker = ObjectTracker()
            let engine = MovementEngine(zones: fixtures.zones)
            var events: [MovementEvent] = []
            for f in sc.frames {
                let r = tracker.update(f.dets, nowMs: f.t)
                events += engine.update(tracks: r.tracks, ended: r.ended, nowMs: f.t)
            }
            XCTAssertEqual(events.count, sc.expect.count, "\(sc.name): event count")
            for (got, want) in zip(events, sc.expect) {
                XCTAssertEqual(got.type, want.type, "\(sc.name): type")
                XCTAssertEqual(got.label, want.label, "\(sc.name): label")
                XCTAssertEqual(got.zoneId, want.zoneId, "\(sc.name): zone")
                XCTAssertEqual(got.fromZoneId, want.fromZoneId, "\(sc.name): from zone")
                XCTAssertEqual(got.verification, want.verification, "\(sc.name): verification")
            }
        }
    }

    func testSaleMatchingNeverInventsSales() {
        func ev(_ id: String, _ t: Double, _ track: Int = 1, label: String = "cola") -> MovementEvent {
            MovementEvent(id: id, type: .pickedUp, trackId: track, label: label, confidence: 0.9, zoneId: "counter",
                          fromZoneId: nil, timestampMs: t, verification: .estimated)
        }
        let events = [ev("a", 1000), ev("b", 2000, 2)]
        let r = MovementPolicy.matchSales(events: events, transactions: [PosTransaction(id: "t1", occurredMs: 1500, lines: [("cola", 1)])])
        XCTAssertEqual(r.matches.count, 1)
        XCTAssertEqual(r.matches.first?.eventId, "a")
        XCTAssertEqual(r.unmatchedEventIds, ["b"])
        let wrong = MovementPolicy.matchSales(events: [ev("a", 0)], transactions: [PosTransaction(id: "t", occurredMs: 10, lines: [("fanta", 1)])])
        XCTAssertTrue(wrong.matches.isEmpty)
    }

    func testGeometry() {
        let a = EngineBox(left: 0, top: 0, right: 1, bottom: 1), b = EngineBox(left: 0.5, top: 0, right: 1.5, bottom: 1)
        XCTAssertEqual(EngineGeometry.iou(a, b), 1.0 / 3.0, accuracy: 1e-9)
        let sq = [EnginePoint(x: 0, y: 0), EnginePoint(x: 1, y: 0), EnginePoint(x: 1, y: 1), EnginePoint(x: 0, y: 1)]
        XCTAssertTrue(EngineGeometry.pointInPolygon(EnginePoint(x: 0.5, y: 0.5), sq))
        XCTAssertFalse(EngineGeometry.pointInPolygon(EnginePoint(x: 1.5, y: 0.5), sq))
    }
}
