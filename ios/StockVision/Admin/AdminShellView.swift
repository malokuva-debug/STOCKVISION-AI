import SwiftUI
import UIKit

/// The Super Admin app, for the Gastro Smart team only. Customers never see it.
struct AdminShellView: View {
    enum Tab: Hashable { case tenants, billing, system, ai, account }
    let api: BackendAPI
    let email: String?
    let onSignOut: () -> Void
    @State private var tab: Tab
    @State private var path: [String] = []
    @State private var silent = 0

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
        .bottomBar([BarTab(id: .tenants, title: tr("Tenants"), icon: "building.2.fill"), BarTab(id: .billing, title: tr("Billing"), icon: "banknote.fill"), BarTab(id: .system, title: tr("System"), icon: "waveform.path.ecg", badge: silent > 0),
                      BarTab(id: .ai, title: tr("AI"), icon: "brain"), BarTab(id: .account, title: tr("Account"), icon: "person.badge.shield.checkmark.fill")], selection: $tab, onReselect: { if $0 == .tenants { path = [] } })
        .modalRoot()
        .task { while !Task.isCancelled { if let s = try? await api.adminSystem() { silent = s.boxesOffline?.count ?? 0 }; try? await Task.sleep(nanoseconds: 60_000_000_000) } }
    }
}

private func statusName(_ s: String) -> String { s == "active" ? tr("Active") : (s == "pending" ? tr("Pending") : tr("Suspended")) }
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
            Label(tr("Shown only once. Copy it before you close this."), systemImage: "exclamationmark.triangle.fill").font(.footnote).foregroundStyle(SV.warn)
            Text(secret.text).font(.subheadline).foregroundStyle(SV.textSecondary)
            ForEach(secret.rows, id: \.0) { name, value in
                Button { UIPasteboard.general.string = value; copied = name } label: {
                    VStack(alignment: .leading, spacing: 5) {
                        HStack { Text(name).font(.caption).foregroundStyle(SV.textSecondary); Spacer(); Label(copied == name ? tr("Copied") : tr("Copy"), systemImage: copied == name ? "checkmark" : "doc.on.doc").font(.caption.weight(.semibold)).foregroundStyle(SV.accent) }
                        Text(value).font(.body.monospaced()).foregroundStyle(.white).multilineTextAlignment(.leading)
                    }.svCard(padding: 14)
                }.buttonStyle(.plain)
            }
            Spacer()
            Button(tr("Done")) { dismiss() }.buttonStyle(SVPrimaryButtonStyle())
        }.padding(22).svBackdrop().interactiveDismissDisabled().modalRoot()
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
                    GoHeader(title: tr("Tenants"), subtitle: tr("%@ customers", "\(tenants.count)")) {
                        NavigationLink { AdminAnnouncementsView(api: api) } label: { Image(systemName: "megaphone.fill").font(.footnote.weight(.semibold)).padding(4) }.buttonStyle(.bordered).buttonBorderShape(.capsule).accessibilityLabel(tr("Announcements"))
                        Button { adding = true } label: { Label(tr("New"), systemImage: "plus").font(.footnote.weight(.semibold)).foregroundStyle(SV.onAccent) }.buttonStyle(.borderedProminent).buttonBorderShape(.capsule)
                    }
                    if let error { GoErrorBar(message: error) { Task { await load() } } }
                    NavigationLink { LibraryView(api: api) } label: { SettingsRow(icon: "cup.and.saucer.fill", color: SV.accent, title: tr("Product library")).svCard(padding: 0) }.buttonStyle(SVPressStyle())
                    if tenants.count > 5 { TextField(tr("Search name or email"), text: $search).autocorrectionDisabled().textInputAutocapitalization(.never).padding(12).background(SV.surface, in: RoundedRectangle(cornerRadius: 13, style: .continuous)) }
                    ForEach(shown) { t in NavigationLink(value: t.id) { row(t) }.buttonStyle(SVPressStyle()) }
                    if loaded && tenants.isEmpty { GoEmpty(icon: "building.2", title: tr("No customers yet"), text: tr("Add the first one. You set up everything step by step while the customer accepts the invitation."), action: (tr("New customer"), { adding = true })) }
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
                Text(t.name.isEmpty ? tr("No name") : t.name).font(.body.weight(.semibold)).foregroundStyle(.white).lineLimit(1)
                if let e = t.email { Text(e).font(.caption).foregroundStyle(SV.textSecondary).lineLimit(1) }
                Text(tr("%@ venues · %@/%@ cameras · %@ employees", "\(t.venues)", "\(t.camerasOnline)", "\(t.camerasTotal)", "\(t.workers)")).font(.caption).foregroundStyle(SV.textSecondary).lineLimit(1).minimumScaleFactor(0.8)
            }
            Spacer(minLength: 4)
            VStack(alignment: .trailing, spacing: 6) { GoPill(text: t.confirmed == false ? tr("Invited") : statusName(t.status), color: t.confirmed == false ? SV.warn : statusColor(t.status)); if t.setupDone == false { GoPill(text: tr("Finish setup"), color: SV.accent) }; if t.openRisks > 0 { GoPill(text: tr("%@ open", "\(t.openRisks)"), color: SV.warn) } }
        }.svCard(padding: 13)
    }

    private func load() async { do { tenants = try await api.adminTenants(); loaded = true; error = nil } catch { if !Task.isCancelled { self.error = goMessage(error) } } }
}

private var serviceInfo: [(id: String, name: String, icon: String, text: String)] { [
    ("cameras", tr("Venue cameras"), "video.fill", tr("DVR / IP cameras through the recorder box")),
    ("recognition", tr("AI recognition"), "brain", tr("Activities and automatic sales")),
    ("recordings", tr("Recordings"), "film.fill", tr("Event video, kept 48 hours")),
    ("workers", tr("Employees"), "person.2.fill", tr("Join codes and employee sign-in"))] }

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
    @State private var deleting = false
    @State private var deleted = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                if let error { GoErrorBar(message: error) { Task { await load() } } }
                if let t { content(t) } else if error == nil { ProgressView().tint(SV.accent).frame(maxWidth: .infinity).padding(60) }
            }.padding(16).buttonStyle(.plain)
        }
        .scrollDismissesKeyboard(.interactively)
        .refreshable { await load() }
        .svBackdrop().navigationTitle(tr("Tenant")).navigationBarTitleDisplayMode(.inline).toolbarBackground(SV.bg, for: .navigationBar)
        .onAppear { Task { await load() } }
        .sheet(item: $secret) { OneTimeSecretView(secret: $0) }
        .sheet(isPresented: $deleting, onDismiss: { if deleted { dismiss() } }) { if let t { DeleteTenantView(api: api, tenant: t) { deleted = true } } }
        .fullScreenCover(isPresented: $settingUp) { AdminSetupView(api: api, tenantId: id) { settingUp = false; Task { await load() } } }
        .confirmationDialog(tr("Reset the password?"), isPresented: $confirmReset, titleVisibility: .visible) { Button(tr("Reset password"), role: .destructive) { Task { await reset() } } } message: { Text(tr("The owner is signed out and needs the new temporary password. They choose their own at the next sign-in.")) }
        .confirmationDialog(tr("Suspend this tenant?"), isPresented: $confirmSuspend, titleVisibility: .visible) { Button(tr("Suspend"), role: .destructive) { Task { await save(status: "suspended") } } } message: { Text(tr("The owner, all employees and all cameras stop working at once. No data is deleted.")) }
    }

    @ViewBuilder private func content(_ t: AdminTenantDetail) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack { Text(t.name.isEmpty ? tr("No name") : t.name).font(.title2.bold()).foregroundStyle(.white); Spacer(); GoPill(text: statusName(t.status), color: statusColor(t.status), dot: true) }
            if let e = t.email { Text(e).font(.subheadline).foregroundStyle(SV.textSecondary).textSelection(.enabled) }
            if t.status == "active" { Button(tr("Suspend tenant")) { confirmSuspend = true }.buttonStyle(SVSecondaryButtonStyle()).disabled(busy) }
            else { Button(tr("Activate")) { Task { await save(status: "active") } }.buttonStyle(SVPrimaryButtonStyle()).disabled(busy) }
        }.svCard()

        if t.confirmed == false { InviteCard(api: api, ownerId: t.id, email: t.email ?? "", language: t.language ?? "sq", result: nil) }
        if t.setupDone == false || t.venues.isEmpty { Button { settingUp = true } label: { Label(tr("Continue the setup"), systemImage: "list.number") }.buttonStyle(SVPrimaryButtonStyle()) }

        SettingsGroup(title: tr("Services"), footer: tr("Changes work at once. The server refuses a service that is off, whatever version of the app is used.")) {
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

        SettingsGroup(title: tr("Venues, cameras and PIN")) {
            if t.venues.isEmpty { Text(tr("The owner has not created a venue yet.")).font(.footnote).foregroundStyle(SV.textSecondary).padding(16).frame(maxWidth: .infinity, alignment: .leading) }
            ForEach(t.venues) { v in
                NavigationLink { AdminVenueView(api: api, tenantId: t.id, venueId: v.id) } label: {
                    SettingsRow(icon: "building.2.fill", color: v.isActive ? .teal : .gray, title: v.name, value: v.cameras.isEmpty ? tr("No cameras") : tr("%@/%@ online", "\(v.cameras.filter { $0.online }.count)", "\(v.cameras.count)"))
                }
                if v.id != t.venues.last?.id { SettingsDivider() }
            }
        }

        SettingsGroup(title: tr("Account")) {
            NavigationLink { AIRulesEditor(api: api, owner: t.id, rules: t.ai, custom: t.aiCustom, onSaved: load) } label: { SettingsRow(icon: "brain", color: .purple, title: tr("AI rules"), value: t.aiCustom ? tr("Own rules") : tr("Platform default")) }
            SettingsDivider()
            if t.confirmed != false { Button { emailPassword() } label: { SettingsRow(icon: "envelope.fill", color: .blue, title: tr("Email a password link"), chevron: false) }.disabled(busy); SettingsDivider() }
            Button { confirmReset = true } label: { SettingsRow(icon: "key.fill", color: .orange, title: tr("Reset password")) }.disabled(busy)
        }
        if let mailMessage { Text(mailMessage).font(.footnote).foregroundStyle(SV.textSecondary) }

        SettingsGroup(title: tr("Emails"), footer: tr("Invitation, password emails and announcements use this language.")) {
            HStack { Text(tr("Language")).foregroundStyle(.white); Spacer(); CustomerLanguagePicker(language: Binding(get: { t.language ?? "sq" }, set: { l in Task { await saveMail(l, t.announcements ?? true) } })) }.padding(.horizontal, 14).padding(.vertical, 8)
            SettingsDivider()
            Toggle(tr("Gets announcements"), isOn: Binding(get: { t.announcements ?? true }, set: { on in Task { await saveMail(t.language ?? "sq", on) } })).foregroundStyle(.white).tint(SV.accent).padding(14)
        }.disabled(busy)

        if let teaches = t.teaches {
            SettingsGroup(title: tr("Teach the camera"), footer: tr("Off: only you take the pictures for the camera.")) {
                Toggle(tr("Owner can teach products"), isOn: Binding(get: { teaches }, set: { on in Task { do { try await api.setTeaching(owner: t.id, on: on); error = nil } catch { self.error = goMessage(error) }; await load() } })).foregroundStyle(.white).tint(SV.accent).padding(14)
            }.disabled(busy)
        }

        SettingsGroup(title: tr("Employees"), footer: t.encrypted == true ? tr("Names and notes are encrypted with the customer's own key. Nobody at Gastro Smart can read them.") : tr("Names are not shown here. They are encrypted at the customer's next sign-in.")) {
            let teams = t.venues.map { v in (v, t.workers.filter { $0.venue == v.name && $0.active }.count) }.filter { $0.1 > 0 }
            if teams.isEmpty { Text(tr("None")).font(.footnote).foregroundStyle(SV.textSecondary).padding(16).frame(maxWidth: .infinity, alignment: .leading) }
            ForEach(teams, id: \.0.id) { v, n in
                SettingsRow(icon: t.encrypted == true ? "lock.fill" : "person.2.fill", color: .gray, title: v.name, value: "\(n)", chevron: false)
                if v.id != teams.last?.0.id { SettingsDivider() }
            }
        }

        SettingsGroup(title: tr("Internal"), footer: tr("The note is only visible here.")) {
            Stepper(tr("Venue limit: %@", "\(maxVenues)"), value: $maxVenues, in: 1...100).foregroundStyle(.white).padding(14)
            SettingsDivider()
            TextField(tr("Note, for example the contract"), text: $note, axis: .vertical).lineLimit(2...6).padding(14)
            if note != t.note || maxVenues != t.maxVenues { SettingsDivider(); Button(tr("Save")) { Task { await save() } }.buttonStyle(SVPrimaryButtonStyle()).disabled(busy).padding(14) }
        }

        DeleteTenantCard { deleting = true }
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
        Task { busy = true; mailMessage = nil; do { try await api.adminEmailPasswordLink(id); mailMessage = tr("Sent. The link works for 60 minutes.") } catch { mailMessage = mailProblem(error) }; busy = false }
    }
    private func reset() async {
        busy = true; defer { busy = false }
        do { let p = try await api.adminResetPassword(id); secret = OneTimeSecret(title: tr("New temporary password"), text: tr("Give it to the owner, in person or by phone."), rows: [(tr("Temporary password"), p)]) } catch { self.error = goMessage(error) }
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
                    SettingsGroup(title: tr("Venue")) {
                        NavigationLink { AdminSubscriptionView(api: api, venueId: v.id) } label: { SettingsRow(icon: "banknote.fill", color: .green, title: tr("Subscription and cameras paid for")) }
                        SettingsDivider()
                        NavigationLink { ScrollView { AdminProductList(api: api, owner: tenantId, venueId: v.id).padding(16) }.svBackdrop().navigationTitle(tr("Products")).navigationBarTitleDisplayMode(.inline) } label: { SettingsRow(icon: "cup.and.saucer.fill", color: .orange, title: tr("Products"), value: v.products.map { "\($0)" }) }
                    }
                    VenueRecognitionGroup(api: api, venue: VenueRef(id: v.id, name: v.name))
                    SettingsGroup(title: tr("1. Recorder box"), footer: tr("Records at the venue without internet and sends everything afterwards. For power cuts, put cameras, DVR, network switch and this box on a UPS.")) {
                        ForEach(v.gateways) { g in
                            HStack(spacing: 12) {
                                Circle().fill(g.online ? SV.ok : SV.danger).frame(width: 9, height: 9)
                                VStack(alignment: .leading, spacing: 2) { Text(g.name).foregroundStyle(.white); Text(g.online ? tr("Online · version %@", "\(g.version ?? "?")") : (g.lastSeenAt.map { tr("Offline, last seen %@", "\(GoFormat.ago($0))") } ?? tr("Never connected"))).font(.caption).foregroundStyle(SV.textSecondary); Text(g.id).font(.caption2.monospaced()).foregroundStyle(SV.textSecondary).textSelection(.enabled) }
                                Spacer()
                                Button { removing = g } label: { Image(systemName: "trash").foregroundStyle(SV.danger).frame(width: 38, height: 38) }.accessibilityLabel(tr("Delete box"))
                            }.padding(.horizontal, 14).padding(.vertical, 10)
                            SettingsDivider()
                        }
                        Button { Task { await addGateway(v) } } label: { SettingsRow(icon: "plus", color: SV.accent, title: tr("Add recorder box"), chevron: false) }.disabled(busy)
                    }
                    SettingsGroup(title: tr("2. Cameras"), footer: tr("The link with its password is stored encrypted. It cannot be shown again, only replaced.")) {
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
                        Button { editing = Target(camera: nil) } label: { SettingsRow(icon: "plus", color: SV.accent, title: tr("Add camera"), chevron: false) }
                    }
                    SettingsGroup(title: tr("Venue PIN")) {
                        if v.hasPin { Button { confirmPin = true } label: { SettingsRow(icon: "lock.rotation", color: .indigo, title: tr("Remove the PIN"), chevron: false) } }
                        else { Text(tr("No PIN set. The owner chooses one when opening the venue.")).font(.footnote).foregroundStyle(SV.textSecondary).padding(16).frame(maxWidth: .infinity, alignment: .leading) }
                    }
                } else if error == nil { ProgressView().tint(SV.accent).frame(maxWidth: .infinity).padding(60) }
            }.padding(16).buttonStyle(.plain)
        }
        .refreshable { await load() }
        .svBackdrop().navigationTitle(tr("Venue setup")).navigationBarTitleDisplayMode(.inline).toolbarBackground(SV.bg, for: .navigationBar)
        .task { while !Task.isCancelled { await load(); try? await Task.sleep(nanoseconds: 15_000_000_000) } }
        .sheet(item: $editing) { target in if let v = venue { AdminCameraSheet(api: api, venue: v, camera: target.camera) { Task { await load() } } } }
        .sheet(item: $secret) { OneTimeSecretView(secret: $0) }
        .confirmationDialog(tr("Remove the PIN?"), isPresented: $confirmPin, titleVisibility: .visible) { Button(tr("Remove PIN"), role: .destructive) { act { try await api.adminResetVenuePin(venueId) } } } message: { Text(tr("The owner chooses a new one the next time the venue is opened.")) }
        .confirmationDialog(tr("Delete this box?"), isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }), titleVisibility: .visible, presenting: removing) { g in Button(tr("Delete"), role: .destructive) { act { try await api.adminDeleteGateway(g.id) } } } message: { _ in Text(tr("Its token stops working at once and its cameras go offline.")) }
    }

    private func state(_ c: AdminCamera) -> String {
        if c.online { return tr("Online") }
        if c.hasAddress != true { return tr("No link yet") }
        if c.gatewayId == nil { return tr("Waiting for a recorder box") }
        return cameraProblem(c.lastError, c.state)
    }
    private func act(_ work: @escaping () async throws -> Void) { Task { busy = true; do { try await work(); await load() } catch { self.error = goMessage(error) }; busy = false } }
    private func load() async {
        do { let t = try await api.adminTenant(tenantId); venue = t.venues.first { $0.id == venueId }; error = venue == nil ? tr("This venue no longer exists.") : nil }
        catch { if !Task.isCancelled { self.error = goMessage(error) } }
    }
    private func addGateway(_ v: AdminVenue) async {
        busy = true; defer { busy = false }
        do {
            let g = try await api.adminCreateGateway(venue: v.id, name: v.gateways.isEmpty ? tr("Main box") : tr("Box %@", "\(v.gateways.count + 1)"))
            secret = OneTimeSecret(title: tr("Recorder box for %@", "\(v.name)"), text: tr("The installer on the box asks for both."), rows: [(tr("Box id"), g.id), (tr("Token"), g.token)]); await load()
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
                Section { TextField(tr("Name, for example Counter"), text: $name)
                    if venue.gateways.count > 1 { Picker(tr("Recorded by"), selection: $gateway) { ForEach(venue.gateways) { Text($0.name).tag($0.id) } } } }
                Section { TextField(camera?.hasAddress == true ? tr("Unchanged") : "rtsp://user:password@192.168.1.50:554/ch1", text: $url, axis: .vertical).keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled().font(.body.monospaced()) }
                    header: { Text(tr("Camera link")) } footer: { Text(camera?.hasAddress == true ? tr("Stored encrypted. Leave empty to keep it.") : tr("Paste the link from the DVR or camera. Addresses inside the venue are fine. It is stored encrypted and never shown again.")) }
                if let error { Text(error).font(.footnote).foregroundStyle(SV.warn) }
                if let camera { Section { Button(tr("Remove camera"), role: .destructive) { run { try await api.adminRemoveCamera(camera.id) } } } }
            }
            .navigationTitle(camera == nil ? tr("Add camera") : tr("Edit camera")).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(tr("Cancel")) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button(tr("Save")) { run { try await api.adminSaveCamera(id: camera?.id, venue: venue.id, name: name, kind: kind, gateway: gateway.isEmpty ? nil : gateway, url: url.isEmpty ? nil : url) } }.disabled(busy || !urlOK || name.trimmingCharacters(in: .whitespaces).isEmpty) }
            }
        }
        .modalRoot()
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
            Section { percent(tr("Confirmed sale from"), $rules.saleConfidence, 0.5...1); percent(tr("Needs review from"), $rules.reviewConfidence, 0.1...1) } header: { Text(tr("Certainty")) } footer: { Text(tr("A sale is only recorded at or above the first value. Between the two, a person has to check.")) }
            Section { Stepper(tr("Stable for %@ s", "\(seconds)"), value: $rules.stableMs, in: 500...60000, step: 500) } footer: { Text(tr("How long a full order must stay on the counter before it counts.")) }
            Section { Stepper(tr("More than %@ times", "\(Int(rules.repeatLimit))"), value: $rules.repeatLimit, in: 1...50); Stepper(tr("Within %@ hours", "\(Int(rules.repeatHours))"), value: $rules.repeatHours, in: 1...48) } header: { Text(tr("Red: Action Required")) } footer: { Text(tr("The same suspicious behaviour on the same camera.")) }
            if let message { Text(message).font(.footnote) }
            Button(tr("Save")) { save(rules) }.disabled(busy || rules.reviewConfidence > rules.saleConfidence)
            if owner != nil && custom { Button(tr("Use the platform default"), role: .destructive) { save(nil) } }
        }.navigationTitle(owner == nil ? tr("Default AI rules") : tr("AI rules")).navigationBarTitleDisplayMode(.inline)
    }
    private var seconds: String { String(format: "%.1f", rules.stableMs / 1000) }
    private func percent(_ title: String, _ value: Binding<Double>, _ range: ClosedRange<Double>) -> some View {
        VStack(alignment: .leading) { LabeledContent(title, value: "\(Int((value.wrappedValue * 100).rounded()))%"); Slider(value: value, in: range, step: 0.01) }
    }
    private func save(_ new: AIRules?) { Task { busy = true; do { try await api.adminSetAI(owner, new); message = new == nil ? tr("Back to the platform default.") : tr("Saved. Used from the next detection on."); await onSaved() } catch { message = goMessage(error) }; busy = false } }
}

struct AdminAIView: View {
    let api: BackendAPI
    @State private var system: AdminSystem?
    @State private var error: String?
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    GoHeader(title: tr("AI"), subtitle: tr("Rules for every tenant without its own"))
                    if let error { GoErrorBar(message: error) { Task { await load() } } }
                    VStack(spacing: 0) {
                        NavigationLink { AdminDatasetView(api: api) } label: { SettingsRow(icon: "square.and.arrow.down.fill", color: SV.accent, title: tr("Import default dataset")) }
                        SettingsDivider()
                        NavigationLink { LibraryView(api: api) } label: { SettingsRow(icon: "cup.and.saucer.fill", color: SV.accent, title: tr("Product library")) }
                        SettingsDivider()
                        NavigationLink { AdminOwnProductsView(api: api) } label: { SettingsRow(icon: "camera.viewfinder", color: SV.accent, title: tr("Own drinks of the venues")) }
                    }.buttonStyle(.plain).svCard(padding: 0)
                    HStack(alignment: .top, spacing: 13) {
                        Image(systemName: "camera.viewfinder").foregroundStyle(SV.accent)
                        VStack(alignment: .leading, spacing: 4) { Text(tr("The cameras compare with pictures")).font(.subheadline.weight(.semibold)).foregroundStyle(.white); Text(tr("A product is recognised when it has at least 5 full and 3 empty pictures and a price. The rules below decide what counts as a sale.")).font(.footnote).foregroundStyle(SV.textSecondary) }
                    }.svCard()
                    if let s = system {
                        SettingsGroup(title: tr("Default rules")) {
                            ForEach([(tr("Confirmed sale from"), "\(Int((s.ai.saleConfidence * 100).rounded()))%"), (tr("Needs review from"), "\(Int((s.ai.reviewConfidence * 100).rounded()))%"), (tr("Stable for"), String(format: "%.1f s", s.ai.stableMs / 1000)), (tr("Red after more than"), tr("%@ times in %@ hours", "\(Int(s.ai.repeatLimit))", "\(Int(s.ai.repeatHours))"))], id: \.0) { row in
                                HStack { Text(row.0).foregroundStyle(SV.textSecondary); Spacer(); Text(row.1).foregroundStyle(.white) }.font(.subheadline).padding(14)
                                SettingsDivider()
                            }
                            NavigationLink { AIRulesEditor(api: api, owner: nil, rules: s.ai, custom: false, onSaved: load) } label: { SettingsRow(icon: "slider.horizontal.3", color: .purple, title: tr("Change default rules")) }.buttonStyle(.plain)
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

/// What the team did, from the name the server stores.
func logName(_ action: String) -> String { let text = action.replacingOccurrences(of: "_", with: " ").replacingOccurrences(of: ".", with: ": "); return tr(text) }

struct AdminSystemView: View {
    let api: BackendAPI
    let openTenant: (String) -> Void
    @State private var s: AdminSystem?
    @State private var error: String?
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                GoHeader(title: tr("System"), subtitle: tr("Health of the whole platform"))
                if let error { GoErrorBar(message: error) { Task { await load() } } }
                if let s {
                    Grid(horizontalSpacing: 12, verticalSpacing: 12) {
                        GridRow { tile(tr("Active tenants"), "\(s.tenantsActive)", s.tenantsPending > 0 ? tr("%@ waiting", "\(s.tenantsPending)") : tr("None waiting"), s.tenantsPending > 0 ? SV.warn : SV.ok); tile(tr("Cameras online"), "\(s.camerasOnline) / \(s.camerasTotal)", s.camerasOnline == s.camerasTotal ? tr("OK") : tr("%d offline", s.camerasTotal - s.camerasOnline), s.camerasOnline == s.camerasTotal ? SV.ok : SV.warn) }
                        GridRow { tile(tr("Boxes online"), "\(s.gatewaysOnline) / \(s.gatewaysTotal)", s.gatewaysOnline == s.gatewaysTotal ? tr("OK") : tr("Check"), s.gatewaysOnline == s.gatewaysTotal ? SV.ok : SV.warn); tile(tr("48 h deletion"), s.recordingsOverdue + s.deletionsFailed == 0 ? tr("OK") : "\(s.recordingsOverdue + s.deletionsFailed)", s.recordingsOverdue + s.deletionsFailed == 0 ? tr("Nothing overdue") : tr("Overdue videos"), s.recordingsOverdue + s.deletionsFailed == 0 ? SV.ok : SV.danger) }
                    }
                    if let boxes = s.boxesOffline {
                        SettingsGroup(title: tr("Recorder boxes offline")) {
                            if boxes.isEmpty { Text(tr("No problems")).font(.footnote).foregroundStyle(SV.textSecondary).padding(16).frame(maxWidth: .infinity, alignment: .leading) }
                            ForEach(Array(boxes.enumerated()), id: \.offset) { i, b in
                                Button { openTenant(b.tenantId) } label: { silentRow(b) }.buttonStyle(.plain)
                                if i < boxes.count - 1 { SettingsDivider() }
                            }
                        }
                    }
                    if let alerts = s.alerts {
                        SettingsGroup(title: tr("Problem alerts"), footer: tr("You get an email when a recorder box has given no signal for 10 minutes, and another one when it works again.")) {
                            Toggle(tr("Email me about offline boxes"), isOn: Binding(get: { alerts.on }, set: { on in save(AdminSystem.Alerts(on: on, language: alerts.language)) })).foregroundStyle(.white).padding(14)
                            SettingsDivider()
                            HStack {
                                Text(tr("Language of these emails")).foregroundStyle(.white)
                                Spacer()
                                Picker(tr("Language of these emails"), selection: Binding(get: { alerts.language }, set: { l in save(AdminSystem.Alerts(on: alerts.on, language: l)) })) { ForEach(AppLanguage.all, id: \.code) { Text($0.nativeName).tag($0.code) } }.labelsHidden().tint(SV.accent)
                            }.padding(.horizontal, 14).padding(.vertical, 6)
                        }
                    }
                    SettingsGroup(title: tr("Camera problems")) {
                        if s.cameraProblems.isEmpty { Text(tr("No problems")).font(.footnote).foregroundStyle(SV.textSecondary).padding(16).frame(maxWidth: .infinity, alignment: .leading) }
                        ForEach(Array(s.cameraProblems.enumerated()), id: \.offset) { i, p in
                            Button { openTenant(p.tenantId) } label: { VStack(alignment: .leading, spacing: 3) { Text("\(p.camera) · \(p.venue)").foregroundStyle(.white); Text([p.tenant, cameraProblem(p.error, p.state), p.lastSeenAt.map { tr("last picture %@", "\(GoFormat.ago($0))") }].compactMap { $0 }.joined(separator: " · ")).font(.caption).foregroundStyle(SV.textSecondary) }.padding(14).frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle()) }.buttonStyle(.plain)
                            if i < s.cameraProblems.count - 1 { SettingsDivider() }
                        }
                    }
                    SettingsGroup(title: tr("What the team changed")) {
                        if s.log.isEmpty { Text(tr("Nothing yet")).font(.footnote).foregroundStyle(SV.textSecondary).padding(16).frame(maxWidth: .infinity, alignment: .leading) }
                        ForEach(Array(s.log.enumerated()), id: \.offset) { i, e in
                            HStack(alignment: .firstTextBaseline) { VStack(alignment: .leading, spacing: 2) { Text(logName(e.action)).foregroundStyle(.white); if let t = e.tenant { Text(t).font(.caption).foregroundStyle(SV.textSecondary) } }; Spacer(); Text(GoFormat.ago(e.at)).font(.caption).foregroundStyle(SV.textSecondary) }.font(.subheadline).padding(.horizontal, 14).padding(.vertical, 10)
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
    private func silentRow(_ b: AdminSystem.SilentBox) -> some View {
        let parts: [String?] = [b.tenant, b.lastSeenAt.map { tr("last signal %@", GoFormat.ago($0)) }, b.toldAt == nil ? nil : tr("email sent")]
        return HStack(spacing: 13) {
            Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 14, weight: .semibold)).foregroundStyle(SV.danger).frame(width: 33, height: 33).background(SV.danger.opacity(0.13), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            VStack(alignment: .leading, spacing: 3) { Text("\(b.venue) · \(b.box)").foregroundStyle(.white); Text(parts.compactMap { $0 }.joined(separator: " · ")).font(.caption).foregroundStyle(SV.textSecondary) }
        }.padding(14).frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
    }
    private func save(_ a: AdminSystem.Alerts) {
        s?.alerts = a
        Task { do { try await api.adminSetAlerts(a); error = nil } catch { self.error = goMessage(error) }; await load() }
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
                    GoHeader(title: tr("Account"), subtitle: tr("Gastro Smart team"))
                    HStack(spacing: 15) {
                        Image(systemName: "person.badge.shield.checkmark.fill").font(.title2).foregroundStyle(.purple).frame(width: 60, height: 60).background(Color.purple.opacity(0.16), in: Circle())
                        VStack(alignment: .leading, spacing: 5) { Text(email ?? "").font(.subheadline).foregroundStyle(.white).lineLimit(1).minimumScaleFactor(0.7); GoPill(text: tr("Super Admin"), color: .purple) }
                        Spacer()
                    }.svCard()
                    SettingsGroup(title: tr("Emails to customers")) {
                        NavigationLink { AdminAnnouncementsView(api: api) } label: { SettingsRow(icon: "megaphone.fill", color: .pink, title: tr("Announcements")) }
                        SettingsDivider()
                        NavigationLink { AdminMailView(api: api) } label: { SettingsRow(icon: "envelope.fill", color: .blue, title: tr("Email sender (SMTP)")) }
                    }.buttonStyle(.plain)
                    SettingsGroup(title: tr("Security"), footer: tr("You see tenants, cameras and system health. Customers' sales are blocked for this role on the server.")) {
                        NavigationLink { PasswordScreen(api: api) } label: { SettingsRow(icon: "key.fill", color: .gray, title: tr("Change password")) }
                        SettingsDivider()
                        Button(action: onSignOut) { SettingsRow(icon: "rectangle.portrait.and.arrow.right", color: SV.danger, title: tr("Sign out"), titleColor: SV.danger, chevron: false) }
                    }.buttonStyle(.plain)
                }.padding(16)
            }.svBackdrop().toolbar(.hidden, for: .navigationBar)
        }
    }
}

/// What is wrong with a camera that is not online, in words.
func cameraProblem(_ error: String?, _ state: String) -> String {
    switch error {
    case "NO_PICTURES": return tr("Offline: no pictures arrive")
    case "STREAM_ENDED": return tr("Offline: the stream ended. Check link and password")
    case "STREAM_START_FAILED": return tr("Offline: could not start")
    default: return state == "unconfigured" ? tr("Waiting for the box") : state == "connecting" ? tr("Connecting…") : tr("Offline")
    }
}
