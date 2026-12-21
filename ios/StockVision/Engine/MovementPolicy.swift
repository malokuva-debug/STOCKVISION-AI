import Foundation

/// Sale matching and alert rules. Mirrors engine/src/policy.ts.
enum MovementPolicy {
    private static func isRemoval(_ t: MovementType) -> Bool { t == .pickedUp || t == .removedUnverified }

    /// Pairs removal events with POS transactions; a line explains at most `quantity` removals.
    static func matchSales(events: [MovementEvent], transactions: [PosTransaction], windowMs: Double = 120_000)
        -> (matches: [(eventId: String, txnId: String)], unmatchedEventIds: [String]) {
        var remaining: [String: [String: Int]] = [:]
        for t in transactions {
            var m: [String: Int] = [:]
            for l in t.lines { m[l.label, default: 0] += l.quantity }
            remaining[t.id] = m
        }
        var matches: [(eventId: String, txnId: String)] = []
        var unmatched: [String] = []
        let removals = events.filter { isRemoval($0.type) && $0.label != nil }
            .sorted { $0.timestampMs != $1.timestampMs ? $0.timestampMs < $1.timestampMs : $0.id < $1.id }
        for e in removals {
            guard let label = e.label else { continue }
            var best: PosTransaction?
            var bestGap = Double.infinity
            for t in transactions {
                let left = remaining[t.id]?[label] ?? 0
                let gap = abs(t.occurredMs - e.timestampMs)
                if left > 0 && gap <= windowMs && (gap < bestGap || (gap == bestGap && best != nil && t.id < best!.id)) {
                    best = t; bestGap = gap
                }
            }
            if let best {
                remaining[best.id]?[label, default: 0] -= 1
                matches.append((e.id, best.id))
            } else {
                unmatched.append(e.id)
            }
        }
        return (matches, unmatched)
    }

    /// Removals that deserve an alert: monitored zone, older than the grace period, unexplained, not undone.
    static func removalsNeedingAlert(events: [MovementEvent], zones: [EngineZone], matchedEventIds: Set<String>,
                                     nowMs: Double, graceMs: Double = 120_000) -> [MovementEvent] {
        let byId = Dictionary(uniqueKeysWithValues: zones.map { ($0.id, $0) })
        return events.filter { e in
            guard isRemoval(e.type), let zoneId = e.zoneId, let zone = byId[zoneId] else { return false }
            if !zone.monitored || zone.kind == .restricted { return false }
            if nowMs - e.timestampMs < graceMs || matchedEventIds.contains(e.id) { return false }
            let undone = events.contains { o in
                o.timestampMs > e.timestampMs &&
                ((o.type == .returned && o.trackId == e.trackId) || (o.type == .placed && o.label == e.label && o.zoneId == e.zoneId))
            }
            return !undone
        }
    }

    /// Anything placed in, moved into, or taken from a restricted zone alerts immediately.
    static func restrictedZoneAlerts(events: [MovementEvent], zones: [EngineZone]) -> [MovementEvent] {
        let restricted = Set(zones.filter { $0.kind == .restricted }.map { $0.id })
        return events.filter { $0.zoneId.map { restricted.contains($0) } ?? false }
    }
}
