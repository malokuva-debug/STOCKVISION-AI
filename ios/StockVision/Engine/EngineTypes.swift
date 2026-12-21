import Foundation

// Swift port of engine/src (the TypeScript reference). Both must pass engine/test/scenarios.json.
// Coordinates are normalised 0...1 with the origin at the top-left.

struct EngineBox: Equatable, Codable {
    var left: Double, top: Double, right: Double, bottom: Double
    var center: EnginePoint { EnginePoint(x: (left + right) / 2, y: (top + bottom) / 2) }
}
struct EnginePoint: Equatable, Codable { var x: Double, y: Double }

struct EngineDetection: Codable {
    var box: EngineBox
    var label: String?
    var confidence: Double
}

struct EngineTrack: Equatable {
    var id: Int
    var box: EngineBox
    var label: String?
    var labelConfidence: Double
    var isConfirmed: Bool
    var hits: Int
    var firstSeenMs: Double
    var lastSeenMs: Double
    /// matched to a detection in the most recent update
    var visible: Bool
}

enum EngineZoneKind: String, Codable { case counter, cashier, fridge, shelf, preparation, pickup, restricted }

struct EngineZone: Codable, Identifiable, Equatable {
    var id: String
    var name: String
    var kind: EngineZoneKind
    var polygon: [EnginePoint]
    var monitored: Bool
}

enum MovementType: String, Codable {
    case placed
    case pickedUp = "picked_up"
    case moved
    case returned
    case removedUnverified = "removed_unverified"
    case unknownProduct = "unknown_product"
}

enum Verification: String, Codable { case unverified, needsConfirmation = "needs_confirmation", estimated, confirmed }

struct MovementEvent: Identifiable, Codable, Equatable {
    var id: String
    var type: MovementType
    var trackId: Int
    var label: String?
    var confidence: Double
    var zoneId: String?
    var fromZoneId: String?
    var timestampMs: Double
    var verification: Verification
}

struct PosTransaction {
    var id: String
    var occurredMs: Double
    var lines: [(label: String, quantity: Int)]
}

// MARK: - Geometry

enum EngineGeometry {
    static func iou(_ a: EngineBox, _ b: EngineBox) -> Double {
        let w = min(a.right, b.right) - max(a.left, b.left)
        let h = min(a.bottom, b.bottom) - max(a.top, b.top)
        if w <= 0 || h <= 0 { return 0 }
        let inter = w * h
        let areaA = (a.right - a.left) * (a.bottom - a.top)
        let areaB = (b.right - b.left) * (b.bottom - b.top)
        let union = areaA + areaB - inter
        return union > 0 ? inter / union : 0
    }

    /// Ray casting.
    static func pointInPolygon(_ p: EnginePoint, _ poly: [EnginePoint]) -> Bool {
        if poly.count < 3 { return false }
        var inside = false
        var j = poly.count - 1
        for i in 0..<poly.count {
            let a = poly[i], b = poly[j]
            if (a.y > p.y) != (b.y > p.y), p.x < (b.x - a.x) * (p.y - a.y) / (b.y - a.y) + a.x { inside.toggle() }
            j = i
        }
        return inside
    }

    /// First zone (array order = priority) containing the point.
    static func zoneAt(_ p: EnginePoint, _ zones: [EngineZone]) -> EngineZone? {
        zones.first { pointInPolygon(p, $0.polygon) }
    }
}
