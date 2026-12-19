import Foundation
import Vision
import CoreImage

/// Uses Apple's on-device Vision feature-print descriptor to compare an observed product crop
/// with user-enrolled examples. It is a ranking aid, not an object detector or calibrated SKU model.
/// Call only on a cropped candidate region and require operator confirmation until validated.
struct FewShotFeaturePrintMatcher {
    struct Example { let variantId: String; let imageURL: URL }
    struct Match { let variantId: String; let distance: Float; let examplesCompared: Int }

    func rank(candidate: CGImage, examples: [Example], limit: Int = 5) throws -> [Match] {
        guard limit > 0 else { return [] }
        let request = VNGenerateImageFeaturePrintRequest()
        request.imageCropAndScaleOption = .centerCrop
        try VNImageRequestHandler(cgImage: candidate).perform([request])
        guard let query = request.results?.first as? VNFeaturePrintObservation else { return [] }
        var distances: [String: [Float]] = [:]
        for example in examples {
            guard let image = CIImage(contentsOf: example.imageURL) else { continue }
            let refRequest = VNGenerateImageFeaturePrintRequest()
            refRequest.imageCropAndScaleOption = .centerCrop
            try VNImageRequestHandler(ciImage: image).perform([refRequest])
            guard let reference = refRequest.results?.first as? VNFeaturePrintObservation else { continue }
            var distance: Float = 0
            try query.computeDistance(&distance, to: reference)
            distances[example.variantId, default: []].append(distance)
        }
        return distances.map { Match(variantId: $0.key, distance: $0.value.min() ?? .greatestFiniteMagnitude, examplesCompared: $0.value.count) }
            .sorted { $0.distance < $1.distance }.prefix(limit).map { $0 }
    }
}
