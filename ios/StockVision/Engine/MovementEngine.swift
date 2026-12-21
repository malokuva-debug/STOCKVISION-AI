import Foundation

struct MovementConfig {
    /// how long a product must stay in a zone before it counts as placed / moved / returned
    var settleMs = 800.0
    /// how long a product must stay outside every zone before it counts as picked up
    var exitMs = 500.0
    /// a product that vanishes in place may come back within this time without any event
    var occlusionGraceMs = 4000.0
    /// minimum overlap to treat a reappearing product as the same object
    var reidIou = 0.4
    /// below this label confidence a settled product is reported as unknown
    var unknownConfidence = 0.6
    /// at or above this label confidence an event is "estimated" instead of "needs_confirmation"
    var estimatedConfidence = 0.8
    /// products already in view when the engine starts are the baseline, not placements
    var warmupMs = 2000.0
}

/// Turns tracked objects into inventory movement events. Mirrors engine/src/movement.ts.
/// It never emits a sale: a disappearing product is only ever "picked up" or "removed (unverified)".
/// Events produced here are never "confirmed"; only a person or a POS match can confirm.
final class MovementEngine {
    private struct State {
        var settled: String?
        var candidate: String?        // zone id, "" = outside every zone, nil = none
        var candidateSince = 0.0
        var pickedFrom: String?
        var announcedUnknown = false
        var baseline = false
    }
    private struct Loss {
        var label: String?
        var confidence: Double
        var zoneId: String
        var box: EngineBox
        var lostAtMs: Double
        var trackId: Int
    }

    private let config: MovementConfig
    private(set) var zones: [EngineZone]
    private var startMs: Double?
    private var states: [Int: State] = [:]
    private var losses: [Loss] = []
    private var seq = 0
    private let idFactory: (Int) -> String

    /// `idFactory` receives a running counter. In the app it returns a random UUID so event ids are
    /// globally unique and uploads are idempotent; tests use the default "e1", "e2", ...
    init(zones: [EngineZone], config: MovementConfig = MovementConfig(), idFactory: @escaping (Int) -> String = { "e\($0)" }) {
        self.zones = zones; self.config = config; self.idFactory = idFactory
    }

    func setZones(_ zones: [EngineZone]) { self.zones = zones }

    func update(tracks: [EngineTrack], ended: [EngineTrack], nowMs: Double) -> [MovementEvent] {
        if startMs == nil { startMs = nowMs }
        var out: [MovementEvent] = []

        for t in ended {
            let st = states.removeValue(forKey: t.id)
            if let st, let zone = st.settled {
                losses.append(Loss(label: t.label, confidence: t.labelConfidence, zoneId: zone, box: t.box, lostAtMs: t.lastSeenMs, trackId: t.id))
            }
        }

        for t in tracks.sorted(by: { $0.id < $1.id }) where t.isConfirmed && t.visible {
            var st: State
            if let existing = states[t.id] {
                st = existing
            } else {
                st = State()
                st.baseline = t.firstSeenMs - (startMs ?? nowMs) < config.warmupMs
                if let idx = matchLoss(t) {
                    st.settled = losses[idx].zoneId
                    st.baseline = false
                    losses.remove(at: idx)
                }
            }
            step(t, &st, nowMs, &out)
            states[t.id] = st
        }

        // Products that vanished in place and never came back: report, but never as a sale.
        var remaining: [Loss] = []
        for l in losses {
            if nowMs - l.lostAtMs <= config.occlusionGraceMs {
                remaining.append(l)
            } else {
                out.append(make(.removedUnverified, l.trackId, l.label, l.confidence, l.zoneId, nil, nowMs, .unverified))
            }
        }
        losses = remaining
        return out
    }

    private func matchLoss(_ t: EngineTrack) -> Int? {
        var best: Int?
        var bestIou = config.reidIou
        for (i, l) in losses.enumerated() {
            let compatible = l.label == nil || t.label == nil || l.label == t.label
            let v = EngineGeometry.iou(l.box, t.box)
            if compatible && v >= bestIou { best = i; bestIou = v }
        }
        return best
    }

    private func step(_ t: EngineTrack, _ st: inout State, _ nowMs: Double, _ out: inout [MovementEvent]) {
        let zone = EngineGeometry.zoneAt(t.box.center, zones)
        let cz = zone?.id
        if cz == st.settled {
            st.candidate = nil
        } else {
            let key = cz ?? ""
            if st.candidate != key { st.candidate = key; st.candidateSince = nowMs }
            if nowMs - st.candidateSince >= (cz != nil ? config.settleMs : config.exitMs) {
                if let cz {
                    if st.settled == nil {
                        if st.baseline && st.pickedFrom == nil {
                            // already on the counter when scanning started: part of the baseline, not a placement
                        } else if st.pickedFrom == nil {
                            out.append(fromTrack(.placed, t, cz, nil, nowMs))
                        } else if cz == st.pickedFrom {
                            out.append(fromTrack(.returned, t, cz, st.pickedFrom, nowMs))
                        } else {
                            out.append(fromTrack(.moved, t, cz, st.pickedFrom, nowMs))
                        }
                        st.pickedFrom = nil
                    } else {
                        out.append(fromTrack(.moved, t, cz, st.settled, nowMs))
                    }
                    st.settled = cz
                    st.baseline = false
                } else if let settled = st.settled {
                    out.append(fromTrack(.pickedUp, t, settled, nil, nowMs))
                    st.pickedFrom = settled
                    st.settled = nil
                }
                st.candidate = nil
            }
        }
        if let settled = st.settled, !st.announcedUnknown, t.label == nil || t.labelConfidence < config.unknownConfidence {
            st.announcedUnknown = true
            out.append(fromTrack(.unknownProduct, t, settled, nil, nowMs))
        }
    }

    private func fromTrack(_ type: MovementType, _ t: EngineTrack, _ zoneId: String, _ from: String?, _ nowMs: Double) -> MovementEvent {
        var v: Verification = (t.label != nil && t.labelConfidence >= config.estimatedConfidence) ? .estimated : .needsConfirmation
        if type == .unknownProduct { v = .needsConfirmation }
        return make(type, t.id, t.label, t.labelConfidence, zoneId, from, nowMs, v)
    }

    private func make(_ type: MovementType, _ trackId: Int, _ label: String?, _ confidence: Double, _ zoneId: String?,
                      _ from: String?, _ nowMs: Double, _ v: Verification) -> MovementEvent {
        seq += 1
        return MovementEvent(id: idFactory(seq), type: type, trackId: trackId, label: label, confidence: confidence,
                             zoneId: zoneId, fromZoneId: from, timestampMs: nowMs, verification: v)
    }
}
