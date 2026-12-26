import Charts
import QuickLook
import SwiftUI

struct OwnerReport: Decodable {
    struct Day: Decodable { let day: String; let total: Double; let sales: Int }
    struct Hour: Decodable { let hour: Int; let total: Double; let sales: Int }
    struct Venue: Decodable { let name: String; let total: Double; let sales: Int; let items: Double }
    struct Product: Decodable { var id: String?; let name: String; let items: Double; let total: Double }
    let currency: String
    let total: Double, items: Double, previous: Double
    let sales: Int, unpriced: Int
    let days: [Day], hours: [Hour], venues: [Venue], products: [Product]
}
struct IncomeReport: Decodable {
    struct Month: Decodable { let month: String; let received: Double; let payments: Int }
    struct Tenant: Decodable { let name: String?; let venues: Int; let received: Double, open: Double }
    struct Payment: Decodable, Identifiable { let id: Int; let day: String; let tenant: String?; let venue: String, kind: String; let amount: Double; let status: String }
    let currency: String
    let received: Double, previous: Double, waived: Double, open: Double, overdue: Double, monthly: Double
    let gifts: Int, activeVenues: Int
    let months: [Month], tenants: [Tenant], payments: [Payment]
}

/// First and last day of a report.
struct ReportPeriod: Equatable {
    enum Preset: String, CaseIterable, Identifiable { case today, week, month, last, year, before, own; var id: String { rawValue }
        var title: String { switch self { case .today: tr("Today"); case .week: tr("7 days"); case .month: tr("This month"); case .last: tr("Last month"); case .year: tr("This year"); case .before: tr("Last year"); case .own: tr("Choose dates") } }
    }
    var from: Date, to: Date
    static func of(_ p: Preset, now: Date = Date()) -> ReportPeriod {
        var c = Calendar(identifier: .gregorian); c.timeZone = .current
        let month = c.date(from: c.dateComponents([.year, .month], from: now))!, year = c.date(from: c.dateComponents([.year], from: now))!
        switch p {
        case .today, .own: return ReportPeriod(from: now, to: now)
        case .week: return ReportPeriod(from: c.date(byAdding: .day, value: -6, to: now)!, to: now)
        case .month: return ReportPeriod(from: month, to: now)
        case .last: return ReportPeriod(from: c.date(byAdding: .month, value: -1, to: month)!, to: c.date(byAdding: .day, value: -1, to: month)!)
        case .year: return ReportPeriod(from: year, to: now)
        case .before: return ReportPeriod(from: c.date(byAdding: .year, value: -1, to: year)!, to: c.date(byAdding: .day, value: -1, to: year)!)
        }
    }
    static let format: DateFormatter = { let f = DateFormatter(); f.calendar = Calendar(identifier: .gregorian); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd"; return f }()
    var first: String { Self.format.string(from: from) }
    var final: String { Self.format.string(from: to) }
    var isValid: Bool { first <= final && to.timeIntervalSince(from) <= 366 * 86400 }
}

extension BackendAPI {
    func ownerReport(_ p: ReportPeriod, venue: String?) async throws -> OwnerReport { try Self.goDecoder.decode(OwnerReport.self, from: await rpc("owner_report", ["p_from": p.first, "p_to": p.final, "p_location": venue])) }
    func incomeReport(_ p: ReportPeriod) async throws -> IncomeReport { try Self.goDecoder.decode(IncomeReport.self, from: await rpc("admin_report", ["p_from": p.first, "p_to": p.final, "p_timezone": TimeZone.current.identifier])) }
    /// The finished PDF, as a file that can be looked at, printed and shared.
    func reportPDF(admin: Bool, _ p: ReportPeriod, venue: String?) async throws -> URL {
        var body: [String: Any] = ["kind": admin ? "admin" : "owner", "from": p.first, "to": p.final, "language": currentLanguage, "timezone": TimeZone.current.identifier]
        if let venue { body["location"] = venue }
        let data = try await raw("POST", "/functions/v1/report", body: try JSONSerialization.data(withJSONObject: body))
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("Gastro-Smart-\(p.first)-\(p.final).pdf")
        try data.write(to: file, options: [.atomic, .completeFileProtection])
        return file
    }
}

/// Revenue on the screen and as PDF: an owner's sales, or what Gastro Smart received from its customers.
struct ReportView: View {
    enum Kind { case owner(venues: [VenueRef]), admin }
    let api: BackendAPI
    let kind: Kind
    @State private var preset = ReportPeriod.Preset.month
    @State private var period = ReportPeriod.of(.month)
    @State private var venue: String?
    @State private var sales: OwnerReport?
    @State private var income: IncomeReport?
    @State private var error: String?
    @State private var making = false
    @State private var pdf: URL?

    private var isAdmin: Bool { if case .admin = kind { return true }; return false }
    private var venues: [VenueRef] { if case .owner(let v) = kind { return v }; return [] }
    private var presets: [ReportPeriod.Preset] { isAdmin ? [.month, .last, .year, .before, .own] : [.today, .week, .month, .last, .year, .own] }
    /// With only one venue in the list the report is about that one.
    private var place: String? { venue ?? (venues.count == 1 ? venues[0].id : nil) }
    private struct Question: Equatable { let period: ReportPeriod; let venue: String? }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text(isAdmin ? tr("What customers paid you in cash") : tr("What your venues sold")).font(.footnote).foregroundStyle(SV.textSecondary)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) { ForEach(presets) { p in
                        Button { if p != .own { period = .of(p) }; preset = p } label: { Text(p.title).font(.footnote.weight(.semibold)).foregroundStyle(preset == p ? SV.onAccent : Color.white).padding(.horizontal, 14).padding(.vertical, 9).background(preset == p ? SV.accent : SV.surface, in: Capsule()).overlay(Capsule().stroke(SV.stroke, lineWidth: 1)) }.buttonStyle(.plain).accessibilityAddTraits(preset == p ? .isSelected : [])
                    } }
                }
                if preset == .own {
                    VStack(spacing: 10) { DatePicker(tr("From"), selection: $period.from, in: ...Date(), displayedComponents: .date); DatePicker(tr("To"), selection: $period.to, in: ...Date(), displayedComponents: .date) }.foregroundStyle(.white).tint(SV.accent).svCard(padding: 14)
                }
                if venues.count > 1 {
                    HStack { Text(tr("Venue")).foregroundStyle(.white); Spacer(); Picker(tr("Venue"), selection: $venue) { Text(tr("All venues")).tag(String?.none); ForEach(venues) { Text($0.name).tag(Optional($0.id)) } }.labelsHidden().tint(SV.accent) }.svCard(padding: 10)
                }
                if !period.isValid { Text(tr("Choose up to one year, from an earlier to a later day.")).font(.footnote).foregroundStyle(SV.warn) }
                else if let error { GoErrorBar(message: error) { Task { await load() } } }
                else if let sales { SalesReport(api: api, r: sales) }
                else if let income { Income(r: income) }
                else { ProgressView().tint(SV.accent).frame(maxWidth: .infinity).padding(60) }
            }.padding(16)
        }
        .safeAreaInset(edge: .bottom) {
            Button { export() } label: { HStack(spacing: 9) { if making { ProgressView().tint(SV.onAccent) } else { Image(systemName: "arrow.down.doc.fill") }; Text(tr("Export PDF")) } }
                .buttonStyle(SVPrimaryButtonStyle()).disabled(making || !period.isValid || (sales == nil && income == nil)).padding(.horizontal, 16).padding(.vertical, 6).shadow(color: .black.opacity(0.4), radius: 14, y: 6)
        }
        .svBackdrop().navigationTitle(isAdmin ? tr("Revenue") : tr("Sales report")).navigationBarTitleDisplayMode(.inline).toolbarBackground(SV.bg, for: .navigationBar).toolbar(.visible, for: .navigationBar)
        .refreshable { await load() }
        .task(id: Question(period: period, venue: venue)) { sales = nil; income = nil; await load() }
        .quickLookPreview($pdf)
    }
    private func load() async {
        guard period.isValid else { return }
        do {
            if isAdmin { let r = try await api.incomeReport(period); if !Task.isCancelled { income = r } } else { let r = try await api.ownerReport(period, venue: place); if !Task.isCancelled { sales = r } }
            error = nil
        } catch { if !Task.isCancelled { self.error = goMessage(error) } }
    }
    private func export() {
        Task { making = true; do { pdf = try await api.reportPDF(admin: isAdmin, period, venue: place); error = nil } catch { self.error = goMessage(error) }; making = false }
    }
}

// MARK: - Pieces

private struct Bar: Identifiable { let id: Int; let name: String; let value: Double }
private func shortMonth(_ ym: String) -> String {
    guard let d = ReportPeriod.format.date(from: ym + "-01") else { return ym }
    return d.formatted(Date.FormatStyle(locale: GoFormat.locale).month(.abbreviated))
}
private func shortDay(_ day: String) -> String { let p = day.split(separator: "-"); return p.count == 3 ? "\(Int(p[2]) ?? 0).\(Int(p[1]) ?? 0)." : day }
private func whole(_ v: Double) -> String { v.formatted(.number.precision(.fractionLength(0...2)).locale(GoFormat.locale)) }

private struct BarsCard: View {
    let title: String
    let bars: [Bar]
    var body: some View {
        let top = bars.map(\.value).max() ?? 0
        if top > 0, bars.count > 1 {
            VStack(alignment: .leading, spacing: 14) {
                Text(title).font(.headline).foregroundStyle(.white)
                Chart(bars) { b in
                    BarMark(x: .value(title, b.name), y: .value(tr("Revenue"), b.value)).foregroundStyle(b.value == top ? SV.accent : SV.accent.opacity(0.45)).cornerRadius(4)
                }
                .chartXAxis { AxisMarks(values: bars.filter { $0.id % max(1, (bars.count + 6) / 7) == 0 }.map(\.name)) { _ in AxisValueLabel().foregroundStyle(SV.textSecondary) } }
                .chartYAxis { AxisMarks(values: .automatic(desiredCount: 3)) { _ in AxisGridLine().foregroundStyle(SV.stroke); AxisValueLabel().foregroundStyle(SV.textSecondary) } }
                .frame(height: 190)
            }.svCard()
        }
    }
}
private struct Share: Identifiable { let id: Int; let name: String; let note: String?; let value: Double; let text: String; var product: String? }
private struct SharesCard: View {
    /// Set for products: every line starts with the photo.
    var photos: BackendAPI?
    let title: String
    let all: Double
    let rows: [Share]
    var footer: String?
    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            Text(title).font(.headline).foregroundStyle(.white)
            ForEach(rows) { r in
                VStack(alignment: .leading, spacing: 7) {
                    HStack {
                        if let photos { ProductArt(api: photos, id: r.product, name: r.name).frame(width: 46, height: 46).clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous)).padding(.trailing, 4) }
                        VStack(alignment: .leading, spacing: 2) { Text(r.name).font(.subheadline).foregroundStyle(.white); if let n = r.note { Text(n).font(.caption).foregroundStyle(SV.textSecondary) } }
                        Spacer(minLength: 10); Text(r.text).font(.subheadline.weight(.semibold)).foregroundStyle(.white).lineLimit(1)
                    }
                    GeometryReader { g in ZStack(alignment: .leading) { Capsule().fill(SV.raised); Capsule().fill(SV.accent).frame(width: all > 0 ? max(4, g.size.width * min(1, r.value / all)) : 0) } }.frame(height: 6)
                }.accessibilityElement(children: .combine)
            }
            if let footer { Text(footer).font(.caption).foregroundStyle(SV.textSecondary) }
        }.svCard()
    }
}
/// The big number on top.
private struct HeadCard: View {
    let title: String
    let value: String
    let now: Double
    let before: Double
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.subheadline).foregroundStyle(SV.onAccent.opacity(0.8))
            Text(value).font(SV.number(38)).foregroundStyle(SV.onAccent).lineLimit(1).minimumScaleFactor(0.5)
            if let c = GoFormat.change(now, before) { Label(tr("%@ vs previous period", c.text), systemImage: c.up ? "arrow.up.right" : "arrow.down.right").font(.caption.weight(.semibold)).foregroundStyle(SV.onAccent).padding(.horizontal, 10).padding(.vertical, 5).background(SV.onAccent.opacity(0.14), in: Capsule()) }
        }
        .frame(maxWidth: .infinity, alignment: .leading).padding(20)
        .background(SV.money, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }
}
private struct SmallTile: View {
    let title: String
    let value: String
    var note: String?
    var color = SV.textSecondary
    var body: some View {
        VStack(alignment: .leading, spacing: 6) { Text(title).font(.caption).foregroundStyle(SV.textSecondary).lineLimit(1).minimumScaleFactor(0.7); Text(value).font(SV.number(19)).foregroundStyle(.white).lineLimit(1).minimumScaleFactor(0.5); if let note { Text(note).font(.caption2).foregroundStyle(color).lineLimit(1).minimumScaleFactor(0.7) } }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).svCard(padding: 12)
    }
}

private struct SalesReport: View {
    let api: BackendAPI
    let r: OwnerReport
    private func cash(_ v: Double) -> String { GoFormat.money(v, r.currency) }
    private var bars: [Bar] {
        if r.days.count <= 62 { return r.days.enumerated().map { Bar(id: $0.offset, name: shortDay($0.element.day), value: $0.element.total) } }
        var months: [(String, Double)] = []
        for d in r.days { let m = String(d.day.prefix(7)); if months.last?.0 == m { months[months.count - 1].1 += d.total } else { months.append((m, d.total)) } }
        return months.enumerated().map { Bar(id: $0.offset, name: months.count > 12 ? $0.element.0 : shortMonth($0.element.0), value: $0.element.1) }
    }
    var body: some View {
        if r.sales == 0 { GoEmpty(icon: "chart.bar.xaxis", title: tr("No sales in this period"), text: tr("Sales your cameras confirm appear here.")) } else {
            HeadCard(title: tr("Revenue"), value: cash(r.total), now: r.total, before: r.previous)
            HStack(spacing: 10) { SmallTile(title: tr("Sales"), value: "\(r.sales)"); SmallTile(title: tr("Items sold"), value: whole(r.items)); SmallTile(title: tr("Average sale"), value: cash(r.total / Double(r.sales))) }.fixedSize(horizontal: false, vertical: true)
            if r.unpriced > 0 { Label(tr("%@ sales had no price and count as 0.", "\(r.unpriced)"), systemImage: "exclamationmark.triangle.fill").font(.footnote).foregroundStyle(SV.warn) }
            BarsCard(title: r.days.count > 62 ? tr("Revenue per month") : tr("Revenue per day"), bars: bars)
            if r.venues.count > 1 { SharesCard(title: tr("Venues"), all: r.total, rows: r.venues.enumerated().map { Share(id: $0.offset, name: $0.element.name, note: tr("%@ sales", "\($0.element.sales)"), value: $0.element.total, text: cash($0.element.total)) }) }
            SharesCard(photos: api, title: tr("Products"), all: r.total, rows: r.products.prefix(10).enumerated().map { Share(id: $0.offset, name: $0.element.name, note: tr("%@ sold", whole($0.element.items)), value: $0.element.total, text: cash($0.element.total), product: $0.element.id) }, footer: r.products.count > 10 ? tr("All %@ products are in the PDF.", "\(r.products.count)") : nil)
            BarsCard(title: tr("Time of day"), bars: (0..<24).map { h in Bar(id: h, name: "\(h)h", value: r.hours.first { $0.hour == h }?.total ?? 0) })
        }
    }
}

private struct Income: View {
    let r: IncomeReport
    private func cash(_ v: Double) -> String { GoFormat.money(v, r.currency) }
    private func who(_ n: String?) -> String { n.map { $0.isEmpty ? tr("No name") : $0 } ?? tr("Deleted customer") }
    private func what(_ k: String) -> String { k == "gift" ? tr("Free time") : (k == "cameras" ? tr("More cameras") : tr("Subscription")) }
    var body: some View {
        HeadCard(title: tr("Received"), value: cash(r.received), now: r.received, before: r.previous)
        HStack(spacing: 10) {
            SmallTile(title: tr("To collect"), value: cash(r.open), note: r.overdue > 0 ? tr("%@ overdue", cash(r.overdue)) : nil, color: SV.danger)
            SmallTile(title: tr("Every month"), value: cash(r.monthly), note: tr("%@ active venues", "\(r.activeVenues)"))
            SmallTile(title: tr("Waived"), value: cash(r.waived), note: r.gifts > 0 ? tr("%@ free periods", "\(r.gifts)") : nil)
        }.fixedSize(horizontal: false, vertical: true)
        BarsCard(title: tr("Received per month"), bars: r.months.enumerated().map { Bar(id: $0.offset, name: r.months.count > 12 ? $0.element.month : shortMonth($0.element.month), value: $0.element.received) })
        if !r.tenants.isEmpty { SharesCard(title: tr("Customers"), all: r.received, rows: r.tenants.enumerated().map { Share(id: $0.offset, name: who($0.element.name), note: $0.element.open > 0 ? tr("%@ to collect", cash($0.element.open)) : nil, value: $0.element.received, text: cash($0.element.received)) }) }
        SettingsGroup(title: tr("Payments"), footer: r.payments.count > 12 ? tr("All %@ payments are in the PDF.", "\(r.payments.count)") : nil) {
            if r.payments.isEmpty { Text(tr("No payments in this period.")).font(.footnote).foregroundStyle(SV.textSecondary).padding(16).frame(maxWidth: .infinity, alignment: .leading) }
            ForEach(Array(r.payments.suffix(12).reversed())) { p in
                HStack { VStack(alignment: .leading, spacing: 2) { Text(p.venue).foregroundStyle(.white).lineLimit(1); Text([who(p.tenant), what(p.kind), shortDay(p.day)].joined(separator: " · ")).font(.caption).foregroundStyle(SV.textSecondary).lineLimit(1) }; Spacer(minLength: 8); Text(p.status == "paid" ? cash(p.amount) : tr("Free")).font(.subheadline.weight(.semibold)).foregroundStyle(p.status == "paid" ? SV.ok : SV.textSecondary) }.padding(14)
                SettingsDivider()
            }
        }
    }
}

/// The way into the report, on the dashboard and in Billing.
struct ReportBanner: View {
    let title: String
    let text: String
    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: "chart.bar.fill").font(.system(size: 18, weight: .semibold)).foregroundStyle(SV.onAccent).frame(width: 44, height: 44).background(SV.gold, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            VStack(alignment: .leading, spacing: 3) { Text(title).font(.body.weight(.semibold)).foregroundStyle(.white); Text(text).font(.caption).foregroundStyle(SV.textSecondary).multilineTextAlignment(.leading) }
            Spacer(minLength: 4); Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(SV.textSecondary)
        }
        .padding(14).background(LinearGradient(colors: [SV.accent.opacity(0.28), SV.surface], startPoint: .leading, endPoint: .trailing), in: RoundedRectangle(cornerRadius: 13, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 13, style: .continuous).stroke(SV.accent.opacity(0.4), lineWidth: 1)).contentShape(Rectangle())
    }
}
