import SwiftUI
import UIKit

struct InviteResult: Decodable, Identifiable, Equatable { let id: String; let emailed: Bool; let code: String?; let link: String?; let reason: String?; let said: String? }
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
        var title: String { [tr("Customer"), tr("Venue"), tr("Subscription"), tr("Cameras"), tr("AI"), tr("Products"), tr("Ready")][rawValue] }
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
    @State private var language = "sq"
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
            .navigationTitle(tenant?.name ?? tr("New customer")).navigationBarTitleDisplayMode(.inline).toolbarBackground(SV.bg, for: .navigationBar)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button(tenantId == nil ? tr("Cancel") : tr("Continue later"), action: onClose) } }
        }
        .modalRoot().interactiveDismissDisabled()
        .task { if tenantId != nil { await load(); if step == .venue, venue != nil { step = next(after: .venue) } } }
    }

    private var progress: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 5) { ForEach(Step.allCases, id: \.self) { s in Capsule().fill(s.rawValue <= step.rawValue ? SV.accent : SV.raised).frame(height: 5) } }
            Text(step == .done ? tr("All steps done") : tr("Step %@ of %@ · %@", "\(step.rawValue + 1)", "\(Step.allCases.count - 1)", "\(step.title)")).font(.caption.weight(.semibold)).foregroundStyle(SV.textSecondary)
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
            heading(tr("Connect the cameras"), tr("First the recorder box at the venue, then the link of every camera. You can skip this and do it on site."))
            if let v = venue, let id = tenantId { AdminCameraSetup(api: api, venue: v, tenantId: id) { Task { await load() } } } else { ProgressView() }
        case .ai:
            heading(tr("AI recognition"), tr("What the cameras should recognise and when it counts."))
            HStack(alignment: .top, spacing: 13) {
                Image(systemName: "shippingbox").foregroundStyle(SV.warn)
                VStack(alignment: .leading, spacing: 4) { Text(tr("The cameras compare with pictures")).font(.subheadline.weight(.semibold)).foregroundStyle(.white); Text(tr("A product is recognised when it has at least 5 full and 3 empty pictures and a price. The rules below decide what counts as a sale.")).font(.footnote).foregroundStyle(SV.textSecondary) }
            }.svCard()
            if let t = tenant { NavigationLink { AIRulesEditor(api: api, owner: t.id, rules: t.ai, custom: t.aiCustom, onSaved: load) } label: { SettingsRow(icon: "slider.horizontal.3", color: .purple, title: tr("Rules"), value: t.aiCustom ? tr("Own rules") : tr("Platform default")).background(SV.surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous)) } }
        case .products:
            heading(tr("Products"), tr("Name and price. The owner can add or change them later, so you can skip this."))
            if let v = venue { AdminProductList(api: api, owner: tenantId, venueId: v.id) { Task { await load() } } }
        case .done: donePage
        }
    }

    private func heading(_ title: String, _ text: String) -> some View { VStack(alignment: .leading, spacing: 6) { Text(title).font(.title2.bold()).foregroundStyle(.white); Text(text).font(.subheadline).foregroundStyle(SV.textSecondary) } }
    private func field<C: View>(_ title: String, @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 7) { Text(title).font(.footnote.weight(.medium)).foregroundStyle(SV.textSecondary); content().foregroundStyle(.white).padding(15).background(SV.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous)).overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(SV.stroke, lineWidth: 1)) }
    }

    @ViewBuilder private var tenantPage: some View {
        if let invite { heading(tr("Invitation"), tr("%@ can already create a password while you continue here.", "\(name)")); InviteCard(api: api, ownerId: invite.id, email: email, language: language, result: invite) }
        else {
            heading(tr("Who is the customer?"), tr("They get an email, confirm it, and choose their own password in the app."))
            field(tr("Business name")) { TextField(tr("e.g. Café Central"), text: $name) }
            field(tr("Owner's email")) { TextField("name@example.com", text: $email).keyboardType(.emailAddress).textInputAutocapitalization(.never).autocorrectionDisabled() }
            field(tr("Customer's language")) { CustomerLanguagePicker(language: $language) }
            Text(tr("Invitation, password emails and announcements are sent in this language.")).font(.footnote).foregroundStyle(SV.textSecondary)
        }
    }
    @ViewBuilder private var venuePage: some View {
        heading(tr("The venue"), tr("Every venue has its own cameras, prices and subscription. The owner can add more later."))
        if let v = venue {
            HStack(spacing: 13) { Image(systemName: "checkmark.circle.fill").foregroundStyle(SV.ok); VStack(alignment: .leading, spacing: 2) { Text(v.name).font(.headline).foregroundStyle(.white); if let a = v.address { Text(a).font(.footnote).foregroundStyle(SV.textSecondary) } }; Spacer() }.svCard()
        } else {
            field(tr("Name")) { TextField(tr("e.g. Central, Main Street"), text: $venueName) }
            field(tr("Address")) { TextField(tr("Optional"), text: $address) }
            field(tr("Time zone")) { HStack { Text(timezone.replacingOccurrences(of: "_", with: " ")); Spacer(); Picker(tr("Time zone"), selection: $timezone) { ForEach(TimeZone.knownTimeZoneIdentifiers.contains(timezone) ? TimeZone.knownTimeZoneIdentifiers : [timezone] + TimeZone.knownTimeZoneIdentifiers, id: \.self) { Text($0.replacingOccurrences(of: "_", with: " ")).tag($0) } }.labelsHidden().tint(SV.accent) } }
        }
    }
    @ViewBuilder private var subscriptionPage: some View {
        heading(tr("Subscription"), tr("Paid in cash every month. Without it the venue stays closed."))
        if let s = subscription, s.isOn {
            HStack(spacing: 13) { Image(systemName: "checkmark.circle.fill").foregroundStyle(SV.ok); VStack(alignment: .leading, spacing: 2) { Text(GoFormat.money(s.monthly, s.currency) + " " + tr("a month") + " · " + cameraCount(s.cameras)).font(.headline).foregroundStyle(.white); if let u = s.until { Text(tr("Runs until %@", "\(GoFormat.day(u))")).font(.footnote).foregroundStyle(SV.textSecondary) } }; Spacer() }.svCard()
            NavigationLink { AdminSubscriptionView(api: api, venueId: s.id) } label: { SettingsRow(icon: "banknote.fill", color: .green, title: tr("Change, gift or confirm cash")).background(SV.surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous)) }
        } else if let p = prices, let v = venue {
            VStack(spacing: 16) {
                Text(GoFormat.money(p.base + Double(max(0, cameras - p.included)) * p.camera, p.currency)).font(SV.number(42)).foregroundStyle(.white)
                Text(tr("a month, everything included")).font(.footnote).foregroundStyle(SV.textSecondary)
                Stepper(tr("Cameras: %@", "\(cameras)"), value: $cameras, in: 1...50).foregroundStyle(.white)
            }.frame(maxWidth: .infinity).svCard()
            Button(tr("Start now, cash within %@ days", "\(p.graceDays)")) { start(v.id, "start") }.buttonStyle(SVPrimaryButtonStyle()).disabled(busy)
            Button(tr("Give the first month free")) { start(v.id, "gift") }.buttonStyle(SVSecondaryButtonStyle()).disabled(busy)
        } else { ProgressView().tint(SV.accent).frame(maxWidth: .infinity) }
    }
    @ViewBuilder private var donePage: some View {
        heading(tr("%@ is set up", "\(tenant?.name ?? email)"), tr("Open points can be finished any time in Tenants."))
        VStack(alignment: .leading, spacing: 14) {
            check(tenant?.confirmed == true, tr("Customer accepted the invitation"), tr("Waiting for the customer"))
            check(venue != nil, tr("Venue created"), tr("No venue yet"))
            check(subscription?.isOn == true, tr("Subscription runs"), tr("No subscription, the venue is closed"))
            check(venue?.cameras.contains { $0.online } == true, tr("Camera online"), venue?.cameras.isEmpty == false ? tr("Camera added, not online yet") : tr("No camera yet"))
            check(false, "", tr("AI model: not available yet"))
            check((venue?.products ?? 0) > 0, tr("%@ products", "\(venue?.products ?? 0)"), tr("No products yet, the owner can add them"))
        }.svCard()
        if tenant?.confirmed == false, let id = tenantId { InviteCard(api: api, ownerId: id, email: tenant?.email ?? "", language: tenant?.language ?? "sq", result: nil) }
    }
    private func check(_ ok: Bool, _ yes: String, _ no: String) -> some View { HStack(spacing: 11) { Image(systemName: ok ? "checkmark.circle.fill" : "circle.dashed").foregroundStyle(ok ? SV.ok : SV.warn); Text(ok ? yes : no).font(.subheadline).foregroundStyle(ok ? .white : SV.textSecondary); Spacer(minLength: 0) } }

    private var footer: some View {
        HStack(spacing: 12) {
            if step.rawValue > (tenantId == nil ? 0 : 1) && step != .done { Button(tr("Back")) { step = Step(rawValue: step.rawValue - 1) ?? step }.buttonStyle(SVSecondaryButtonStyle()).frame(width: 96) }
            Button(mainTitle) { main() }.buttonStyle(SVPrimaryButtonStyle()).disabled(busy || !canContinue)
        }.padding(.horizontal, 18).padding(.vertical, 12).background(SV.surface.ignoresSafeArea(edges: .bottom))
    }
    private var mainTitle: String {
        switch step {
        case .tenant: return invite == nil ? tr("Send invitation") : tr("Next")
        case .venue: return venue == nil ? tr("Create venue") : tr("Next")
        case .subscription: return subscription?.isOn == true ? tr("Next") : tr("Skip for now")
        case .camera: return venue?.cameras.isEmpty == false ? tr("Next") : tr("Skip for now")
        case .ai: return tr("Next")
        case .products: return (venue?.products ?? 0) > 0 ? tr("Next") : tr("Skip for now")
        case .done: return tr("Finish")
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
            do { try await w() } catch BackendError.http(409, _) { error = tr("This email already has an account.") } catch { self.error = goMessage(error) }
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
    var language = "sq"
    @State var result: InviteResult?
    @State private var busy = false
    @State private var message: String?
    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            if let reason = result?.reason { Label(mailProblem(reason) + (result?.said.map { $0.isEmpty ? "" : " (\($0))" } ?? ""), systemImage: "exclamationmark.triangle.fill").font(.footnote).foregroundStyle(SV.warn) }
            if let r = result, let code = r.code, let link = r.link {
                Label(tr("Pass this on to the customer"), systemImage: "paperplane.fill").font(.headline).foregroundStyle(.white)
                Text(tr("They install the app first, then open the link on that iPhone. Or they enter the email and this code under \"I have a code\". The link works for 7 days, the code for 24 hours, both once.")).font(.footnote).foregroundStyle(SV.textSecondary)
                Text(code).font(.system(size: 30, weight: .bold, design: .monospaced)).foregroundStyle(.white).textSelection(.enabled).frame(maxWidth: .infinity)
                ShareLink(item: "Gastro Smart\n\n\(tr("Install the app, then open this link on your iPhone:", in: language))\n\(link)\n\n\(tr("Or enter this in the app:", in: language)) \(tr("I have a code", in: language))\n\(tr("Email", in: language)): \(email)\n\(tr("Code", in: language)): \(code)") { Label(tr("Share link and code"), systemImage: "square.and.arrow.up").font(.headline).foregroundStyle(SV.onAccent).frame(maxWidth: .infinity).padding(.vertical, 14).background(SV.accent, in: RoundedRectangle(cornerRadius: 14, style: .continuous)) }
                Button(copied ? tr("Copied") : tr("Copy link")) { UIPasteboard.general.string = link; copied = true }.buttonStyle(SVSecondaryButtonStyle())
            } else {
                Label(result?.emailed == true ? tr("Email sent to %@", "\(email)") : tr("Waiting for %@", "\(email)"), systemImage: result?.emailed == true ? "envelope.badge.fill" : "hourglass").font(.headline).foregroundStyle(.white)
                Text(tr("The customer opens the email on the iPhone, confirms and chooses a password.")).font(.footnote).foregroundStyle(SV.textSecondary)
                HStack(spacing: 10) { Button(tr("Send again")) { again(byHand: false) }.buttonStyle(SVSecondaryButtonStyle()); Button(tr("Share a link")) { again(byHand: true) }.buttonStyle(SVSecondaryButtonStyle()) }.disabled(busy)
            }
            if let message { Text(message).font(.footnote).foregroundStyle(SV.warn) }
        }.svCard()
    }
    private func again(byHand: Bool) {
        Task {
            busy = true; message = nil; copied = false
            do { let r = try await api.adminInviteAgain(ownerId, byHand: byHand); result = r }
            catch BackendError.http(409, _) { message = tr("The customer has already accepted.") } catch { message = goMessage(error) }
            busy = false
        }
    }
}

struct AdminCameraSetup: View {
    let api: BackendAPI
    let venue: AdminVenue
    let tenantId: String
    let onChange: () -> Void
    @State private var adding = false
    @State private var secret: OneTimeSecret?
    @State private var busy = false
    @State private var error: String?
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            SettingsGroup(title: tr("1. Recorder box"), footer: tr("The small computer next to the DVR. It keeps recording without internet. For power cuts, put cameras, DVR, network switch and this box on a UPS.")) {
                ForEach(venue.gateways) { g in HStack(spacing: 12) { Circle().fill(g.online ? SV.ok : SV.warn).frame(width: 9, height: 9); Text(g.name).foregroundStyle(.white); Spacer(); Text(g.online ? tr("Online") : tr("Not connected yet")).font(.footnote).foregroundStyle(SV.textSecondary) }.padding(14); SettingsDivider() }
                Button { add() } label: { SettingsRow(icon: "plus", color: SV.accent, title: venue.gateways.isEmpty ? tr("Add recorder box") : tr("Add another recorder box"), chevron: false) }.disabled(busy)
            }
            SettingsGroup(title: tr("2. Cameras"), footer: tr("The link starts with rtsp:// and is in the manual of the camera or DVR.")) {
                ForEach(venue.cameras) { c in HStack(spacing: 12) { Circle().fill(c.online ? SV.ok : SV.warn).frame(width: 9, height: 9); Text(c.name).foregroundStyle(.white); Spacer(); Text(c.online ? tr("Online") : tr("Waiting for pictures")).font(.footnote).foregroundStyle(SV.textSecondary) }.padding(14); SettingsDivider() }
                Button { adding = true } label: { SettingsRow(icon: "plus", color: SV.accent, title: tr("Add a camera link"), chevron: false) }
            }
            if let error { Text(error).font(.footnote).foregroundStyle(SV.warn) }
        }
        .sheet(isPresented: $adding) { AdminCameraSheet(api: api, venue: venue, camera: nil, onChange: onChange) }
        .sheet(item: $secret) { OneTimeSecretView(secret: $0) }
    }
    private func add() {
        Task {
            busy = true
            do { let g = try await api.adminCreateGateway(venue: venue.id, name: venue.gateways.isEmpty ? tr("Main box") : tr("Box %@", "\(venue.gateways.count + 1)")); secret = OneTimeSecret(title: tr("Recorder box for %@", "\(venue.name)"), text: tr("The installer on the box asks for both."), rows: [(tr("Box id"), g.id), (tr("Token"), g.token)]); onChange() }
            catch { self.error = goMessage(error) }
            busy = false
        }
    }
}

struct AdminProductList: View {
    let api: BackendAPI
    /// The customer the products and their photos belong to.
    let owner: String?
    let venueId: String
    var onChange: () -> Void = {}
    @State private var products: [AdminProduct] = []
    @State private var teaching: Teaching?
    @State private var teach: AdminProduct?
    @State private var library: [LibraryProduct] = []
    @State private var chosen: LibraryProduct?
    @State private var elsewhere: Set<String>?
    @State private var name = ""
    @State private var price = ""
    @State private var editing: AdminProduct?
    @State private var error: String?
    @State private var busy = false
    @FocusState private var nameFocused: Bool
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                TextField(tr("Name"), text: $name).focused($nameFocused).padding(13).background(SV.surface, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                TextField(tr("Price"), text: $price).keyboardType(.decimalPad).frame(width: 84).padding(13).background(SV.surface, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                Button { save() } label: { Image(systemName: editing == nil ? "plus" : "checkmark").font(.headline).foregroundStyle(SV.onAccent).frame(width: 48, height: 48).background(SV.accent, in: RoundedRectangle(cornerRadius: 13, style: .continuous)) }
                    .disabled(busy || name.trimmingCharacters(in: .whitespaces).isEmpty || ProductEditor.price(price) == nil).accessibilityLabel(editing == nil ? tr("Add product") : tr("Save product"))
            }.foregroundStyle(.white)
            if editing == nil, nameFocused || !name.isEmpty || chosen != nil, !library.isEmpty { LibraryPicker(api: api, list: library, query: name) { name = $0.name; chosen = $0 } }
            if editing != nil { Button(tr("Cancel editing")) { clear() }.font(.footnote).foregroundStyle(SV.accent) }
            if let error { Text(error).font(.footnote).foregroundStyle(SV.warn) }
            let open = products.filter { $0.price == nil }, priced = products.filter { $0.price != nil }
            if !open.isEmpty {
                UnpricedProducts(items: open.map { UnpricedProducts.Item(id: $0.id, name: $0.name) }, api: api, owner: owner, elsewhere: elsewhere, save: { try await api.adminSaveProduct(venue: venueId, id: $0.id, name: $0.name, price: $1) },
                                 remove: { try await api.adminRemoveProduct($0.id) }, onChange: { Task { await load(); onChange() } })
            }
            if !priced.isEmpty {
                VStack(spacing: 0) {
                    ForEach(priced) { p in
                        HStack(spacing: 12) { photo(p); Button { editing = p; name = p.name; price = p.price.map { $0.formatted(.number.grouping(.never)) } ?? "" } label: { HStack { Text(p.name).foregroundStyle(.white); Spacer(); Text(p.price.map { String(format: "%.2f", $0) } ?? tr("No price")).foregroundStyle(SV.textSecondary) }.contentShape(Rectangle()) }
                            if let teaching, teaching.allowed { Button { teach = p } label: { TaughtSign(ready: teaching.isReady(p.id)).frame(width: 36, height: 36) }.accessibilityLabel(tr("Teach the camera")) }
                            Button { act { try await api.adminRemoveProduct(p.id) } } label: { Image(systemName: "trash").foregroundStyle(SV.danger).frame(width: 40, height: 36) }.accessibilityLabel(tr("Remove %@", "\(p.name)")) }.padding(.leading, 14).padding(.trailing, 6).padding(.vertical, 8)
                        if p.id != priced.last?.id { SettingsDivider() }
                    }
                }.background(SV.surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            }
        }.buttonStyle(.plain).task { await load() }
        .sheet(item: $teach) { p in ProductTeachView(api: api, owner: owner, productId: p.id, name: p.name) { Task { await load() } } }
    }
    /// Tapping the picture chooses another one.
    private func photo(_ p: AdminProduct) -> some View {
        PhotoChoice(got: { image in
            guard let image else { error = tr("This image could not be read."); return }
            act { try await ProductPhotos.shared.save(api, owner: owner, id: p.id, image: image) }
        }) { ProductArt(api: api, id: p.id, name: p.name, owner: owner).frame(width: 46, height: 46).clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous)) }
            .accessibilityLabel(tr("Change photo"))
    }
    private func clear() { editing = nil; name = ""; price = ""; chosen = nil; nameFocused = true }
    private func save() { guard let value = ProductEditor.price(price) else { return }; let id = editing?.id, n = name; let from = chosen?.name == n ? chosen : nil
        act {
            try await api.adminSaveProduct(venue: venueId, id: id, name: n, price: value); clear()
            // the photo of the library comes along
            if let from, let owner, let new = try? await api.adminProducts(venueId).first(where: { from.isCalled($0.name) }), let image = await ProductPhotos.shared.image(api, owner: LibraryProduct.folder, id: from.id) { try? await ProductPhotos.shared.save(api, owner: owner, id: new.id, image: image) }
        }
    }
    private func act(_ w: @escaping () async throws -> Void) { Task { busy = true; error = nil; do { try await w(); await load(); onChange() } catch BackendError.http(409, _) { error = tr("There is already a product with this name.") } catch { self.error = goMessage(error) }; busy = false } }
    private func load() async { do { products = try await api.adminProducts(venueId); teaching = await api.teaching(owner: owner); elsewhere = await api.soldElsewhere(venue: venueId); library = ((try? await api.library()) ?? []).filter { l in !products.contains { l.isCalled($0.name) } } } catch { if !Task.isCancelled { self.error = goMessage(error) } } }
}
