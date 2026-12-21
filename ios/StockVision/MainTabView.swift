import SwiftUI

enum AppTab: Hashable { case dashboard, activities, camera, venues, settings }

struct MainTabView: View {
    let workspace: Workspace
    let userEmail: String?
    let onSwitchVenue: () -> Void
    let onSignOut: () -> Void
    @ObservedObject private var sync: SyncEngine
    @State private var selection: AppTab = .dashboard

    init(workspace: Workspace, userEmail: String?, onSwitchVenue: @escaping () -> Void, onSignOut: @escaping () -> Void) {
        self.workspace = workspace
        self.userEmail = userEmail
        self.onSwitchVenue = onSwitchVenue
        self.onSignOut = onSignOut
        _sync = ObservedObject(wrappedValue: workspace.sync)
    }

    var body: some View {
        ZStack {
            SV.bg.ignoresSafeArea()
            Group {
                switch selection {
                case .dashboard:
                    DashboardView(db: workspace.db, venueName: workspace.venueName,
                                  refreshToken: sync.dataVersion, openTab: { selection = $0 })
                case .activities:
                    ActivityView(db: workspace.db, refreshToken: sync.dataVersion)
                case .camera:
                    CameraHubView(db: workspace.db, venueName: workspace.venueName, api: workspace.api, locationId: workspace.venueId)
                case .venues:
                    VenuesHubView(workspace: workspace, sync: sync, onSwitchVenue: onSwitchVenue)
                case .settings:
                    SettingsView(workspace: workspace, sync: sync, userEmail: userEmail,
                                 onSwitchVenue: onSwitchVenue, onSignOut: onSignOut)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { bottomBar }
        .preferredColorScheme(.dark)
    }

    private var bottomBar: some View {
        HStack(spacing: 0) {
            tabButton(.dashboard, title: "Dashboard", icon: "square.grid.2x2")
            tabButton(.activities, title: "Activities", icon: "list.bullet.rectangle")
            Button { selection = .camera } label: {
                Image(systemName: "viewfinder")
                    .font(.system(size: 21, weight: .semibold))
                    .foregroundStyle(Color.white)
                    .frame(width: 52, height: 42)
                    .background(LinearGradient(colors: [Color(red: 0.22, green: 0.56, blue: 0.98), Color(red: 0.12, green: 0.39, blue: 0.82)], startPoint: .topLeading, endPoint: .bottomTrailing),
                                in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .shadow(color: .blue.opacity(0.28), radius: 9, y: 3)
            }
            .frame(maxWidth: .infinity)
            .accessibilityLabel("Camera")
            tabButton(.venues, title: "Venues", icon: "building.2")
            tabButton(.settings, title: "Settings", icon: "gearshape")
        }
        .padding(.horizontal, 8)
        .padding(.top, 9)
        .padding(.bottom, 5)
        .background(.ultraThinMaterial)
        .overlay(alignment: .top) { Rectangle().fill(SV.stroke).frame(height: 1) }
    }

    private func tabButton(_ tab: AppTab, title: String, icon: String) -> some View {
        Button { selection = tab } label: {
            VStack(spacing: 4) {
                Image(systemName: icon).font(.system(size: 17, weight: .medium))
                Text(title).font(.system(size: 9, weight: .medium))
            }
            .foregroundStyle(selection == tab ? SV.accent : SV.textSecondary)
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Dashboard

struct DashboardView: View {
    let db: LocalDatabase
    let venueName: String
    let refreshToken: Int
    let openTab: (AppTab) -> Void
    @State private var items: [InventoryItem] = []
    @State private var movements: [StockMovementItem] = []
    @State private var productCount = 0

    private var greeting: String {
        let hour = Calendar.current.component(.hour, from: Date())
        if hour < 12 { return "Good Morning" }
        if hour < 18 { return "Good Afternoon" }
        return "Good Evening"
    }
    private var trackedCount: Int { items.filter(\.isSetUp).count }
    private var lowCount: Int { items.filter(\.isLow).count }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    header
                    venueCard
                    VStack(alignment: .leading, spacing: 4) {
                        Text(greeting).font(.system(size: 25, weight: .bold, design: .rounded)).foregroundStyle(.white)
                        Text("Here are your latest venue updates").font(.subheadline).foregroundStyle(SV.textSecondary)
                    }
                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 11) {
                        dashboardTile("Products", value: "\(productCount)", icon: "shippingbox", color: SV.accent) {
                            openTab(.venues)
                        }
                        dashboardTile("Tracked items", value: "\(trackedCount)", icon: "checkmark.circle", color: SV.ok) {
                            openTab(.venues)
                        }
                        dashboardTile("Low stock", value: "\(lowCount)", icon: "exclamationmark.triangle", color: lowCount > 0 ? SV.warn : SV.textSecondary) {
                            openTab(.venues)
                        }
                        dashboardTile("Sales", value: "Unavailable", icon: "chart.line.uptrend.xyaxis", color: SV.textSecondary) {
                            openTab(.activities)
                        }
                    }
                    HStack {
                        Text("Recent Activities").font(.headline).foregroundStyle(.white)
                        Spacer()
                        Button("View All") { openTab(.activities) }
                            .font(.caption.weight(.semibold)).foregroundStyle(SV.accent)
                    }
                    if movements.isEmpty {
                        emptyPanel(icon: "clock", title: "No recent activity", detail: "Confirmed stock changes will appear here.")
                    } else {
                        VStack(spacing: 0) {
                            ForEach(movements.prefix(5)) { movement in
                                HStack(spacing: 11) {
                                    Image(systemName: movement.difference >= 0 ? "arrow.down.to.line" : "arrow.up.from.line")
                                        .font(.system(size: 13, weight: .semibold))
                                        .foregroundStyle(movement.difference >= 0 ? SV.ok : SV.warn)
                                        .frame(width: 32, height: 32)
                                        .background(SV.raised, in: Circle())
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(movement.variantName).font(.subheadline.weight(.semibold)).foregroundStyle(.white)
                                        Text("\(movement.productName) · \(movement.reason)")
                                            .font(.caption).foregroundStyle(SV.textSecondary).lineLimit(1)
                                    }
                                    Spacer()
                                    Text(movement.createdAt.formatted(date: .omitted, time: .shortened))
                                        .font(.caption2).foregroundStyle(SV.textSecondary)
                                }
                                .padding(.vertical, 10)
                                if movement.id != movements.prefix(5).last?.id { Divider().overlay(SV.stroke) }
                            }
                        }
                        .padding(.horizontal, 13)
                        .background(SV.surface, in: RoundedRectangle(cornerRadius: 16))
                    }
                    HStack(spacing: 10) {
                        NavigationLink {
                            InventoryView(db: db, refreshToken: refreshToken)
                        } label: {
                            Label("Inventory", systemImage: "shippingbox")
                                .font(.caption.weight(.semibold)).frame(maxWidth: .infinity).padding(12)
                                .background(SV.raised, in: RoundedRectangle(cornerRadius: 12))
                                .foregroundStyle(SV.textSecondary)
                        }
                        NavigationLink {
                            ContentView(db: db, refreshToken: refreshToken)
                        } label: {
                            Label("Products", systemImage: "square.grid.2x2")
                                .font(.caption.weight(.semibold)).frame(maxWidth: .infinity).padding(12)
                                .background(SV.raised, in: RoundedRectangle(cornerRadius: 12))
                                .foregroundStyle(SV.textSecondary)
                        }
                    }
                }
                .padding(16)
            }
            .svBackdrop()
            .toolbar(.hidden, for: .navigationBar)
            .onAppear(perform: load)
            .onChange(of: refreshToken) { _, _ in load() }
        }
    }

    private var header: some View {
        HStack {
            HStack(spacing: 8) {
                SVLogo(size: 28)
                Text("STOCKVISION").font(.system(size: 14, weight: .bold, design: .rounded)).tracking(1.1).foregroundStyle(.white)
                Text("GO").font(.system(size: 10, weight: .bold)).foregroundStyle(Color.blue)
            }
            Spacer()
            Image(systemName: "bell").foregroundStyle(SV.textSecondary)
            Circle().fill(SV.accent).frame(width: 8, height: 8)
        }
        .padding(.top, 5)
    }

    private var venueCard: some View {
        Button { openTab(.venues) } label: {
            ZStack(alignment: .bottomLeading) {
                LinearGradient(colors: [Color(red: 0.16, green: 0.27, blue: 0.39), Color(red: 0.07, green: 0.11, blue: 0.18), SV.surface],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
                VStack(alignment: .leading, spacing: 7) {
                    Label("ACTIVE VENUE", systemImage: "building.2")
                        .font(.system(size: 9, weight: .bold)).tracking(1.1).foregroundStyle(SV.accent)
                    Text(venueName).font(.system(size: 22, weight: .bold, design: .rounded)).foregroundStyle(.white)
                    HStack(spacing: 5) {
                        Circle().fill(SV.warn).frame(width: 6, height: 6)
                        Text("Camera integration not configured").font(.caption).foregroundStyle(.white.opacity(0.78))
                        Spacer()
                        Image(systemName: "arrow.up.right").font(.caption.weight(.bold)).foregroundStyle(.white)
                    }
                }
                .padding(17)
            }
            .frame(height: 145)
            .clipShape(RoundedRectangle(cornerRadius: 19, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 19).stroke(Color.white.opacity(0.08), lineWidth: 1))
        }
        .buttonStyle(.plain)
    }

    private func dashboardTile(_ title: String, value: String, icon: String, color: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 9) {
                Image(systemName: icon).foregroundStyle(color).font(.system(size: 15, weight: .semibold))
                Text(value).font(.system(size: value == "Unavailable" ? 17 : 25, weight: .bold, design: .rounded)).foregroundStyle(.white).lineLimit(1).minimumScaleFactor(0.7)
                Text(title).font(.caption).foregroundStyle(SV.textSecondary)
            }
            .frame(maxWidth: .infinity, minHeight: 91, alignment: .leading)
            .padding(13)
            .background(SV.surface, in: RoundedRectangle(cornerRadius: 15))
            .overlay(RoundedRectangle(cornerRadius: 15).stroke(SV.stroke, lineWidth: 1))
        }
        .buttonStyle(.plain)
    }

    private func emptyPanel(icon: String, title: String, detail: String) -> some View {
        VStack(spacing: 7) {
            Image(systemName: icon).font(.title3).foregroundStyle(SV.textSecondary)
            Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(.white)
            Text(detail).font(.caption).foregroundStyle(SV.textSecondary).multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity).padding(22)
        .background(SV.surface, in: RoundedRectangle(cornerRadius: 15))
    }

    private func load() {
        items = (try? db.inventoryOverview()) ?? []
        movements = (try? db.recentMovements(limit: 5)) ?? []
        productCount = (try? db.products().count) ?? 0
    }
}

// MARK: - Camera hub

struct CameraHubView: View {
    let db: LocalDatabase
    let venueName: String
    let api: BackendAPI?
    let locationId: String?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    HStack {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Camera").font(.system(size: 27, weight: .bold, design: .rounded)).foregroundStyle(.white)
                            Text("Venue monitoring").font(.subheadline).foregroundStyle(SV.textSecondary)
                        }
                        Spacer()
                        Image(systemName: "viewfinder").font(.title2).foregroundStyle(.blue)
                    }
                    HStack(spacing: 8) {
                        Circle().fill(SV.warn).frame(width: 8, height: 8)
                        Text("DVR / IP camera not configured").font(.subheadline.weight(.semibold)).foregroundStyle(.white)
                    }
                    .padding(14).frame(maxWidth: .infinity, alignment: .leading)
                    .background(SV.surface, in: RoundedRectangle(cornerRadius: 14))
                    VStack(alignment: .leading, spacing: 7) {
                        Text(venueName).font(.headline).foregroundStyle(.white)
                        Text("No external camera gateway or RTSP/ONVIF stream is connected to this venue. A live feed is not available.")
                            .font(.footnote).foregroundStyle(SV.textSecondary)
                    }.svCard()
                    NavigationLink {
                        LiveAICameraView(db: db, api: api, locationId: locationId)
                    } label: {
                        Label("Open on-device AI camera", systemImage: "viewfinder.circle")
                            .frame(maxWidth: .infinity).padding(14)
                            .background(SV.raised, in: RoundedRectangle(cornerRadius: 13))
                            .foregroundStyle(SV.accent)
                    }
                    Text("This is the existing device-camera workflow. It is separate from permanent DVR/IP venue monitoring.")
                        .font(.caption).foregroundStyle(SV.textSecondary)
                }.padding(16)
            }
            .svBackdrop()
            .toolbar(.hidden, for: .navigationBar)
        }
    }
}

// MARK: - Venues hub

struct VenuesHubView: View {
    let workspace: Workspace
    @ObservedObject var sync: SyncEngine
    let onSwitchVenue: () -> Void

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text("Venues").font(.system(size: 27, weight: .bold, design: .rounded)).foregroundStyle(.white)
                    Text("Manage your business locations").font(.subheadline).foregroundStyle(SV.textSecondary)
                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            Image(systemName: "building.2.fill").font(.title2).foregroundStyle(SV.accent)
                            Spacer()
                            Text(workspace.isOffline ? "Offline workspace" : "Connected workspace")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(workspace.isOffline ? SV.warn : SV.ok)
                        }
                        Text(workspace.venueName).font(.title3.bold()).foregroundStyle(.white)
                        Text("Current workspace").font(.caption).foregroundStyle(SV.textSecondary)
                        Divider().overlay(SV.stroke)
                        HStack {
                            Label("Sync", systemImage: "arrow.triangle.2.circlepath")
                            Spacer()
                            Text(sync.status).foregroundStyle(SV.textSecondary)
                        }.font(.caption)
                        Button(action: onSwitchVenue) {
                            Label("Switch venue", systemImage: "arrow.left.arrow.right")
                                .frame(maxWidth: .infinity).padding(12)
                        }.buttonStyle(SVSecondaryButtonStyle())
                    }.svCard()
                    Text("Only the currently selected workspace is available in this build. Multi-venue administration requires the owner/venue management API.")
                        .font(.caption).foregroundStyle(SV.textSecondary)
                }.padding(16)
            }
            .svBackdrop()
            .toolbar(.hidden, for: .navigationBar)
        }
    }
}

private func formatQuantity(_ value: Double) -> String {
    value.formatted(.number.precision(.fractionLength(0...2)))
}

// MARK: - Inventory

struct InventoryView: View {
    let db: LocalDatabase
    let refreshToken: Int

    enum Filter: String, CaseIterable, Identifiable {
        case all = "All", low = "Low", notSet = "Not set"
        var id: String { rawValue }
    }

    @State private var items: [InventoryItem] = []
    @State private var filter: Filter = .all
    @State private var search = ""
    @State private var editing: InventoryItem?
    @State private var errorMessage: String?

    private var filtered: [InventoryItem] {
        items.filter { item in
            switch filter {
            case .all: break
            case .low: if !item.isLow { return false }
            case .notSet: if item.isSetUp { return false }
            }
            let query = search.trimmingCharacters(in: .whitespaces)
            if query.isEmpty { return true }
            return item.productName.localizedCaseInsensitiveContains(query) || item.variantName.localizedCaseInsensitiveContains(query)
        }
    }

    var body: some View {
        NavigationStack {
            Group {
                if items.isEmpty {
                    ContentUnavailableView(tr("No products yet"), systemImage: "shippingbox",
                                           description: Text(tr("Add a product and a variant in the Products tab, then set its stock here.")))
                } else {
                    List {
                        Section {
                            Picker(tr("Filter"), selection: $filter) {
                                ForEach(Filter.allCases) { Text(tr($0.rawValue)).tag($0) }
                            }
                            .pickerStyle(.segmented)
                        }
                        .listRowBackground(Color.clear)
                        Section {
                            ForEach(filtered) { item in
                                Button { editing = item } label: { InventoryRow(item: item) }
                                    .buttonStyle(.plain)
                            }
                        }
                    }
                }
            }
            .svScreen()
            .navigationTitle(tr("Inventory"))
            .searchable(text: $search)
            .onAppear(perform: load)
            .onChange(of: refreshToken) { _, _ in load() }
            .sheet(item: $editing) { item in
                StockEditor(item: item) { quantity, minimum in
                    do {
                        try db.setStock(variantId: item.id, quantity: quantity, minimum: minimum)
                        editing = nil
                        load()
                    } catch {
                        editing = nil
                        errorMessage = error.localizedDescription
                    }
                }
                .presentationDetents([.medium])
            }
            .alert(tr("Inventory"), isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
                Button(tr("OK"), role: .cancel) { errorMessage = nil }
            } message: { Text(errorMessage ?? "") }
        }
    }

    private func load() { items = (try? db.inventoryOverview()) ?? [] }
}

private struct InventoryRow: View {
    let item: InventoryItem

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(item.variantName).font(.headline)
                Text(item.productName).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if let quantity = item.quantity {
                Text(formatQuantity(quantity))
                    .font(.headline.monospacedDigit())
                    .padding(.horizontal, 12).padding(.vertical, 6)
                    .background((item.isLow ? SV.danger : SV.accent).opacity(0.18), in: Capsule())
                    .foregroundStyle(item.isLow ? SV.danger : SV.accent)
            } else {
                Text(tr("Set stock"))
                    .font(.caption.bold())
                    .padding(.horizontal, 10).padding(.vertical, 6)
                    .background(SV.warn.opacity(0.18), in: Capsule())
                    .foregroundStyle(SV.warn)
            }
        }
        .contentShape(Rectangle())
    }
}

private struct StockEditor: View {
    let item: InventoryItem
    let onSave: (Double, Double?) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var quantityText: String
    @State private var minimumText: String

    init(item: InventoryItem, onSave: @escaping (Double, Double?) -> Void) {
        self.item = item
        self.onSave = onSave
        _quantityText = State(initialValue: item.quantity.map { formatQuantity($0) } ?? "")
        _minimumText = State(initialValue: item.minimumQuantity.map { formatQuantity($0) } ?? "")
    }

    private func parse(_ text: String) -> Double? {
        Double(text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: "."))
    }

    private var parsedQuantity: Double? {
        guard let value = parse(quantityText), value >= 0 else { return nil }
        return value
    }

    var body: some View {
        NavigationStack {
            Form {
                Section(item.productName) {
                    Text(item.variantName).font(.headline)
                }
                Section(item.isSetUp ? tr("Current quantity") : tr("Opening quantity")) {
                    TextField("0", text: $quantityText).keyboardType(.decimalPad)
                }
                Section(tr("Low-stock alert at (optional)")) {
                    TextField("e.g. 5", text: $minimumText).keyboardType(.decimalPad)
                }
            }
            .navigationTitle(item.isSetUp ? tr("Edit stock") : tr("Set opening stock"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(tr("Cancel")) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(tr("Save")) {
                        if let quantity = parsedQuantity {
                            onSave(quantity, parse(minimumText))
                        }
                    }
                    .disabled(parsedQuantity == nil)
                }
            }
        }
    }
}


// MARK: - Activities

struct ActivityView: View {
    let db: LocalDatabase
    let refreshToken: Int
    @State private var movements: [StockMovementItem] = []
    @State private var search = ""

    private var filtered: [StockMovementItem] {
        let cutoff = Date().addingTimeInterval(-48 * 60 * 60)
        return movements.filter {
            $0.createdAt >= cutoff &&
            (search.isEmpty || $0.productName.localizedCaseInsensitiveContains(search) ||
             $0.variantName.localizedCaseInsensitiveContains(search) || $0.reason.localizedCaseInsensitiveContains(search))
        }
    }

    var body: some View {
        NavigationStack {
            Group {
                if movements.isEmpty {
                    ContentUnavailableView(tr("No activity yet"), systemImage: "clock.arrow.circlepath",
                                           description: Text(tr("Stock changes from scans and manual edits appear here.")))
                } else {
                    List {
                        Section {
                            TextField("Search activities", text: $search)
                        }
                        Section {
                            ForEach(filtered) { movement in
                                VStack(alignment: .leading, spacing: 4) {
                                    HStack {
                                        Text(movement.variantName).font(.headline)
                                        Spacer()
                                        Text((movement.difference >= 0 ? "+" : "") + formatQuantity(movement.difference))
                                            .font(.headline.monospacedDigit())
                                            .foregroundStyle(movement.difference >= 0 ? Color.green : Color.red)
                                    }
                                    Text("\(movement.productName) · \(formatQuantity(movement.previousQuantity)) → \(formatQuantity(movement.newQuantity))")
                                        .font(.caption).foregroundStyle(.secondary)
                                    Text("\(tr(movement.reason)) · \(movement.createdAt.formatted(date: .abbreviated, time: .shortened))")
                                        .font(.caption2).foregroundStyle(.secondary)
                                }
                                .padding(.vertical, 2)
                            }
                        }
                    }
                }
            }
            .svScreen()
            .navigationTitle("Activities")
            .onAppear(perform: load)
            .onChange(of: refreshToken) { _, _ in load() }
        }
    }

    private func load() { movements = (try? db.recentMovements(limit: 500)) ?? [] }
}

// MARK: - Settings

struct SettingsView: View {
    let workspace: Workspace
    @ObservedObject var sync: SyncEngine
    let userEmail: String?
    let onSwitchVenue: () -> Void
    let onSignOut: () -> Void
    @EnvironmentObject private var language: LanguageStore

    private var version: String {
        let short = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "?"
        return "\(short) (\(build))"
    }
    private var modelInstalled: Bool {
        Bundle.main.url(forResource: "sku-model-manifest-coreml", withExtension: "json") != nil
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack(spacing: 13) {
                        Image(systemName: "person.crop.circle.fill").font(.system(size: 43)).foregroundStyle(SV.textSecondary)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(workspace.venueName).font(.headline)
                            Text(userEmail ?? "Local device account").font(.caption).foregroundStyle(.secondary)
                        }
                    }.padding(.vertical, 5)
                }
                Section("General") {
                    LabeledContent(tr("Venue"), value: workspace.venueName)
                    LabeledContent(tr("Sync"), value: sync.status)
                    if workspace.isOffline {
                        Text(tr("Data stays on this device only. Sign in to share stock live with your team."))
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
                Section("Team") {
                    if !workspace.isOffline {
                        NavigationLink { WorkerManagementView(workspace: workspace) } label: {
                            Label("Workers & JOIN CODE", systemImage: "person.2.badge.key")
                        }
                    } else {
                        Label("Connect an owner account to manage workers", systemImage: "person.2")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
                Section(tr("Account")) {
                    if let email = userEmail { LabeledContent(tr("Signed in as"), value: email) }
                    Button(workspace.isOffline ? tr("Sign in / create account") : tr("Switch venue"), action: onSwitchVenue)
                    if !workspace.isOffline || userEmail != nil {
                        Button(tr("Sign out"), role: .destructive, action: onSignOut)
                    }
                }
                Section(tr("Language")) {
                    NavigationLink {
                        LanguagePickerView(store: language, isFirstLaunch: false, onDone: nil)
                            .navigationBarTitleDisplayMode(.inline)
                    } label: {
                        LabeledContent(tr("Language"), value: AppLanguage.all.first(where: { $0.code == language.effective })?.nativeName ?? language.effective)
                    }
                }
                Section(tr("Recognition")) {
                    LabeledContent(tr("Smart product recognition"), value: modelInstalled ? tr("Installed") : tr("Learning mode"))
                    LabeledContent(tr("Object detector"), value: GenericObjectDetector.isAvailable ? tr("Ready") : tr("Basic mode"))
                    Text(modelInstalled
                         ? tr("Detections are matched against your catalogue.")
                         : tr("Learning mode: the scanner outlines items and suggests matches from your reference photos, and you confirm every count yourself. Brand recognition needs a model trained on your own products."))
                        .font(.footnote).foregroundStyle(.secondary)
                }
                Section(tr("Privacy")) {
                    Label(tr("Photos are analysed on this device"), systemImage: "iphone")
                    Label(tr("Stock only changes after you confirm"), systemImage: "hand.tap")
                    if !workspace.isOffline {
                        Label(tr("Product, variant, stock and activity data are shared with your venue team; photos are not uploaded"), systemImage: "person.2")
                    }
                }
                Section(tr("About")) {
                    LabeledContent(tr("Version"), value: version)
                }
            }
            .svScreen()
            .navigationTitle(tr("Settings"))
        }
    }
}
