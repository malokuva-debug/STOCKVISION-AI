import SwiftUI
import AVFoundation

// MARK: - Camera session
//
// One owner for the AVCaptureSession. All session work happens on a private serial queue,
// the session is created once and reused across retakes, and a photo is only requested
// while the video connection is really live. (Asking AVCapturePhotoOutput for a photo with no
// active connection raises an Objective-C exception that Swift cannot catch, which is what
// crashed the old Retake / shutter flow.)

final class CameraSessionManager: NSObject, AVCapturePhotoCaptureDelegate {
    let session = AVCaptureSession()
    private let output = AVCapturePhotoOutput()
    private let queue = DispatchQueue(label: "ai.stockvision.camera.session")
    private var configured = false          // session queue only
    private var pending: ((UIImage?) -> Void)?   // session queue only

    func configureIfNeeded() {
        queue.async { [weak self] in
            guard let self, !self.configured else { return }
            self.session.beginConfiguration()
            defer { self.session.commitConfiguration() }
            self.session.sessionPreset = .photo
            guard let camera = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back),
                  let input = try? AVCaptureDeviceInput(device: camera),
                  self.session.canAddInput(input), self.session.canAddOutput(self.output) else { return }
            self.session.addInput(input)
            self.session.addOutput(self.output)
            self.configured = true
        }
    }

    func start() {
        queue.async { [weak self] in
            guard let self, self.configured, !self.session.isRunning else { return }
            self.session.startRunning()
        }
    }

    func stop() {
        queue.async { [weak self] in
            guard let self, self.session.isRunning else { return }
            self.session.stopRunning()
        }
    }

    /// Calls `completion` on the main thread with the photo, or nil when no photo could be taken.
    func capture(completion: @escaping (UIImage?) -> Void) {
        queue.async { [weak self] in
            guard let self else { return }
            guard self.pending == nil else { return }   // ignore double taps
            guard self.configured, self.session.isRunning,
                  let connection = self.output.connection(with: .video),
                  connection.isActive, connection.isEnabled else {
                DispatchQueue.main.async { completion(nil) }
                return
            }
            self.pending = completion
            self.output.capturePhoto(with: AVCapturePhotoSettings(), delegate: self)
        }
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
        var image: UIImage?
        if error == nil, let data = photo.fileDataRepresentation(), let decoded = UIImage(data: data) {
            image = decoded.svDownscaled(maxDimension: 2000)
        }
        queue.async { [weak self] in
            guard let self, let completion = self.pending else { return }
            self.pending = nil
            DispatchQueue.main.async { completion(image) }
        }
    }
}

extension UIImage {
    /// Re-renders upright (orientation baked in) and no larger than `maxDimension` pixels,
    /// so a full-resolution photo cannot exhaust memory during analysis.
    func svDownscaled(maxDimension: CGFloat) -> UIImage {
        let longest = max(size.width, size.height)
        guard longest > 0 else { return self }
        let ratio = min(1, maxDimension / longest)
        let target = CGSize(width: max(1, (size.width * ratio).rounded()), height: max(1, (size.height * ratio).rounded()))
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        return UIGraphicsImageRenderer(size: target, format: format).image { _ in
            draw(in: CGRect(origin: .zero, size: target))
        }
    }
}

// MARK: - Analysis (runs off the main thread)

private struct AnalysisOutcome {
    var detections: [ProductDetection] = []
    var skuModelActive = false
    var message: String?
    var suggestions: [String: [FewShotFeaturePrintMatcher.Match]] = [:]
}

private enum AnalysisRunner {
    static func run(image: UIImage, catalog: CatalogDetectionSnapshot) async -> AnalysisOutcome {
        var outcome = AnalysisOutcome()
        guard let data = image.jpegData(compressionQuality: 0.9) else {
            outcome.message = tr("Couldn't analyse this photo. Please retake it.")
            return outcome
        }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("stockvision-region-\(UUID().uuidString).jpg")
        do { try data.write(to: url, options: .atomic) }
        catch {
            outcome.message = tr("Couldn't analyse this photo. Please retake it.")
            return outcome
        }
        defer { try? FileManager.default.removeItem(at: url) }

        // 1. A real SKU model, only when one is actually bundled.
        if CoreMLSkuDetector.isBundled {
            do {
                let detector = try CoreMLSkuDetector.fromBundle(activeVariantIds: catalog.activeVariantIds)
                outcome.detections = Array(try await detector.detect(imageURL: url, references: catalog.references).prefix(80))
                outcome.skuModelActive = true
                return outcome
            } catch {
                NSLog("StockVision: SKU model failed to run: \(error.localizedDescription)")
            }
        }

        // 2. Generic objects or regions. These are never presented as product identifications.
        do {
            if GenericObjectDetector.isAvailable {
                outcome.detections = try await GenericObjectDetector.shared.detect(imageURL: url)
            } else {
                outcome.detections = try await VisionShelfRegionDetector().detect(imageURL: url)
            }
        } catch {
            NSLog("StockVision: generic detection failed: \(error.localizedDescription)")
            outcome.message = tr("Couldn't analyse this photo. Please retake it.")
            return outcome
        }
        outcome.detections = Array(outcome.detections.prefix(60))
        outcome.message = tr("Smart product recognition isn't installed yet. Assign each outlined item to a product, then confirm the count.")

        // 3. Experimental similarity suggestions from the operator's own reference photos.
        guard let cgImage = image.cgImage, !catalog.references.isEmpty,
              let documents = try? FileManager.default.url(for: .documentDirectory, in: .userDomainMask, appropriateFor: nil, create: true) else { return outcome }
        let examples = catalog.references.prefix(60).compactMap { reference -> FewShotFeaturePrintMatcher.Example? in
            guard let imageURL = try? ReferenceImageStore.safeURL(relativePath: reference.relativeImagePath, documentsDirectory: documents) else { return nil }
            return FewShotFeaturePrintMatcher.Example(variantId: reference.variantId, imageURL: imageURL)
        }
        let matcher = FewShotFeaturePrintMatcher()
        for detection in outcome.detections.prefix(30) {
            let box = detection.box
            let width = CGFloat(cgImage.width), height = CGFloat(cgImage.height)
            let rect = CGRect(x: box.left * width, y: box.top * height,
                              width: (box.right - box.left) * width, height: (box.bottom - box.top) * height).integral
            guard rect.width >= 2, rect.height >= 2, let crop = cgImage.cropping(to: rect) else { continue }
            if let matches = try? matcher.rank(candidate: crop, examples: examples, limit: 3) {
                outcome.suggestions[detection.id] = matches
            }
        }
        return outcome
    }
}

// MARK: - Model

@MainActor
final class CameraCountModel: ObservableObject {
    @Published var permissionGranted = false
    @Published var permissionDenied = false
    @Published var capturedImage: UIImage?
    @Published var message: String?
    @Published var detections: [ProductDetection] = []
    @Published var analyzing = false
    @Published var skuModelActive = false
    @Published var variantNames: [String: String] = [:]
    @Published var verifiedReferenceCount = 0
    @Published var learnedSuggestions: [String: [FewShotFeaturePrintMatcher.Match]] = [:]

    let db: LocalDatabase
    let camera = CameraSessionManager()
    private var generation = 0

    init(db: LocalDatabase) { self.db = db }

    func requestPermission() async {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            permissionGranted = true
        case .notDetermined:
            let granted = await AVCaptureDevice.requestAccess(for: .video)
            permissionGranted = granted
            permissionDenied = !granted
        default:
            permissionDenied = true
        }
        if permissionGranted {
            camera.configureIfNeeded()
            if capturedImage == nil { camera.start() }
        }
    }

    func viewAppeared() {
        if permissionGranted, capturedImage == nil { camera.start() }
    }

    func viewDisappeared() {
        generation += 1          // drop any analysis still running
        camera.stop()
    }

    func takePhoto() {
        guard capturedImage == nil, !analyzing else { return }
        camera.capture { [weak self] image in
            guard let self else { return }
            guard let image else {
                self.message = tr("Couldn't take the photo. Please try again.")
                return
            }
            self.message = nil
            self.capturedImage = image
            self.camera.stop()
            self.startAnalysis(image)
        }
    }

    func retake() {
        generation += 1          // ignore results of an analysis that is still running
        capturedImage = nil
        detections = []
        learnedSuggestions = [:]
        analyzing = false
        skuModelActive = false
        message = nil
        camera.start()
    }

    private func startAnalysis(_ image: UIImage) {
        generation += 1
        let current = generation
        analyzing = true
        detections = []
        learnedSuggestions = [:]
        let catalog: CatalogDetectionSnapshot
        do { catalog = try db.catalogDetectionSnapshot() }
        catch {
            analyzing = false
            message = error.localizedDescription
            return
        }
        variantNames = catalog.variantNames
        verifiedReferenceCount = catalog.references.count
        Task { [weak self] in
            let outcome = await Task.detached(priority: .userInitiated) {
                await AnalysisRunner.run(image: image, catalog: catalog)
            }.value
            guard let self, self.generation == current, self.capturedImage != nil else { return }
            self.detections = outcome.detections
            self.skuModelActive = outcome.skuModelActive
            self.learnedSuggestions = outcome.suggestions
            self.message = outcome.message
            self.analyzing = false
        }
    }
}

// MARK: - View

struct CameraCountView: View {
    @StateObject private var model: CameraCountModel
    @Environment(\.dismiss) private var dismiss
    @State private var assignments: [String: String] = [:]
    @State private var countValues: [String: String] = [:]
    @State private var confirmedVariants: Set<String> = []

    init(db: LocalDatabase) { _model = StateObject(wrappedValue: CameraCountModel(db: db)) }

    private var groupedDetections: [String: [ProductDetection]] {
        var result: [String: [ProductDetection]] = [:]
        for detection in model.detections {
            if let variantId = assignments[detection.id] ?? detection.matchedVariantId {
                result[variantId, default: []].append(detection)
            }
        }
        return result
    }

    var body: some View {
        Group {
            if let image = model.capturedImage {
                review(image)
            } else if model.permissionGranted {
                liveCamera
            } else if model.permissionDenied {
                ContentUnavailableView(tr("Camera access unavailable"), systemImage: "camera.fill",
                                       description: Text(tr("Enable camera access in Settings, or return to manual stock entry.")))
            } else {
                ProgressView(tr("Requesting camera access…"))
            }
        }
        .svBackdrop()
        .navigationTitle(tr("Count Stock"))
        .navigationBarTitleDisplayMode(.inline)
        .task { await model.requestPermission() }
        .onAppear { model.viewAppeared() }
        .onDisappear { model.viewDisappeared() }
    }

    // MARK: Live camera

    private var liveCamera: some View {
        VStack(spacing: 14) {
            Text(tr("Capture one still image of the shelf. Processing stays on this device."))
                .font(.footnote).foregroundStyle(SV.textSecondary).multilineTextAlignment(.center)
            CameraPreview(session: model.camera.session)
                .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).stroke(SV.stroke, lineWidth: 1))
                .overlay(alignment: .bottom) { shutter }
            if let message = model.message {
                Text(message).font(.footnote).foregroundStyle(SV.warn).multilineTextAlignment(.center)
            }
        }
        .padding()
    }

    private var shutter: some View {
        Button { model.takePhoto() } label: {
            ZStack {
                Circle().stroke(Color.white, lineWidth: 4).frame(width: 78, height: 78)
                Circle().fill(SV.accent).frame(width: 60, height: 60)
            }
        }
        .padding(.bottom, 22)
        .accessibilityLabel(tr("Scan"))
    }

    // MARK: Review

    private func review(_ image: UIImage) -> some View {
        ScrollView {
            VStack(spacing: 14) {
                overlayImage(image)
                Text(tr("Image held temporarily in this screen. No stock has been changed."))
                    .font(.footnote).foregroundStyle(SV.textSecondary)
                if model.analyzing {
                    ProgressView(tr("Running on-device analysis…")).tint(SV.accent).padding(.vertical, 12)
                } else {
                    results
                }
                if let message = model.message {
                    Text(message).font(.footnote).foregroundStyle(SV.warn).frame(maxWidth: .infinity, alignment: .leading)
                }
                HStack(spacing: 12) {
                    Button(tr("Retake")) {
                        assignments = [:]; countValues = [:]; confirmedVariants = []
                        model.retake()
                    }
                    .buttonStyle(SVSecondaryButtonStyle())
                    Button(tr("Finish")) { dismiss() }
                        .buttonStyle(SVPrimaryButtonStyle())
                }
                .padding(.top, 4)
            }
            .padding()
        }
        .scrollDismissesKeyboard(.interactively)
    }

    private func overlayImage(_ image: UIImage) -> some View {
        GeometryReader { geometry in
            let imageSize = image.size
            let scale = min(geometry.size.width / max(imageSize.width, 1), geometry.size.height / max(imageSize.height, 1))
            let width = max(imageSize.width * scale, 1)
            let height = max(imageSize.height * scale, 1)
            ZStack(alignment: .topLeading) {
                Image(uiImage: image).resizable().frame(width: width, height: height)
                ForEach(Array(model.detections.enumerated()), id: \.offset) { item in
                    let box = item.element.box
                    let matched = (assignments[item.element.id] ?? item.element.matchedVariantId) != nil
                    RoundedRectangle(cornerRadius: 4)
                        .stroke(matched ? SV.ok : SV.warn, lineWidth: 2)
                        .frame(width: max((box.right - box.left) * width, 1), height: max((box.bottom - box.top) * height, 1))
                        .offset(x: box.left * width, y: box.top * height)
                }
            }
            .frame(width: width, height: height)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .frame(width: geometry.size.width, height: geometry.size.height)
        }
        .frame(height: 420)
    }

    private var results: some View {
        VStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 6) {
                Text(tr("Items found: %d", model.detections.count)).font(SV.display(22)).foregroundStyle(.white)
                Text(model.skuModelActive
                     ? tr("Green outlines are matched to a catalogue product. Orange items need you to choose the product.")
                     : tr("Outlines mark possible items. They are not product identifications."))
                    .font(.footnote).foregroundStyle(SV.textSecondary)
                Text(tr("Catalogue: %d active variants · %d verified reference photos", model.variantNames.count, model.verifiedReferenceCount))
                    .font(.caption).foregroundStyle(SV.textSecondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            ForEach(model.detections, id: \.id) { detection in
                detectionCard(detection)
            }
            ForEach(groupedDetections.keys.sorted(), id: \.self) { variantId in
                countCard(variantId: variantId, group: groupedDetections[variantId] ?? [])
            }
        }
    }

    private func detectionCard(_ detection: ProductDetection) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("\(detection.label) · \(Int((detection.confidence * 100).rounded()))%")
                .font(.subheadline.weight(.semibold)).foregroundStyle(.white)
            if detection.matchedVariantId == nil && assignments[detection.id] == nil {
                Text(tr("Unknown — select the correct product manually.")).font(.caption).foregroundStyle(SV.warn)
            }
            ForEach(Array((model.learnedSuggestions[detection.id] ?? []).enumerated()), id: \.offset) { item in
                let match = item.element
                Button(tr("Use suggestion: %@", model.variantNames[match.variantId] ?? match.variantId)) {
                    assignments[detection.id] = match.variantId
                }
                .font(.caption)
                .buttonStyle(.bordered)
                .tint(SV.accent)
            }
            Picker(tr("Product / variant"), selection: Binding(
                get: { assignments[detection.id] ?? detection.matchedVariantId ?? "" },
                set: { value in
                    if value.isEmpty { assignments.removeValue(forKey: detection.id) }
                    else { assignments[detection.id] = value }
                }
            )) {
                Text(tr("Unassigned")).tag("")
                ForEach(model.variantNames.keys.sorted(), id: \.self) { id in
                    Text(model.variantNames[id] ?? id).tag(id)
                }
            }
            .pickerStyle(.menu)
            .tint(SV.accent)
        }
        .svCard(padding: 12)
    }

    private func countCard(variantId: String, group: [ProductDetection]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(model.variantNames[variantId] ?? variantId).font(SV.display(18)).foregroundStyle(.white)
            TextField(tr("Count to record"), text: Binding(
                get: { countValues[variantId] ?? String(group.count) },
                set: { countValues[variantId] = String($0.filter(\.isNumber).prefix(6)) }
            ))
            .keyboardType(.numberPad)
            .font(SV.number(22))
            .padding(12)
            .background(SV.raised, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            Button(confirmedVariants.contains(variantId) ? tr("Confirmed") : tr("Confirm this reviewed count")) {
                confirm(variantId: variantId, group: group)
            }
            .buttonStyle(SVPrimaryButtonStyle())
            .disabled(confirmedVariants.contains(variantId))
        }
        .svCard()
    }

    private func confirm(variantId: String, group: [ProductDetection]) {
        guard let quantity = Int(countValues[variantId] ?? String(group.count)), quantity >= 0 else {
            model.message = tr("Enter a valid non-negative quantity.")
            return
        }
        do {
            let name = model.variantNames[variantId] ?? variantId
            let corrected = group.contains { $0.matchedVariantId != variantId }
            let confidence = group.map(\.confidence).reduce(0, +) / Double(max(group.count, 1))
            let proposal = try VariantCountProposal(variantId: variantId, productLabel: name,
                                                    detectedCount: quantity, confidence: confidence,
                                                    status: corrected ? .corrected : .accepted)
            try model.db.confirmInventoryCount(proposal, userId: nil)
            confirmedVariants.insert(variantId)
            model.message = tr("Count saved for %@.", name)
        } catch {
            model.message = error.localizedDescription
        }
    }
}

// MARK: - Preview layer

private final class PreviewView: UIView {
    override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
    var previewLayer: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }
}

private struct CameraPreview: UIViewRepresentable {
    let session: AVCaptureSession
    func makeUIView(context: Context) -> PreviewView {
        let view = PreviewView()
        view.backgroundColor = .black
        view.previewLayer.session = session
        view.previewLayer.videoGravity = .resizeAspectFill
        return view
    }
    func updateUIView(_ uiView: PreviewView, context: Context) {}
}
