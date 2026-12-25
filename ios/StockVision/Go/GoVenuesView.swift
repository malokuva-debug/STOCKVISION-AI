import SwiftUI

struct GoVenuesView: View {
    @ObservedObject var store: GoStore
    let workspace: Workspace
    @Binding var path: [String]
    let openWorkspace: (String, String) -> Void
    let openActivities: (ActivityFilter) -> Void
    let onSignOut: () -> Void
    @State private var adding = false

    var body: some View {
        NavigationStack(path: $path) {
            Group { if store.venues.count == 1 { detail(store.venues[0].id) } else { list } }
                .navigationDestination(for: String.self) { detail($0) }
        }
    }

    private func detail(_ id: String) -> some View {
        VenueDetailScreen(store: store, workspace: workspace, venueId: id, openWorkspace: openWorkspace, openActivities: openActivities, onSignOut: onSignOut)
    }

    private var list: some View {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    GoHeader(title: tr("Venues"), subtitle: tr("Manage your business locations")) {
                        Button { adding = true } label: { Label(tr("Add venue"), systemImage: "plus").font(.footnote.weight(.semibold)).foregroundStyle(SV.onAccent) }.tint(SV.accent)
                            .buttonStyle(.borderedProminent).buttonBorderShape(.capsule)
                    }
                    if let error = store.error { GoErrorBar(message: error) { Task { await store.refresh() } } }
                    if store.loaded { totals }
                    VStack(spacing: 0) {
                        ForEach(store.venues) { v in
                            NavigationLink(value: v.id) { place(v) }.buttonStyle(SVPressStyle())
                            if v.id != store.venues.last?.id { Rectangle().fill(SV.stroke).frame(height: 1) }
                        }
                    }.background(SV.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous)).clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous)).overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(SV.stroke, lineWidth: 1))
                    if !store.loaded && store.error == nil { ProgressView().frame(maxWidth: .infinity).padding(40) }
                }
                .padding(16)
            }
            .refreshable { await store.refresh() }
            .svBackdrop()
            .toolbar(.hidden, for: .navigationBar)
            .sheet(isPresented: $adding) { NewVenueForm(store: store) }
    }

    private func place(_ v: VenueOverview) -> some View {
        HStack(spacing: 13) {
            GoImage(api: store.api, name: "\(v.id)/venue.jpg", fallbackIcon: "building.2").frame(width: 78, height: 66).clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            VStack(alignment: .leading, spacing: 5) {
                Text(v.name).font(.body.weight(.semibold)).foregroundStyle(.white).lineLimit(1)
                Text(v.camerasTotal == 0 ? tr("No cameras yet") : tr("%d of %d cameras online", v.camerasOnline, v.camerasTotal)).font(.caption).foregroundStyle(SV.textSecondary).lineLimit(1)
                HStack(spacing: 6) {
                    GoPill(text: v.isActive ? tr("Active") : tr("Inactive"), color: v.isActive ? SV.ok : SV.textSecondary)
                    if v.id == store.venueId { GoPill(text: tr("Open now"), color: SV.accent) }
                    if v.openRisks > 0 { GoPill(text: "\(v.openRisks)", color: SV.warn, dot: true) }
                }
            }
            Spacer(minLength: 4)
            Image(systemName: "chevron.right").font(.subheadline.weight(.bold)).foregroundStyle(SV.accent)
        }.padding(10).padding(.trailing, 4).contentShape(Rectangle())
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
}

private struct NewVenueForm: View {
    let store: GoStore
    var body: some View {
        VenueForm(title: tr("New venue"), name: "", address: "", timezone: TimeZone.current.identifier) { name, address, zone in
            do {
                _ = try await store.api.createVenue(name: name, address: address, timezone: zone)
                await store.refresh(); return nil
            } catch { return goMessage(error) }
        }
    }
}

/// The page of one venue: photo, name and the way to everything that belongs to it.
struct VenueDetailScreen: View {
    @ObservedObject var store: GoStore
    let workspace: Workspace
    let venueId: String
    let openWorkspace: (String, String) -> Void
    let openActivities: (ActivityFilter) -> Void
    let onSignOut: () -> Void
    @State private var askOpen = false

    private var venue: VenueOverview? { store.venues.first { $0.id == venueId } }

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                if let error = store.error { GoErrorBar(message: error) { Task { await store.refresh() } } }
                if let v = venue {
                    card(v)
                    VStack(spacing: 0) {
                        NavigationLink { VenueInfoScreen(store: store, venueId: venueId, openWorkspace: openWorkspace, openActivities: openActivities) } label: { line("info.circle.fill", tr("Venue details")) }
                        separator
                        // the products of the open venue are on this phone; another venue is opened first, with its PIN
                        if v.id == store.venueId {
                            NavigationLink { VenueProductsScreen(store: store, workspace: workspace) } label: { line("cup.and.saucer.fill", tr("Venue products")) }
                        } else { Button { askOpen = true } label: { line("cup.and.saucer.fill", tr("Venue products")) } }
                        separator
                        NavigationLink { ReportView(api: store.api, kind: .owner(venues: [VenueRef(id: v.id, name: v.name)])) } label: { line("chart.bar.fill", tr("Reports")) }
                        separator
                        NavigationLink { VenueCamerasScreen(store: store, venueId: venueId) } label: { line("camera.fill", tr("Camera settings")) }
                        separator
                        NavigationLink { VenueAccessScreen(store: store, workspace: workspace, venue: VenueRef(id: v.id, name: v.name), onSignOut: onSignOut) } label: { line("person.2.fill", tr("Manage access")) }
                    }
                    .buttonStyle(.plain)
                    .background(SV.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous)).overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(SV.stroke, lineWidth: 1))
                }
            }.padding(16)
        }
        .refreshable { await store.refresh() }
        .venueBar(tr("My venue"))
        .confirmationDialog(tr("Venue products open in that venue. Open it with its PIN?"), isPresented: $askOpen, titleVisibility: .visible) {
            Button(tr("Open this venue")) { if let v = venue { openWorkspace(v.id, v.name) } }
        }
    }

    private func card(_ v: VenueOverview) -> some View {
        VStack(spacing: 0) {
            Color.clear.aspectRatio(16 / 9, contentMode: .fit).overlay { GoImage(api: store.api, name: "\(v.id)/venue.jpg", fallbackIcon: "building.2") }.clipped()
            HStack(spacing: 12) {
                Text(v.name).font(.title3.weight(.semibold)).foregroundStyle(.white).lineLimit(2)
                Spacer(minLength: 8)
                Text(v.isActive ? tr("Active") : tr("Inactive")).font(.footnote.weight(.semibold)).foregroundStyle(.white).padding(.horizontal, 14).padding(.vertical, 6).background(v.isActive ? SV.ok : SV.raised, in: Capsule())
            }.padding(16)
        }
        .background(SV.surface).clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous)).overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(SV.stroke, lineWidth: 1))
        .accessibilityElement(children: .combine)
    }
    private var separator: some View { Rectangle().fill(SV.stroke).frame(height: 1).padding(.leading, 58).padding(.trailing, 16) }
    private func line(_ icon: String, _ title: String) -> some View {
        HStack(spacing: 16) {
            Image(systemName: icon).font(.system(size: 19)).foregroundStyle(.white.opacity(0.85)).frame(width: 26)
            Text(title).font(.body).foregroundStyle(.white)
            Spacer()
            Image(systemName: "chevron.right").font(.subheadline.weight(.semibold)).foregroundStyle(.white.opacity(0.7))
        }.padding(.horizontal, 16).frame(minHeight: 60).contentShape(Rectangle())
    }
}

private extension View {
    func venueBar(_ title: String) -> some View {
        svBackdrop().navigationTitle(title).navigationBarTitleDisplayMode(.inline).toolbarBackground(SV.bg, for: .navigationBar).toolbar(.visible, for: .navigationBar)
    }
}

private struct VenueProductsScreen: View {
    @ObservedObject var store: GoStore
    let workspace: Workspace
    @ObservedObject private var sync: SyncEngine
    init(store: GoStore, workspace: Workspace) { self.store = store; self.workspace = workspace; _sync = ObservedObject(wrappedValue: workspace.sync) }
    var body: some View {
        GoProductsView(db: workspace.db, api: store.api, venueId: store.venueId, refreshToken: sync.dataVersion, currency: store.profile?.currency ?? store.summary?.currency ?? "EUR")
            .navigationTitle(tr("Venue products")).toolbar(.visible, for: .navigationBar)
    }
}

struct VenueInfoScreen: View {
    @ObservedObject var store: GoStore
    let venueId: String
    let openWorkspace: (String, String) -> Void
    let openActivities: (ActivityFilter) -> Void
    @State private var summary: DashboardSummary?
    @State private var recent: [ActivityItem] = []
    @State private var error: String?
    @State private var editing = false
    @State private var adding = false
    @State private var askOff = false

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
                    VStack(spacing: 12) {
                        fact(tr("Name"), v.name); fact(tr("Address"), v.address.flatMap { $0.isEmpty ? nil : $0 } ?? "—"); fact(tr("Time zone"), v.timezone.replacingOccurrences(of: "_", with: " "))
                    }.svCard()
                    VStack(spacing: 0) {
                        Button { editing = true } label: { SettingsRow(icon: "pencil", color: SV.accent, title: tr("Name, address and time zone")) }
                        SettingsDivider()
                        Button { if v.isActive { askOff = true } else { Task { await setActive(true) } } } label: { SettingsRow(icon: v.isActive ? "pause.circle.fill" : "play.circle.fill", color: SV.accent, title: v.isActive ? tr("Deactivate venue") : tr("Activate venue"), chevron: false) }
                    }.buttonStyle(.plain).svCard(padding: 0)
                    if v.id != store.venueId { Button(tr("Open this venue")) { openWorkspace(v.id, v.name) }.buttonStyle(SVPrimaryButtonStyle()) }
                    if let s = summary {
                        HStack(spacing: 10) { stat(tr("Sales Today"), GoFormat.money(s.salesToday, s.currency)); stat(tr("48 Hours Sales"), GoFormat.money(s.sales48h, s.currency)); stat(tr("To review"), "\(s.openRisks)") }
                    }
                    VStack(alignment: .leading, spacing: 12) {
                        Text(tr("Recent Activities")).font(.subheadline.weight(.semibold)).foregroundStyle(.white)
                        if recent.isEmpty { Text(tr("No activities in the last 48 hours")).font(.footnote).foregroundStyle(SV.textSecondary) }
                        ForEach(recent) { item in NavigationLink { ActivityDetailScreen(api: store.api, id: item.id, onChange: { Task { await load(); await store.refresh() } }) } label: { ActivityRowView(item: item, api: store.api) }.buttonStyle(.plain) }
                        if !recent.isEmpty { Button(tr("View All")) { openActivities(ActivityFilter(venueId: venueId)) }.font(.footnote.weight(.semibold)).tint(SV.accent) }
                    }.svCard()
                    if store.venues.count == 1 { Button { adding = true } label: { Label(tr("Add venue"), systemImage: "plus") }.buttonStyle(SVSecondaryButtonStyle()) }
                }
            }.padding(16)
        }
        .refreshable { await store.refresh(); await load() }
        .venueBar(tr("Venue details"))
        .task(id: "\(venueId)-\(store.activityVersion)") { await load() }
        .sheet(isPresented: $adding) { NewVenueForm(store: store) }
        .sheet(isPresented: $editing) {
            if let v = venue { VenueForm(title: tr("Edit venue"), name: v.name, address: v.address ?? "", timezone: v.timezone) { name, address, zone in
                do { try await store.api.updateVenue(id: v.id, ["name": name, "address": address, "timezone": zone]); await store.refresh(); return nil } catch { return goMessage(error) }
            } }
        }
        .confirmationDialog(tr("Deactivate venue"), isPresented: $askOff, titleVisibility: .visible) { Button(tr("Deactivate venue"), role: .destructive) { Task { await setActive(false) } } }
    }

    private func fact(_ t: String, _ v: String) -> some View { HStack(alignment: .top, spacing: 14) { Text(t).foregroundStyle(SV.textSecondary); Spacer(); Text(v).foregroundStyle(.white).multilineTextAlignment(.trailing) }.font(.subheadline) }
    private func stat(_ t: String, _ v: String) -> some View { VStack(alignment: .leading, spacing: 5) { Text(t).font(.caption2).foregroundStyle(SV.textSecondary).lineLimit(1).minimumScaleFactor(0.7); Text(v).font(SV.number(17)).foregroundStyle(.white).lineLimit(1).minimumScaleFactor(0.5) }.svCard(padding: 11) }

    private func load() async {
        do {
            async let s = store.api.dashboard(venueId: venueId)
            async let r = store.api.activities(ActivityFilter(venueId: venueId), limit: 5)
            (summary, recent) = try await (s, r); error = nil
        } catch { if !Task.isCancelled, (error as? URLError)?.code != .cancelled { self.error = goMessage(error) } }
    }
    private func setActive(_ on: Bool) async { do { try await store.api.updateVenue(id: venueId, ["is_active": on]); await store.refresh() } catch { self.error = goMessage(error) } }
}

private struct VenueCamerasScreen: View {
    @ObservedObject var store: GoStore
    let venueId: String
    @Environment(\.services) private var services
    @State private var cameras: [VenueCamera]?
    @State private var error: String?
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if let error { GoErrorBar(message: error) { Task { await load() } } }
                if let cameras {
                    if cameras.isEmpty { GoEmpty(icon: "video", title: tr("No cameras yet"), text: tr("Gastro Smart connects your DVR or IP cameras for you. Contact us to add one.")) }
                    else {
                        VStack(spacing: 0) {
                            ForEach(cameras) { c in
                                HStack(spacing: 13) { Circle().fill(c.stateColor).frame(width: 9, height: 9); Text(c.name).foregroundStyle(.white); Spacer(); Text(c.stateLabel).font(.subheadline).foregroundStyle(SV.textSecondary) }.padding(16)
                                if c.id != cameras.last?.id { SettingsDivider() }
                            }
                        }.svCard(padding: 0)
                    }
                } else if error == nil { ProgressView().tint(SV.accent).frame(maxWidth: .infinity).padding(40) }
                if services.contains("recognition") { NavigationLink { ScheduleScreen(store: store, venueId: venueId) } label: { SettingsRow(icon: "clock.fill", color: SV.accent, title: tr("Recognition hours")) }.buttonStyle(.plain).svCard(padding: 0) }
            }.padding(16)
        }
        .refreshable { await load() }
        .venueBar(tr("Camera settings"))
        .task { await load() }
    }
    private func load() async { do { cameras = try await store.api.cameras(venueId: venueId); error = nil } catch { if !Task.isCancelled { self.error = goMessage(error) } } }
}

private struct VenueAccessScreen: View {
    @ObservedObject var store: GoStore
    let workspace: Workspace
    let venue: VenueRef
    let onSignOut: () -> Void
    @Environment(\.services) private var services
    @State private var changingPin = false
    @State private var pinChanged = false
    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                if services.contains("workers") {
                    NavigationLink { WorkerManagementView(workspace: workspace) } label: { SettingsRow(icon: "person.2.fill", color: SV.accent, title: tr("Employees")) }
                    SettingsDivider()
                }
                Button { changingPin = true } label: { SettingsRow(icon: "lock.fill", color: SV.accent, title: tr("Venue PIN"), value: tr("Change")) }
            }.buttonStyle(.plain).svCard(padding: 0).padding(16)
        }
        .venueBar(tr("Manage access"))
        .fullScreenCover(isPresented: $changingPin) {
            VenuePinView(api: store.api, venue: venue, purpose: .change, onDone: { changingPin = false; pinChanged = true }, onCancel: { changingPin = false }, onForgot: { changingPin = false; onSignOut() }).modalRoot()
        }
        .alert(tr("The venue PIN was changed."), isPresented: $pinChanged) { Button(tr("OK"), role: .cancel) {} }
    }
}

struct VenueForm: View {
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
            SVForm {
                Section { TextField(tr("Name"), text: $name); TextField(tr("Address"), text: $address) }
                Section { Picker(tr("Time zone"), selection: $timezone) { ForEach(TimeZone.knownTimeZoneIdentifiers.contains(timezone) ? TimeZone.knownTimeZoneIdentifiers : [timezone] + TimeZone.knownTimeZoneIdentifiers, id: \.self) { Text($0.replacingOccurrences(of: "_", with: " ")).tag($0) } }.pickerStyle(.navigationLink) }
                    footer: { Text(tr("Sales per day and recognition hours use this time zone.")) }
                if let error { Text(error).foregroundStyle(SV.danger) }
            }
            .navigationTitle(title).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(tr("Cancel")) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button(tr("Save")) { Task { busy = true; error = await save(name.trimmingCharacters(in: .whitespaces), address.trimmingCharacters(in: .whitespaces), timezone); busy = false; if error == nil { dismiss() } } }.disabled(busy || name.trimmingCharacters(in: .whitespaces).isEmpty) }
            }
        }.modalRoot()
    }
}
