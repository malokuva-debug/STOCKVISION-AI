import SwiftUI

struct SubscriptionPayment: Decodable, Identifiable, Equatable {
    let id: Int
    let kind: String                 // month | cameras | gift
    let from: Date, to: Date
    let cameras: Int
    let amount: Double
    let currency: String
    let status: String               // open | paid | waived
    let dueAt: Date
    let closedAt: Date?
}

struct VenueSubscription: Decodable, Identifiable, Equatable {
    let locationId: String
    let venue: String
    let state: String                // none | active | unpaid | disabled | ended
    let until: Date?
    let autoRenew: Bool
    let cameras: Int
    let monthly: Double
    let currency: String
    let openAmount: Double
    let dueAt: Date?
    let payments: [SubscriptionPayment]
    let tenantId: String?            // Super Admin only
    let tenant: String?
    var id: String { locationId }
    var isOn: Bool { state == "active" }
    var color: Color { isOn ? (openAmount > 0 ? SV.warn : SV.ok) : (state == "none" ? SV.textSecondary : SV.danger) }
}

struct OwnerSubscriptions: Decodable, Equatable {
    let contact: String
    let base: Double, camera: Double
    let currency: String
    let venues: [VenueSubscription]
}

struct GatewayOutage: Decodable, Identifiable, Equatable { let id: String; let kind: String; let startedAt: Date; let endedAt: Date }

extension BackendAPI {
    /// nil on a server without migration 0017: nothing is limited there.
    func subscriptions() async throws -> OwnerSubscriptions? {
        do { return try Self.goDecoder.decode(OwnerSubscriptions.self, from: await rpc("my_subscriptions")) } catch BackendError.http(404, _) { return nil }
    }
    func setAutoRenew(venue: String, _ on: Bool) async throws { _ = try await rpc("set_auto_renew", ["p_location": venue, "p_on": on]) }
    func outages(venueId: String) async throws -> [GatewayOutage] {
        try Self.goDecoder.decode([GatewayOutage].self, from: await send(method: "GET", path: "gateway_outages", query: [URLQueryItem(name: "select", value: "id,kind,started_at,ended_at"),
            URLQueryItem(name: "location_id", value: "eq." + venueId), URLQueryItem(name: "order", value: "started_at.desc"), URLQueryItem(name: "limit", value: "20")]))
    }
}

extension GoFormat {
    static func span(_ a: Date, _ b: Date) -> String {
        let time = Date.FormatStyle(date: .omitted, time: .shortened, locale: locale)
        return day(a) + ", " + a.formatted(time) + " – " + b.formatted(time)
    }
    static func day(_ d: Date) -> String { d.formatted(Date.FormatStyle(date: .abbreviated, time: .omitted, locale: locale)) }
}

/// Owner: what every venue pays and until when. Paying is in cash; STOCKVISION GO confirms it.
struct OwnerSubscriptionScreen: View {
    let api: BackendAPI
    var only: String?
    var onChange: () async -> Void = {}
    @State private var data: OwnerSubscriptions?
    @State private var error: String?
    @State private var ending: VenueSubscription?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                if let error { GoErrorBar(message: error) { Task { await load() } } }
                if let data {
                    ForEach(data.venues.filter { only == nil || $0.id == only }) { card($0, data) }
                    VStack(alignment: .leading, spacing: 6) {
                        Label(tr("Paid in cash"), systemImage: "banknote").font(.subheadline.weight(.semibold)).foregroundStyle(.white)
                        Text(tr("%@ a month per venue, everything and 1 camera included. Every further camera %@ a month.", GoFormat.money(data.base, data.currency), GoFormat.money(data.camera, data.currency))).font(.footnote).foregroundStyle(SV.textSecondary)
                        if !data.contact.isEmpty { Text(data.contact).font(.footnote.weight(.semibold)).foregroundStyle(SV.accent).textSelection(.enabled) }
                    }.svCard()
                } else if error == nil { ProgressView().tint(SV.accent).frame(maxWidth: .infinity).padding(60) }
            }.padding(16)
        }
        .refreshable { await load() }
        .svBackdrop().navigationTitle(tr("Subscription")).navigationBarTitleDisplayMode(.inline).toolbarBackground(SV.bg, for: .navigationBar)
        .task { await load() }
        .confirmationDialog(tr("Stop the renewal?"), isPresented: Binding(get: { ending != nil }, set: { if !$0 { ending = nil } }), titleVisibility: .visible, presenting: ending) { s in
            Button(tr("Stop the renewal"), role: .destructive) { set(s, false) }
        } message: { s in Text(tr("%@ works until %@. After that it closes until you start again.", s.venue, s.until.map { GoFormat.day($0) } ?? "—")) }
    }

    private func card(_ s: VenueSubscription, _ d: OwnerSubscriptions) -> some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack { Text(s.venue).font(.headline).foregroundStyle(.white); Spacer(); GoPill(text: SubscriptionText.state(s), color: s.color, dot: true) }
            HStack(alignment: .firstTextBaseline, spacing: 5) { Text(GoFormat.money(s.monthly, s.currency)).font(SV.number(28)).foregroundStyle(.white); Text(tr("a month")).font(.footnote).foregroundStyle(SV.textSecondary); Spacer(); Label("\(s.cameras)", systemImage: "video.fill").font(.subheadline).foregroundStyle(SV.textSecondary) }
            if s.openAmount > 0 { SubscriptionDue(s: s) }
            if s.state == "none" { Text(tr("Contact STOCKVISION GO to start the subscription of this venue.")).font(.footnote).foregroundStyle(SV.textSecondary) }
            else if let until = s.until {
                Rectangle().fill(SV.stroke).frame(height: 1)
                Toggle(isOn: Binding(get: { s.autoRenew }, set: { on in if on { set(s, true) } else { ending = s } })) {
                    VStack(alignment: .leading, spacing: 2) { Text(tr("Renews automatically")).foregroundStyle(.white); Text(until < Date() ? tr("Ended on %@", GoFormat.day(until)) : (s.autoRenew ? tr("Next month starts on %@", GoFormat.day(until)) : tr("Ends on %@", GoFormat.day(until)))).font(.caption).foregroundStyle(SV.textSecondary) }
                }.tint(SV.accent).disabled(s.state == "disabled")
            }
            if !s.payments.isEmpty {
                Rectangle().fill(SV.stroke).frame(height: 1)
                ForEach(s.payments.prefix(6)) { p in
                    HStack { VStack(alignment: .leading, spacing: 2) { Text(SubscriptionText.kind(p)).foregroundStyle(.white); Text(GoFormat.day(p.from) + " – " + GoFormat.day(p.to)).font(.caption).foregroundStyle(SV.textSecondary) }; Spacer()
                        VStack(alignment: .trailing, spacing: 3) { Text(GoFormat.money(p.amount, p.currency)).foregroundStyle(.white); Text(SubscriptionText.payment(p)).font(.caption).foregroundStyle(p.status == "open" ? SV.warn : SV.ok) } }.font(.footnote)
                }
            }
        }.svCard()
    }
    private func set(_ s: VenueSubscription, _ on: Bool) { Task { do { try await api.setAutoRenew(venue: s.id, on); await load(); await onChange() } catch { self.error = goMessage(error) } } }
    private func load() async { do { data = try await api.subscriptions(); error = data == nil ? tr("The server needs the latest STOCKVISION GO database update.") : nil } catch { if !Task.isCancelled { self.error = goMessage(error) } } }
}

enum SubscriptionText {
    static func state(_ s: VenueSubscription) -> String {
        switch s.state { case "active": return s.openAmount > 0 ? tr("To pay") : tr("Active"); case "unpaid": return tr("Payment overdue"); case "disabled": return tr("Switched off"); case "ended": return tr("Ended"); default: return tr("Not started") }
    }
    static func kind(_ p: SubscriptionPayment) -> String { p.kind == "gift" ? tr("Free month") : (p.kind == "cameras" ? tr("More cameras (%d)", p.cameras) : tr("Subscription")) }
    static func payment(_ p: SubscriptionPayment) -> String { p.status == "paid" ? tr("Paid") : (p.status == "waived" ? tr("Free") : tr("Pay by %@", GoFormat.day(p.dueAt))) }
}

struct SubscriptionDue: View {
    let s: VenueSubscription
    var body: some View {
        HStack(spacing: 11) {
            Image(systemName: "banknote").foregroundStyle(SV.warn)
            VStack(alignment: .leading, spacing: 2) {
                Text(tr("%@ to pay in cash", GoFormat.money(s.openAmount, s.currency))).font(.subheadline.weight(.semibold)).foregroundStyle(.white)
                if let due = s.dueAt { Text(due < Date() ? tr("Overdue since %@. The venue opens again when the payment is confirmed.", GoFormat.day(due)) : tr("Until %@, otherwise the venue closes by itself.", GoFormat.day(due))).font(.caption).foregroundStyle(SV.textSecondary) }
            }
            Spacer(minLength: 0)
        }.padding(12).background(SV.warn.opacity(0.12), in: RoundedRectangle(cornerRadius: 13, style: .continuous))
    }
}

/// Instead of the venue while its subscription is not running.
struct SubscriptionClosedView: View {
    let api: BackendAPI
    let venue: VenueRef
    let onBack: () -> Void
    let onRecheck: () async -> Void
    var body: some View {
        NavigationStack {
            OwnerSubscriptionScreen(api: api, only: venue.id, onChange: onRecheck)
                .safeAreaInset(edge: .top) {
                    HStack(spacing: 12) { Image(systemName: "lock.fill").foregroundStyle(SV.warn); Text(tr("This venue is closed until its subscription runs. Your data is kept, the 48-hour rule still applies.")).font(.footnote).foregroundStyle(.white); Spacer(minLength: 0) }
                        .padding(14).background(SV.raised)
                }
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button(tr("Back"), action: onBack) }; ToolbarItem(placement: .confirmationAction) { Button(tr("Check again")) { Task { await onRecheck() } } } }
        }.preferredColorScheme(.dark)
    }
}
