import Charts
import SwiftUI

struct GoDashboardView: View {
    @ObservedObject var store: GoStore
    let db: LocalDatabase
    let refreshToken: Int
    let onSwitchVenue: () -> Void
    let openActivities: (ActivityFilter) -> Void
    let openCamera: () -> Void
    @State private var week: [OwnerReport.Day] = []
    @State private var month: Double?

    private var greeting: String {
        GoFormat.greeting(store.profile?.displayName ?? "")
    }
    private var here: [ActivityItem] { Array(store.recent.filter { $0.locationId == store.venueId }.prefix(5)) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    HStack(alignment: .center) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(tr("Dashboard")).font(.title.bold()).foregroundStyle(.white)
                            Text(greeting).font(.footnote).foregroundStyle(SV.textSecondary)
                        }
                        Spacer()
                        bell
                    }
                    if let error = store.error { GoErrorBar(message: error) { Task { await store.refresh() } } }
                    venueBar
                    if let s = store.subscription, s.openAmount > 0 { NavigationLink { OwnerSubscriptionScreen(api: store.api, only: s.id) } label: { SubscriptionDue(s: s) }.buttonStyle(SVPressStyle()) }
                    today
                    tiles
                    if !week.isEmpty { TrendCard(days: week, currency: store.summary?.currency ?? "EUR") }
                    NavigationLink { report } label: { ReportBanner(title: tr("Sales report"), text: tr("Revenue, products and venues, also as PDF")) }.buttonStyle(SVPressStyle())
                    recentSection
                    NavigationLink { InventoryView(db: db, refreshToken: refreshToken, api: store.api) } label: { shortcut(tr("Inventory"), "shippingbox") }
                }
                .padding(16)
            }
            .refreshable { await store.refresh(); await loadSales() }
            .svBackdrop()
            .toolbar(.hidden, for: .navigationBar)
            .task(id: store.activityVersion) { await loadSales() }
        }
    }

    /// Sales of this month and the last 7 days. Without the reports of migration 0025 both simply stay away.
    private func loadSales() async {
        var c = Calendar(identifier: .gregorian); c.timeZone = .current
        let now = Date()
        guard let first = c.date(from: c.dateComponents([.year, .month], from: now)), let six = c.date(byAdding: .day, value: -6, to: now) else { return }
        let start = ReportPeriod.format.string(from: first), weekStart = ReportPeriod.format.string(from: six)
        guard let r = try? await store.api.ownerReport(ReportPeriod(from: min(first, six), to: now), venue: store.venueId), !Task.isCancelled else { return }
        month = r.days.filter { $0.day >= start }.reduce(0) { $0 + $1.total }
        week = r.days.filter { $0.day >= weekStart }
    }

    private var bell: some View {
        let open = store.summary?.openRisks ?? 0
        return Button { openActivities(ActivityFilter(venueId: store.venueId, status: .unresolved)) } label: {
            Image(systemName: "bell.fill").font(.system(size: 17, weight: .semibold)).foregroundStyle(.white).frame(width: 42, height: 42).background(SV.raised, in: Circle())
                .overlay(alignment: .topTrailing) { if open > 0 { Text(open > 99 ? "99+" : "\(open)").font(.system(size: 11, weight: .bold)).foregroundStyle(.white).padding(.horizontal, 5).frame(minWidth: 19, minHeight: 19).background(SV.danger, in: Capsule()).offset(x: 4, y: -4) } }
        }.buttonStyle(SVPressStyle()).accessibilityLabel("\(tr("Risk Activities")): \(open)")
    }

    private var venueBar: some View {
        Button(action: onSwitchVenue) {
            HStack(spacing: 12) {
                GoImage(api: store.api, name: "\(store.venueId)/venue.jpg", fallbackIcon: "building.2").frame(width: 38, height: 38).clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                Text(store.venue?.name ?? " ").font(.body.weight(.semibold)).foregroundStyle(.white).lineLimit(1)
                Spacer()
                Image(systemName: "chevron.down").font(.footnote.weight(.bold)).foregroundStyle(SV.textSecondary)
            }.padding(9).padding(.trailing, 6).background(SV.raised, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }.buttonStyle(SVPressStyle()).accessibilityLabel("\(tr("Switch venue")): \(store.venue?.name ?? "")")
    }

    /// The golden card: what came in today.
    private var today: some View {
        let s = store.summary, change = s.flatMap { GoFormat.change($0.salesToday, $0.salesYesterday) }
        return Button { openActivities(ActivityFilter(venueId: store.venueId, classification: .confirmedSale, period: .today)) } label: {
            HStack(alignment: .bottom) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(tr("Sales Today")).font(.subheadline.weight(.medium))
                    Text(s.map { GoFormat.money($0.salesToday, $0.currency) } ?? "—").font(SV.number(36)).lineLimit(1).minimumScaleFactor(0.5)
                    if let change { Label(tr("%@ vs yesterday", change.text), systemImage: change.up ? "arrow.up" : "arrow.down").font(.footnote.weight(.semibold)) }
                    else { Text(s.map { tr("%d sales", $0.salesTodayCount) } ?? " ").font(.footnote.weight(.semibold)) }
                }
                Spacer(minLength: 12)
                HStack(alignment: .bottom, spacing: 5) { ForEach([20, 33, 52], id: \.self) { h in RoundedRectangle(cornerRadius: 4, style: .continuous).fill(SV.onAccent.opacity(0.3)).frame(width: 15, height: CGFloat(h)) } }.padding(.bottom, 4).accessibilityHidden(true)
            }
            .foregroundStyle(SV.onAccent).padding(18).frame(maxWidth: .infinity).background(SV.money, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        }.buttonStyle(SVPressStyle()).accessibilityElement(children: .combine).accessibilityAddTraits(.isButton)
    }

    private var tiles: some View {
        let s = store.summary
        let offline = (s?.camerasTotal ?? 0) - (s?.camerasOnline ?? 0)
        return Grid(horizontalSpacing: 12, verticalSpacing: 12) {
            GridRow {
                NavigationLink { report } label: { tileBody(tr("Month total"), month.map { GoFormat.money($0, s?.currency ?? "EUR") }, "calendar", (tr("Sales report"), SV.accent)) }.buttonStyle(.plain)
                tile(tr("Cameras Active"), s.map { "\($0.camerasOnline) / \($0.camerasTotal)" }, "video",
                     s.map { s in s.camerasTotal == 0 ? (tr("No cameras yet"), SV.textSecondary) : (offline > 0 ? (tr("%d offline", offline), SV.warn) : (tr("All online"), SV.ok)) }, action: openCamera)
            }
            GridRow {
                tile(tr("48 Hours Sales"), s.map { GoFormat.money($0.sales48h, $0.currency) }, "clock.arrow.circlepath",
                     s.map { s in GoFormat.change(s.sales48h, s.salesPrevious48h).map { (tr("%@ vs previous 48h", $0.text), $0.up ? SV.ok : SV.warn) } ?? (tr("%d sales", s.sales48hCount), SV.textSecondary) }) {
                    openActivities(ActivityFilter(venueId: store.venueId, classification: .confirmedSale))
                }
                tile(tr("Risk Activities"), s.map { "\($0.openRisks)" }, "shield.lefthalf.filled",
                     s.map { $0.openRisks > 0 ? (tr("Needs attention"), SV.warn) : (tr("All clear"), SV.ok) }) {
                    openActivities(ActivityFilter(venueId: store.venueId, status: .unresolved))
                }
            }
        }
    }

    private func tile(_ title: String, _ value: String?, _ icon: String, _ note: (String, Color)?, action: @escaping () -> Void) -> some View {
        Button(action: action) { tileBody(title, value, icon, note) }.buttonStyle(.plain).accessibilityElement(children: .combine).accessibilityAddTraits(.isButton)
    }
    private func tileBody(_ title: String, _ value: String?, _ icon: String, _ note: (String, Color)?) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack { Text(title).font(.caption).foregroundStyle(SV.textSecondary).lineLimit(1).minimumScaleFactor(0.8); Spacer(minLength: 2); Image(systemName: icon).font(.caption).foregroundStyle(SV.textSecondary) }
            Text(value ?? "—").font(SV.number(24)).foregroundStyle(.white).lineLimit(1).minimumScaleFactor(0.55)
            if let note { GoPill(text: note.0, color: note.1) } else { GoPill(text: " ", color: .clear) }
        }.svCard(padding: 13)
    }
    private var report: some View { ReportView(api: store.api, kind: .owner(venues: store.venues.map { VenueRef(id: $0.id, name: $0.name) })) }

    private var recentSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(tr("Recent Activities")).font(.headline).foregroundStyle(.white)
                Spacer()
                Button(tr("View All")) { openActivities(ActivityFilter(venueId: store.venueId)) }.font(.footnote.weight(.semibold)).tint(SV.accent)
            }
            if here.isEmpty {
                if store.loaded { GoEmpty(icon: "waveform.path.ecg", title: tr("No activities in the last 48 hours"), text: tr("Sales and events your cameras detect will appear here.")) }
                else if store.error == nil { ProgressView().frame(maxWidth: .infinity).padding() }
            } else {
                VStack(spacing: 0) {
                    ForEach(here) { item in
                        NavigationLink { ActivityDetailScreen(api: store.api, id: item.id, onChange: { Task { await store.refresh() } }) } label: { ActivityRowView(item: item, api: store.api).padding(.vertical, 11) }
                            .buttonStyle(.plain)
                        if item.id != here.last?.id { Divider().overlay(SV.stroke) }
                    }
                }
                .padding(.horizontal, 13).background(SV.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            }
        }
    }

    private func shortcut(_ title: String, _ icon: String) -> some View {
        Label(title, systemImage: icon).font(.subheadline.weight(.semibold)).foregroundStyle(.white)
            .frame(maxWidth: .infinity).padding(.vertical, 13).background(SV.raised, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

/// The last 7 days as a golden line.
private struct TrendCard: View {
    let days: [OwnerReport.Day]
    let currency: String
    private func name(_ day: String) -> String { ReportPeriod.format.date(from: day).map { $0.formatted(Date.FormatStyle(locale: GoFormat.locale).weekday(.abbreviated)) } ?? day }
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(tr("Last 7 days")).font(.headline).foregroundStyle(.white)
            if days.contains(where: { $0.total > 0 }) {
                Chart(days, id: \.day) { d in
                    AreaMark(x: .value("day", d.day), y: .value("total", d.total)).foregroundStyle(LinearGradient(colors: [SV.accent.opacity(0.30), SV.accent.opacity(0)], startPoint: .top, endPoint: .bottom))
                    LineMark(x: .value("day", d.day), y: .value("total", d.total)).foregroundStyle(SV.accent).lineStyle(StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
                    PointMark(x: .value("day", d.day), y: .value("total", d.total)).foregroundStyle(SV.accent).symbolSize(42)
                }
                .chartXAxis { AxisMarks(values: days.map(\.day)) { v in AxisValueLabel { if let d = v.as(String.self) { Text(name(d)).font(.caption2).foregroundStyle(SV.textSecondary) } } } }
                .chartYAxis { AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) { v in
                    AxisGridLine(stroke: StrokeStyle(lineWidth: 0.7, dash: [3, 4])).foregroundStyle(.white.opacity(0.10))
                    AxisValueLabel { if let x = v.as(Double.self) { Text(GoFormat.short(x, currency)).font(.caption2).foregroundStyle(SV.textSecondary) } }
                } }
                .frame(height: 170)
            } else { Text(tr("No sales in this period")).font(.footnote).foregroundStyle(SV.textSecondary) }
        }.svCard()
    }
}
