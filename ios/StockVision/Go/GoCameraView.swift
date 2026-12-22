import SwiftUI

struct GoCameraView: View {
    @ObservedObject var store: GoStore
    let db: LocalDatabase
    let openActivities: (ActivityFilter) -> Void
    let openSchedule: () -> Void
    @State private var selectedId: String?
    @State private var adding = false
    @State private var error: String?

    private var fixed: [VenueCamera] { store.cameras.filter { $0.kind != "phone" } }
    private var selected: VenueCamera? { fixed.first { $0.id == selectedId } ?? fixed.first { $0.isOnline } ?? fixed.first }
    private var online: Int { fixed.filter { $0.isOnline }.count }
    private var latest: ActivityItem? { store.recent.first { $0.locationId == store.venueId } }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    GoHeader(title: tr("Camera"), subtitle: store.venue?.name ?? "") {
                        Button { adding = true } label: { Label(tr("Add"), systemImage: "plus").font(.footnote.weight(.semibold)) }
                            .buttonStyle(.borderedProminent).buttonBorderShape(.capsule)
                    }
                    if let message = error ?? store.error { GoErrorBar(message: message) { error = nil; Task { await store.refresh() } } }
                    if let camera = selected {
                        GoPill(text: online == fixed.count ? tr("All cameras online") : tr("%d of %d cameras online", online, fixed.count), color: online == fixed.count ? SV.ok : SV.warn, dot: true)
                        stage(camera)
                        scheduleCard
                        HStack(spacing: 10) {
                            fact(tr("Status"), camera.stateLabel, camera.stateColor)
                            fact(tr("Last picture"), camera.lastSeenAt.map { GoFormat.ago($0) } ?? tr("Never"), .white)
                        }
                        if let latest { latestCard(latest) }
                        Text(tr("Available cameras")).font(.subheadline.weight(.semibold)).foregroundStyle(.white)
                        ForEach(fixed) { cameraRow($0) }
                    } else if store.loaded {
                        GoEmpty(icon: "video.badge.plus", title: tr("No cameras yet"), text: tr("Add the cameras of this venue. They come online once the STOCKVISION GO gateway at the venue is connected to your DVR or IP cameras."), action: (tr("Add a camera"), { adding = true }))
                        scheduleCard
                    } else if store.error == nil { ProgressView().frame(maxWidth: .infinity).padding(40) }
                    NavigationLink { LiveAICameraView(db: db, api: store.api, locationId: store.venueId) } label: {
                        HStack { Image(systemName: "iphone.gen3.radiowaves.left.and.right"); VStack(alignment: .leading) { Text(tr("Phone camera")).font(.subheadline.weight(.semibold)); Text(tr("Scan by hand. Does not replace venue monitoring.")).font(.caption).foregroundStyle(SV.textSecondary) }; Spacer(); Image(systemName: "chevron.right").font(.caption).foregroundStyle(SV.textSecondary) }
                            .foregroundStyle(.white).svCard(padding: 13)
                    }.buttonStyle(.plain)
                }
                .padding(16)
            }
            .refreshable { await store.refresh() }
            .svBackdrop()
            .toolbar(.hidden, for: .navigationBar)
            .sheet(isPresented: $adding) { AddCameraSheet { name, kind in
                do { try await store.api.addCamera(venueId: store.venueId, name: name, kind: kind); await store.refresh(); return nil } catch { return goMessage(error) }
            } }
        }
    }

    /// There is no picture here unless a gateway really delivers one. Live viewing needs a stream relay that does not exist yet, and the app says so.
    private func stage(_ camera: VenueCamera) -> some View {
        VStack(spacing: 10) {
            Image(systemName: camera.isOnline ? "video.fill" : "video.slash.fill").font(.system(size: 34, weight: .light)).foregroundStyle(camera.stateColor)
            Text(camera.name).font(.headline).foregroundStyle(.white)
            Text(camera.isOnline ? tr("Recording at the venue. Live viewing in the app is not available yet; event recordings are in Activities.")
                 : (camera.connectionState == "unconfigured" ? tr("Waiting for the gateway at the venue. STOCKVISION GO support finishes this connection with you.") : tr("The camera is not sending pictures. Check its power and network.")))
                .font(.footnote).foregroundStyle(SV.textSecondary).multilineTextAlignment(.center)
        }
        .padding(20).frame(maxWidth: .infinity, minHeight: 200)
        .background(Color.black.opacity(0.45), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(ViewfinderMark().stroke(SV.accent.opacity(0.7), style: StrokeStyle(lineWidth: 2, lineCap: .round)).padding(14).allowsHitTesting(false))
        .overlay(alignment: .topTrailing) { GoPill(text: camera.stateLabel, color: camera.stateColor, dot: true).padding(24) }
    }

    private var scheduleCard: some View {
        HStack(spacing: 11) {
            let on = store.venue?.recognitionEnabled ?? true
            Image(systemName: "waveform.path.ecg").foregroundStyle(on ? SV.ok : SV.textSecondary)
            Text(on ? tr("Recognition is switched on") : tr("Recognition is switched off")).font(.subheadline.weight(.semibold)).foregroundStyle(.white)
            Spacer()
            Button(tr("Hours"), action: openSchedule).font(.footnote.weight(.semibold)).tint(SV.accent)
        }
        .svCard(padding: 13)
    }

    private func fact(_ title: String, _ value: String, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 5) { Text(title).font(.caption).foregroundStyle(SV.textSecondary); Text(value).font(.subheadline.weight(.semibold)).foregroundStyle(color).lineLimit(1).minimumScaleFactor(0.7) }.svCard(padding: 13)
    }

    private func latestCard(_ item: ActivityItem) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack { Text(tr("Latest detection")).font(.caption).foregroundStyle(SV.textSecondary); Spacer(); Button(tr("See all")) { openActivities(ActivityFilter(venueId: store.venueId)) }.font(.caption.weight(.semibold)).tint(SV.accent) }
            NavigationLink { ActivityDetailScreen(api: store.api, id: item.id) { Task { await store.refresh() } } } label: { ActivityRowView(item: item) }.buttonStyle(.plain)
        }.svCard(padding: 13)
    }

    private func cameraRow(_ c: VenueCamera) -> some View {
        HStack(spacing: 11) {
            Button { selectedId = c.id } label: {
                HStack(spacing: 11) {
                    Circle().fill(c.stateColor).frame(width: 9, height: 9)
                    VStack(alignment: .leading, spacing: 2) { Text(c.name).font(.subheadline.weight(.semibold)).foregroundStyle(.white); Text(c.stateLabel).font(.caption).foregroundStyle(SV.textSecondary) }
                    Spacer()
                }.contentShape(Rectangle())
            }.buttonStyle(.plain)
            Menu {
                Button(tr("Show its activities")) { openActivities(ActivityFilter(venueId: store.venueId, cameraId: c.id)) }
                Button(tr("Remove camera"), role: .destructive) { Task { do { try await store.api.updateCamera(id: c.id, ["is_active": false]); await store.refresh() } catch { self.error = goMessage(error) } } }
            } label: { Image(systemName: "ellipsis").frame(width: 34, height: 34).foregroundStyle(SV.textSecondary) }.accessibilityLabel(tr("More"))
        }
        .padding(.leading, 13).padding(.trailing, 6).padding(.vertical, 9)
        .background(SV.surface, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 13, style: .continuous).stroke(c.id == selected?.id ? SV.accent : SV.stroke, lineWidth: c.id == selected?.id ? 1.5 : 1))
    }
}

private struct AddCameraSheet: View {
    let save: (String, String) async -> String?
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var kind = "rtsp"
    @State private var busy = false
    @State private var error: String?
    var body: some View {
        NavigationStack {
            SVForm {
                Section { TextField(tr("Name, e.g. Counter camera"), text: $name) }
                Section {
                    Picker(tr("Connection"), selection: $kind) { Text("DVR / RTSP").tag("rtsp"); Text("ONVIF").tag("onvif"); Text(tr("This phone")).tag("phone") }
                } footer: { Text(tr("Camera addresses and passwords are never typed into this app. They are stored only on the gateway at your venue.")) }
                if let error { Text(error).foregroundStyle(SV.danger) }
            }
            .svScreen().navigationTitle(tr("Add a camera")).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(tr("Cancel")) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(tr("Save")) { Task { busy = true; error = await save(name.trimmingCharacters(in: .whitespaces), kind); busy = false; if error == nil { dismiss() } } }
                        .disabled(busy || name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
        .presentationDetents([.medium]).preferredColorScheme(.dark)
    }
}
