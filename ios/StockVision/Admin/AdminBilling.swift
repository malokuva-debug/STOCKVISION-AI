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

/// "1 camera", "3 cameras"
func cameraCount(_ n: Int) -> String { n == 1 ? tr("1 camera") : tr("%@ cameras", "\(n)") }

private func adminState(_ s: VenueSubscription) -> String {
    switch s.state { case "active": return s.openAmount > 0 ? tr("To collect") : tr("Active"); case "unpaid": return tr("Overdue, closed"); case "disabled": return tr("Switched off"); case "ended": return tr("Ended"); default: return tr("Not started") }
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
                    GoHeader(title: tr("Billing"), subtitle: tr("Cash, one subscription per venue"))
                    if let error { GoErrorBar(message: error) { Task { await load() } } }
                    if let d = data {
                        let open = d.venues.reduce(0) { $0 + $1.openAmount }
                        Grid(horizontalSpacing: 12, verticalSpacing: 12) {
                            GridRow { tile(tr("Every month"), d.monthlyTotal, d.settings.currency, .white); tile(tr("Received this month"), d.receivedThisMonth, d.settings.currency, SV.ok) }
                            GridRow { tile(tr("To collect"), open, d.settings.currency, open > 0 ? SV.warn : .white).gridCellColumns(2) }
                        }
                        NavigationLink { ReportView(api: api, kind: .admin) } label: { ReportBanner(title: tr("Revenue"), text: tr("What you received, per month and customer, also as PDF")) }
                        SettingsGroup(title: tr("Venues")) {
                            if d.venues.isEmpty { Text(tr("No venues yet")).font(.footnote).foregroundStyle(SV.textSecondary).padding(16) }
                            let list = sorted(d.venues)
                            ForEach(list) { s in
                                NavigationLink { AdminSubscriptionView(api: api, venueId: s.id) } label: {
                                    HStack(spacing: 12) {
                                        Circle().fill(s.color).frame(width: 9, height: 9)
                                        VStack(alignment: .leading, spacing: 3) { Text(s.venue).foregroundStyle(.white).lineLimit(1); Text([s.tenant, s.until.map { s.autoRenew ? tr("renews %@", "\(GoFormat.day($0))") : tr("ends %@", "\(GoFormat.day($0))") }].compactMap { $0 }.joined(separator: " · ")).font(.caption).foregroundStyle(SV.textSecondary).lineLimit(1) }
                                        Spacer(minLength: 6)
                                        VStack(alignment: .trailing, spacing: 4) { Text(GoFormat.money(s.openAmount > 0 ? s.openAmount : s.monthly, s.currency)).font(.subheadline.weight(.semibold)).foregroundStyle(.white); Text(adminState(s)).font(.caption).foregroundStyle(s.color) }
                                        Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(SV.textSecondary)
                                    }.padding(.horizontal, 14).padding(.vertical, 11).contentShape(Rectangle())
                                }
                                if s.id != list.last?.id { SettingsDivider() }
                            }
                        }
                        SettingsGroup(title: tr("Prices"), footer: tr("New prices count from the next month of each venue.")) {
                            NavigationLink { BillingSettingsView(api: api, s: d.settings, onSaved: load) } label: { SettingsRow(icon: "eurosign", color: .green, title: tr("Prices and rules"), value: "\(GoFormat.money(d.settings.base, d.settings.currency)) + \(GoFormat.money(d.settings.camera, d.settings.currency))") }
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
        .svBackdrop().navigationTitle(tr("Subscription")).navigationBarTitleDisplayMode(.inline).toolbarBackground(SV.bg, for: .navigationBar)
        .onAppear { Task { await load() } }
        .confirmationDialog(tr("Switch this venue off?"), isPresented: $confirmOff, titleVisibility: .visible) { Button(tr("Switch off"), role: .destructive) { run("disable") } } message: { Text(tr("Owner, employees and cameras of this venue stop working at once. No data is deleted.")) }
        .confirmationDialog(tr("How many free months?"), isPresented: $gifting, titleVisibility: .visible) { ForEach([1, 2, 3, 6, 12], id: \.self) { n in Button(n == 1 ? tr("1 month") : tr("%@ months", "\(n)")) { run("gift", n) } } } message: { Text(tr("Added at the end of the current time. A closed venue opens now. Money that is still owed stays owed.")) }
        .confirmationDialog(tr("Change the cameras?"), isPresented: Binding(get: { newCameras != nil }, set: { if !$0 { newCameras = nil } }), titleVisibility: .visible, presenting: newCameras) { n in
            Button(cameraCount(n)) { run("cameras", n) }
        } message: { n in Text(price(n)) }
    }

    private func price(_ n: Int) -> String {
        guard let s, let p = prices else { return "" }
        let monthly = p.base + Double(max(0, n - p.included)) * p.camera
        return tr("%@ a month from the next month.", "\(GoFormat.money(monthly, p.currency))") + " " + (monthly > s.monthly && s.isOn ? tr("The rest of this month is added to what the owner pays now.") : tr("Nothing changes this month."))
    }

    @ViewBuilder private func content(_ s: VenueSubscription, _ p: BillingSettings) -> some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack { VStack(alignment: .leading, spacing: 2) { Text(s.venue).font(.title2.bold()).foregroundStyle(.white); if let t = s.tenant { Text(t).font(.footnote).foregroundStyle(SV.textSecondary) } }; Spacer(); GoPill(text: adminState(s), color: s.color, dot: true) }
            HStack(alignment: .firstTextBaseline, spacing: 5) { Text(GoFormat.money(s.monthly, s.currency)).font(SV.number(30)).foregroundStyle(.white); Text(tr("a month") + " · " + cameraCount(s.cameras)).font(.footnote).foregroundStyle(SV.textSecondary) }
            if let u = s.until { Text(u < Date() ? tr("Ended %@", "\(GoFormat.day(u))") : (s.autoRenew ? tr("Next month starts %@", "\(GoFormat.day(u))") : tr("Ends %@", "\(GoFormat.day(u))"))).font(.subheadline).foregroundStyle(SV.textSecondary) }
            if s.state == "none" || s.state == "ended" { Button(tr("Start: %@ a month", "\(GoFormat.money(s.monthly, s.currency))")) { run("start") }.buttonStyle(SVPrimaryButtonStyle()).disabled(busy) }
        }.svCard()

        let open = s.payments.filter { $0.status == "open" }
        if !open.isEmpty {
            SettingsGroup(title: tr("To collect in cash")) {
                ForEach(open) { x in
                    VStack(alignment: .leading, spacing: 11) {
                        HStack { VStack(alignment: .leading, spacing: 2) { Text(kind(x)).foregroundStyle(.white); Text(tr("No. %@ · due %@", "\(x.id)", "\(GoFormat.day(x.dueAt))")).font(.caption).foregroundStyle(x.dueAt < Date() ? SV.danger : SV.textSecondary) }; Spacer(); Text(GoFormat.money(x.amount, x.currency)).font(SV.number(20)).foregroundStyle(.white) }
                        HStack(spacing: 10) { Button(tr("Cash received")) { pay(x, "paid") }.buttonStyle(SVPrimaryButtonStyle()); Button(tr("Waive")) { pay(x, "waived") }.buttonStyle(SVSecondaryButtonStyle()).frame(width: 110) }.disabled(busy)
                    }.padding(14)
                    if x.id != open.last?.id { SettingsDivider() }
                }
            }
        }

        SettingsGroup(title: tr("Subscription"), footer: tr("Off closes the venue for the owner, employees and cameras.")) {
            if s.state != "none" {
                Toggle(tr("On"), isOn: Binding(get: { s.state != "disabled" }, set: { on in if on { run("enable") } else { confirmOff = true } })).tint(SV.ok).foregroundStyle(.white).padding(14)
                SettingsDivider()
                Toggle(tr("Renews automatically"), isOn: Binding(get: { s.autoRenew }, set: { run("auto_renew", $0 ? 1 : 0) })).tint(SV.accent).foregroundStyle(.white).padding(14)
                SettingsDivider()
                HStack { Text(tr("Cameras")).foregroundStyle(.white); Spacer()
                    Button { newCameras = s.cameras - 1 } label: { Image(systemName: "minus").frame(width: 40, height: 36).background(SV.raised, in: Capsule()) }.disabled(s.cameras <= 1).accessibilityLabel(tr("One camera less"))
                    Text("\(s.cameras)").font(SV.number(18)).foregroundStyle(.white).frame(minWidth: 30)
                    Button { newCameras = s.cameras + 1 } label: { Image(systemName: "plus").frame(width: 40, height: 36).background(SV.raised, in: Capsule()) }.disabled(s.cameras >= 50).accessibilityLabel(tr("One camera more"))
                }.foregroundStyle(SV.accent).padding(.horizontal, 14).padding(.vertical, 10)
                SettingsDivider()
            }
            Button { gifting = true } label: { SettingsRow(icon: "gift.fill", color: .pink, title: tr("Give free months")) }
        }.disabled(busy)

        let closed = s.payments.filter { $0.status != "open" }
        if !closed.isEmpty {
            SettingsGroup(title: tr("History"), footer: tr("Hold a payment to undo a mistake.")) {
                ForEach(closed) { x in
                    HStack { VStack(alignment: .leading, spacing: 2) { Text(kind(x)).foregroundStyle(.white); Text("\(GoFormat.day(x.from)) – \(GoFormat.day(x.to))").font(.caption).foregroundStyle(SV.textSecondary) }; Spacer(); VStack(alignment: .trailing, spacing: 2) { Text(GoFormat.money(x.amount, x.currency)).foregroundStyle(.white); Text(x.status == "paid" ? receivedOn(x) : tr("Free")).font(.caption).foregroundStyle(SV.textSecondary) } }
                        .font(.subheadline).padding(14).contentShape(Rectangle()).contextMenu { if x.kind != "gift" { Button(tr("Not received, reopen"), role: .destructive) { pay(x, "open") } } }
                    if x.id != closed.last?.id { SettingsDivider() }
                }
            }
        }
    }

    private func receivedOn(_ x: SubscriptionPayment) -> String { let day = x.closedAt.map { GoFormat.day($0) } ?? ""; return tr("Received %@", "\(day)") }
    private func kind(_ x: SubscriptionPayment) -> String { x.kind == "gift" ? tr("Free time") : (x.kind == "cameras" ? tr("More cameras, rest of the month") : tr("Month from %@", "\(GoFormat.day(x.from))")) }
    private func run(_ action: String, _ value: Int? = nil) { act { try await api.adminSubscription(venueId, action, value) } }
    private func pay(_ x: SubscriptionPayment, _ status: String) { act { try await api.adminPayment(x.id, status) } }
    private func act(_ work: @escaping () async throws -> Void) { Task { busy = true; do { try await work(); await load() } catch { self.error = goMessage(error) }; busy = false } }
    private func load() async { do { let d = try await api.adminBilling(); s = d.venues.first { $0.id == venueId }; prices = d.settings; error = s == nil ? tr("This venue no longer exists.") : nil } catch { if !Task.isCancelled { self.error = goMessage(error) } } }
}

private struct BillingSettingsView: View {
    let api: BackendAPI
    @State var s: BillingSettings
    let onSaved: () async -> Void
    @State private var message: String?
    @State private var busy = false
    var body: some View {
        SVForm {
            Section { money(tr("Per venue and month"), $s.base); money(tr("Each further camera"), $s.camera) } footer: { Text(tr("%@ camera and all services are included.", "\(s.included)")) }
            Section { Stepper(tr("Pay within %@ days", "\(s.graceDays)"), value: $s.graceDays, in: 0...60) } footer: { Text(tr("After that the venue closes by itself. It opens the moment you confirm the cash.")) }
            Section { Stepper(s.trialDays == 0 ? tr("No free trial") : tr("%@ free days", "\(s.trialDays)"), value: $s.trialDays, in: 0...90) } footer: { Text(tr("For every new venue. Without a trial a new venue stays closed until you start its subscription.")) }
            Section { TextField(tr("Phone or email"), text: $s.contact) } header: { Text(tr("Contact shown to owners")) }
            if let message { Text(message).font(.footnote) }
            Button(tr("Save")) { Task { busy = true; do { try await api.adminSetBilling(s); message = tr("Saved."); await onSaved() } catch { message = goMessage(error) }; busy = false } }.disabled(busy)
        }.navigationTitle(tr("Prices and rules")).navigationBarTitleDisplayMode(.inline)
    }
    private func money(_ t: String, _ v: Binding<Double>) -> some View { LabeledContent(t) { HStack { TextField("0", value: v, format: .number).keyboardType(.decimalPad).multilineTextAlignment(.trailing); Text(s.currency).foregroundStyle(SV.textSecondary) } } }
}
