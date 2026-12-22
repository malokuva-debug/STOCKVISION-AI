import SwiftUI
import UIKit

struct InviteResult: Decodable, Identifiable, Equatable { let id: String; let emailed: Bool; let code: String?; let link: String?; let reason: String? }
struct AdminProduct: Decodable, Identifiable, Equatable { let id: String; let name: String; let price: Double? }

extension BackendAPI {
    private func platformAdmin(_ body: [String: Any]) async throws -> InviteResult {
        try JSONDecoder().decode(InviteResult.self, from: await raw("POST", "/functions/v1/platform-admin", body: try JSONSerialization.data(withJSONObject: body)))
    }
    func adminInvite(name: String, email: String, language: String) async throws -> InviteResult { try await platformAdmin(["action": "create_tenant", "name": name, "email": email, "language": language]) }
    func adminInviteAgain(_ owner: String, byHand: Bool) async throws -> InviteResult { try await platformAdmin(["action": "invite_again", "ownerId": owner, "byHand": byHand]) }
    func adminCreateVenue(owner: String, name: String, address: String, timezone: String) async throws { _ = try await rpc("admin_create_venue", ["p_owner": owner, "p_name": name, "p_address": address, "p_timezone": timezone]) }
    func adminProducts(_ venue: String) async throws -> [AdminProduct] { try Self.goDecoder.decode([AdminProduct].self, from: await rpc("admin_products", ["p_location": venue])) }
    func adminSaveProduct(venue: String, id: String?, name: String, price: Double) async throws { _ = try await rpc("admin_save_product", ["p_location": venue, "p_name": name, "p_price": price, "p_id": id]) }
    func adminRemoveProduct(_ id: String) async throws { _ = try await rpc("admin_remove_product", ["p_id": id]) }
    func adminFinishSetup(_ owner: String) async throws { _ = try await rpc("admin_finish_setup", ["p_owner": owner]) }
}

/// Adds a customer step by step. Everything is saved at once, so it can be closed and continued later.
struct AdminSetupView: View {
    enum Step: Int, CaseIterable { case tenant, venue, subscription, camera, ai, products, done
        var title: String { ["Customer", "Venue", "Subscription", "Cameras", "AI", "Products", "Ready"][rawValue] }
    }
    let api: BackendAPI
    @State var tenantId: String?
    let onClose: () -> Void
    @State private var step: Step
    @State private var invite: InviteResult?
    @State private var tenant: AdminTenantDetail?
    @State private var subscription: VenueSubscription?
    @State private var prices: BillingSettings?
    @State private var error: String?
    @State private var busy = false
    // inputs
    @State private var name = ""
    @State private var email = ""
    @State private var language = "en"
    @State private var venueName = ""
    @State private var address = ""
    @State private var timezone = TimeZone.current.identifier
    @State private var cameras = 1

    init(api: BackendAPI, tenantId: String?, step: Step? = nil, onClose: @escaping () -> Void) {
        self.api = api; _tenantId = State(initialValue: tenantId); self.onClose = onClose; _step = State(initialValue: step ?? (tenantId == nil ? .tenant : .venue))
    }

    private var venue: AdminVenue? { tenant?.venues.first }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                progress
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        if let error { GoErrorBar(message: error) { Task { await load() } } }
                        page
                    }.padding(18).buttonStyle(.plain)
                }.scrollDismissesKeyboard(.interactively)
                footer
            }
            .svBackdrop()
            .navigationTitle(tenant?.name ?? "New customer").navigationBarTitleDisplayMode(.inline).toolbarBackground(SV.bg, for: .navigationBar)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button(tenantId == nil ? "Cancel" : "Continue later", action: onClose) } }
        }
        .preferredColorScheme(.dark).interactiveDismissDisabled()
        .task { if tenantId != nil { await load(); if step == .venue, venue != nil { step = next(after: .venue) } } }
    }

    private var progress: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 5) { ForEach(Step.allCases, id: \.self) { s in Capsule().fill(s.rawValue <= step.rawValue ? SV.accent : SV.raised).frame(height: 5) } }
            Text(step == .done ? "All steps done" : "Step \(step.rawValue + 1) of \(Step.allCases.count - 1) · \(step.title)").font(.caption.weight(.semibold)).foregroundStyle(SV.textSecondary)
        }.padding(.horizontal, 18).padding(.vertical, 10).accessibilityElement(children: .combine)
    }

    /// The first step that still needs something, so reopening continues where it stopped.
    private func next(after s: Step) -> Step {
        guard let v = venue else { return .venue }
        if subscription?.isOn != true { return .subscription }
        if v.cameras.isEmpty { return .camera }
        return (v.products ?? 0) == 0 ? .products : .done
    }

    @ViewBuilder private var page: some View {
        switch step {
        case .tenant: tenantPage
        case .venue: venuePage
        case .subscription: subscriptionPage
        case .camera:
            heading("Connect the cameras", "Paste the stream link of each camera, that is all. You can skip this and do it later.")
            if let v = venue { AdminCameraSetup(api: api, venue: v) { Task { await load() } } } else { ProgressView() }
        case .ai:
            heading("AI recognition", "What the cameras should recognise and when it counts.")
            HStack(alignment: .top, spacing: 13) {
                Image(systemName: "shippingbox").foregroundStyle(SV.warn)
                VStack(alignment: .leading, spacing: 4) { Text("No model available yet").font(.subheadline.weight(.semibold)).foregroundStyle(.white); Text("The cameras record, but they cannot find sales or suspicious activity until a trained model exists. The rules below are used from then on.").font(.footnote).foregroundStyle(SV.textSecondary) }
            }.svCard()
            if let t = tenant { NavigationLink { AIRulesEditor(api: api, owner: t.id, rules: t.ai, custom: t.aiCustom, onSaved: load) } label: { SettingsRow(icon: "slider.horizontal.3", color: .purple, title: "Rules", value: t.aiCustom ? "Own rules" : "Platform default").background(SV.surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous)) } }
        case .products:
            heading("Products", "Name and price. The owner can add or change them later, so you can skip this.")
            if let v = venue { AdminProductList(api: api, venueId: v.id) { Task { await load() } } }
        case .done: donePage
        }
    }

    private func heading(_ title: String, _ text: String) -> some View { VStack(alignment: .leading, spacing: 6) { Text(title).font(.title2.bold()).foregroundStyle(.white); Text(text).font(.subheadline).foregroundStyle(SV.textSecondary) } }
    private func field<C: View>(_ title: String, @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 7) { Text(title).font(.footnote.weight(.medium)).foregroundStyle(SV.textSecondary); content().foregroundStyle(.white).padding(15).background(SV.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous)).overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(SV.stroke, lineWidth: 1)) }
    }

    @ViewBuilder private var tenantPage: some View {
        if let invite { heading("Invitation", "\(name) can already create a password while you continue here."); InviteCard(api: api, ownerId: invite.id, email: email, language: language, result: invite) }
        else {
            heading("Who is the customer?", "They get an email, confirm it, and choose their own password in the app.")
            field("Business name") { TextField("e.g. Café Central", text: $name) }
            field("Owner's email") { TextField("name@example.com", text: $email).keyboardType(.emailAddress).textInputAutocapitalization(.never).autocorrectionDisabled() }
            field("Customer's language") { CustomerLanguagePicker(language: $language) }
            Text("Invitation, password emails and announcements are sent in this language.").font(.footnote).foregroundStyle(SV.textSecondary)
        }
    }
    @ViewBuilder private var venuePage: some View {
        heading("The venue", "Every venue has its own cameras, prices and subscription. The owner can add more later.")
        if let v = venue {
            HStack(spacing: 13) { Image(systemName: "checkmark.circle.fill").foregroundStyle(SV.ok); VStack(alignment: .leading, spacing: 2) { Text(v.name).font(.headline).foregroundStyle(.white); if let a = v.address { Text(a).font(.footnote).foregroundStyle(SV.textSecondary) } }; Spacer() }.svCard()
        } else {
            field("Name") { TextField("e.g. Central, Main Street", text: $venueName) }
            field("Address") { TextField("Optional", text: $address) }
            field("Time zone") { HStack { Text(timezone.replacingOccurrences(of: "_", with: " ")); Spacer(); Picker("Time zone", selection: $timezone) { ForEach(TimeZone.knownTimeZoneIdentifiers.contains(timezone) ? TimeZone.knownTimeZoneIdentifiers : [timezone] + TimeZone.knownTimeZoneIdentifiers, id: \.self) { Text($0.replacingOccurrences(of: "_", with: " ")).tag($0) } }.labelsHidden().tint(SV.accent) } }
        }
    }
    @ViewBuilder private var subscriptionPage: some View {
        heading("Subscription", "Paid in cash every month. Without it the venue stays closed.")
        if let s = subscription, s.isOn {
            HStack(spacing: 13) { Image(systemName: "checkmark.circle.fill").foregroundStyle(SV.ok); VStack(alignment: .leading, spacing: 2) { Text("\(GoFormat.money(s.monthly, s.currency)) a month · \(s.cameras) camera\(s.cameras == 1 ? "" : "s")").font(.headline).foregroundStyle(.white); if let u = s.until { Text("Runs until " + GoFormat.day(u)).font(.footnote).foregroundStyle(SV.textSecondary) } }; Spacer() }.svCard()
            NavigationLink { AdminSubscriptionView(api: api, venueId: s.id) } label: { SettingsRow(icon: "banknote.fill", color: .green, title: "Change, gift or confirm cash").background(SV.surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous)) }
        } else if let p = prices, let v = venue {
            VStack(spacing: 16) {
                Text(GoFormat.money(p.base + Double(max(0, cameras - p.included)) * p.camera, p.currency)).font(SV.number(42)).foregroundStyle(.white)
                Text("a month, everything included").font(.footnote).foregroundStyle(SV.textSecondary)
                Stepper("Cameras: \(cameras)", value: $cameras, in: 1...50).foregroundStyle(.white)
            }.frame(maxWidth: .infinity).svCard()
            Button("Start now, cash within \(p.graceDays) days") { start(v.id, "start") }.buttonStyle(SVPrimaryButtonStyle()).disabled(busy)
            Button("Give the first month free") { start(v.id, "gift") }.buttonStyle(SVSecondaryButtonStyle()).disabled(busy)
        } else { ProgressView().tint(SV.accent).frame(maxWidth: .infinity) }
    }
    @ViewBuilder private var donePage: some View {
        heading("\(tenant?.name ?? "The customer") is set up", "Open points can be finished any time in Tenants.")
        VStack(alignment: .leading, spacing: 14) {
            check(tenant?.confirmed == true, "Customer accepted the invitation", "Waiting for the customer")
            check(venue != nil, "Venue created", "No venue yet")
            check(subscription?.isOn == true, "Subscription runs", "No subscription, the venue is closed")
            check(venue?.cameras.contains { $0.online } == true, "Camera online", venue?.cameras.isEmpty == false ? "Camera added, not online yet" : "No camera yet")
            check(false, "", "AI model: not available yet")
            check((venue?.products ?? 0) > 0, "\(venue?.products ?? 0) products", "No products yet, the owner can add them")
        }.svCard()
        if tenant?.confirmed == false, let id = tenantId { InviteCard(api: api, ownerId: id, email: tenant?.email ?? "", language: tenant?.language ?? "en", result: nil) }
    }
    private func check(_ ok: Bool, _ yes: String, _ no: String) -> some View { HStack(spacing: 11) { Image(systemName: ok ? "checkmark.circle.fill" : "circle.dashed").foregroundStyle(ok ? SV.ok : SV.warn); Text(ok ? yes : no).font(.subheadline).foregroundStyle(ok ? .white : SV.textSecondary); Spacer(minLength: 0) } }

    private var footer: some View {
        HStack(spacing: 12) {
            if step.rawValue > (tenantId == nil ? 0 : 1) && step != .done { Button("Back") { step = Step(rawValue: step.rawValue - 1) ?? step }.buttonStyle(SVSecondaryButtonStyle()).frame(width: 96) }
            Button(mainTitle) { main() }.buttonStyle(SVPrimaryButtonStyle()).disabled(busy || !canContinue)
        }.padding(.horizontal, 18).padding(.vertical, 12).background(SV.surface.ignoresSafeArea(edges: .bottom))
    }
    private var mainTitle: String {
        switch step {
        case .tenant: return invite == nil ? "Send invitation" : "Next"
        case .venue: return venue == nil ? "Create venue" : "Next"
        case .subscription: return subscription?.isOn == true ? "Next" : "Skip for now"
        case .camera: return venue?.cameras.isEmpty == false ? "Next" : "Skip for now"
        case .ai: return "Next"
        case .products: return (venue?.products ?? 0) > 0 ? "Next" : "Skip for now"
        case .done: return "Finish"
        }
    }
    private var canContinue: Bool {
        switch step {
        case .tenant: return invite != nil || (!name.trimmingCharacters(in: .whitespaces).isEmpty && email.contains("@") && email.contains("."))
        case .venue: return venue != nil || !venueName.trimmingCharacters(in: .whitespaces).isEmpty
        default: return true
        }
    }
    private func forward() { step = Step(rawValue: step.rawValue + 1) ?? .done; error = nil }
    private func main() {
        switch step {
        case .tenant where invite == nil:
            work { let r = try await api.adminInvite(name: name.trimmingCharacters(in: .whitespaces), email: email.trimmingCharacters(in: .whitespaces), language: language); invite = r; tenantId = r.id; if venueName.isEmpty { venueName = name } }
        case .venue where venue == nil:
            guard let id = tenantId else { return }
            work { try await api.adminCreateVenue(owner: id, name: venueName, address: address, timezone: timezone); await load(); if venue != nil { forward() } }
        case .done:
            guard let id = tenantId else { return }
            work { try await api.adminFinishSetup(id); onClose() }
        default: forward()
        }
    }
    private func start(_ venue: String, _ action: String) {
        work {
            try await api.adminSubscription(venue, action, action == "gift" ? 1 : nil)
            if cameras > 1 { try await api.adminSubscription(venue, "cameras", cameras) }
            await load()
        }
    }
    private func work(_ w: @escaping () async throws -> Void) {
        Task {
            busy = true; error = nil
            do { try await w() } catch BackendError.http(409, _) { error = "This email already has an account." } catch { self.error = goMessage(error) }
            busy = false
        }
    }
    private func load() async {
        guard let id = tenantId else { return }
        do {
            let t = try await api.adminTenant(id); tenant = t
            let b = try await api.adminBilling(); prices = b.settings; subscription = b.venues.first { $0.id == t.venues.first?.id }; error = nil
        } catch { if !Task.isCancelled { self.error = goMessage(error) } }
    }
}

/// The state of an invitation: sent by email, or a link and code to pass on by hand.
struct InviteCard: View {
    let api: BackendAPI
    let ownerId: String
    let email: String
    var language = "en"
    @State var result: InviteResult?
    @State private var busy = false
    @State private var message: String?
    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            if let reason = result?.reason { Label(mailProblem(reason), systemImage: "exclamationmark.triangle.fill").font(.footnote).foregroundStyle(SV.warn) }
            if let r = result, let code = r.code, let link = r.link {
                Label("Pass this on to the customer", systemImage: "paperplane.fill").font(.headline).foregroundStyle(.white)
                Text("They install the app first, then open the link on that iPhone. Or they enter the email and this code under \"I have a code\". The link works for 7 days, the code for 24 hours, both once.").font(.footnote).foregroundStyle(SV.textSecondary)
                Text(code).font(.system(size: 30, weight: .bold, design: .monospaced)).foregroundStyle(.white).textSelection(.enabled).frame(maxWidth: .infinity)
                ShareLink(item: "STOCKVISION GO\n\n\(tr("Install the app, then open this link on your iPhone:", in: language))\n\(link)\n\n\(tr("Or enter this in the app:", in: language)) \(tr("I have a code", in: language))\n\(tr("Email", in: language)): \(email)\n\(tr("Code", in: language)): \(code)") { Label("Share link and code", systemImage: "square.and.arrow.up").font(.headline).foregroundStyle(SV.onAccent).frame(maxWidth: .infinity).padding(.vertical, 14).background(SV.accent, in: RoundedRectangle(cornerRadius: 14, style: .continuous)) }
                Button(copied ? "Copied" : "Copy link") { UIPasteboard.general.string = link; copied = true }.buttonStyle(SVSecondaryButtonStyle())
            } else {
                Label(result?.emailed == true ? "Email sent to \(email)" : "Waiting for \(email)", systemImage: result?.emailed == true ? "envelope.badge.fill" : "hourglass").font(.headline).foregroundStyle(.white)
                Text("The customer opens the email on the iPhone, confirms and chooses a password.").font(.footnote).foregroundStyle(SV.textSecondary)
                HStack(spacing: 10) { Button("Send again") { again(byHand: false) }.buttonStyle(SVSecondaryButtonStyle()); Button("Share a link") { again(byHand: true) }.buttonStyle(SVSecondaryButtonStyle()) }.disabled(busy)
            }
            if let message { Text(message).font(.footnote).foregroundStyle(SV.warn) }
        }.svCard()
    }
    private func again(byHand: Bool) {
        Task {
            busy = true; message = nil; copied = false
            do { let r = try await api.adminInviteAgain(ownerId, byHand: byHand); result = r }
            catch BackendError.http(409, _) { message = "The customer has already accepted." } catch { message = goMessage(error) }
            busy = false
        }
    }
}

/// The cameras of a venue: a name and a link each, nothing else.
struct AdminCameraSetup: View {
    let api: BackendAPI
    let venue: AdminVenue
    let onChange: () -> Void
    @State private var editing: Target?
    @State private var recorder: CameraRecorder?
    private struct Target: Identifiable { let id = UUID(); let camera: AdminCamera? }
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let r = recorder, !r.online {
                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(SV.warn)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(r.setUp ? "The recorder server is offline" : "The recorder server is not set up yet").font(.subheadline.weight(.semibold)).foregroundStyle(.white)
                        Text(r.setUp ? "Nothing is recorded until it is back. Run \"Set up recorder\" in GitHub Actions if it does not come back by itself." : "You can already save links. Recording starts after you run \"Set up recorder\" in GitHub Actions, once for all customers.").font(.footnote).foregroundStyle(SV.textSecondary)
                    }
                }.svCard(padding: 14)
            }
            SettingsGroup(title: "Cameras", footer: "The link is stored encrypted. It cannot be shown again, only replaced.") {
                ForEach(venue.cameras) { c in
                    Button { editing = Target(camera: c) } label: {
                        HStack(spacing: 12) {
                            Circle().fill(c.online ? SV.ok : (c.state == "unconfigured" ? SV.textSecondary : SV.danger)).frame(width: 9, height: 9)
                            VStack(alignment: .leading, spacing: 2) { Text(c.name).foregroundStyle(.white); Text(state(c)).font(.caption).foregroundStyle(SV.textSecondary) }
                            Spacer(); Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(SV.textSecondary)
                        }.padding(.horizontal, 14).padding(.vertical, 12).contentShape(Rectangle())
                    }
                    SettingsDivider()
                }
                Button { editing = Target(camera: nil) } label: { SettingsRow(icon: "link", color: SV.accent, title: "Paste a camera link", chevron: false) }
            }.buttonStyle(.plain)
        }
        .task { recorder = try? await api.adminRecorder() }
        .sheet(item: $editing) { AdminCameraSheet(api: api, venueId: venue.id, camera: $0.camera, onChange: onChange) }
    }
    private func state(_ c: AdminCamera) -> String {
        if c.online { return "Online" }
        if c.hasAddress != true { return "No link yet" }
        switch c.lastError {
        case "NO_PICTURES": return "Offline: no pictures arrive"
        case "STREAM_ENDED": return "Offline: the link does not open. Check address, password and port"
        case "LOCAL_ADDRESS": return "Offline: the link leads to a local network"
        case "ADDRESS_UNKNOWN": return "Offline: this address does not exist"
        default: return c.state == "unconfigured" ? "Waiting for the first pictures" : c.state.capitalized
        }
    }
}

struct AdminCameraSheet: View {
    let api: BackendAPI
    let venueId: String
    let camera: AdminCamera?
    let onChange: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var link = ""
    @State private var busy = false
    @State private var error: String?

    /// What is wrong with a typed link, or nil. The server checks the same again.
    static func problem(_ link: String) -> String? {
        let l = link.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard ["rtsp://", "rtsps://", "https://"].contains(where: { l.hasPrefix($0) }), !l.contains(where: { $0.isWhitespace }) else { return "The link has to start with rtsps://, https:// or rtsp://" }
        let machine = l.components(separatedBy: "://")[1].prefix { !"/?#".contains($0) }.split(separator: "@").last.map(String.init) ?? ""
        let host = machine.split(separator: ":").first.map(String.init) ?? "", n = host.split(separator: ".").map { Int($0) ?? -1 }
        if host.isEmpty || !host.contains(".") || host.hasSuffix(".local") || host.hasSuffix(".lan") || (n.count == 4 && (n[0] == 10 || n[0] == 127 || (n[0] == 192 && n[1] == 168) || (n[0] == 172 && (16...31).contains(n[1])))) { return localText }
        return nil
    }
    static let localText = "This address only works inside the venue. Use the link that also works from outside."
    private var problem: String? { link.isEmpty ? nil : Self.problem(link) }
    private var ready: Bool { !name.trimmingCharacters(in: .whitespaces).isEmpty && problem == nil && (!link.isEmpty || camera?.hasAddress == true) }
    private var encrypted: Bool { !link.lowercased().hasPrefix("rtsp://") }

    var body: some View {
        NavigationStack {
            SVForm {
                Section { TextField("Name, for example Counter", text: $name) }
                Section {
                    TextField(camera?.hasAddress == true ? "Unchanged" : "rtsps://…", text: $link, axis: .vertical).keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled().font(.body.monospaced())
                    PasteButton(payloadType: String.self) { texts in if let t = texts.first { Task { @MainActor in link = t.trimmingCharacters(in: .whitespacesAndNewlines) } } }.labelStyle(.titleAndIcon)
                } header: { Text("Stream link") } footer: {
                    if let problem { Text(problem).foregroundStyle(SV.warn) }
                    else if link.isEmpty { Text(camera?.hasAddress == true ? "Leave empty to keep the stored link." : "The app of the camera or DVR shows it, often under RTSP or stream.") }
                    else if encrypted { Label("Encrypted connection", systemImage: "lock.fill").foregroundStyle(SV.ok) }
                    else { Label("The picture travels unencrypted. Use rtsps:// if the camera offers it. Otherwise allow only our recorder's address in the router.", systemImage: "lock.open.fill").foregroundStyle(SV.warn) }
                }
                if let error { Text(error).font(.footnote).foregroundStyle(SV.warn) }
                if let camera { Section { Button("Remove camera", role: .destructive) { run { try await api.adminRemoveCamera(camera.id) } }.disabled(busy) } }
            }
            .navigationTitle(camera == nil ? "Add camera" : "Edit camera").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save") { run { try await api.adminSaveCamera(id: camera?.id, venue: venueId, name: name, link: link.isEmpty ? nil : link) } }.disabled(busy || !ready) }
            }
        }
        .preferredColorScheme(.dark)
        .onAppear { name = camera?.name ?? "" }
    }
    private func run(_ work: @escaping () async throws -> Void) {
        Task {
            busy = true; error = nil
            do { try await work(); onChange(); dismiss() }
            catch BackendError.http(400, let why) where why.contains("link is local") { error = Self.localText }
            catch BackendError.http(400, let why) where why.contains("link") { error = "This link is not supported: \(why)." }
            catch { self.error = goMessage(error) }
            busy = false
        }
    }
}

struct AdminProductList: View {
    let api: BackendAPI
    let venueId: String
    var onChange: () -> Void = {}
    @State private var products: [AdminProduct] = []
    @State private var name = ""
    @State private var price = ""
    @State private var editing: AdminProduct?
    @State private var error: String?
    @State private var busy = false
    @FocusState private var nameFocused: Bool
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                TextField("Name", text: $name).focused($nameFocused).padding(13).background(SV.surface, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                TextField("Price", text: $price).keyboardType(.decimalPad).frame(width: 84).padding(13).background(SV.surface, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                Button { save() } label: { Image(systemName: editing == nil ? "plus" : "checkmark").font(.headline).foregroundStyle(.white).frame(width: 48, height: 48).background(SV.accent, in: RoundedRectangle(cornerRadius: 13, style: .continuous)) }
                    .disabled(busy || name.trimmingCharacters(in: .whitespaces).isEmpty || ProductEditor.price(price) == nil).accessibilityLabel(editing == nil ? "Add product" : "Save product")
            }.foregroundStyle(.white)
            if editing != nil { Button("Cancel editing") { clear() }.font(.footnote).foregroundStyle(SV.accent) }
            if let error { Text(error).font(.footnote).foregroundStyle(SV.warn) }
            if !products.isEmpty {
                VStack(spacing: 0) {
                    ForEach(products) { p in
                        HStack { Button { editing = p; name = p.name; price = p.price.map { $0.formatted(.number.grouping(.never)) } ?? "" } label: { HStack { Text(p.name).foregroundStyle(.white); Spacer(); Text(p.price.map { String(format: "%.2f", $0) } ?? "No price").foregroundStyle(SV.textSecondary) }.contentShape(Rectangle()) }
                            Button { act { try await api.adminRemoveProduct(p.id) } } label: { Image(systemName: "trash").foregroundStyle(SV.danger).frame(width: 40, height: 36) }.accessibilityLabel("Remove \(p.name)") }.padding(.leading, 14).padding(.trailing, 6).padding(.vertical, 8)
                        if p.id != products.last?.id { SettingsDivider() }
                    }
                }.background(SV.surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            }
        }.buttonStyle(.plain).task { await load() }
    }
    private func clear() { editing = nil; name = ""; price = ""; nameFocused = true }
    private func save() { guard let value = ProductEditor.price(price) else { return }; let id = editing?.id, n = name; act { try await api.adminSaveProduct(venue: venueId, id: id, name: n, price: value); clear() } }
    private func act(_ w: @escaping () async throws -> Void) { Task { busy = true; error = nil; do { try await w(); await load(); onChange() } catch BackendError.http(409, _) { error = "There is already a product with this name." } catch { self.error = goMessage(error) }; busy = false } }
    private func load() async { do { products = try await api.adminProducts(venueId) } catch { if !Task.isCancelled { self.error = goMessage(error) } } }
}
