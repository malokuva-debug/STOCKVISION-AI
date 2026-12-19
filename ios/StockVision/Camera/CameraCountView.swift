import SwiftUI
import AVFoundation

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

    init(db: LocalDatabase) { self.db = db }

    func analyzeCapturedImage() async {
        guard let image = capturedImage, let data = image.jpegData(compressionQuality: 0.92) else { return }
        analyzing = true
        defer { analyzing = false }
        var usedObjectDetector = false
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("stockvision-region-\(UUID().uuidString).jpg")
        do {
            try data.write(to: url, options: .atomic)
            defer { try? FileManager.default.removeItem(at: url) }
            let catalog = try db.catalogDetectionSnapshot()
            learnedSuggestions = [:]
            variantNames = catalog.variantNames
            verifiedReferenceCount = catalog.references.count
            do {
                let detector = try CoreMLSkuDetector.fromBundle(activeVariantIds: catalog.activeVariantIds)
                detections = try await detector.detect(imageURL: url, references: catalog.references)
                skuModelActive = true
                message = nil
            } catch {
                // No model artifact is bundled yet: show generic regions, never fake SKU matches.
                usedObjectDetector = GenericObjectDetector.isAvailable
                if usedObjectDetector {
                    detections = try await GenericObjectDetector().detect(imageURL: url)
                } else {
                    detections = try await VisionShelfRegionDetector().detect(imageURL: url)
                }
                skuModelActive = false
                message = usedObjectDetector
                    ? "On-device detector found \(detections.count) bottle/glass object(s). Assign each to a product, then confirm the count. Brand recognition is not available."
                    : "No compatible SKU model is installed. Showing generic regions with experimental learned-photo suggestions."
                learnedSuggestions = [:]
                if let cgImage = image.cgImage {
                    let documents = try FileManager.default.url(for: .documentDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
                    let examples = catalog.references.compactMap { reference -> FewShotFeaturePrintMatcher.Example? in
                        guard let imageURL = try? ReferenceImageStore.safeURL(relativePath: reference.relativeImagePath, documentsDirectory: documents) else { return nil }
                        return FewShotFeaturePrintMatcher.Example(variantId: reference.variantId, imageURL: imageURL)
                    }
                    let matcher = FewShotFeaturePrintMatcher()
                    for detection in detections {
                        let box = detection.box
                        let rect = CGRect(x: box.left * CGFloat(cgImage.width), y: box.top * CGFloat(cgImage.height),
                                          width: (box.right - box.left) * CGFloat(cgImage.width), height: (box.bottom - box.top) * CGFloat(cgImage.height)).integral
                        guard rect.width >= 2, rect.height >= 2, let crop = cgImage.cropping(to: rect) else { continue }
                        let matches = try matcher.rank(candidate: crop, examples: examples, limit: 3)
                        learnedSuggestions[detection.id] = matches
                    }
                }
            }
        } catch {
            message = "On-device analysis failed: \(error.localizedDescription)"
        }
    }

    func requestPermission() async {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: permissionGranted = true
        case .notDetermined:
            let granted = await AVCaptureDevice.requestAccess(for: .video)
            permissionGranted = granted
            permissionDenied = !granted
        default:
            permissionDenied = true
        }
    }
}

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
        VStack(spacing: 14) {
            Text("Capture one still image of the shelf. Processing stays on this device.")
                .font(.footnote).foregroundStyle(.secondary)
            if let image = model.capturedImage {
                GeometryReader { geometry in
                    let imageSize = image.size
                    let scale = min(geometry.size.width / max(imageSize.width, 1), geometry.size.height / max(imageSize.height, 1))
                    let renderedWidth = imageSize.width * scale
                    let renderedHeight = imageSize.height * scale
                    let originX = (geometry.size.width - renderedWidth) / 2
                    let originY = (geometry.size.height - renderedHeight) / 2
                    ZStack(alignment: .topLeading) {
                        Image(uiImage: image).resizable().scaledToFit()
                            .frame(width: renderedWidth, height: renderedHeight)
                            .position(x: geometry.size.width / 2, y: geometry.size.height / 2)
                        ForEach(Array(model.detections.enumerated()), id: \.offset) { item in
                            let detection = item.element
                            let box = detection.box
                            Rectangle().stroke(detection.matchedVariantId == nil ? Color.orange : Color.green, lineWidth: 2)
                                .frame(width: (box.right - box.left) * renderedWidth, height: (box.bottom - box.top) * renderedHeight)
                                .position(x: originX + (box.left + box.right) * renderedWidth / 2,
                                          y: originY + (box.top + box.bottom) * renderedHeight / 2)
                        }
                    }
                }
                .frame(maxHeight: 440)
                Text("Image held temporarily in this screen. No stock has been changed.")
                    .font(.footnote).foregroundStyle(.secondary)
                if model.analyzing { ProgressView("Running on-device analysis…") }
                else {
                    Text(model.skuModelActive ? "SKU detections: \(model.detections.count)" : "Generic region candidates: \(model.detections.count)").font(.headline)
                    Text(model.skuModelActive ? "Green outlines indicate a model label mapped to an active catalogue variant. Amber items need manual identification." : "No compatible SKU-specific model is installed. These regions are not drink identifications.")
                        .font(.footnote).foregroundStyle(.secondary)
                    Text("Catalogue: \(model.variantNames.count) active variants · \(model.verifiedReferenceCount) verified reference photos")
                        .font(.caption).foregroundStyle(.secondary)
                    ForEach(model.detections, id: \.id) { detection in
                        VStack(alignment: .leading, spacing: 6) {
                            Text("\(detection.label) · \(Int(detection.confidence * 100))%")
                                .font(.subheadline)
                            if detection.matchedVariantId == nil {
                                Text("Unknown — select the correct product manually.").font(.caption).foregroundStyle(.orange)
                            }
                            ForEach(Array((model.learnedSuggestions[detection.id] ?? []).enumerated()), id: \.offset) { item in
                                let match = item.element
                                Button("Use suggestion: \(model.variantNames[match.variantId] ?? match.variantId) · distance \(String(format: "%.3f", match.distance))") {
                                    assignments[detection.id] = match.variantId
                                }
                                .font(.caption)
                                .buttonStyle(.bordered)
                            }
                            Picker("Product / variant", selection: Binding(
                                get: { assignments[detection.id] ?? detection.matchedVariantId ?? "" },
                                set: { value in
                                    if value.isEmpty { assignments.removeValue(forKey: detection.id) }
                                    else { assignments[detection.id] = value }
                                }
                            )) {
                                Text("Unassigned").tag("")
                                ForEach(model.variantNames.keys.sorted(), id: \.self) { id in
                                    Text(model.variantNames[id] ?? id).tag(id)
                                }
                            }
                            .pickerStyle(.menu)
                        }
                        .padding(8).background(Color.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 8))
                    }
                    ForEach(groupedDetections.keys.sorted(), id: \.self) { variantId in
                        let group = groupedDetections[variantId] ?? []
                        VStack(alignment: .leading, spacing: 8) {
                            Text(model.variantNames[variantId] ?? variantId).font(.headline)
                            TextField("Count to record", text: Binding(
                                get: { countValues[variantId] ?? String(group.count) },
                                set: { countValues[variantId] = String($0.filter(\.isNumber)) }
                            )).keyboardType(.numberPad).textFieldStyle(.roundedBorder)
                            Button(confirmedVariants.contains(variantId) ? "Confirmed" : "Confirm this reviewed count") {
                                guard let quantity = Int(countValues[variantId] ?? String(group.count)), quantity >= 0 else {
                                    model.message = "Enter a valid non-negative quantity."; return
                                }
                                do {
                                    let corrected = group.contains { $0.matchedVariantId != variantId }
                                    let confidence = group.map(\.confidence).reduce(0, +) / Double(max(group.count, 1))
                                    let proposal = try VariantCountProposal(variantId: variantId,
                                        productLabel: model.variantNames[variantId] ?? variantId,
                                        detectedCount: quantity, confidence: confidence,
                                        status: corrected ? .corrected : .accepted)
                                    try model.db.confirmInventoryCount(proposal, userId: nil)
                                    confirmedVariants.insert(variantId)
                                    model.message = "Count saved for \(model.variantNames[variantId] ?? variantId)."
                                } catch { model.message = error.localizedDescription }
                            }.buttonStyle(.borderedProminent).disabled(confirmedVariants.contains(variantId))
                        }
                        .padding(10).background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 10))
                    }
                }
                HStack {
                    Button("Retake") { model.capturedImage = nil; model.detections = []; assignments = [:]; countValues = [:]; confirmedVariants = []; model.message = nil }
                    Spacer()
                    Button("Finish") { model.capturedImage = nil; dismiss() }.buttonStyle(.borderedProminent)
                }
            } else if model.permissionGranted {
                CameraPreview { image in model.capturedImage = image }
                    .clipShape(RoundedRectangle(cornerRadius: 14))
                    .overlay(alignment: .bottom) {
                        Button { NotificationCenter.default.post(name: .stockVisionTakePhoto, object: nil) } label: {
                            Image(systemName: "camera.circle.fill").font(.system(size: 64)).foregroundStyle(.white)
                        }.padding(20)
                    }
                    .frame(maxHeight: .infinity)
            } else if model.permissionDenied {
                ContentUnavailableView("Camera access unavailable", systemImage: "camera.fill", description: Text("Enable camera access in Settings, or return to manual stock entry."))
            } else {
                ProgressView("Requesting camera access…")
            }
            if let message = model.message { Text(message).font(.caption).foregroundStyle(.red) }
        }
        .padding()
        .navigationTitle("Count Stock")
        .navigationBarTitleDisplayMode(.inline)
        .task { await model.requestPermission() }
        .task(id: model.capturedImage != nil) { if model.capturedImage != nil { await model.analyzeCapturedImage() } }
    }
}

private extension Notification.Name {
    static let stockVisionTakePhoto = Notification.Name("stockvision.takePhoto")
}

private struct CameraPreview: UIViewControllerRepresentable {
    let onCapture: (UIImage) -> Void

    func makeUIViewController(context: Context) -> CameraPreviewController {
        let controller = CameraPreviewController()
        controller.onCapture = onCapture
        return controller
    }
    func updateUIViewController(_ controller: CameraPreviewController, context: Context) {
        controller.onCapture = onCapture
    }
}

private final class CameraPreviewController: UIViewController, AVCapturePhotoCaptureDelegate {
    private let session = AVCaptureSession()
    private let photoOutput = AVCapturePhotoOutput()
    private var configured = false
    var onCapture: ((UIImage) -> Void)?

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        NotificationCenter.default.addObserver(self, selector: #selector(takePhoto), name: .stockVisionTakePhoto, object: nil)
        configureCamera()
    }
    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        if session.isRunning { session.stopRunning() }
    }
    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        if configured && !session.isRunning { DispatchQueue.global(qos: .userInitiated).async { self.session.startRunning() } }
    }
    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        (view.layer.sublayers?.first { $0 is AVCaptureVideoPreviewLayer } as? AVCaptureVideoPreviewLayer)?.frame = view.bounds
    }
    deinit { NotificationCenter.default.removeObserver(self) }

    private func configureCamera() {
        guard !configured else { return }
        session.beginConfiguration()
        session.sessionPreset = .photo
        defer { session.commitConfiguration() }
        guard let camera = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back),
              let input = try? AVCaptureDeviceInput(device: camera),
              session.canAddInput(input), session.canAddOutput(photoOutput) else { return }
        session.addInput(input)
        session.addOutput(photoOutput)
        let preview = AVCaptureVideoPreviewLayer(session: session)
        preview.videoGravity = .resizeAspectFill
        preview.frame = view.bounds
        view.layer.insertSublayer(preview, at: 0)
        configured = true
        DispatchQueue.global(qos: .userInitiated).async { self.session.startRunning() }
    }

    @objc private func takePhoto() {
        guard configured else { return }
        photoOutput.capturePhoto(with: AVCapturePhotoSettings(), delegate: self)
    }
    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
        guard error == nil, let data = photo.fileDataRepresentation(), let image = UIImage(data: data) else { return }
        DispatchQueue.main.async { self.onCapture?(image) }
    }
}
