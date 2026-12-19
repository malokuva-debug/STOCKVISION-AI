import Foundation
import Vision
import ImageIO

/// Apple Vision rectangle-region proposal. It runs locally and returns candidate
/// package regions, not SKU identities. Product/variant matching is not inferred.
final class VisionShelfRegionDetector {
    func detect(imageURL: URL) async throws -> [ProductDetection] {
        let request = VNDetectRectanglesRequest()
        request.maximumObservations = 80
        request.minimumConfidence = 0.35
        request.minimumSize = 0.025
        request.quadratureTolerance = 25 * .pi / 180
        let handler = VNImageRequestHandler(url: imageURL, options: [:])
        try handler.perform([request])
        let proposals = try (request.results ?? []).compactMap { observation in
            let box = observation.boundingBox
            // Vision uses a normalized bottom-left origin. Convert to top-left.
            let normalized = try NormalizedDetectionBox(
                left: box.minX,
                top: 1 - box.maxY,
                right: box.maxX,
                bottom: 1 - box.minY
            )
            return try ProductDetection(
                label: "Package candidate",
                confidence: Double(observation.confidence),
                box: normalized,
                matchedVariantId: nil,
                matchConfidence: nil
            )
        }
        return Self.suppressOverlaps(proposals)
    }

    private static func suppressOverlaps(_ detections: [ProductDetection], threshold: CGFloat = 0.65) -> [ProductDetection] {
        var kept: [ProductDetection] = []
        for candidate in detections.sorted(by: { $0.confidence > $1.confidence }) {
            let duplicate = kept.contains { existing in
                let a = existing.box, b = candidate.box
                let x1 = max(a.left, b.left), y1 = max(a.top, b.top)
                let x2 = min(a.right, b.right), y2 = min(a.bottom, b.bottom)
                let intersection = max(0, x2 - x1) * max(0, y2 - y1)
                let areaA = (a.right - a.left) * (a.bottom - a.top)
                let areaB = (b.right - b.left) * (b.bottom - b.top)
                let union = areaA + areaB - intersection
                return union > 0 && intersection / union >= threshold
            }
            if !duplicate { kept.append(candidate) }
        }
        return kept
    }
}
