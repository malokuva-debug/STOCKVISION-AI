import Foundation
import CoreML
import Vision
import ImageIO

/// Core ML object detector adapter. Expected model output is a Vision-compatible
/// object detector (VNRecognizedObjectObservation), with labels matching the manifest.
/// Vision supplies ranked class labels; the top-two margin is checked before SKU mapping.
final class CoreMLSkuDetector: OnDeviceProductDetector {
    private let visionModel: VNCoreMLModel
    private let manifest: SkuModelManifest
    private let activeVariantIds: Set<String>

    /// `precompiled` is true when `modelURL` is the `.mlmodelc` that Xcode builds from a bundled `.mlmodel`/`.mlpackage`.
    /// Its integrity is then protected by the app's code signature, so the raw-file SHA-256 check does not apply.
    init(modelURL: URL, manifest: SkuModelManifest, activeVariantIds: Set<String>, precompiled: Bool = false) throws {
        let errors = manifest.validationErrors()
        guard errors.isEmpty else {
            throw NSError(domain: "StockVision.CoreML", code: 1, userInfo: [NSLocalizedDescriptionKey: errors.joined(separator: ", ")])
        }
        guard manifest.format == .coreML else {
            throw NSError(domain: "StockVision.CoreML", code: 2, userInfo: [NSLocalizedDescriptionKey: "Manifest format must be coreml"])
        }
        let compiledURL: URL
        if precompiled {
            compiledURL = modelURL
        } else {
            let modelData = try Data(contentsOf: modelURL)
            guard ModelArtifactVerifier.verify(modelData, expectedSHA256: manifest.sha256) else {
                throw NSError(domain: "StockVision.CoreML", code: 3, userInfo: [NSLocalizedDescriptionKey: "Model SHA-256 does not match manifest"])
            }
            compiledURL = try MLModel.compileModel(at: modelURL)
        }
        let configuration = MLModelConfiguration()
        configuration.computeUnits = .all
        let model = try MLModel(contentsOf: compiledURL, configuration: configuration)
        let imageInput = model.modelDescription.inputDescriptionsByName.values.first { $0.type == .image }
        guard let imageConstraint = imageInput?.imageConstraint,
              imageConstraint.pixelsWide == manifest.inputWidth,
              imageConstraint.pixelsHigh == manifest.inputHeight else {
            throw NSError(domain: "StockVision.CoreML", code: 6, userInfo: [NSLocalizedDescriptionKey: "Core ML image input dimensions do not match the manifest"])
        }
        // VNCoreMLModel construction is the compatibility gate; inference below
        // additionally requires Vision to return VNRecognizedObjectObservation values.
        self.visionModel = try VNCoreMLModel(for: model)
        self.manifest = manifest
        self.activeVariantIds = activeVariantIds
    }

    /// True only when a manifest is shipped in the app. Callers check this first so a missing model
    /// is a normal, quiet state instead of an error path.
    static var isBundled: Bool {
        Bundle.main.url(forResource: "sku-model-manifest-coreml", withExtension: "json") != nil
    }

    static func fromBundle(manifestResource: String = "sku-model-manifest-coreml", bundle: Bundle = .main, activeVariantIds: Set<String>) throws -> CoreMLSkuDetector {
        guard let manifestURL = bundle.url(forResource: manifestResource, withExtension: "json") else {
            throw NSError(domain: "StockVision.CoreML", code: 4, userInfo: [NSLocalizedDescriptionKey: "SKU model manifest is not bundled"])
        }
        let manifest = try JSONDecoder().decode(SkuModelManifest.self, from: Data(contentsOf: manifestURL))
        let baseName = URL(fileURLWithPath: manifest.artifactFile).deletingPathExtension().lastPathComponent
        // Xcode compiles a bundled .mlmodel/.mlpackage into .mlmodelc, so the raw file is normally absent.
        if let rawURL = bundle.url(forResource: baseName, withExtension: "mlmodel") {
            return try CoreMLSkuDetector(modelURL: rawURL, manifest: manifest, activeVariantIds: activeVariantIds)
        }
        if let compiledURL = bundle.url(forResource: baseName, withExtension: "mlmodelc") {
            return try CoreMLSkuDetector(modelURL: compiledURL, manifest: manifest, activeVariantIds: activeVariantIds, precompiled: true)
        }
        throw NSError(domain: "StockVision.CoreML", code: 5, userInfo: [NSLocalizedDescriptionKey: "Core ML model artifact is not bundled"])
    }

    func detect(imageURL: URL, references: [CatalogReferenceForDetection]) async throws -> [ProductDetection] {
        // Validate catalog reference assets before this run. They are retained as
        // operator/training evidence; the Core ML model itself performs learned SKU inference.
        let documents = try FileManager.default.url(for: .documentDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        for reference in references where activeVariantIds.contains(reference.variantId) {
            let url = try ReferenceImageStore.safeURL(relativePath: reference.relativeImagePath, documentsDirectory: documents)
            guard let bytes = try? Data(contentsOf: url), ModelArtifactVerifier.verify(bytes, expectedSHA256: reference.sha256) else {
                throw NSError(domain: "StockVision.CoreML", code: 7, userInfo: [NSLocalizedDescriptionKey: "A catalogue reference photo failed integrity verification"])
            }
        }
        let request = VNCoreMLRequest(model: visionModel)
        request.imageCropAndScaleOption = .scaleFill
        let handler = VNImageRequestHandler(url: imageURL, options: [:])
        try handler.perform([request])
        let observations = (request.results as? [VNRecognizedObjectObservation]) ?? []
        let candidates = try observations.compactMap { observation -> SkuModelCandidate? in
            guard let top = observation.labels.first else { return nil }
            let rect = observation.boundingBox
            let box = try NormalizedDetectionBox(left: rect.minX, top: 1 - rect.maxY, right: rect.maxX, bottom: 1 - rect.minY)
            let second = observation.labels.dropFirst().first?.confidence ?? 0
            return SkuModelCandidate(label: top.identifier, confidence: Double(top.confidence), box: box, runnerUpConfidence: Double(second))
        }
        let recognitions = try SkuMatchGate.classify(candidates, manifest: manifest, activeVariantIds: activeVariantIds)
        return recognitions.compactMap { result in
            switch result {
            case .matched(let detection, _): return detection
            case .unknown(let detection, _): return detection
            }
        }
    }
}
