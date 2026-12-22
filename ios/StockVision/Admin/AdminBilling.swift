import SwiftUI

struct BillingSettings: Decodable, Equatable { var base: Double, camera: Double, included: Int, graceDays: Int, trialDays: Int, currency: String, contact: String }
struct AdminBilling: Decodable { let settings: BillingSettings; let monthlyTotal: Double, receivedThisMonth: Double; let venues: [VenueSubscription] }

extension BackendAPI {
    func adminBilling() async throws -> AdminBilling { try Self.goDecoder.decode(AdminBilling.self, from: await rpc("admin_billing")) }
    func adminSubscription(_ venue: String, _ action: String, _ value: Int? = nil) async throws { _ = try await rpc("admin_subscription", ["p_location": venue, "p_action": action, "p_value": value]) }
    func adminPayment(_ id: Int, _ status: String) async throws { _ = try await rpc("admin_payment", ["p_id": id, "p_status": status]) }
    func adminSetBilling(_ s: BillingSettings) async throws {
        let p: [String: Any] = ["base": s.base, "camera": s.camera, "grace_days": s.graceDays, "trial_days": s.trialDays, "contact": s.contact]
        _ = try await rpc("admin_set_billing", ["p": p])
    }
}

private func adminState(_ s: VenueSubscription) -> String {
    switch s.state { case "active": return s.openAmount > 0 ? "To collect" : "Active"; case "unpaid": return "Overdue, closed"; case "disabled": return "Switched off"; case "ended": return "Ended"; default: return "Not started" }
}

struct AdminBillingView: View {
    let api: BackendAPI
    @State private var data: AdminBilling?
    @State private var error: String?

    private func sorted(_ v: [VenueSubscription]) -> [VenueSubscription] {
        func rank(_ s: VenueSubscription) -> Int { s.openAmount > 0 ? (s.state == "unpaid" ? 0 : 1) : (s.state == "none" ? 2 : (s.isOn ? 3 : 4)) }
        return v.enumerated().sorted { (rank($0.element), $0.offset) < (rank($1.element), $1.offset) }.map { $0.element }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    GoHeader(title: "Billing", subtitle: "Cash, one subscription per venue")
                    if let error { GoErrorBar(message: error) { Task { await load() } } }
                    if let d = data {
                        let open = d.venues.reduce(0) { $0 + $1.openAmount }
                        Grid(horizontalSpacing: 12, verticalSpacing: 12) {
                            GridRow { tile("Every month", d.monthlyTotal, d.settings.currency, .white); tile("Received this month", d.receivedThisMonth, d.settings.currency, SV.ok) }
                            GridRow { tile("To collect", open, d.settings.currency, open > 0 ? SV.warn : .white).gridCellColumns(2) }
                        }
                        SettingsGroup(title: "Venues") {
                            if d.venues.isEmpty { Text("No venues yet").font(.footnote).foregroundStyle(SV.textSecondary).padding(16) }
                            let list = sorted(d.venues)
                            ForEach(list) { s in
                                NavigationLink { AdminSubscriptionView(api: api, venueId: s.id) } label: {
                                    HStack(spacing: 12) {
                                        Circle().fill(s.color).frame(width: 9, height: 9)
                                        VStack(alignment: .leading, spacing: 3) { Text(s.venue).foregroundStyle(.white).lineLimit(1); Text([s.tenant, s.until.map { (s.autoRenew ? "renews " : "ends ") + GoFormat.day($0) }].compactMap { $0 }.joined(separator: " · ")).font(.caption).foregroundStyle(SV.textSecondary).lineLimit(1) }
                                        Spacer(minLength: 6)
                                        VStack(alignment: .trailing, spacing: 4) { Text(GoFormat.money(s.openAmount > 0 ? s.openAmount : s.monthly, s.currency)).font(.subheadline.weight(.semibold)).foregroundStyle(.white); Text(adminState(s)).font(.caption).foregroundStyle(s.color) }
                                        Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(SV.textSecondary)
                                    }.padding(.horizontal, 14).padding(.vertical, 11).contentShape(Rectangle())
                                }
                                if s.id != list.last?.id { SettingsDivider() }
                            }
                        }
                        SettingsGroup(title: "Prices", footer: "New prices count from the next month of each venue.") {
                            NavigationLink { BillingSettingsView(api: api, s: d.settings, onSaved: load) } label: { SettingsRow(icon: "eurosign", color: .green, title: "Prices and rules", value: "\(GoFormat.money(d.settings.base, d.settings.currency)) + \(GoFormat.money(d.settings.camera, d.settings.currency))") }
                        }
                    } else if error == nil { ProgressView().tint(SV.accent).frame(maxWidth: .infinity).padding(50) }
                }.padding(16).buttonStyle(.plain)
            }
            .refreshable { await load() }
            .svBackdrop().toolbar(.hidden, for: .navigationBar).onAppear { Task { await load() } }
        }
    }
    private func tile(_ t: String, _ v: Double, _ c: String, _ color: Color) -> some View { VStack(alignment: .leading, spacing: 8) { Text(t).font(.caption).foregroundStyle(SV.textSecondary); Text(GoFormat.money(v, c)).font(SV.number(22)).foregroundStyle(color).lineLimit(1).minimumScaleFactor(0.6) }.svCard(padding: 13) }
    private func load() async { do { data = try await api.adminBilling(); error = nil } catch { if !Task.isCancelled { self.error = goMessage(error) } } }
}

struct AdminSubscriptionView: View {
    let api: BackendAPI
    let venueId: String
    @State private var s: VenueSubscription?
    @State private var prices: BillingSettings?
    @State private var error: String?
    @State private var busy = false
    @State private var confirmOff = false
    @State private var gifting = false
    @State private var newCameras: Int?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                if let error { GoErrorBar(message: error) { Task { await load() } } }
                if let s, let prices { content(s, prices) } else if error == nil { ProgressView().tint(SV.accent).frame(maxWidth: .infinity).padding(60) }
            }.padding(16).buttonStyle(.plain)
        }
        .refreshable { await load() }
        .svBackdrop().navigationTitle("Subscription").navigationBarTitleDisplayMode(.inline).toolbarBackground(SV.bg, for: .navigationBar)
        .onAppear { Task { await load() } }
        .confirmationDialog("Switch this venue off?", isPresented: $confirmOff, titleVisibility: .visible) { Button("Switch off", role: .destructive) { run("disable") } } message: { Text("Owner, employees and cameras of this venue stop working at once. No data is deleted.") }
        .confirmationDialog("How many free months?", isPresented: $gifting, titleVisibility: .visible) { ForEach([1, 2, 3, 6, 12], id: \.self) { n in Button(n == 1 ? "1 month" : "\(n) months") { run("gift", n) } } } message: { Text("Added at the end of the current time. A closed venue opens now. Money that is still owed stays owed.") }
        .confirmationDialog("Change the cameras?", isPresented: Binding(get: { newCameras != nil }, set: { if !$0 { newCameras = nil } }), titleVisibility: .visible, presenting: newCameras) { n in
            Button("\(n) cameras") { run("cameras", n) }
        } message: { n in Text(price(n)) }
    }

    private func price(_ n: Int) -> String {
        guard let s, let p = prices else { return "" }
        let monthly = p.base + Double(max(0, n - p.included)) * p.camera
        return "\(GoFormat.money(monthly, p.currency)) a month from the next month. " + (monthly > s.monthly && s.isOn ? "The rest of this month is added to what the owner pays now." : "Nothing changes this month.")
    }

    @ViewBuilder private func content(_ s: VenueSubscription, _ p: BillingSettings) -> some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack { VStack(alignment: .leading, spacing: 2) { Text(s.venue).font(.title2.bold()).foregroundStyle(.white); if let t = s.tenant { Text(t).font(.footnote).foregroundStyle(SV.textSecondary) } }; Spacer(); GoPill(text: adminState(s), color: s.color, dot: true) }
            HStack(alignment: .firstTextBaseline, spacing: 5) { Text(GoFormat.money(s.monthly, s.currency)).font(SV.number(30)).foregroundStyle(.white); Text("a month · \(s.cameras) camera\(s.cameras == 1 ? "" : "s")").font(.footnote).foregroundStyle(SV.textSecondary) }
            if let u = s.until { Text(u < Date() ? "Ended " + GoFormat.day(u) : (s.autoRenew ? "Next month starts " : "Ends ") + GoFormat.day(u)).font(.subheadline).foregroundStyle(SV.textSecondary) }
            if s.state == "none" || s.state == "ended" { Button("Start: \(GoFormat.money(s.monthly, s.currency)) a month") { run("start") }.buttonStyle(SVPrimaryButtonStyle()).disabled(busy) }
        }.svCard()

        let open = s.payments.filter { $0.status == "open" }
        if !open.isEmpty {
            SettingsGroup(title: "To collect in cash") {
                ForEach(open) { x in
                    VStack(alignment: .leading, spacing: 11) {
                        HStack { VStack(alignment: .leading, spacing: 2) { Text(kind(x)).foregroundStyle(.white); Text("No. \(x.id) · due \(GoFormat.day(x.dueAt))").font(.caption).foregroundStyle(x.dueAt < Date() ? SV.danger : SV.textSecondary) }; Spacer(); Text(GoFormat.money(x.amount, x.currency)).font(SV.number(20)).foregroundStyle(.white) }
                        HStack(spacing: 10) { Button("Cash received") { pay(x, "paid") }.buttonStyle(SVPrimaryButtonStyle()); Button("Waive") { pay(x, "waived") }.buttonStyle(SVSecondaryButtonStyle()).frame(width: 110) }.disabled(busy)
                    }.padding(14)
                    if x.id != open.last?.id { SettingsDivider() }
                }
            }
        }

        SettingsGroup(title: "Subscription", footer: "Off closes the venue for the owner, employees and cameras.") {
            if s.state != "none" {
                Toggle("On", isOn: Binding(get: { s.state != "disabled" }, set: { on in if on { run("enable") } else { confirmOff = true } })).tint(SV.ok).foregroundStyle(.white).padding(14)
                SettingsDivider()
                Toggle("Renews automatically", isOn: Binding(get: { s.autoRenew }, set: { run("auto_renew", $0 ? 1 : 0) })).tint(SV.accent).foregroundStyle(.white).padding(14)
                SettingsDivider()
                HStack { Text("Cameras").foregroundStyle(.white); Spacer()
                    Button { newCameras = s.cameras - 1 } label: { Image(systemName: "minus").frame(width: 40, height: 36).background(SV.raised, in: Capsule()) }.disabled(s.cameras <= 1).accessibilityLabel("One camera less")
                    Text("\(s.cameras)").font(SV.number(18)).foregroundStyle(.white).frame(minWidth: 30)
                    Button { newCameras = s.cameras + 1 } label: { Image(systemName: "plus").frame(width: 40, height: 36).background(SV.raised, in: Capsule()) }.disabled(s.cameras >= 50).accessibilityLabel("One camera more")
                }.foregroundStyle(SV.accent).padding(.horizontal, 14).padding(.vertical, 10)
                SettingsDivider()
            }
            Button { gifting = true } label: { SettingsRow(icon: "gift.fill", color: .pink, title: "Give free months") }
        }.disabled(busy)

        let closed = s.payments.filter { $0.status != "open" }
        if !closed.isEmpty {
            SettingsGroup(title: "History", footer: "Hold a payment to undo a mistake.") {
                ForEach(closed) { x in
                    HStack { VStack(alignment: .leading, spacing: 2) { Text(kind(x)).foregroundStyle(.white); Text("\(GoFormat.day(x.from)) – \(GoFormat.day(x.to))").font(.caption).foregroundStyle(SV.textSecondary) }; Spacer(); VStack(alignment: .trailing, spacing: 2) { Text(GoFormat.money(x.amount, x.currency)).foregroundStyle(.white); Text(x.status == "paid" ? "Received \(x.closedAt.map { GoFormat.day($0) } ?? "")" : "Free").font(.caption).foregroundStyle(SV.textSecondary) } }
                        .font(.subheadline).padding(14).contentShape(Rectangle()).contextMenu { if x.kind != "gift" { Button("Not received, reopen", role: .destructive) { pay(x, "open") } } }
                    if x.id != closed.last?.id { SettingsDivider() }
                }
            }
        }
    }

    private func kind(_ x: SubscriptionPayment) -> String { x.kind == "gift" ? "Free time" : (x.kind == "cameras" ? "More cameras, rest of the month" : "Month from \(GoFormat.day(x.from))") }
    private func run(_ action: String, _ value: Int? = nil) { act { try await api.adminSubscription(venueId, action, value) } }
    private func pay(_ x: SubscriptionPayment, _ status: String) { act { try await api.adminPayment(x.id, status) } }
    private func act(_ work: @escaping () async throws -> Void) { Task { busy = true; do { try await work(); await load() } catch { self.error = goMessage(error) }; busy = false } }
    private func load() async { do { let d = try await api.adminBilling(); s = d.venues.first { $0.id == venueId }; prices = d.settings; error = s == nil ? "This venue no longer exists." : nil } catch { if !Task.isCancelled { self.error = goMessage(error) } } }
}

private struct BillingSettingsView: View {
    let api: BackendAPI
    @State var s: BillingSettings
    let onSaved: () async -> Void
    @State private var message: String?
    @State private var busy = false
    var body: some View {
        SVForm {
            Section { money("Per venue and month", $s.base); money("Each further camera", $s.camera) } footer: { Text("\(s.included) camera and all services are included.") }
            Section { Stepper("Pay within \(s.graceDays) days", value: $s.graceDays, in: 0...60) } footer: { Text("After that the venue closes by itself. It opens the moment you confirm the cash.") }
            Section { Stepper(s.trialDays == 0 ? "No free trial" : "\(s.trialDays) free days", value: $s.trialDays, in: 0...90) } footer: { Text("For every new venue. Without a trial a new venue stays closed until you start its subscription.") }
            Section { TextField("Phone or email", text: $s.contact) } header: { Text("Contact shown to owners") }
            if let message { Text(message).font(.footnote) }
            Button("Save") { Task { busy = true; do { try await api.adminSetBilling(s); message = "Saved."; await onSaved() } catch { message = goMessage(error) }; busy = false } }.disabled(busy)
        }.navigationTitle("Prices and rules").navigationBarTitleDisplayMode(.inline)
    }
    private func money(_ t: String, _ v: Binding<Double>) -> some View { LabeledContent(t) { HStack { TextField("0", value: v, format: .number).keyboardType(.decimalPad).multilineTextAlignment(.trailing); Text(s.currency).foregroundStyle(SV.textSecondary) } } }
}
