import SwiftUI

struct EmployeeProduct: Decodable, Identifiable {
    struct Price: Decodable { let sellingPrice: Double? }
    let id: String
    let name: String
    let locationProducts: [Price]
}

@MainActor
final class EmployeeStore: ObservableObject {
    let session: WorkerSession
    let api: BackendAPI
    @Published private(set) var venueName: String
    @Published private(set) var address: String?
    @Published private(set) var recent: [ActivityItem] = []
    @Published private(set) var cameras: [VenueCamera] = []
    @Published private(set) var products: [EmployeeProduct] = []
    @Published private(set) var loaded = false
    @Published private(set) var error: String?
    @Published private(set) var version = 0
    /// The owner removed this person, changed the permissions, or the sign-in ran out.
    @Published private(set) var ended = false

    init(session: WorkerSession) {
        self.session = session; venueName = session.locationName
        api = BackendAPI(auth: .shared, employeeToken: session.accessToken)
    }

    func run() async { while !Task.isCancelled { await refresh(); try? await Task.sleep(nanoseconds: 30_000_000_000) } }

    func refresh() async {
        struct Venue: Decodable { let name: String; let address: String? }
        if session.isExpired { ended = true; return }
        do {
            let data = try await api.send(method: "GET", path: "locations", query: [URLQueryItem(name: "select", value: "name,address"), URLQueryItem(name: "id", value: "eq." + session.locationId)])
            guard let venue = try BackendAPI.goDecoder.decode([Venue].self, from: data).first else { ended = true; return }
            venueName = venue.name; address = venue.address
            if session.allows("activities.view") { let r = try await api.activities(ActivityFilter(), limit: 30); if r != recent { recent = r; version += 1 } }
            if session.allows("camera.view") { cameras = try await api.cameras(venueId: session.locationId).filter { $0.kind != "phone" } }
            if session.allows("inventory.view") {
                let p = try await api.send(method: "GET", path: "products", query: [URLQueryItem(name: "select", value: "id,name,location_products(selling_price)"), URLQueryItem(name: "is_active", value: "eq.true"), URLQueryItem(name: "order", value: "name.asc")])
                products = try BackendAPI.goDecoder.decode([EmployeeProduct].self, from: p)
            }
            loaded = true; error = nil
        } catch { if !Task.isCancelled, (error as? URLError)?.code != .cancelled { if case BackendError.http(401, _) = error { ended = true } else { self.error = goMessage(error) } } }
    }
}

/// The employee's app: only the venue they were invited to, only what the owner allowed.
struct EmployeeShellView: View {
    enum Tab: Hashable { case home, activities, cameras, products, account }
    @StateObject private var store: EmployeeStore
    @EnvironmentObject private var language: LanguageStore
    @State private var tab: Tab
    @State private var filter: ActivityClass?
    let onSignOut: () -> Void

    init(session: WorkerSession, initialTab: Tab = .home, onSignOut: @escaping () -> Void) {
        _store = StateObject(wrappedValue: EmployeeStore(session: session)); _tab = State(initialValue: initialTab); self.onSignOut = onSignOut
    }
    private func can(_ p: String) -> Bool { store.session.allows(p) }
    private var tabs: [(Tab, String, String)] {
        [(.home, tr("Home"), "house.fill")] + (can("activities.view") ? [(.activities, tr("Activities"), "waveform.path.ecg")] : [])
            + (can("camera.view") ? [(.cameras, tr("Camera"), "video.fill")] : []) + (can("inventory.view") ? [(.products, tr("Products"), "cup.and.saucer.fill")] : []) + [(.account, tr("Account"), "person.fill")]
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if let error = store.error { GoErrorBar(message: error) { Task { await store.refresh() } } }
                    switch tab {
                    case .home: home
                    case .activities: activities
                    case .cameras: cameras
                    case .products: products
                    case .account: account
                    }
                    if !store.loaded && store.error == nil { ProgressView().tint(SV.accent).frame(maxWidth: .infinity).padding(40) }
                }.padding(16)
            }
            .refreshable { await store.refresh() }
            .svBackdrop().toolbar(.hidden, for: .navigationBar)
            .safeAreaInset(edge: .bottom, spacing: 0) { bar }
        }
        .preferredColorScheme(.dark)
        .task { await store.run() }
        .alert(tr("Your sign-in has ended"), isPresented: Binding(get: { store.ended }, set: { _ in })) { Button(tr("Sign in again"), action: onSignOut) } message: { Text(tr("Sign in again with your PIN. If that does not work, ask the owner of the venue.")) }
    }

    private var bar: some View {
        HStack(spacing: 0) {
            ForEach(tabs, id: \.0) { t, title, icon in
                Button { tab = t } label: {
                    VStack(spacing: 5) { Image(systemName: icon).font(.system(size: 18, weight: .medium)).frame(height: 21); Text(title).font(.system(size: 10, weight: .medium)).lineLimit(1).minimumScaleFactor(0.7) }
                        .foregroundStyle(tab == t ? SV.accent : SV.textSecondary).frame(maxWidth: .infinity).contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityAddTraits(tab == t ? .isSelected : [])
            }
        }
        .padding(.top, 9).padding(.bottom, 4).padding(.horizontal, 6).background(SV.surface.ignoresSafeArea(edges: .bottom)).overlay(alignment: .top) { Rectangle().fill(SV.stroke).frame(height: 1).allowsHitTesting(false) }
    }

    @ViewBuilder private var home: some View {
        GoImage(api: store.api, name: "\(store.session.locationId)/venue.jpg", fallbackIcon: "building.2").frame(height: 160)
            .overlay(LinearGradient(colors: [.black.opacity(0.05), .black.opacity(0.8)], startPoint: .top, endPoint: .bottom))
            .overlay(alignment: .bottomLeading) { VStack(alignment: .leading, spacing: 3) { Text(store.venueName).font(.title3.bold()).foregroundStyle(.white); if let a = store.address, !a.isEmpty { Text(a).font(.footnote).foregroundStyle(.white.opacity(0.85)) } }.padding(14) }
            .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        VStack(alignment: .leading, spacing: 4) { Text(GoFormat.greeting(store.session.employeeName ?? "")).font(.title2.bold()).foregroundStyle(.white); GoPill(text: tr("Employee"), color: SV.accent) }
        if can("activities.view") {
            let open = store.recent.filter { $0.classification != .confirmedSale && $0.status != .resolved }
            HStack { Text(tr("To review")).font(.headline).foregroundStyle(.white); Spacer(); if !store.recent.isEmpty { Button(tr("View All")) { tab = .activities }.font(.footnote.weight(.semibold)).tint(SV.accent) } }
            if store.loaded && open.isEmpty { GoEmpty(icon: "checkmark.shield", title: tr("All clear"), text: tr("Nothing needs your attention right now.")) }
            ForEach(open.prefix(5)) { row($0) }
        } else if store.loaded { GoEmpty(icon: "person.badge.key", title: tr("You are signed in"), text: tr("The owner decides what you can see here.")) }
    }

    @ViewBuilder private var activities: some View {
        GoHeader(title: tr("Activities"), subtitle: tr("Last 48 hours"))
        HStack(spacing: 8) {
            ForEach(ActivityClass.allCases) { c in
                let on = filter == c
                Button { filter = on ? nil : c } label: {
                    Text(c == .confirmedSale ? tr("Sales") : c.label).font(.caption.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.7).foregroundStyle(on ? Color.black : c.color)
                        .padding(.horizontal, 8).padding(.vertical, 8).frame(maxWidth: .infinity).background(on ? c.color : c.color.opacity(0.14), in: Capsule())
                }.buttonStyle(.plain)
            }
        }
        let list = store.recent.filter { filter == nil || $0.classification == filter }
        if store.loaded && list.isEmpty { GoEmpty(icon: "waveform.path.ecg", title: tr("No activities in the last 48 hours"), text: tr("Sales and events your cameras detect will appear here.")) }
        ForEach(list) { row($0) }
    }

    private func row(_ item: ActivityItem) -> some View {
        NavigationLink { ActivityDetailScreen(api: store.api, id: item.id, onChange: { Task { await store.refresh() } }, can: { store.session.allows($0) }) } label: { ActivityRowView(item: item).svCard(padding: 13) }.buttonStyle(SVPressStyle())
    }

    @ViewBuilder private var cameras: some View {
        GoHeader(title: tr("Camera"), subtitle: store.venueName)
        if store.loaded && store.cameras.isEmpty { GoEmpty(icon: "video.slash", title: tr("No cameras yet"), text: tr("Cameras of this venue appear here once they are connected.")) }
        ForEach(store.cameras) { c in
            HStack(spacing: 12) {
                Circle().fill(c.stateColor).frame(width: 9, height: 9)
                VStack(alignment: .leading, spacing: 3) { Text(c.name).font(.subheadline.weight(.semibold)).foregroundStyle(.white); Text(c.lastSeenAt.map { tr("Last picture") + " " + GoFormat.ago($0) } ?? tr("Never")).font(.caption).foregroundStyle(SV.textSecondary) }
                Spacer()
                GoPill(text: c.stateLabel, color: c.stateColor)
            }.svCard(padding: 14)
        }
    }

    @ViewBuilder private var products: some View {
        GoHeader(title: tr("Products"), subtitle: tr("%d products", store.products.count))
        if store.loaded && store.products.isEmpty { GoEmpty(icon: "cup.and.saucer", title: tr("No products yet"), text: tr("The owner adds the products of this venue.")) }
        ForEach(store.products) { p in
            HStack { Text(p.name).font(.body.weight(.medium)).foregroundStyle(.white); Spacer(); if let price = p.locationProducts.compactMap({ $0.sellingPrice }).first { Text(price.formatted(.number.precision(.fractionLength(2)).locale(GoFormat.locale))).font(SV.number(16)).foregroundStyle(.white) } }.svCard(padding: 14)
        }
    }

    @ViewBuilder private var account: some View {
        HStack(spacing: 15) {
            Text(String((store.session.employeeName ?? "?").prefix(1)).uppercased()).font(.title2.bold()).foregroundStyle(SV.accent).frame(width: 62, height: 62).background(SV.accent.opacity(0.15), in: Circle())
            VStack(alignment: .leading, spacing: 4) { Text(store.session.employeeName ?? tr("Employee")).font(.title3.weight(.semibold)).foregroundStyle(.white); Text(store.venueName).font(.footnote).foregroundStyle(SV.textSecondary) }
            Spacer()
        }.svCard()
        SettingsGroup(title: tr("What you can do")) {
            let mine = WorkerPermission.all.filter { can($0) }
            ForEach(mine, id: \.self) { p in
                SettingsRow(icon: "checkmark", color: SV.ok, title: WorkerPermission.label(p), chevron: false)
                if p != mine.last { SettingsDivider() }
            }
        }
        SettingsGroup(title: tr("General"), footer: tr("Signed in until %@", store.session.expiresAt.formatted(date: .omitted, time: .shortened))) {
            NavigationLink { LanguagePickerView(store: language, isFirstLaunch: false, onDone: nil).navigationBarTitleDisplayMode(.inline) } label: { SettingsRow(icon: "globe", color: .teal, title: tr("Language"), value: AppLanguage.all.first { $0.code == language.effective }?.nativeName) }
            SettingsDivider()
            Button(action: onSignOut) { SettingsRow(icon: "rectangle.portrait.and.arrow.right", color: SV.danger, title: tr("Sign out"), titleColor: SV.danger, chevron: false) }
        }.buttonStyle(.plain)
    }
}
