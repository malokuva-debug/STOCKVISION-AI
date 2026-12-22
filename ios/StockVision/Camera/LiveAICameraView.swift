import SwiftUI
import AVFoundation

/// The custom AI camera: live preview with detection overlays, the counter zone, and the movement feed.
struct LiveAICameraView: View {
    let db: LocalDatabase
    let api: BackendAPI?
    let locationId: String?
    @StateObject private var pipeline: LiveCameraPipeline
    @StateObject private var outbox = EventOutbox()
    @State private var zones: [EngineZone]
    @State private var editingZone = false
    @State private var authorized: Bool?
    @State private var variantNames: [String: String] = [:]
    @State private var assigning: StoredEvent?
    @State private var phoneCameras: [CameraOption] = []
    @State private var selectedCameraId: String?
    @State private var syncMessage: String?
    @State private var isSyncing = false

    init(db: LocalDatabase, api: BackendAPI? = nil, locationId: String? = nil) {
        self.db = db
        self.api = api
        self.locationId = locationId
        let stored = ZoneStore.load()
        _zones = State(initialValue: stored)
        _pipeline = StateObject(wrappedValue: LiveCameraPipeline(zones: stored))
    }

    var body: some View {
        Group {
            switch authorized {
            case .some(true): content
            case .some(false):
                ContentUnavailableView(tr("Camera access unavailable"), systemImage: "camera.fill",
                                       description: Text(tr("Enable camera access in Settings, or return to manual stock entry.")))
            case .none: ProgressView(tr("Requesting camera access…")).tint(SV.accent)
            }
        }
        .svBackdrop()
        .navigationTitle(tr("Live AI camera"))
        .navigationBarTitleDisplayMode(.inline)
        .task { await setUp() }
        .onAppear { if authorized == true { pipeline.start() } }
        .onDisappear { pipeline.stop() }
        .sheet(item: $assigning) { stored in assignSheet(stored) }
    }

    // MARK: Layout

    private var content: some View {
        VStack(spacing: 10) {
            GeometryReader { geo in preview(size: geo.size) }
                .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(SV.stroke, lineWidth: 1))
                .frame(maxHeight: .infinity)
            statusRow
            if api != nil && locationId != nil { cameraSyncControls }
            movementFeed
        }
        .padding(.horizontal, 12).padding(.bottom, 8)
    }

    private func preview(size: CGSize) -> some View {
        let frame = pipeline.status.frameSize
        return ZStack(alignment: .topLeading) {
            LivePreview(session: pipeline.session)
            ForEach(zones) { zone in
                zonePath(zone, frame: frame, view: size)
                    .fill(SV.accent.opacity(0.08))
                zonePath(zone, frame: frame, view: size)
                    .stroke(SV.accent.opacity(0.85), style: StrokeStyle(lineWidth: 1.5, dash: [6, 4]))
            }
            ForEach(pipeline.overlays) { overlay in trackBox(overlay, frame: frame, view: size) }
            if editingZone, let zone = zones.first { handles(for: zone, frame: frame, view: size) }
            VStack {
                Spacer()
                HStack {
                    if !pipeline.status.detectorReady {
                        chip(tr("Object detector not bundled: live detection is off"), SV.warn)
                    }
                    Spacer()
                    Button(editingZone ? tr("Done") : tr("Edit zone")) { editingZone.toggle() }
                        .font(.footnote.weight(.semibold)).padding(.horizontal, 12).padding(.vertical, 7)
                        .background(SV.surface.opacity(0.92), in: Capsule()).tint(SV.accent)
                }
                .padding(10)
            }
        }
    }

    private var statusRow: some View {
        HStack(spacing: 8) {
            chip(pipeline.status.detectorReady ? tr("Object detector ready") : tr("Basic mode"), pipeline.status.detectorReady ? SV.accent : SV.warn)
            chip(pipeline.status.referenceCount > 0 ? tr("%d reference photos", pipeline.status.referenceCount) : tr("No reference photos: products will show as unknown"),
                 pipeline.status.referenceCount > 0 ? SV.accent : SV.warn)
            Spacer()
            Text(String(format: "%.0f fps", pipeline.status.fps)).font(.caption.monospacedDigit()).foregroundStyle(SV.textSecondary)
        }
        .lineLimit(1).minimumScaleFactor(0.7)
    }

    private var cameraSyncControls: some View {
        VStack(alignment: .leading, spacing: 6) {
            if phoneCameras.isEmpty {
                Text("No active phone camera is registered for this venue. Events remain safely on this device until one is configured.")
                    .font(.caption).foregroundStyle(SV.warn)
            } else {
                Picker("Backend camera", selection: $selectedCameraId) {
                    Text("Select camera").tag(String?.none)
                    ForEach(phoneCameras) { camera in Text(camera.name).tag(Optional(camera.id)) }
                }
                .tint(SV.accent)
                .onChange(of: selectedCameraId) { _, _ in Task { await syncPendingEvents() } }
            }
            HStack {
                Text(syncMessage ?? (selectedCameraId == nil ? "Local-only event queue" : "Camera events sync when connected"))
                    .font(.caption2).foregroundStyle(SV.textSecondary)
                Spacer()
                if isSyncing { ProgressView().tint(SV.accent) }
                else if selectedCameraId != nil { Button("Sync now") { Task { await syncPendingEvents() } }.font(.caption.weight(.semibold)) }
            }
        }
        .svCard(padding: 10)
    }

    private func syncPendingEvents() async {
        guard let api, let locationId, let cameraId = selectedCameraId, !isSyncing else { return }
        isSyncing = true
        defer { isSyncing = false }
        var sent = 0
        for item in outbox.items where item.syncedAt == nil {
            if let assignedCamera = item.cameraId, assignedCamera != cameraId { continue }
            outbox.bindCamera(eventId: item.id, cameraId: cameraId)
            do {
                var uploadItem = item
                uploadItem.cameraId = cameraId
                try await api.ingestCameraEvent(cameraId: cameraId, event: uploadItem, locationId: locationId)
                outbox.markSynced(eventId: item.id)
                sent += 1
            } catch {
                syncMessage = "Sync paused: \(error.localizedDescription)"
                return
            }
        }
        syncMessage = sent > 0 ? "\(sent) event(s) synced securely" : "All events are synced"
    }

    private var movementFeed: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                SVSectionLabel(text: tr("Recent movements"))
                Spacer()
                if outbox.unsyncedCount > 0 {
                    Text(tr("%d events saved on this device, not yet synced", outbox.unsyncedCount)).font(.caption2).foregroundStyle(SV.textSecondary)
                }
            }
            if outbox.items.isEmpty {
                Text(tr("No movements yet")).font(.footnote).foregroundStyle(SV.textSecondary)
            } else {
                ScrollView {
                    VStack(spacing: 6) {
                        ForEach(outbox.items.suffix(8).reversed()) { stored in eventRow(stored) }
                    }
                }
                .frame(maxHeight: 170)
            }
            Text(tr("Matches are visual similarity, not a trained model. Confirm before relying on them."))
                .font(.caption2).foregroundStyle(SV.textSecondary)
        }
        .svCard(padding: 12)
    }

    // MARK: Overlays

    private func map(_ x: Double, _ y: Double, frame: CGSize, view: CGSize) -> CGPoint {
        let s = max(view.width / max(frame.width, 1), view.height / max(frame.height, 1))
        return CGPoint(x: x * frame.width * s + (view.width - frame.width * s) / 2,
                       y: y * frame.height * s + (view.height - frame.height * s) / 2)
    }

    private func unmap(_ p: CGPoint, frame: CGSize, view: CGSize) -> (x: Double, y: Double) {
        let s = max(view.width / max(frame.width, 1), view.height / max(frame.height, 1))
        let x = (p.x - (view.width - frame.width * s) / 2) / (frame.width * s)
        let y = (p.y - (view.height - frame.height * s) / 2) / (frame.height * s)
        return (min(1, max(0, Double(x))), min(1, max(0, Double(y))))
    }

    private func zonePath(_ zone: EngineZone, frame: CGSize, view: CGSize) -> Path {
        var path = Path()
        for (i, p) in zone.polygon.enumerated() {
            let point = map(p.x, p.y, frame: frame, view: view)
            if i == 0 { path.move(to: point) } else { path.addLine(to: point) }
        }
        path.closeSubpath()
        return path
    }

    private func trackBox(_ o: LiveTrackOverlay, frame: CGSize, view: CGSize) -> some View {
        let a = map(o.box.left, o.box.top, frame: frame, view: view)
        let b = map(o.box.right, o.box.bottom, frame: frame, view: view)
        let known = o.label != nil
        let name = o.label.flatMap { variantNames[$0] } ?? tr("Unknown")
        return ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 6).stroke(known ? SV.accent : SV.warn, lineWidth: 2)
                .frame(width: max(b.x - a.x, 1), height: max(b.y - a.y, 1))
            Text(known ? "\(name) ~\(Int((o.confidence * 100).rounded()))%" : name)
                .font(.caption2.weight(.semibold)).foregroundStyle(known ? SV.onAccent : Color.black)
                .padding(.horizontal, 5).padding(.vertical, 2)
                .background(known ? SV.accent : SV.warn, in: RoundedRectangle(cornerRadius: 4))
                .offset(y: -18)
        }
        .offset(x: a.x, y: a.y)
    }

    private func handles(for zone: EngineZone, frame: CGSize, view: CGSize) -> some View {
        let xs = zone.polygon.map { $0.x }, ys = zone.polygon.map { $0.y }
        let corners: [(Double, Double, Int)] = [(xs.min() ?? 0, ys.min() ?? 0, 0), (xs.max() ?? 1, ys.min() ?? 0, 1),
                                                (xs.max() ?? 1, ys.max() ?? 1, 2), (xs.min() ?? 0, ys.max() ?? 1, 3)]
        return ZStack(alignment: .topLeading) {
            ForEach(corners, id: \.2) { corner in
                let p = map(corner.0, corner.1, frame: frame, view: view)
                Circle().fill(SV.accent).frame(width: 26, height: 26)
                    .overlay(Circle().stroke(Color.black.opacity(0.5), lineWidth: 2))
                    .position(x: p.x, y: p.y)
                    .gesture(DragGesture(coordinateSpace: .named("preview")).onChanged { drag in
                        moveCorner(corner.2, to: unmap(drag.location, frame: frame, view: view))
                    }.onEnded { _ in commitZones() })
            }
        }
        .frame(width: view.width, height: view.height, alignment: .topLeading)
        .coordinateSpace(name: "preview")
    }

    private func moveCorner(_ index: Int, to point: (x: Double, y: Double)) {
        guard var zone = zones.first else { return }
        var l = zone.polygon.map { $0.x }.min() ?? 0, r = zone.polygon.map { $0.x }.max() ?? 1
        var t = zone.polygon.map { $0.y }.min() ?? 0, b = zone.polygon.map { $0.y }.max() ?? 1
        switch index {
        case 0: l = min(point.x, r - 0.1); t = min(point.y, b - 0.1)
        case 1: r = max(point.x, l + 0.1); t = min(point.y, b - 0.1)
        case 2: r = max(point.x, l + 0.1); b = max(point.y, t + 0.1)
        default: l = min(point.x, r - 0.1); b = max(point.y, t + 0.1)
        }
        zone.polygon = ZoneStore.rect(l, t, r, b)
        zones[0] = zone
    }

    private func commitZones() {
        ZoneStore.save(zones)
        pipeline.setZones(zones)
    }

    // MARK: Pieces

    private func chip(_ text: String, _ color: Color) -> some View {
        Text(text).font(.caption2.weight(.semibold)).foregroundStyle(color)
            .padding(.horizontal, 8).padding(.vertical, 4)
            .background(SV.surface.opacity(0.92), in: Capsule())
            .overlay(Capsule().stroke(color.opacity(0.35), lineWidth: 1))
    }

    private func title(_ e: MovementEvent) -> String {
        switch e.type {
        case .placed: return tr("Product placed")
        case .pickedUp: return tr("Product picked up")
        case .moved: return tr("Moved to another zone")
        case .returned: return tr("Product returned")
        case .removedUnverified: return tr("Removed, not verified")
        case .unknownProduct: return tr("Unknown product")
        }
    }

    private func badge(_ stored: StoredEvent) -> (String, Color) {
        if stored.operatorConfirmed { return (tr("Confirmed"), SV.ok) }
        switch stored.event.verification {
        case .confirmed: return (tr("Confirmed"), SV.ok)
        case .estimated: return (tr("Estimated"), SV.accent)
        case .needsConfirmation: return (tr("Needs confirmation"), SV.warn)
        case .unverified: return (tr("Unverified"), SV.danger)
        }
    }

    private func eventRow(_ stored: StoredEvent) -> some View {
        let e = stored.event
        let product = stored.variantId.flatMap { variantNames[$0] } ?? tr("Unknown")
        let zone = zones.first(where: { $0.id == e.zoneId })?.name ?? ""
        let (badgeText, badgeColor) = badge(stored)
        return Button {
            let needsAssignment = stored.variantId == nil || (!stored.operatorConfirmed && e.verification != .estimated)
            if needsAssignment { assigning = stored }
        } label: {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(title(e)) · \(product)").font(.footnote.weight(.semibold)).foregroundStyle(.white)
                    Text("\(zone.isEmpty ? "" : zone + " · ")\(stored.occurredAt.formatted(date: .omitted, time: .standard))")
                        .font(.caption2).foregroundStyle(SV.textSecondary)
                }
                Spacer()
                Text(badgeText).font(.caption2.weight(.semibold)).foregroundStyle(badgeColor)
            }
            .padding(10)
            .background(SV.raised, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private func assignSheet(_ stored: StoredEvent) -> some View {
        NavigationStack {
            List {
                Section(tr("Choose the product")) {
                    ForEach(variantNames.sorted(by: { $0.value < $1.value }), id: \.key) { id, name in
                        Button(name) { outbox.assign(eventId: stored.id, variantId: id); assigning = nil }
                    }
                }
            }
            .svScreen()
            .navigationTitle(tr("Assign product"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button(tr("Cancel")) { assigning = nil } } }
        }
        .presentationDetents([.medium, .large])
        .preferredColorScheme(.dark)
    }

    // MARK: Setup

    private func setUp() async {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: authorized = true
        case .notDetermined: authorized = await AVCaptureDevice.requestAccess(for: .video)
        default: authorized = false
        }
        guard authorized == true else { return }
        if let snapshot = try? db.catalogDetectionSnapshot() {
            variantNames = snapshot.variantNames
            if let documents = try? FileManager.default.url(for: .documentDirectory, in: .userDomainMask, appropriateFor: nil, create: true) {
                let refs = snapshot.references.compactMap { r -> (variantId: String, url: URL)? in
                    guard let url = try? ReferenceImageStore.safeURL(relativePath: r.relativeImagePath, documentsDirectory: documents) else { return nil }
                    return (r.variantId, url)
                }
                pipeline.loadReferences(refs)
            }
        }
        if let api, let locationId {
            let listed = try? await api.listPhoneCameras(locationId: locationId)
            phoneCameras = listed ?? []
            if let listed, listed.isEmpty, (try? await api.addCamera(venueId: locationId, name: UIDevice.current.name, kind: "phone")) != nil {
                phoneCameras = (try? await api.listPhoneCameras(locationId: locationId)) ?? []
            }
            if selectedCameraId == nil { selectedCameraId = phoneCameras.first?.id }
        }
        pipeline.onEvents = { [outbox] events in
            outbox.append(events, cameraId: selectedCameraId)
            Task { await syncPendingEvents() }
        }
        pipeline.start()
    }
}

// MARK: - Preview layer

private final class LivePreviewView: UIView {
    override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
    var previewLayer: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }
    override func layoutSubviews() {
        super.layoutSubviews()
        if let connection = previewLayer.connection, connection.isVideoRotationAngleSupported(90) { connection.videoRotationAngle = 90 }
    }
}

private struct LivePreview: UIViewRepresentable {
    let session: AVCaptureSession
    func makeUIView(context: Context) -> LivePreviewView {
        let view = LivePreviewView()
        view.backgroundColor = .black
        view.previewLayer.session = session
        view.previewLayer.videoGravity = .resizeAspectFill
        return view
    }
    func updateUIView(_ uiView: LivePreviewView, context: Context) {}
}
