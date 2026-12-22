import SwiftUI

struct GoDashboardView: View {
    @ObservedObject var store: GoStore
    let db: LocalDatabase
    let refreshToken: Int
    let openVenue: (String) -> Void
    let openActivities: (ActivityFilter) -> Void
    let openCamera: () -> Void

    private var greeting: String {
        GoFormat.greeting(store.profile?.displayName ?? "")
    }
    private var here: [ActivityItem] { Array(store.recent.filter { $0.locationId == store.venueId }.prefix(5)) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    HStack(spacing: 8) {
                        SVLogo(size: 26)
                        Text("Gastro").foregroundStyle(.white) + Text(" Smart").foregroundStyle(SV.accent)
                        Spacer()
                    }
                    .font(.subheadline.weight(.bold))
                    if let error = store.error { GoErrorBar(message: error) { Task { await store.refresh() } } }
                    venueCard
                    if let s = store.subscription, s.openAmount > 0 { NavigationLink { OwnerSubscriptionScreen(api: store.api, only: s.id) } label: { SubscriptionDue(s: s) }.buttonStyle(SVPressStyle()) }
                    VStack(alignment: .leading, spacing: 3) {
                        Text(greeting).font(.title2.bold()).foregroundStyle(.white)
                        Text(tr("Here is what is happening at your venue")).font(.footnote).foregroundStyle(SV.textSecondary)
                    }
                    tiles
                    NavigationLink { ReportView(api: store.api, kind: .owner(venues: store.venues.map { VenueRef(id: $0.id, name: $0.name) })) } label: { ReportBanner(title: tr("Sales report"), text: tr("Revenue, products and venues, also as PDF")) }.buttonStyle(SVPressStyle())
                    recentSection
                    HStack(spacing: 10) {
                        NavigationLink { InventoryView(db: db, refreshToken: refreshToken) } label: { shortcut(tr("Inventory"), "shippingbox") }
                        NavigationLink { GoProductsView(db: db, refreshToken: refreshToken, currency: store.profile?.currency ?? store.summary?.currency ?? "EUR") } label: { shortcut(tr("Products"), "square.grid.2x2") }
                    }
                }
                .padding(16)
            }
            .refreshable { await store.refresh() }
            .svBackdrop()
            .toolbar(.hidden, for: .navigationBar)
        }
    }

    private var venueCard: some View {
        Button { openVenue(store.venueId) } label: {
            GoImage(api: store.api, name: "\(store.venueId)/venue.jpg", fallbackIcon: "building.2")
                .frame(height: 170)
                .overlay(LinearGradient(colors: [.black.opacity(0.05), .black.opacity(0.78)], startPoint: .top, endPoint: .bottom))
                .overlay(alignment: .topLeading) {
                    if let v = store.venue { GoPill(text: v.isActive ? tr("Active") : tr("Inactive"), color: v.isActive ? SV.ok : SV.textSecondary, dot: true).background(.black.opacity(0.45), in: Capsule()).padding(12) }
                }
                .overlay(alignment: .bottomLeading) {
                    HStack(alignment: .bottom) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(store.venue?.name ?? " ").font(.title3.bold()).foregroundStyle(.white)
                            if let address = store.venue?.address, !address.isEmpty { Label(address, systemImage: "mappin.and.ellipse").font(.caption).foregroundStyle(.white.opacity(0.85)) }
                        }
                        Spacer()
                        Image(systemName: "chevron.right").font(.footnote.weight(.bold)).foregroundStyle(.white)
                    }
                    .padding(14)
                }
                .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(store.venue?.name ?? tr("Venue"))
    }

    private var tiles: some View {
        let s = store.summary
        let offline = (s?.camerasTotal ?? 0) - (s?.camerasOnline ?? 0)
        return Grid(horizontalSpacing: 12, verticalSpacing: 12) {
            GridRow {
                tile(tr("Sales Today"), s.map { GoFormat.money($0.salesToday, $0.currency) }, "chart.line.uptrend.xyaxis",
                     s.map { s in GoFormat.change(s.salesToday, s.salesYesterday).map { (tr("%@ vs yesterday", $0.text), $0.up ? SV.ok : SV.warn) } ?? (tr("%d sales", s.salesTodayCount), SV.textSecondary) }) {
                    openActivities(ActivityFilter(venueId: store.venueId, classification: .confirmedSale, period: .today))
                }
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
        Button(action: action) {
            VStack(alignment: .leading, spacing: 8) {
                HStack { Text(title).font(.caption).foregroundStyle(SV.textSecondary).lineLimit(1).minimumScaleFactor(0.8); Spacer(minLength: 2); Image(systemName: icon).font(.caption).foregroundStyle(SV.textSecondary) }
                Text(value ?? "—").font(SV.number(24)).foregroundStyle(.white).lineLimit(1).minimumScaleFactor(0.55)
                if let note { GoPill(text: note.0, color: note.1) } else { GoPill(text: " ", color: .clear) }
            }
            .svCard(padding: 13)
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }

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
                        NavigationLink { ActivityDetailScreen(api: store.api, id: item.id, onChange: { Task { await store.refresh() } }) } label: { ActivityRowView(item: item).padding(.vertical, 11) }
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
