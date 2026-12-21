import Foundation

struct TrackerConfig {
    /// minimum IoU to match a detection to an existing track
    var iouThreshold = 0.3
    /// detections needed before a track is reported as confirmed (suppresses flicker)
    var confirmHits = 3
    /// a track not matched for longer than this is ended
    var maxMissMs = 1500.0
}

/// Greedy IoU tracker with label voting. Mirrors engine/src/tracker.ts exactly.
final class ObjectTracker {
    private struct Item {
        var track: EngineTrack
        var votes: [(label: String, value: Double)] = []   // insertion order matters for tie-breaking
        var obsWeight = 0.0
    }

    private var nextId = 1
    private var items: [Item] = []
    private let config: TrackerConfig

    init(config: TrackerConfig = TrackerConfig()) { self.config = config }

    func update(_ dets: [EngineDetection], nowMs: Double) -> (tracks: [EngineTrack], ended: [EngineTrack]) {
        var pairs: [(t: Int, d: Int, v: Double)] = []
        for (ti, item) in items.enumerated() {
            for (di, det) in dets.enumerated() {
                let v = EngineGeometry.iou(item.track.box, det.box)
                if v >= config.iouThreshold { pairs.append((ti, di, v)) }
            }
        }
        pairs.sort { a, b in
            if a.v != b.v { return a.v > b.v }
            if a.t != b.t { return a.t < b.t }
            return a.d < b.d
        }
        var usedT = Set<Int>(), usedD = Set<Int>()
        for p in pairs where !usedT.contains(p.t) && !usedD.contains(p.d) {
            usedT.insert(p.t); usedD.insert(p.d)
            apply(&items[p.t], dets[p.d], nowMs)
        }
        for (di, det) in dets.enumerated() where !usedD.contains(di) {
            var item = Item(track: EngineTrack(id: nextId, box: det.box, label: nil, labelConfidence: 0, isConfirmed: false,
                                               hits: 0, firstSeenMs: nowMs, lastSeenMs: nowMs, visible: true))
            nextId += 1
            apply(&item, det, nowMs)
            items.append(item)
        }
        var ended: [EngineTrack] = []
        var kept: [Item] = []
        for (i, var item) in items.enumerated() {
            let matched = usedT.contains(i) || item.track.lastSeenMs == nowMs
            item.track.visible = matched
            if !matched && nowMs - item.track.lastSeenMs > config.maxMissMs {
                ended.append(item.track)
            } else {
                kept.append(item)
            }
        }
        items = kept
        return (items.map { $0.track }, ended)
    }

    private func apply(_ item: inout Item, _ det: EngineDetection, _ nowMs: Double) {
        item.track.box = det.box
        item.track.hits += 1
        item.track.lastSeenMs = nowMs
        item.track.visible = true
        if item.track.hits >= config.confirmHits { item.track.isConfirmed = true }
        // Label voting with decay: one misread frame cannot flip a stable track, and frames with no label
        // (or a different label) lower the confidence of the winning label.
        item.obsWeight = item.obsWeight * 0.9 + 1
        for i in item.votes.indices { item.votes[i].value *= 0.9 }
        if let label = det.label {
            if let idx = item.votes.firstIndex(where: { $0.label == label }) {
                item.votes[idx].value += det.confidence
            } else {
                item.votes.append((label, det.confidence))
            }
        }
        var best: String?
        var bestV = 0.0
        for v in item.votes where v.value > bestV { best = v.label; bestV = v.value }
        item.track.label = best
        item.track.labelConfidence = best != nil ? min(1, bestV / item.obsWeight) : 0
    }
}
