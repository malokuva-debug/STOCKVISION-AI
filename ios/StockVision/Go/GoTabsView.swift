import SwiftUI

/// The five tabs for a signed-in owner. (The offline, this-device-only mode keeps its own simpler screens in MainTabView.)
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
            case .dashboard: GoDashboardView(store: store, db: workspace.db, refreshToken: sync.dataVersion, openVenue: { venuePath = [$0]; tab = .venues }, openActivities: showActivities, openCamera: { tab = .camera })
            case .activities: GoActivitiesView(store: store, filter: $filter)
            case .camera: GoCameraView(store: store, db: workspace.db, openActivities: showActivities, openSchedule: { showSchedule = true; tab = .settings })
            case .venues: GoVenuesView(store: store, workspace: workspace, path: $venuePath, openWorkspace: onOpenVenue, openActivities: showActivities)
            case .settings: GoSettingsView(store: store, sync: sync, workspace: workspace, products: { AnyView(GoProductsView(db: workspace.db, refreshToken: sync.dataVersion, currency: store.profile?.currency ?? "EUR")) }, email: email, showSchedule: $showSchedule, onSwitchVenue: onSwitchVenue, onSignOut: onSignOut)
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { GoTabBar(tab: $tab, risks: store.summary?.openRisks ?? 0) }
        .overlay(alignment: .top) { if let b = store.banner { bannerView(b).transition(.move(edge: .top).combined(with: .opacity)) } }
        .sheet(item: $bannerActivity) { target in
            NavigationStack {
                ActivityDetailScreen(api: store.api, id: target.id, onChange: { Task { await store.refresh() } })
                    .toolbar { ToolbarItem(placement: .cancellationAction) { Button(tr("Done")) { bannerActivity = nil } } }
            }.preferredColorScheme(.dark)
        }
        .overlay {
            if let s = store.subscription, !s.isOn { SubscriptionClosedView(api: store.api, venue: VenueRef(id: s.id, name: s.venue), onBack: onSwitchVenue, onRecheck: { await store.refresh() }) }
        }
        .preferredColorScheme(.dark)
        .task { await store.run() }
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
            Image(systemName: b.icon).foregroundStyle(b.color).font(.title3)
            VStack(alignment: .leading, spacing: 2) { Text(b.title).font(.subheadline.weight(.semibold)).foregroundStyle(.white); Text(b.text).font(.caption).foregroundStyle(SV.textSecondary) }
            Spacer()
            Button { store.hideBanner() } label: { Image(systemName: "xmark").font(.caption.weight(.bold)).foregroundStyle(SV.textSecondary).padding(8) }.accessibilityLabel(tr("Dismiss"))
        }
        .padding(13).background(SV.raised, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(b.color.opacity(0.5), lineWidth: 1))
        .shadow(color: .black.opacity(0.4), radius: 14, y: 6).padding(.horizontal, 12)
        .contentShape(Rectangle())
        .onTapGesture { if let id = b.activityId { bannerActivity = BannerTarget(id: id) }; store.hideBanner() }
    }
}

/// Camera sits in the middle, raised and filled, so it reads as the main feature.
struct GoTabBar: View {
    @Binding var tab: AppTab
    var risks = 0
    var body: some View {
        HStack(alignment: .bottom, spacing: 0) {
            item(.dashboard, tr("Dashboard"), "square.grid.2x2")
            item(.activities, tr("Activities"), "waveform.path.ecg")
                .overlay(alignment: .top) { if risks > 0 { Circle().fill(SV.warn).frame(width: 8, height: 8).offset(x: 13, y: 0) } }
            Button { tab = .camera } label: {
                VStack(spacing: 4) {
                    Image(systemName: "video.fill").font(.system(size: 20, weight: .semibold)).foregroundStyle(SV.onAccent).frame(width: 54, height: 44)
                        .background(SV.accent, in: RoundedRectangle(cornerRadius: 14, style: .continuous)).shadow(color: SV.accent.opacity(tab == .camera ? 0.6 : 0.3), radius: 9, y: 3)
                    Text(tr("Camera")).font(.system(size: 10, weight: tab == .camera ? .bold : .medium)).foregroundStyle(tab == .camera ? SV.accent : SV.textSecondary).lineLimit(1)
                }.frame(maxWidth: .infinity)
            }.buttonStyle(.plain).padding(.top, -14).accessibilityAddTraits(tab == .camera ? .isSelected : [])
            item(.venues, tr("Venues"), "building.2")
            item(.settings, tr("Settings"), "gearshape")
        }
        .padding(.horizontal, 6).padding(.top, 9).padding(.bottom, 4)
        .background(SV.surface.ignoresSafeArea(edges: .bottom))
        .overlay(alignment: .top) { Rectangle().fill(SV.stroke).frame(height: 1).allowsHitTesting(false) }
    }
    private func item(_ t: AppTab, _ title: String, _ icon: String) -> some View {
        Button { tab = t } label: {
            VStack(spacing: 5) { Image(systemName: icon).font(.system(size: 18, weight: .medium)).frame(height: 21); Text(title).font(.system(size: 10, weight: .medium)).lineLimit(1).minimumScaleFactor(0.7) }
                .foregroundStyle(tab == t ? SV.accent : SV.textSecondary).frame(maxWidth: .infinity).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityAddTraits(tab == t ? .isSelected : [])
    }
}
