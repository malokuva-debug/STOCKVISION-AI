import Foundation
import CoreML
import Vision

/// On-device object detector (YOLO exported to Core ML by the build workflow).
/// It finds generic objects such as bottles and glasses. It never identifies a brand or SKU:
/// the operator assigns each detection to a catalogue variant and confirms the count.
final class GenericObjectDetector {
    static let modelResource = "StockCounter"
    static let shared = GenericObjectDetector()
    private var cachedModel: VNCoreMLModel?
    private let lock = NSLock()

    /// COCO classes that make sense on a bar or restaurant shelf.
    static let countableLabels: Set<String> = ["bottle", "wine glass", "cup", "bowl", "vase"]
    static let minimumConfidence: Float = 0.30

    static var isAvailable: Bool {
        Bundle.main.url(forResource: modelResource, withExtension: "mlmodelc") != nil
    }

    /// The model is loaded once and reused: reloading it for every photo was slow and memory hungry.
    func loadModelForLiveUse() throws -> VNCoreMLModel { try loadModel() }

    private func loadModel() throws -> VNCoreMLModel {
        lock.lock(); defer { lock.unlock() }
        if let cachedModel { return cachedModel }
        guard let modelURL = Bundle.main.url(forResource: Self.modelResource, withExtension: "mlmodelc") else {
            throw NSError(domain: "StockVision.Detector", code: 1,
                          userInfo: [NSLocalizedDescriptionKey: "Object detector is not bundled in this build."])
        }
        let configuration = MLModelConfiguration()
        configuration.computeUnits = .all
        let loaded = try VNCoreMLModel(for: try MLModel(contentsOf: modelURL, configuration: configuration))
        cachedModel = loaded
        return loaded
    }

    func detect(imageURL: URL) async throws -> [ProductDetection] {
        let visionModel = try loadModel()
        let request = VNCoreMLRequest(model: visionModel)
        request.imageCropAndScaleOption = .scaleFill
        let handler = VNImageRequestHandler(url: imageURL, options: [:])
        try handler.perform([request])

        let observations = (request.results as? [VNRecognizedObjectObservation]) ?? []
        var detections: [ProductDetection] = []
        for observation in observations {
            guard let top = observation.labels.first,
                  Self.countableLabels.contains(top.identifier),
                  top.confidence >= Self.minimumConfidence else { continue }
            let box = observation.boundingBox   // normalized, bottom-left origin
            let left = max(0, box.minX), right = min(1, box.maxX)
            let top1 = max(0, 1 - box.maxY), bottom = min(1, 1 - box.minY)
            guard right > left, bottom > top1,
                  let normalized = try? NormalizedDetectionBox(left: left, top: top1, right: right, bottom: bottom),
                  let detection = try? ProductDetection(label: top.identifier.capitalized,
                                                        confidence: Double(top.confidence), box: normalized) else { continue }
            detections.append(detection)
        }
        return detections
    }
}

extension GenericObjectDetector {
    /// Synchronous detection for live video frames (call off the main thread).
    /// Returns boxes in normalised top-left coordinates, countable classes only. Never a brand or SKU.
    func detectFrame(_ pixelBuffer: CVPixelBuffer, minimumConfidence: Float = 0.40) throws -> [(box: EngineBox, confidence: Double)] {
        let request = VNCoreMLRequest(model: try loadModelForLiveUse())
        request.imageCropAndScaleOption = .scaleFill
        try VNImageRequestHandler(cvPixelBuffer: pixelBuffer, orientation: .up, options: [:]).perform([request])
        var out: [(box: EngineBox, confidence: Double)] = []
        for observation in (request.results as? [VNRecognizedObjectObservation]) ?? [] {
            guard let top = observation.labels.first, Self.countableLabels.contains(top.identifier), top.confidence >= minimumConfidence else { continue }
            let b = observation.boundingBox   // bottom-left origin
            let box = EngineBox(left: max(0, b.minX), top: max(0, 1 - b.maxY), right: min(1, b.maxX), bottom: min(1, 1 - b.minY))
            if box.right > box.left && box.bottom > box.top { out.append((box, Double(top.confidence))) }
        }
        return out
    }
}
