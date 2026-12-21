import Foundation

/// Conservative decision policy for Vision feature-print distances.
/// Distances are not probabilities. This gate intentionally prefers an unknown result
/// over a confident-looking but ambiguous SKU assignment.
enum FeaturePrintMatchPolicy {
    struct Candidate: Equatable {
        let variantId: String
        let distance: Float
    }

    struct Decision: Equatable {
        let variantId: String
        let bestDistance: Float
        let runnerUpDistance: Float?
        let quality: Double
    }

    static let maximumDistance: Float = 0.65
    static let minimumMargin: Float = 0.06
    static let singleClassMaximumDistance: Float = 0.38

    static func decide(_ candidates: [Candidate]) -> Decision? {
        let valid = candidates.filter { !$0.variantId.isEmpty && $0.distance.isFinite && $0.distance >= 0 }
        let ranked = valid.sorted { $0.distance < $1.distance }
        guard let best = ranked.first, best.distance <= maximumDistance else { return nil }

        let runnerUp = ranked.dropFirst().first
        if let runnerUp {
            guard runnerUp.distance - best.distance >= minimumMargin else { return nil }
        } else {
            // A single enrolled SKU cannot be distinguished from an unregistered product
            // unless its visual distance is exceptionally close.
            guard best.distance <= singleClassMaximumDistance else { return nil }
        }

        // A bounded ranking quality score for UI gating only; never display as probability.
        let distanceQuality = max(0, 1 - Double(best.distance / maximumDistance))
        let separationQuality: Double
        if let runnerUp {
            separationQuality = min(1, Double((runnerUp.distance - best.distance) / minimumMargin))
        } else {
            separationQuality = 1
        }
        return Decision(variantId: best.variantId, bestDistance: best.distance,
                        runnerUpDistance: runnerUp?.distance,
                        quality: min(1, max(0, distanceQuality * separationQuality)))
    }
}
