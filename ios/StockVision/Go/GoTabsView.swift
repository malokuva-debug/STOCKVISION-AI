import SwiftUI

/// The five tabs for a signed-in owner.
struct GoTabsView: View {
    let workspace: Workspace
    let email: String?
    let onOpenVenue: (String, String) -> Void
    let onSwitchVenue: () -> Void
    let onSignOut: () -> Void
    @ObservedObject private var sync: SyncEngine
    @StateObject private var store: GoStore
    @State private var tab: AppTab
    @State private var filter = ActivityFilter()
    @State private var venuePath: [String] = []
    @State private var showSchedule = false
    @State private var bannerActivity: BannerTarget?
    @Environment(\.scenePhase) private var phase
    private let asksForNotifications: Bool
    private struct BannerTarget: Identifiable { let id: String }

    init(workspace: Workspace, api: BackendAPI, venueId: String, email: String?, initialTab: AppTab = .dashboard, asksForNotifications: Bool = true, onOpenVenue: @escaping (String, String) -> Void,
         onSwitchVenue: @escaping () -> Void, onSignOut: @escaping () -> Void) {
        self.asksForNotifications = asksForNotifications
        self.workspace = workspace; self.email = email; self.onOpenVenue = onOpenVenue; self.onSwitchVenue = onSwitchVenue; self.onSignOut = onSignOut
        _sync = ObservedObject(wrappedValue: workspace.sync)
        _tab = State(initialValue: initialTab)
        _store = StateObject(wrappedValue: GoStore(api: api, venueId: venueId))
    }

    var body: some View {
        ZStack {
            SV.bg.ignoresSafeArea()
            switch tab {
            case .dashboard: GoDashboardView(store: store, db: workspace.db, refreshToken: sync.dataVersion, onSwitchVenue: onSwitchVenue, openActivities: showActivities, openCamera: { tab = .camera })
            case .activities: GoActivitiesView(store: store, filter: $filter, onBack: { tab = .dashboard })
            case .camera: GoCameraView(store: store, db: workspace.db, openActivities: showActivities, openSchedule: { showSchedule = true; tab = .settings })
            case .products: NavigationStack { GoProductsView(db: workspace.db, api: store.api, venueId: store.venueId, refreshToken: sync.dataVersion, currency: store.profile?.currency ?? store.summary?.currency ?? "EUR").toolbar(.hidden, for: .navigationBar) }
            case .venues: GoVenuesView(store: store, workspace: workspace, path: $venuePath, openWorkspace: onOpenVenue, openActivities: showActivities, onSignOut: onSignOut)
            case .settings: GoSettingsView(store: store, sync: sync, workspace: workspace, email: email, showSchedule: $showSchedule, onSwitchVenue: onSwitchVenue, onSignOut: onSignOut)
            }
        }
        .bottomBar([BarTab(id: .dashboard, title: tr("Dashboard"), icon: "house.fill", badge: (store.summary?.openRisks ?? 0) > 0), BarTab(id: .camera, title: tr("Camera"), icon: "video.fill"),
                      BarTab(id: .products, title: tr("Products"), icon: "shippingbox.fill"), BarTab(id: .venues, title: tr("Venue"), icon: "building.2.fill"), BarTab(id: .settings, title: tr("More"), icon: "line.3.horizontal")],
                     selection: Binding(get: { tab == .activities ? .dashboard : tab }, set: { tab = $0 }), onReselect: { if $0 == .dashboard { tab = .dashboard }; if $0 == .venues { venuePath = [] } })
        .overlay(alignment: .top) { if let b = store.banner { bannerView(b).transition(.move(edge: .top).combined(with: .opacity)) } }
        .sheet(item: $bannerActivity) { target in
            NavigationStack {
                ActivityDetailScreen(api: store.api, id: target.id, onChange: { Task { await store.refresh() } })
                    .toolbar { ToolbarItem(placement: .cancellationAction) { Button(tr("Done")) { bannerActivity = nil } } }
            }.modalRoot()
        }
        .overlay {
            if let s = store.subscription, !s.isOn { SubscriptionClosedView(api: store.api, venue: VenueRef(id: s.id, name: s.venue), onBack: onSwitchVenue, onRecheck: { await store.refresh() }) }
        }
        .modalRoot()
        .task { await store.run() }
        .task { await GoNotifier.tellLanguage(store.api) }          // the screen is built anew after every change of the language
        .task {
            guard asksForNotifications else { return }
            try? await Task.sleep(nanoseconds: 1_500_000_000)       // let the venue appear first
            if !Task.isCancelled, store.prefs.enabled { await GoNotifier.shared.ask() }
        }
        .onReceive(GoNotifier.shared.$openActivityId) { id in
            guard let id else { return }
            bannerActivity = BannerTarget(id: id)
            Task { GoNotifier.shared.openActivityId = nil }
        }
        .onChange(of: sync.remoteTick) { _, _ in Task { await store.refresh() } }
        .onChange(of: phase) { _, p in if p == .active { Task { await store.refresh(); await GoNotifier.shared.refreshStatus() } } else if p == .background { GoNotifier.shared.scheduleCheck() } }
    }

    private func showActivities(_ f: ActivityFilter) { filter = f; tab = .activities }

    private func bannerView(_ b: GoBanner) -> some View {
        HStack(spacing: 12) {
            Image(systemName: b.icon).font(.system(size: 16, weight: .semibold)).foregroundStyle(b.color).frame(width: 38, height: 38).background(b.color.opacity(0.16), in: Circle())
            VStack(alignment: .leading, spacing: 2) { Text(b.title).font(.subheadline.weight(.semibold)).foregroundStyle(.white); Text(b.text).font(.caption).foregroundStyle(.white.opacity(0.7)).lineLimit(2) }
            Spacer()
            Button { store.hideBanner() } label: { Image(systemName: "xmark").font(.caption.weight(.bold)).foregroundStyle(.white.opacity(0.6)).padding(8) }.accessibilityLabel(tr("Dismiss"))
        }
        .padding(12).background { RoundedRectangle(cornerRadius: 24, style: .continuous).fill(.regularMaterial).shadow(color: .black.opacity(0.35), radius: 18, y: 8) }
        .padding(.horizontal, 12)
        .contentShape(Rectangle())
        .onTapGesture { if let id = b.activityId { bannerActivity = BannerTarget(id: id) }; store.hideBanner() }
    }
}
