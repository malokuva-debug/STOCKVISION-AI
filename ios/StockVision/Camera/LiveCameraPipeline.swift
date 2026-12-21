import SwiftUI
import AVFoundation
import Vision
import CoreImage

struct LiveTrackOverlay: Identifiable {
    let id: Int
    let box: EngineBox
    let label: String?          // catalogue variant id, nil = unknown
    let confidence: Double
    let zoneId: String?
}

struct LiveStatus {
    var fps: Double = 0
    var detectorReady = false
    var referenceCount = 0
    var frameSize = CGSize(width: 9, height: 16)
    var sessionRunning = false
}

/// Live camera -> object detection -> reference-photo recognition -> tracking -> zone/movement engine.
/// All frame work happens on a private queue; published values are delivered on the main thread.
/// Nothing here is simulated: if the detector is not bundled, `status.detectorReady` is false and no boxes are produced.
final class LiveCameraPipeline: NSObject, ObservableObject, AVCaptureVideoDataOutputSampleBufferDelegate {
    let session = AVCaptureSession()
    @Published private(set) var overlays: [LiveTrackOverlay] = []
    @Published private(set) var status = LiveStatus()
    @Published private(set) var recentEvents: [MovementEvent] = []

    /// Called on the main thread for every new movement event.
    var onEvents: (([MovementEvent]) -> Void)?

    private let sessionQueue = DispatchQueue(label: "ai.stockvision.live.session")
    private let videoQueue = DispatchQueue(label: "ai.stockvision.live.video", qos: .userInitiated)
    private var configured = false                       // sessionQueue
    private let minIntervalMs = 160.0                    // ~6 analysed frames per second

    // everything below is touched only on videoQueue
    private let tracker = ObjectTracker()
    private var engine: MovementEngine
    private var zones: [EngineZone]
    private var index: FeaturePrintIndex?
    private var classCache: [Int: (label: String, confidence: Double, atMs: Double)] = [:]
    private var lastTracks: [EngineTrack] = []
    private var lastProcessedMs = -1e9
    private var windowStartMs = 0.0
    private var windowFrames = 0
    private let ciContext = CIContext()

    init(zones: [EngineZone]) {
        self.zones = zones
        var config = MovementConfig()
        // Recognition is uncalibrated visual similarity: only ever "estimated" at very high confidence.
        config.estimatedConfidence = 0.95
        self.engine = MovementEngine(zones: zones, config: config, idFactory: { _ in UUID().uuidString })
        super.init()
    }

    // MARK: Control

    func setZones(_ newZones: [EngineZone]) { videoQueue.async { self.zones = newZones; self.engine.setZones(newZones) } }

    func loadReferences(_ references: [(variantId: String, url: URL)]) {
        videoQueue.async {
            let built = FeaturePrintIndex(references: references)   // heavy: once, off the main thread
            self.index = built
            DispatchQueue.main.async { self.status.referenceCount = built.referenceCount }
        }
    }

    func start() {
        let ready = GenericObjectDetector.isAvailable
        DispatchQueue.main.async { self.status.detectorReady = ready }
        sessionQueue.async {
            if !self.configured { self.configure() }
            guard self.configured else { return }
            if !self.session.isRunning { self.session.startRunning() }
            DispatchQueue.main.async { self.status.sessionRunning = true }
        }
    }

    func stop() {
        sessionQueue.async {
            if self.session.isRunning { self.session.stopRunning() }
            DispatchQueue.main.async { self.status.sessionRunning = false }
        }
    }

    private func configure() {
        session.beginConfiguration()
        defer { session.commitConfiguration() }
        session.sessionPreset = .hd1280x720
        guard let camera = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back),
              let input = try? AVCaptureDeviceInput(device: camera), session.canAddInput(input) else { return }
        session.addInput(input)
        let output = AVCaptureVideoDataOutput()
        output.alwaysDiscardsLateVideoFrames = true
        output.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
        output.setSampleBufferDelegate(self, queue: videoQueue)
        guard session.canAddOutput(output) else { return }
        session.addOutput(output)
        if let connection = output.connection(with: .video), connection.isVideoRotationAngleSupported(90) {
            connection.videoRotationAngle = 90          // upright portrait buffers
        }
        configured = true
    }

    // MARK: Frames

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        let nowMs = CMTimeGetSeconds(CMSampleBufferGetPresentationTimeStamp(sampleBuffer)) * 1000
        guard nowMs - lastProcessedMs >= minIntervalMs, let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        lastProcessedMs = nowMs
        process(pixelBuffer, nowMs: nowMs)
    }

    private func process(_ pixelBuffer: CVPixelBuffer, nowMs: Double) {
        let detectorReady = GenericObjectDetector.isAvailable
        var detections: [EngineDetection] = []
        var freshlyClassified: [Int] = []          // indices into `detections` classified this frame

        if detectorReady, let raw = try? GenericObjectDetector.shared.detectFrame(pixelBuffer) {
            var budget = 2                          // classifications per frame, to bound the cost
            for item in raw {
                var label: String?
                var confidence = 0.0
                if let previous = bestOverlap(item.box, in: lastTracks), let cached = classCache[previous.id], nowMs - cached.atMs < 2000 {
                    label = cached.label; confidence = cached.confidence
                } else if budget > 0, let index, !index.isEmpty, let crop = crop(pixelBuffer, box: item.box),
                          let match = index.classify(crop) {
                    label = match.variantId; confidence = match.confidence; budget -= 1
                    freshlyClassified.append(detections.count)
                }
                detections.append(EngineDetection(box: item.box, label: label, confidence: confidence))
            }
        }

        let result = tracker.update(detections, nowMs: nowMs)
        for i in freshlyClassified {
            let det = detections[i]
            if let label = det.label, let track = bestOverlap(det.box, in: result.tracks.filter { $0.visible }) {
                classCache[track.id] = (label, det.confidence, nowMs)
            }
        }
        for ended in result.ended { classCache.removeValue(forKey: ended.id) }
        lastTracks = result.tracks

        let events = engine.update(tracks: result.tracks, ended: result.ended, nowMs: nowMs)

        windowFrames += 1
        if windowStartMs == 0 { windowStartMs = nowMs }
        var fps: Double?
        if nowMs - windowStartMs >= 1000 { fps = Double(windowFrames) * 1000 / (nowMs - windowStartMs); windowFrames = 0; windowStartMs = nowMs }

        let overlays = result.tracks.filter { $0.isConfirmed && $0.visible }.map { track in
            LiveTrackOverlay(id: track.id, box: track.box, label: track.label, confidence: track.labelConfidence,
                             zoneId: EngineGeometry.zoneAt(track.box.center, zones)?.id)
        }
        let frameSize = CGSize(width: CVPixelBufferGetWidth(pixelBuffer), height: CVPixelBufferGetHeight(pixelBuffer))
        let referenceCount = index?.referenceCount ?? 0
        DispatchQueue.main.async {
            self.overlays = overlays
            self.status.detectorReady = detectorReady
            self.status.frameSize = frameSize
            self.status.referenceCount = referenceCount
            if let fps { self.status.fps = fps }
            if !events.isEmpty {
                self.recentEvents = Array((events.reversed() + self.recentEvents).prefix(30))
                self.onEvents?(events)
            }
        }
    }

    private func bestOverlap(_ box: EngineBox, in tracks: [EngineTrack]) -> EngineTrack? {
        var best: EngineTrack?
        var bestIou = 0.3
        for t in tracks {
            let v = EngineGeometry.iou(box, t.box)
            if v >= bestIou { best = t; bestIou = v }
        }
        return best
    }

    private func crop(_ pixelBuffer: CVPixelBuffer, box: EngineBox) -> CGImage? {
        let w = CGFloat(CVPixelBufferGetWidth(pixelBuffer)), h = CGFloat(CVPixelBufferGetHeight(pixelBuffer))
        let padX = (box.right - box.left) * 0.08, padY = (box.bottom - box.top) * 0.08
        let rect = CGRect(x: max(0, box.left - padX) * w, y: (1 - min(1, box.bottom + padY)) * h,   // CIImage origin is bottom-left
                          width: (min(1, box.right + padX) - max(0, box.left - padX)) * w,
                          height: (min(1, box.bottom + padY) - max(0, box.top - padY)) * h).integral
        guard rect.width >= 8, rect.height >= 8 else { return nil }
        let image = CIImage(cvPixelBuffer: pixelBuffer).cropped(to: rect)
        return ciContext.createCGImage(image, from: image.extent)
    }
}
