import SwiftUI

struct GoVenuesView: View {
    @ObservedObject var store: GoStore
    let workspace: Workspace
    @Binding var path: [String]
    let openWorkspace: (String, String) -> Void
    let openActivities: (ActivityFilter) -> Void
    @State private var adding = false

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    GoHeader(title: tr("Venues"), subtitle: tr("Manage your business locations")) {
                        Button { adding = true } label: { Label(tr("Add venue"), systemImage: "plus").font(.footnote.weight(.semibold)) }
                            .buttonStyle(.borderedProminent).buttonBorderShape(.capsule).disabled(store.venues.count >= 14)
                    }
                    if let error = store.error { GoErrorBar(message: error) { Task { await store.refresh() } } }
                    if store.loaded { totals }
                    ForEach(store.venues) { v in
                        NavigationLink(value: v.id) { card(v) }.buttonStyle(.plain)
                    }
                    if !store.loaded && store.error == nil { ProgressView().frame(maxWidth: .infinity).padding(40) }
                }
                .padding(16)
            }
            .refreshable { await store.refresh() }
            .svBackdrop()
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(for: String.self) { id in
                VenueDetailScreen(store: store, workspace: workspace, venueId: id, openWorkspace: openWorkspace, openActivities: openActivities)
            }
            .sheet(isPresented: $adding) { VenueForm(title: tr("New venue"), name: "", address: "", timezone: TimeZone.current.identifier) { name, address, zone in
                do {
                    guard let owner = store.api.auth.session?.userId else { throw BackendError.notSignedIn }
                    let id = try await store.api.createLocation(ownerId: owner, email: store.api.auth.session?.email, name: name)
                    try await store.api.updateVenue(id: id, ["address": address, "timezone": zone])
                    await store.refresh(); return nil
                } catch { return goMessage(error) }
            } }
        }
    }

    private var totals: some View {
        HStack {
            total(tr("Venues"), "\(store.venues.count)", .white)
            total(tr("Online cameras"), "\(store.venues.reduce(0) { $0 + $1.camerasOnline }) / \(store.venues.reduce(0) { $0 + $1.camerasTotal })", .white)
            let n = store.venues.filter { $0.openRisks > 0 }.count
            total(tr("Need attention"), "\(n)", n > 0 ? SV.warn : SV.ok)
        }.svCard(padding: 13)
    }
    private func total(_ title: String, _ value: String, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) { Text(title).font(.caption2).foregroundStyle(SV.textSecondary).lineLimit(1).minimumScaleFactor(0.7); Text(value).font(SV.number(18)).foregroundStyle(color) }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private func card(_ v: VenueOverview) -> some View {
        VStack(spacing: 0) {
            GoImage(api: store.api, name: "\(v.id)/venue.jpg", fallbackIcon: "building.2").frame(height: 118)
                .overlay(alignment: .topLeading) { GoPill(text: v.isActive ? tr("Active") : tr("Inactive"), color: v.isActive ? SV.ok : SV.textSecondary, dot: true).background(.black.opacity(0.5), in: Capsule()).padding(10) }
                .overlay(alignment: .topTrailing) { if v.id == store.venueId { GoPill(text: tr("Open now"), color: .white).background(SV.accent, in: Capsule()).padding(10) } }
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text(v.name).font(.headline).foregroundStyle(.white)
                    if let a = v.address, !a.isEmpty { Text(a).font(.caption).foregroundStyle(SV.textSecondary) }
                    HStack(spacing: 6) {
                        Text(v.camerasTotal == 0 ? tr("No cameras yet") : tr("%d of %d cameras online", v.camerasOnline, v.camerasTotal))
                        if let last = v.lastActivityAt { Text("· " + GoFormat.ago(last)) }
                    }.font(.caption).foregroundStyle(SV.textSecondary).lineLimit(1)
                    if v.openRisks > 0 { GoPill(text: tr("%d to review", v.openRisks), color: SV.warn) }
                }
                Spacer()
                Image(systemName: "chevron.right").font(.footnote).foregroundStyle(SV.textSecondary)
            }.padding(13)
        }
        .background(SV.surface).clipShape(RoundedRectangle(cornerRadius: 17, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 17, style: .continuous).stroke(SV.stroke, lineWidth: 1))
    }
}

struct VenueDetailScreen: View {
    @ObservedObject var store: GoStore
    let workspace: Workspace
    let venueId: String
    let openWorkspace: (String, String) -> Void
    let openActivities: (ActivityFilter) -> Void
    @State private var summary: DashboardSummary?
    @State private var cameras: [VenueCamera] = []
    @State private var recent: [ActivityItem] = []
    @State private var error: String?
    @State private var editing = false

    private var venue: VenueOverview? { store.venues.first { $0.id == venueId } }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                GoImage(api: store.api, name: "\(venueId)/venue.jpg", fallbackIcon: "building.2").frame(height: 180).clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .overlay(alignment: .bottomTrailing) {
                        GoImagePicker(api: store.api, name: "\(venueId)/venue.jpg", onDone: { error = $0; Task { await store.refresh() } }) { Label(tr("Change photo"), systemImage: "camera").font(.caption.weight(.semibold)).padding(9).background(.black.opacity(0.6), in: Capsule()).foregroundStyle(.white) }.padding(10)
                    }
                if let error { GoErrorBar(message: error) { Task { await load() } } }
                if let v = venue {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(v.name).font(.title2.bold()).foregroundStyle(.white)
                        Text([v.address, v.timezone].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")).font(.footnote).foregroundStyle(SV.textSecondary)
                    }
                    if v.id != store.venueId { Button(tr("Open this venue")) { openWorkspace(v.id, v.name) }.buttonStyle(SVPrimaryButtonStyle()) }
                    if let s = summary {
                        HStack(spacing: 10) { stat(tr("Sales Today"), GoFormat.money(s.salesToday, s.currency)); stat(tr("48 Hours Sales"), GoFormat.money(s.sales48h, s.currency)); stat(tr("To review"), "\(s.openRisks)") }
                    }
                    list(tr("Cameras")) {
                        if cameras.isEmpty { Text(tr("No cameras yet")).font(.footnote).foregroundStyle(SV.textSecondary) }
                        ForEach(cameras) { c in HStack { Circle().fill(c.stateColor).frame(width: 8, height: 8); Text(c.name).foregroundStyle(.white); Spacer(); Text(c.stateLabel).foregroundStyle(SV.textSecondary) }.font(.footnote) }
                    }
                    list(tr("Recent Activities")) {
                        if recent.isEmpty { Text(tr("No activities in the last 48 hours")).font(.footnote).foregroundStyle(SV.textSecondary) }
                        ForEach(recent) { item in NavigationLink { ActivityDetailScreen(api: store.api, id: item.id) { Task { await load(); await store.refresh() } } } label: { ActivityRowView(item: item) }.buttonStyle(.plain) }
                        if !recent.isEmpty { Button(tr("View All")) { openActivities(ActivityFilter(venueId: venueId)) }.font(.footnote.weight(.semibold)).tint(SV.accent) }
                    }
                    list(tr("Manage")) {
                        NavigationLink { ScheduleScreen(store: store, venueId: venueId) } label: { link(tr("Recognition hours"), "clock") }
                        NavigationLink { WorkerManagementView(workspace: workspace) } label: { link(tr("Workers and join codes"), "person.2.badge.key") }
                        Button { editing = true } label: { link(tr("Name, address and time zone"), "pencil") }
                        Button { Task { await setActive(!v.isActive) } } label: { link(v.isActive ? tr("Deactivate venue") : tr("Activate venue"), v.isActive ? "pause.circle" : "play.circle") }
                    }.buttonStyle(.plain)
                }
            }
            .padding(16)
        }
        .refreshable { await store.refresh(); await load() }
        .svBackdrop()
        .navigationBarTitleDisplayMode(.inline).toolbarBackground(SV.bg, for: .navigationBar)
        .task(id: "\(venueId)-\(store.activityVersion)") { await load() }
        .sheet(isPresented: $editing) {
            if let v = venue { VenueForm(title: tr("Edit venue"), name: v.name, address: v.address ?? "", timezone: v.timezone) { name, address, zone in
                do { try await store.api.updateVenue(id: v.id, ["name": name, "address": address, "timezone": zone]); await store.refresh(); return nil } catch { return goMessage(error) }
            } }
        }
    }

    private func stat(_ t: String, _ v: String) -> some View { VStack(alignment: .leading, spacing: 5) { Text(t).font(.caption2).foregroundStyle(SV.textSecondary).lineLimit(1).minimumScaleFactor(0.7); Text(v).font(SV.number(17)).foregroundStyle(.white).lineLimit(1).minimumScaleFactor(0.5) }.svCard(padding: 11) }
    private func list<C: View>(_ title: String, @ViewBuilder _ content: () -> C) -> some View { VStack(alignment: .leading, spacing: 12) { Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(.white); content() }.svCard() }
    private func link(_ t: String, _ icon: String) -> some View { HStack { Image(systemName: icon).frame(width: 24).foregroundStyle(SV.accent); Text(t).foregroundStyle(.white); Spacer(); Image(systemName: "chevron.right").font(.caption2).foregroundStyle(SV.textSecondary) }.font(.subheadline).padding(.vertical, 3).contentShape(Rectangle()) }

    private func load() async {
        do {
            async let s = store.api.dashboard(venueId: venueId)
            async let c = store.api.cameras(venueId: venueId)
            async let r = store.api.activities(ActivityFilter(venueId: venueId), limit: 5)
            (summary, cameras, recent) = try await (s, c, r); error = nil
        } catch { if !Task.isCancelled, (error as? URLError)?.code != .cancelled { self.error = goMessage(error) } }
    }
    private func setActive(_ on: Bool) async { do { try await store.api.updateVenue(id: venueId, ["is_active": on]); await store.refresh() } catch { self.error = goMessage(error) } }
}

private struct VenueForm: View {
    let title: String
    @State var name: String
    @State var address: String
    @State var timezone: String
    let save: (String, String, String) async -> String?
    @Environment(\.dismiss) private var dismiss
    @State private var busy = false
    @State private var error: String?
    var body: some View {
        NavigationStack {
            Form {
                Section { TextField(tr("Name"), text: $name); TextField(tr("Address"), text: $address) }
                Section { Picker(tr("Time zone"), selection: $timezone) { ForEach(TimeZone.knownTimeZoneIdentifiers.contains(timezone) ? TimeZone.knownTimeZoneIdentifiers : [timezone] + TimeZone.knownTimeZoneIdentifiers, id: \.self) { Text($0.replacingOccurrences(of: "_", with: " ")).tag($0) } }.pickerStyle(.navigationLink) }
                    footer: { Text(tr("Sales per day and recognition hours use this time zone.")) }
                if let error { Text(error).foregroundStyle(SV.danger) }
            }
            .svScreen().navigationTitle(title).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(tr("Cancel")) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button(tr("Save")) { Task { busy = true; error = await save(name.trimmingCharacters(in: .whitespaces), address.trimmingCharacters(in: .whitespaces), timezone); busy = false; if error == nil { dismiss() } } }.disabled(busy || name.trimmingCharacters(in: .whitespaces).isEmpty) }
            }
        }.preferredColorScheme(.dark)
    }
}
