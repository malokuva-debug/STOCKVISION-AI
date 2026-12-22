import SwiftUI
import UIKit

/// The Super Admin app, for the STOCKVISION GO team only. In English on purpose: customers never see it.
struct AdminShellView: View {
    enum Tab: Hashable { case tenants, billing, system, ai, account }
    let api: BackendAPI
    let email: String?
    let onSignOut: () -> Void
    @State private var tab: Tab
    @State private var path: [String] = []

    init(api: BackendAPI, email: String?, initialTab: Tab = .tenants, onSignOut: @escaping () -> Void) { self.api = api; self.email = email; self.onSignOut = onSignOut; _tab = State(initialValue: initialTab) }

    var body: some View {
        Group {
            switch tab {
            case .tenants: AdminTenantsView(api: api, path: $path)
            case .billing: AdminBillingView(api: api)
            case .system: AdminSystemView(api: api) { path = [$0]; tab = .tenants }
            case .ai: AdminAIView(api: api)
            case .account: AdminAccountView(api: api, email: email, onSignOut: onSignOut)
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            HStack(spacing: 0) { item(.tenants, "Tenants", "building.2.fill"); item(.billing, "Billing", "banknote.fill"); item(.system, "System", "waveform.path.ecg"); item(.ai, "AI", "brain"); item(.account, "Account", "person.badge.shield.checkmark.fill") }
                .padding(.top, 9).padding(.bottom, 4).background(SV.surface.ignoresSafeArea(edges: .bottom)).overlay(alignment: .top) { Rectangle().fill(Color.purple.opacity(0.7)).frame(height: 2).allowsHitTesting(false) }
        }
        .preferredColorScheme(.dark)
    }
    private func item(_ t: Tab, _ title: String, _ icon: String) -> some View {
        Button { if tab == t, t == .tenants { path = [] }; tab = t } label: {
            VStack(spacing: 5) { Image(systemName: icon).font(.system(size: 18, weight: .medium)).frame(height: 21); Text(title).font(.system(size: 10, weight: .medium)) }
                .foregroundStyle(tab == t ? Color.white : SV.textSecondary).frame(maxWidth: .infinity).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityAddTraits(tab == t ? .isSelected : [])
    }
}

private func statusColor(_ s: String) -> Color { s == "active" ? SV.ok : (s == "pending" ? SV.warn : SV.danger) }

/// A password or token that is shown exactly once.
struct OneTimeSecret: Identifiable { let id = UUID(); let title: String; let text: String; let rows: [(String, String)] }
struct OneTimeSecretView: View {
    let secret: OneTimeSecret
    @Environment(\.dismiss) private var dismiss
    @State private var copied: String?
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(secret.title).font(.title2.bold()).foregroundStyle(.white)
            Label("Shown only once. Copy it before you close this.", systemImage: "exclamationmark.triangle.fill").font(.footnote).foregroundStyle(SV.warn)
            Text(secret.text).font(.subheadline).foregroundStyle(SV.textSecondary)
            ForEach(secret.rows, id: \.0) { name, value in
                Button { UIPasteboard.general.string = value; copied = name } label: {
                    VStack(alignment: .leading, spacing: 5) {
                        HStack { Text(name).font(.caption).foregroundStyle(SV.textSecondary); Spacer(); Label(copied == name ? "Copied" : "Copy", systemImage: copied == name ? "checkmark" : "doc.on.doc").font(.caption.weight(.semibold)).foregroundStyle(SV.accent) }
                        Text(value).font(.body.monospaced()).foregroundStyle(.white).multilineTextAlignment(.leading)
                    }.svCard(padding: 14)
                }.buttonStyle(.plain)
            }
            Spacer()
            Button("Done") { dismiss() }.buttonStyle(SVPrimaryButtonStyle())
        }.padding(22).svBackdrop().interactiveDismissDisabled().preferredColorScheme(.dark)
    }
}

// MARK: - Tenants

struct AdminTenantsView: View {
    let api: BackendAPI
    @Binding var path: [String]
    @State private var tenants: [AdminTenant] = []
    @State private var loaded = false
    @State private var error: String?
    @State private var search = ""
    @State private var adding = false
    private var shown: [AdminTenant] {
        let q = search.trimmingCharacters(in: .whitespaces)
        return q.isEmpty ? tenants : tenants.filter { $0.name.localizedCaseInsensitiveContains(q) || ($0.email ?? "").localizedCaseInsensitiveContains(q) }
    }

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    GoHeader(title: "Tenants", subtitle: "\(tenants.count) customers") {
                        NavigationLink { AdminAnnouncementsView(api: api) } label: { Image(systemName: "megaphone.fill").font(.footnote.weight(.semibold)).padding(4) }.buttonStyle(.bordered).buttonBorderShape(.capsule).accessibilityLabel("Announcements")
                        Button { adding = true } label: { Label("New", systemImage: "plus").font(.footnote.weight(.semibold)) }.buttonStyle(.borderedProminent).buttonBorderShape(.capsule)
                    }
                    if let error { GoErrorBar(message: error) { Task { await load() } } }
                    if tenants.count > 5 { TextField("Search name or email", text: $search).autocorrectionDisabled().textInputAutocapitalization(.never).padding(12).background(SV.surface, in: RoundedRectangle(cornerRadius: 13, style: .continuous)) }
                    ForEach(shown) { t in NavigationLink(value: t.id) { row(t) }.buttonStyle(SVPressStyle()) }
                    if loaded && tenants.isEmpty { GoEmpty(icon: "building.2", title: "No customers yet", text: "Add the first one. You set up everything step by step while the customer accepts the invitation.", action: ("New customer", { adding = true })) }
                    if !loaded && error == nil { ProgressView().tint(SV.accent).frame(maxWidth: .infinity).padding(50) }
                }.padding(16)
            }
            .refreshable { await load() }
            .svBackdrop().toolbar(.hidden, for: .navigationBar)
            .navigationDestination(for: String.self) { AdminTenantView(api: api, id: $0) }
            .onAppear { Task { await load() } }
            .fullScreenCover(isPresented: $adding) { AdminSetupView(api: api, tenantId: nil) { adding = false; Task { await load() } } }
        }
    }

    private func row(_ t: AdminTenant) -> some View {
        HStack(spacing: 13) {
            Text(String((t.name.isEmpty ? (t.email ?? "?") : t.name).prefix(1)).uppercased()).font(.headline).foregroundStyle(statusColor(t.status)).frame(width: 44, height: 44).background(statusColor(t.status).opacity(0.14), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            VStack(alignment: .leading, spacing: 4) {
                Text(t.name.isEmpty ? "No name" : t.name).font(.body.weight(.semibold)).foregroundStyle(.white).lineLimit(1)
                if let e = t.email { Text(e).font(.caption).foregroundStyle(SV.textSecondary).lineLimit(1) }
                Text("\(t.venues) venues · \(t.camerasOnline)/\(t.camerasTotal) cameras · \(t.workers) employees").font(.caption).foregroundStyle(SV.textSecondary).lineLimit(1).minimumScaleFactor(0.8)
            }
            Spacer(minLength: 4)
            VStack(alignment: .trailing, spacing: 6) { GoPill(text: t.confirmed == false ? "Invited" : t.status.capitalized, color: t.confirmed == false ? SV.warn : statusColor(t.status)); if t.setupDone == false { GoPill(text: "Finish setup", color: SV.accent) }; if t.openRisks > 0 { GoPill(text: "\(t.openRisks) open", color: SV.warn) } }
        }.svCard(padding: 13)
    }

    private func load() async { do { tenants = try await api.adminTenants(); loaded = true; error = nil } catch { if !Task.isCancelled { self.error = goMessage(error) } } }
}

private let serviceInfo: [(id: String, name: String, icon: String, text: String)] = [
    ("cameras", "Venue cameras", "video.fill", "DVR / IP cameras through the gateway"),
    ("recognition", "AI recognition", "brain", "Activities and automatic sales"),
    ("recordings", "Recordings", "film.fill", "Event video, kept 48 hours"),
    ("workers", "Employees", "person.2.fill", "Join codes and employee sign-in")]

struct AdminTenantView: View {
    let api: BackendAPI
    let id: String
    @State private var t: AdminTenantDetail?
    @State private var error: String?
    @State private var busy = false
    @State private var note = ""
    @State private var maxVenues = 14
    @State private var confirmReset = false
    @State private var confirmSuspend = false
    @State private var secret: OneTimeSecret?
    @State private var settingUp = false
    @State private var mailMessage: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                if let error { GoErrorBar(message: error) { Task { await load() } } }
                if let t { content(t) } else if error == nil { ProgressView().tint(SV.accent).frame(maxWidth: .infinity).padding(60) }
            }.padding(16).buttonStyle(.plain)
        }
        .scrollDismissesKeyboard(.interactively)
        .refreshable { await load() }
        .svBackdrop().navigationTitle("Tenant").navigationBarTitleDisplayMode(.inline).toolbarBackground(SV.bg, for: .navigationBar)
        .onAppear { Task { await load() } }
        .sheet(item: $secret) { OneTimeSecretView(secret: $0) }
        .fullScreenCover(isPresented: $settingUp) { AdminSetupView(api: api, tenantId: id) { settingUp = false; Task { await load() } } }
        .confirmationDialog("Reset the password?", isPresented: $confirmReset, titleVisibility: .visible) { Button("Reset password", role: .destructive) { Task { await reset() } } } message: { Text("The owner is signed out and needs the new temporary password. They choose their own at the next sign-in.") }
        .confirmationDialog("Suspend this tenant?", isPresented: $confirmSuspend, titleVisibility: .visible) { Button("Suspend", role: .destructive) { Task { await save(status: "suspended") } } } message: { Text("The owner, all employees and all cameras stop working at once. No data is deleted.") }
    }

    @ViewBuilder private func content(_ t: AdminTenantDetail) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack { Text(t.name.isEmpty ? "No name" : t.name).font(.title2.bold()).foregroundStyle(.white); Spacer(); GoPill(text: t.status.capitalized, color: statusColor(t.status), dot: true) }
            if let e = t.email { Text(e).font(.subheadline).foregroundStyle(SV.textSecondary).textSelection(.enabled) }
            if t.status == "active" { Button("Suspend tenant") { confirmSuspend = true }.buttonStyle(SVSecondaryButtonStyle()).disabled(busy) }
            else { Button("Activate") { Task { await save(status: "active") } }.buttonStyle(SVPrimaryButtonStyle()).disabled(busy) }
        }.svCard()

        if t.confirmed == false { InviteCard(api: api, ownerId: t.id, email: t.email ?? "", language: t.language ?? "en", result: nil) }
        if t.setupDone == false || t.venues.isEmpty { Button { settingUp = true } label: { Label("Continue the setup", systemImage: "list.number") }.buttonStyle(SVPrimaryButtonStyle()) }

        SettingsGroup(title: "Services", footer: "Changes work at once. The server refuses a service that is off, whatever version of the app is used.") {
            ForEach(serviceInfo, id: \.id) { s in
                Toggle(isOn: Binding(get: { t.services.contains(s.id) }, set: { on in Task { await save(services: on ? t.services + [s.id] : t.services.filter { $0 != s.id }) } })) {
                    HStack(spacing: 14) {
                        Image(systemName: s.icon).font(.system(size: 14, weight: .semibold)).foregroundStyle(.white).frame(width: 31, height: 31).background(SV.accent.gradient, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        VStack(alignment: .leading, spacing: 2) { Text(s.name).foregroundStyle(.white); Text(s.text).font(.caption).foregroundStyle(SV.textSecondary) }
                    }
                }.tint(SV.accent).disabled(busy).padding(.horizontal, 14).padding(.vertical, 10)
                if s.id != serviceInfo.last?.id { SettingsDivider() }
            }
        }

        SettingsGroup(title: "Venues, cameras and PIN") {
            if t.venues.isEmpty { Text("The owner has not created a venue yet.").font(.footnote).foregroundStyle(SV.textSecondary).padding(16).frame(maxWidth: .infinity, alignment: .leading) }
            ForEach(t.venues) { v in
                NavigationLink { AdminVenueView(api: api, tenantId: t.id, venueId: v.id) } label: {
                    SettingsRow(icon: "building.2.fill", color: v.isActive ? .teal : .gray, title: v.name, value: v.cameras.isEmpty ? "No cameras" : "\(v.cameras.filter { $0.online }.count)/\(v.cameras.count) online")
                }
                if v.id != t.venues.last?.id { SettingsDivider() }
            }
        }

        SettingsGroup(title: "Account") {
            NavigationLink { AIRulesEditor(api: api, owner: t.id, rules: t.ai, custom: t.aiCustom, onSaved: load) } label: { SettingsRow(icon: "brain", color: .purple, title: "AI rules", value: t.aiCustom ? "Own rules" : "Platform default") }
            SettingsDivider()
            if t.confirmed != false { Button { emailPassword() } label: { SettingsRow(icon: "envelope.fill", color: .blue, title: "Email a password link", chevron: false) }.disabled(busy); SettingsDivider() }
            Button { confirmReset = true } label: { SettingsRow(icon: "key.fill", color: .orange, title: "Reset password") }.disabled(busy)
        }
        if let mailMessage { Text(mailMessage).font(.footnote).foregroundStyle(SV.textSecondary) }

        SettingsGroup(title: "Emails", footer: "Invitation, password emails and announcements use this language.") {
            HStack { Text("Language").foregroundStyle(.white); Spacer(); CustomerLanguagePicker(language: Binding(get: { t.language ?? "en" }, set: { l in Task { await saveMail(l, t.announcements ?? true) } })) }.padding(.horizontal, 14).padding(.vertical, 8)
            SettingsDivider()
            Toggle("Gets announcements", isOn: Binding(get: { t.announcements ?? true }, set: { on in Task { await saveMail(t.language ?? "en", on) } })).foregroundStyle(.white).tint(SV.accent).padding(14)
        }.disabled(busy)

        SettingsGroup(title: "Employees (\(t.workers.count))") {
            if t.workers.isEmpty { Text("None").font(.footnote).foregroundStyle(SV.textSecondary).padding(16).frame(maxWidth: .infinity, alignment: .leading) }
            ForEach(t.workers) { w in
                HStack { VStack(alignment: .leading, spacing: 2) { Text(w.name).foregroundStyle(.white); Text(w.venue).font(.caption).foregroundStyle(SV.textSecondary) }; Spacer(); GoPill(text: w.active ? "Active" : "Removed", color: w.active ? SV.ok : SV.textSecondary) }.padding(14)
                if w.id != t.workers.last?.id { SettingsDivider() }
            }
        }

        SettingsGroup(title: "Internal", footer: "The note is only visible here.") {
            Stepper("Venue limit: \(maxVenues)", value: $maxVenues, in: 1...100).foregroundStyle(.white).padding(14)
            SettingsDivider()
            TextField("Note, for example the contract", text: $note, axis: .vertical).lineLimit(2...6).padding(14)
            if note != t.note || maxVenues != t.maxVenues { SettingsDivider(); Button("Save") { Task { await save() } }.buttonStyle(SVPrimaryButtonStyle()).disabled(busy).padding(14) }
        }
    }

    private func load() async { do { let new = try await api.adminTenant(id); if t == nil { note = new.note; maxVenues = new.maxVenues }; t = new; error = nil } catch { if !Task.isCancelled { self.error = goMessage(error) } } }
    private func save(status: String? = nil, services: [String]? = nil) async {
        guard let t else { return }
        busy = true; defer { busy = false }
        do { try await api.adminSetTenant(t.id, status: status ?? t.status, services: services ?? t.services, maxVenues: maxVenues, note: note); await load() } catch { self.error = goMessage(error) }
    }
    private func saveMail(_ language: String, _ announcements: Bool) async {
        busy = true; defer { busy = false }
        do { try await api.adminSetMailOptions(id, language: language, announcements: announcements); await load() } catch { self.error = goMessage(error) }
    }
    private func emailPassword() {
        Task { busy = true; mailMessage = nil; do { try await api.adminEmailPasswordLink(id); mailMessage = "Sent. The link works for 60 minutes." } catch { mailMessage = mailProblem(error) }; busy = false }
    }
    private func reset() async {
        busy = true; defer { busy = false }
        do { let p = try await api.adminResetPassword(id); secret = OneTimeSecret(title: "New temporary password", text: "Give it to the owner, in person or by phone.", rows: [("Temporary password", p)]) } catch { self.error = goMessage(error) }
    }
}

// MARK: - Venue: gateways, cameras, PIN

struct AdminVenueView: View {
    let api: BackendAPI
    let tenantId: String
    let venueId: String
    @State private var venue: AdminVenue?
    @State private var error: String?
    @State private var editing: Target?
    @State private var secret: OneTimeSecret?
    @State private var confirmPin = false
    @State private var removing: AdminGateway?
    @State private var busy = false
    private struct Target: Identifiable { let id = UUID(); let camera: AdminCamera? }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                if let error { GoErrorBar(message: error) { Task { await load() } } }
                if let v = venue {
                    VStack(alignment: .leading, spacing: 3) { Text(v.name).font(.title2.bold()).foregroundStyle(.white); if let a = v.address, !a.isEmpty { Text(a).font(.footnote).foregroundStyle(SV.textSecondary) } }
                    SettingsGroup(title: "Venue") {
                        NavigationLink { AdminSubscriptionView(api: api, venueId: v.id) } label: { SettingsRow(icon: "banknote.fill", color: .green, title: "Subscription and cameras paid for") }
                        SettingsDivider()
                        NavigationLink { ScrollView { AdminProductList(api: api, venueId: v.id).padding(16) }.svBackdrop().navigationTitle("Products").navigationBarTitleDisplayMode(.inline) } label: { SettingsRow(icon: "cup.and.saucer.fill", color: .orange, title: "Products", value: v.products.map { "\($0)" }) }
                    }
                    SettingsGroup(title: "1. Recorder box", footer: "Records at the venue without internet and sends everything afterwards. For power cuts, put cameras, DVR, network switch and this box on a UPS. Setup steps are in gateway/README.md.") {
                        ForEach(v.gateways) { g in
                            HStack(spacing: 12) {
                                Circle().fill(g.online ? SV.ok : SV.danger).frame(width: 9, height: 9)
                                VStack(alignment: .leading, spacing: 2) { Text(g.name).foregroundStyle(.white); Text(g.online ? "Online · version \(g.version ?? "?")" : (g.lastSeenAt.map { "Offline, last seen " + GoFormat.ago($0) } ?? "Never connected")).font(.caption).foregroundStyle(SV.textSecondary); Text(g.id).font(.caption2.monospaced()).foregroundStyle(SV.textSecondary).textSelection(.enabled) }
                                Spacer()
                                Button { removing = g } label: { Image(systemName: "trash").foregroundStyle(SV.danger).frame(width: 38, height: 38) }.accessibilityLabel("Delete gateway")
                            }.padding(.horizontal, 14).padding(.vertical, 10)
                            SettingsDivider()
                        }
                        Button { Task { await addGateway(v) } } label: { SettingsRow(icon: "plus", color: SV.accent, title: "Add recorder box", chevron: false) }.disabled(busy)
                    }
                    SettingsGroup(title: "2. Cameras", footer: "The address with its password is stored encrypted. It cannot be shown again, only replaced.") {
                        ForEach(v.cameras) { c in
                            Button { editing = Target(camera: c) } label: {
                                HStack(spacing: 12) {
                                    Circle().fill(c.online ? SV.ok : (c.state == "unconfigured" ? SV.textSecondary : SV.danger)).frame(width: 9, height: 9)
                                    VStack(alignment: .leading, spacing: 2) { Text(c.name).foregroundStyle(.white); Text(state(c)).font(.caption).foregroundStyle(SV.textSecondary) }
                                    Spacer(); Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(SV.textSecondary)
                                }.padding(.horizontal, 14).padding(.vertical, 12).contentShape(Rectangle())
                            }
                            SettingsDivider()
                        }
                        Button { editing = Target(camera: nil) } label: { SettingsRow(icon: "plus", color: SV.accent, title: "Add camera", chevron: false) }
                    }
                    SettingsGroup(title: "Venue PIN") {
                        if v.hasPin { Button { confirmPin = true } label: { SettingsRow(icon: "lock.rotation", color: .indigo, title: "Remove the PIN", chevron: false) } }
                        else { Text("No PIN set. The owner chooses one when opening the venue.").font(.footnote).foregroundStyle(SV.textSecondary).padding(16).frame(maxWidth: .infinity, alignment: .leading) }
                    }
                } else if error == nil { ProgressView().tint(SV.accent).frame(maxWidth: .infinity).padding(60) }
            }.padding(16).buttonStyle(.plain)
        }
        .refreshable { await load() }
        .svBackdrop().navigationTitle("Venue setup").navigationBarTitleDisplayMode(.inline).toolbarBackground(SV.bg, for: .navigationBar)
        .task { while !Task.isCancelled { await load(); try? await Task.sleep(nanoseconds: 15_000_000_000) } }
        .sheet(item: $editing) { target in if let v = venue { AdminCameraSheet(api: api, venue: v, camera: target.camera) { Task { await load() } } } }
        .sheet(item: $secret) { OneTimeSecretView(secret: $0) }
        .confirmationDialog("Remove the PIN?", isPresented: $confirmPin, titleVisibility: .visible) { Button("Remove PIN", role: .destructive) { act { try await api.adminResetVenuePin(venueId) } } } message: { Text("The owner chooses a new one the next time the venue is opened.") }
        .confirmationDialog("Delete this gateway?", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }), titleVisibility: .visible, presenting: removing) { g in Button("Delete \(g.name)", role: .destructive) { act { try await api.adminDeleteGateway(g.id) } } } message: { _ in Text("Its token stops working at once and its cameras go offline.") }
    }

    private func state(_ c: AdminCamera) -> String {
        if c.online { return "Online" }
        if c.hasAddress != true { return "No address yet" }
        if c.gatewayId == nil { return "No gateway chosen" }
        switch c.lastError {
        case "NO_PICTURES": return "Offline: no pictures arrive"
        case "STREAM_ENDED": return "Offline: the stream ended. Check address and password"
        case "STREAM_START_FAILED": return "Offline: could not start"
        default: return c.state == "unconfigured" ? "Waiting for the gateway" : c.state.capitalized
        }
    }
    private func act(_ work: @escaping () async throws -> Void) { Task { busy = true; do { try await work(); await load() } catch { self.error = goMessage(error) }; busy = false } }
    private func load() async {
        do { let t = try await api.adminTenant(tenantId); venue = t.venues.first { $0.id == venueId }; error = venue == nil ? "This venue no longer exists." : nil }
        catch { if !Task.isCancelled { self.error = goMessage(error) } }
    }
    private func addGateway(_ v: AdminVenue) async {
        busy = true; defer { busy = false }
        do {
            let g = try await api.adminCreateGateway(venue: v.id, name: v.gateways.isEmpty ? "Main gateway" : "Gateway \(v.gateways.count + 1)")
            secret = OneTimeSecret(title: "Gateway for \(v.name)", text: "The installer on the venue computer asks for both.", rows: [("Gateway id", g.id), ("Token", g.token)]); await load()
        } catch { self.error = goMessage(error) }
    }
}

struct AdminCameraSheet: View {
    let api: BackendAPI
    let venue: AdminVenue
    let camera: AdminCamera?
    let onChange: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var kind = "rtsp"
    @State private var gateway = ""
    @State private var url = ""
    @State private var busy = false
    @State private var error: String?
    private var urlOK: Bool { url.isEmpty ? camera?.hasAddress == true : (url.hasPrefix("rtsp://") || url.hasPrefix("rtsps://")) && !url.contains(" ") }

    var body: some View {
        NavigationStack {
            SVForm {
                Section { TextField("Name, for example Counter", text: $name)
                    if venue.gateways.count > 1 { Picker("Recorded by", selection: $gateway) { ForEach(venue.gateways) { Text($0.name).tag($0.id) } } } }
                Section { TextField(camera?.hasAddress == true ? "Unchanged" : "rtsp://user:password@192.168.1.50:554/ch1", text: $url, axis: .vertical).keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled().font(.body.monospaced()) }
                    header: { Text("Camera link") } footer: { Text(camera?.hasAddress == true ? "Stored encrypted. Leave empty to keep it." : "Paste the link from the DVR or camera. Addresses inside the venue are fine. It is stored encrypted and never shown again.") }
                if let error { Text(error).font(.footnote).foregroundStyle(SV.warn) }
                if let camera { Section { Button("Remove camera", role: .destructive) { run { try await api.adminRemoveCamera(camera.id) } } } }
            }
            .navigationTitle(camera == nil ? "Add camera" : "Edit camera").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save") { run { try await api.adminSaveCamera(id: camera?.id, venue: venue.id, name: name, kind: kind, gateway: gateway.isEmpty ? nil : gateway, url: url.isEmpty ? nil : url) } }.disabled(busy || !urlOK || name.trimmingCharacters(in: .whitespaces).isEmpty) }
            }
        }
        .preferredColorScheme(.dark)
        .onAppear { name = camera?.name ?? ""; kind = camera?.kind ?? "rtsp"; gateway = camera?.gatewayId ?? venue.gateways.first?.id ?? "" }
    }
    private func run(_ work: @escaping () async throws -> Void) { Task { busy = true; do { try await work(); onChange(); dismiss() } catch { self.error = goMessage(error) }; busy = false } }
}

// MARK: - AI

struct AIRulesEditor: View {
    let api: BackendAPI
    let owner: String?
    @State var rules: AIRules
    let custom: Bool
    let onSaved: () async -> Void
    @State private var message: String?
    @State private var busy = false
    var body: some View {
        SVForm {
            Section { percent("Confirmed sale from", $rules.saleConfidence, 0.5...1); percent("Needs review from", $rules.reviewConfidence, 0.1...1) } header: { Text("Certainty") } footer: { Text("A sale is only recorded at or above the first value. Between the two, a person has to check.") }
            Section { Stepper("Stable for \(rules.stableMs / 1000, specifier: "%.1f") s", value: $rules.stableMs, in: 500...60000, step: 500) } footer: { Text("How long a full order must stay on the counter before it counts.") }
            Section { Stepper("More than \(Int(rules.repeatLimit)) times", value: $rules.repeatLimit, in: 1...50); Stepper("Within \(Int(rules.repeatHours)) hours", value: $rules.repeatHours, in: 1...48) } header: { Text("Red: Action Required") } footer: { Text("The same suspicious behaviour on the same camera.") }
            if let message { Text(message).font(.footnote) }
            Button("Save") { save(rules) }.disabled(busy || rules.reviewConfidence > rules.saleConfidence)
            if owner != nil && custom { Button("Use the platform default", role: .destructive) { save(nil) } }
        }.navigationTitle(owner == nil ? "Default AI rules" : "AI rules").navigationBarTitleDisplayMode(.inline)
    }
    private func percent(_ title: String, _ value: Binding<Double>, _ range: ClosedRange<Double>) -> some View {
        VStack(alignment: .leading) { LabeledContent(title, value: "\(Int((value.wrappedValue * 100).rounded()))%"); Slider(value: value, in: range, step: 0.01) }
    }
    private func save(_ new: AIRules?) { Task { busy = true; do { try await api.adminSetAI(owner, new); message = new == nil ? "Back to the platform default." : "Saved. Used from the next detection on."; await onSaved() } catch { message = goMessage(error) }; busy = false } }
}

struct AdminAIView: View {
    let api: BackendAPI
    @State private var system: AdminSystem?
    @State private var error: String?
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    GoHeader(title: "AI", subtitle: "Rules for every tenant without its own")
                    if let error { GoErrorBar(message: error) { Task { await load() } } }
                    HStack(alignment: .top, spacing: 13) {
                        Image(systemName: "shippingbox").foregroundStyle(SV.warn)
                        VStack(alignment: .leading, spacing: 4) { Text("Product model: not installed").font(.subheadline.weight(.semibold)).foregroundStyle(.white); Text("No trained model exists yet, so cameras cannot recognise products or record sales on their own. The rules below apply as soon as detections arrive.").font(.footnote).foregroundStyle(SV.textSecondary) }
                    }.svCard()
                    if let s = system {
                        SettingsGroup(title: "Default rules") {
                            ForEach([("Confirmed sale from", "\(Int((s.ai.saleConfidence * 100).rounded()))%"), ("Needs review from", "\(Int((s.ai.reviewConfidence * 100).rounded()))%"), ("Stable for", String(format: "%.1f s", s.ai.stableMs / 1000)), ("Red after more than", "\(Int(s.ai.repeatLimit)) times in \(Int(s.ai.repeatHours)) h")], id: \.0) { row in
                                HStack { Text(row.0).foregroundStyle(SV.textSecondary); Spacer(); Text(row.1).foregroundStyle(.white) }.font(.subheadline).padding(14)
                                SettingsDivider()
                            }
                            NavigationLink { AIRulesEditor(api: api, owner: nil, rules: s.ai, custom: false, onSaved: load) } label: { SettingsRow(icon: "slider.horizontal.3", color: .purple, title: "Change default rules") }.buttonStyle(.plain)
                        }
                    } else if error == nil { ProgressView().tint(SV.accent).frame(maxWidth: .infinity).padding(40) }
                }.padding(16)
            }
            .svBackdrop().toolbar(.hidden, for: .navigationBar).onAppear { Task { await load() } }
        }
    }
    private func load() async { do { system = try await api.adminSystem(); error = nil } catch { if !Task.isCancelled { self.error = goMessage(error) } } }
}

// MARK: - System and account

struct AdminSystemView: View {
    let api: BackendAPI
    let openTenant: (String) -> Void
    @State private var s: AdminSystem?
    @State private var error: String?
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                GoHeader(title: "System", subtitle: "Health of the whole platform")
                if let error { GoErrorBar(message: error) { Task { await load() } } }
                if let s {
                    Grid(horizontalSpacing: 12, verticalSpacing: 12) {
                        GridRow { tile("Active tenants", "\(s.tenantsActive)", s.tenantsPending > 0 ? "\(s.tenantsPending) waiting" : "None waiting", s.tenantsPending > 0 ? SV.warn : SV.ok); tile("Cameras online", "\(s.camerasOnline) / \(s.camerasTotal)", s.camerasOnline == s.camerasTotal ? "OK" : "\(s.camerasTotal - s.camerasOnline) offline", s.camerasOnline == s.camerasTotal ? SV.ok : SV.warn) }
                        GridRow { tile("Gateways online", "\(s.gatewaysOnline) / \(s.gatewaysTotal)", s.gatewaysOnline == s.gatewaysTotal ? "OK" : "Check", s.gatewaysOnline == s.gatewaysTotal ? SV.ok : SV.warn); tile("48 h deletion", s.recordingsOverdue + s.deletionsFailed == 0 ? "OK" : "\(s.recordingsOverdue + s.deletionsFailed)", s.recordingsOverdue + s.deletionsFailed == 0 ? "Nothing overdue" : "Overdue videos", s.recordingsOverdue + s.deletionsFailed == 0 ? SV.ok : SV.danger) }
                    }
                    SettingsGroup(title: "Camera problems") {
                        if s.cameraProblems.isEmpty { Text("No problems").font(.footnote).foregroundStyle(SV.textSecondary).padding(16).frame(maxWidth: .infinity, alignment: .leading) }
                        ForEach(Array(s.cameraProblems.enumerated()), id: \.offset) { i, p in
                            Button { openTenant(p.tenantId) } label: { VStack(alignment: .leading, spacing: 3) { Text("\(p.camera) · \(p.venue)").foregroundStyle(.white); Text([p.tenant, p.error ?? p.state, p.lastSeenAt.map { "last picture " + GoFormat.ago($0) }].compactMap { $0 }.joined(separator: " · ")).font(.caption).foregroundStyle(SV.textSecondary) }.padding(14).frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle()) }.buttonStyle(.plain)
                            if i < s.cameraProblems.count - 1 { SettingsDivider() }
                        }
                    }
                    SettingsGroup(title: "What the team changed") {
                        if s.log.isEmpty { Text("Nothing yet").font(.footnote).foregroundStyle(SV.textSecondary).padding(16).frame(maxWidth: .infinity, alignment: .leading) }
                        ForEach(Array(s.log.enumerated()), id: \.offset) { i, e in
                            HStack(alignment: .firstTextBaseline) { VStack(alignment: .leading, spacing: 2) { Text(e.action.replacingOccurrences(of: "_", with: " ").replacingOccurrences(of: ".", with: ": ")).foregroundStyle(.white); if let t = e.tenant { Text(t).font(.caption).foregroundStyle(SV.textSecondary) } }; Spacer(); Text(GoFormat.ago(e.at)).font(.caption).foregroundStyle(SV.textSecondary) }.font(.subheadline).padding(.horizontal, 14).padding(.vertical, 10)
                            if i < s.log.count - 1 { SettingsDivider() }
                        }
                    }
                } else if error == nil { ProgressView().tint(SV.accent).frame(maxWidth: .infinity).padding(50) }
            }.padding(16)
        }
        .refreshable { await load() }.svBackdrop()
        .task { while !Task.isCancelled { await load(); try? await Task.sleep(nanoseconds: 30_000_000_000) } }
    }
    private func tile(_ title: String, _ value: String, _ note: String, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 8) { Text(title).font(.caption).foregroundStyle(SV.textSecondary); Text(value).font(SV.number(24)).foregroundStyle(.white); GoPill(text: note, color: color) }.svCard(padding: 13)
    }
    private func load() async { do { s = try await api.adminSystem(); error = nil } catch { if !Task.isCancelled { self.error = goMessage(error) } } }
}

struct AdminAccountView: View {
    let api: BackendAPI
    let email: String?
    let onSignOut: () -> Void
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    GoHeader(title: "Account", subtitle: "STOCKVISION GO team")
                    HStack(spacing: 15) {
                        Image(systemName: "person.badge.shield.checkmark.fill").font(.title2).foregroundStyle(.purple).frame(width: 60, height: 60).background(Color.purple.opacity(0.16), in: Circle())
                        VStack(alignment: .leading, spacing: 5) { Text(email ?? "").font(.subheadline).foregroundStyle(.white).lineLimit(1).minimumScaleFactor(0.7); GoPill(text: "Super Admin", color: .purple) }
                        Spacer()
                    }.svCard()
                    SettingsGroup(title: "Emails to customers") {
                        NavigationLink { AdminAnnouncementsView(api: api) } label: { SettingsRow(icon: "megaphone.fill", color: .pink, title: "Announcements") }
                        SettingsDivider()
                        NavigationLink { AdminMailView(api: api) } label: { SettingsRow(icon: "envelope.fill", color: .blue, title: "Email sender (SMTP)") }
                    }.buttonStyle(.plain)
                    SettingsGroup(title: "Security", footer: "You see tenants, cameras and system health. Customers' sales are blocked for this role on the server.") {
                        NavigationLink { PasswordScreen(api: api) } label: { SettingsRow(icon: "key.fill", color: .gray, title: "Change password") }
                        SettingsDivider()
                        Button(action: onSignOut) { SettingsRow(icon: "rectangle.portrait.and.arrow.right", color: SV.danger, title: "Sign out", titleColor: SV.danger, chevron: false) }
                    }.buttonStyle(.plain)
                }.padding(16)
            }.svBackdrop().toolbar(.hidden, for: .navigationBar)
        }
    }
}
