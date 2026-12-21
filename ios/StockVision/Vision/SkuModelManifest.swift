import Foundation
import CryptoKit

/// Manifest data is deliberately separate from model execution. A valid manifest does not mean a model exists.
struct SkuModelManifest: Decodable {
    enum ModelFormat: String, Decodable { case tflite, coreML = "coreml" }

    let modelId: String
    let version: String
    let format: ModelFormat
    let artifactFile: String
    let sha256: String
    let inputWidth: Int
    let inputHeight: Int
    let labels: [String: String] // model label -> catalog variant ID
    let classOrder: [String]
    let outputContract: String
    let minimumObjectConfidence: Double
    let minimumMatchConfidence: Double
    let minimumTopTwoMargin: Double

    enum CodingKeys: String, CodingKey {
        case modelId, version, format, artifactFile, sha256, inputWidth, inputHeight, labels, classOrder, outputContract
        case minimumObjectConfidence, minimumMatchConfidence, minimumTopTwoMargin
    }

    func validationErrors() -> [String] {
        var errors: [String] = []
        let identifier = modelId.range(of: "^[A-Za-z0-9._-]{3,80}$", options: .regularExpression) != nil
        if !identifier { errors.append("Invalid modelId") }
        if version.isEmpty || version.count > 40 { errors.append("Invalid version") }
        if artifactFile.range(of: "^[A-Za-z0-9._-]{1,120}\\.mlmodel$", options: .regularExpression) == nil || artifactFile.contains("..") { errors.append("Unsafe artifactFile path; expected a single .mlmodel filename") }
        if sha256.range(of: "^[A-Fa-f0-9]{64}$", options: .regularExpression) == nil { errors.append("Invalid SHA-256") }
        if !(32...4096).contains(inputWidth) || !(32...4096).contains(inputHeight) { errors.append("Invalid input dimensions") }
        if classOrder.isEmpty || classOrder.count != labels.count || Set(classOrder) != Set(labels.keys) { errors.append("classOrder must contain every model label exactly once in training class-ID order") }
        if outputContract != "vision_object_detector_v1" { errors.append("Unsupported Core ML output contract; expected vision_object_detector_v1") }
        if labels.isEmpty || labels.contains(where: { $0.key.isEmpty || $0.value.isEmpty }) { errors.append("Missing or blank SKU labels") }
        if minimumTopTwoMargin != 0 { errors.append("vision_object_detector_v1 does not guarantee runner-up class scores; minimumTopTwoMargin must be 0") }
        for (name, value) in [("object", minimumObjectConfidence), ("match", minimumMatchConfidence), ("ambiguity", minimumTopTwoMargin)] where !value.isFinite || !(0...1).contains(value) {
            errors.append("Invalid \(name) threshold")
        }
        return errors
    }
}

struct SkuModelCandidate {
    let label: String
    let confidence: Double
    let box: NormalizedDetectionBox
    let runnerUpConfidence: Double

    init(label: String, confidence: Double, box: NormalizedDetectionBox, runnerUpConfidence: Double = 0) {
        self.label = label; self.confidence = confidence; self.box = box; self.runnerUpConfidence = runnerUpConfidence
    }
}

enum SkuRecognition {
    case matched(ProductDetection, variantId: String)
    case unknown(ProductDetection, reason: String)
}

enum SkuMatchGate {
    static func classify(_ candidates: [SkuModelCandidate], manifest: SkuModelManifest, activeVariantIds: Set<String>) throws -> [SkuRecognition] {
        let errors = manifest.validationErrors()
        guard errors.isEmpty else { throw NSError(domain: "StockVision.ModelManifest", code: 1, userInfo: [NSLocalizedDescriptionKey: errors.joined(separator: ", ")]) }
        return try candidates.map { candidate in
            guard candidate.confidence.isFinite, (0...1).contains(candidate.confidence), candidate.runnerUpConfidence.isFinite, (0...1).contains(candidate.runnerUpConfidence) else { throw DetectionContractError.invalidConfidence }
            let detection = try ProductDetection(label: candidate.label, confidence: candidate.confidence, box: candidate.box)
            guard let variantId = manifest.labels[candidate.label] else {
                return .unknown(detection, reason: "Label is not mapped in the model manifest")
            }
            guard activeVariantIds.contains(variantId) else {
                return .unknown(detection, reason: "Mapped catalog variant is missing or inactive")
            }
            guard candidate.confidence >= manifest.minimumObjectConfidence,
                  candidate.confidence >= manifest.minimumMatchConfidence else {
                return .unknown(detection, reason: "Confidence is below the configured SKU threshold")
            }
            guard candidate.confidence - candidate.runnerUpConfidence >= manifest.minimumTopTwoMargin else {
                return .unknown(detection, reason: "Top-two class scores are too close; manual identification required")
            }
            let matched = try ProductDetection(label: candidate.label, confidence: candidate.confidence, box: candidate.box, matchedVariantId: variantId, matchConfidence: candidate.confidence)
            return .matched(matched, variantId: variantId)
        }
    }
}

enum ModelArtifactVerifier {
    static func sha256(_ data: Data) -> String { SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() }
    static func verify(_ data: Data, expectedSHA256: String) -> Bool {
        guard expectedSHA256.range(of: "^[A-Fa-f0-9]{64}$", options: .regularExpression) != nil else { return false }
        return sha256(data).lowercased() == expectedSHA256.lowercased()
    }
}
