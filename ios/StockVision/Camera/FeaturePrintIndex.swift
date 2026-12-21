import Foundation
import Vision
import CoreImage

/// Reference-photo index for live recognition. Feature prints of the enrolled reference photos are computed ONCE
/// (call `init` off the main thread); classifying a crop then costs a single feature-print request.
///
/// IMPORTANT: this is visual-similarity ranking, not a trained model. The score is NOT a calibrated probability,
/// so callers must treat results as suggestions and require a person to confirm.
final class FeaturePrintIndex {
    private struct Entry { let variantId: String; let print: VNFeaturePrintObservation }
    private let entries: [Entry]
    /// Compatibility alias; the decision policy owns the actual conservative threshold.
    static let maxDistance: Float = FeaturePrintMatchPolicy.maximumDistance

    var referenceCount: Int { entries.count }
    var isEmpty: Bool { entries.isEmpty }

    init(references: [(variantId: String, url: URL)]) {
        var list: [Entry] = []
        for reference in references.prefix(300) {
            guard let image = CIImage(contentsOf: reference.url) else { continue }
            let request = VNGenerateImageFeaturePrintRequest()
            request.imageCropAndScaleOption = .centerCrop
            guard (try? VNImageRequestHandler(ciImage: image).perform([request])) != nil,
                  let observation = request.results?.first as? VNFeaturePrintObservation else { continue }
            list.append(Entry(variantId: reference.variantId, print: observation))
        }
        entries = list
    }

    func classify(_ image: CGImage) -> (variantId: String, confidence: Double)? {
        guard !entries.isEmpty else { return nil }
        let request = VNGenerateImageFeaturePrintRequest()
        request.imageCropAndScaleOption = .centerCrop
        guard (try? VNImageRequestHandler(cgImage: image).perform([request])) != nil,
              let query = request.results?.first as? VNFeaturePrintObservation else { return nil }

        var distancesByVariant: [String: [Float]] = [:]
        for entry in entries {
            var distance: Float = 0
            if (try? query.computeDistance(&distance, to: entry.print)) != nil,
               distance.isFinite, distance >= 0 {
                distancesByVariant[entry.variantId, default: []].append(distance)
            }
        }

        // Use the mean of up to the three closest examples per SKU. This is less sensitive
        // to one unusually similar reference image than taking a single minimum distance.
        let candidates = distancesByVariant.map { variantId, distances -> FeaturePrintMatchPolicy.Candidate in
            let nearest = distances.sorted().prefix(3)
            let robustDistance = nearest.reduce(Float.zero, +) / Float(nearest.count)
            return FeaturePrintMatchPolicy.Candidate(variantId: variantId, distance: robustDistance)
        }
        guard let decision = FeaturePrintMatchPolicy.decide(candidates) else { return nil }
        return (decision.variantId, decision.quality)
    }
}
