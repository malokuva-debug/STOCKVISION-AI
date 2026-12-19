import SwiftUI

enum AppTab: Hashable { case scan, inventory, products, activity, settings }

struct MainTabView: View {
    let workspace: Workspace
    let userEmail: String?
    let onSwitchVenue: () -> Void
    let onSignOut: () -> Void
    @ObservedObject private var sync: SyncEngine
    @State private var selection: AppTab = .scan

    init(workspace: Workspace, userEmail: String?, onSwitchVenue: @escaping () -> Void, onSignOut: @escaping () -> Void) {
        self.workspace = workspace
        self.userEmail = userEmail
        self.onSwitchVenue = onSwitchVenue
        self.onSignOut = onSignOut
        _sync = ObservedObject(wrappedValue: workspace.sync)
    }

    var body: some View {
        let db = workspace.db
        TabView(selection: $selection) {
            ScanHomeView(db: db, refreshToken: sync.dataVersion, openInventory: { selection = .inventory })
                .tabItem { Label("Scan", systemImage: "viewfinder") }
                .tag(AppTab.scan)
            InventoryView(db: db, refreshToken: sync.dataVersion)
                .tabItem { Label("Inventory", systemImage: "shippingbox") }
                .tag(AppTab.inventory)
            ContentView(db: db, refreshToken: sync.dataVersion)
                .tabItem { Label("Products", systemImage: "square.grid.2x2") }
                .tag(AppTab.products)
            ActivityView(db: db, refreshToken: sync.dataVersion)
                .tabItem { Label("Activity", systemImage: "clock.arrow.circlepath") }
                .tag(AppTab.activity)
            SettingsView(workspace: workspace, sync: sync, userEmail: userEmail,
                         onSwitchVenue: onSwitchVenue, onSignOut: onSignOut)
                .tabItem { Label("Settings", systemImage: "gearshape") }
                .tag(AppTab.settings)
        }
        .tint(.mint)
    }
}

private extension View {
    func cardStyle() -> some View {
        self.padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 18))
    }
}

private func formatQuantity(_ value: Double) -> String {
    value.formatted(.number.precision(.fractionLength(0...2)))
}

// MARK: - Scan (front screen)

struct ScanHomeView: View {
    let db: LocalDatabase
    let refreshToken: Int
    let openInventory: () -> Void
    @State private var items: [InventoryItem] = []
    @State private var movements: [StockMovementItem] = []
    @State private var productCount = 0

    private var trackedCount: Int { items.filter { $0.isSetUp }.count }
    private var lowCount: Int { items.filter { $0.isLow }.count }
    private var needsSetup: [InventoryItem] { items.filter { !$0.isSetUp } }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 18) {
                    hero
                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
                        StatTile(title: "Products", value: "\(productCount)", icon: "square.grid.2x2", color: .mint)
                        StatTile(title: "Tracked items", value: "\(trackedCount)", icon: "checkmark.circle", color: .green)
                        StatTile(title: "Low stock", value: "\(lowCount)", icon: "exclamationmark.triangle", color: lowCount > 0 ? .red : .gray)
                        StatTile(title: "Need setup", value: "\(needsSetup.count)", icon: "square.and.pencil", color: needsSetup.isEmpty ? .gray : .orange)
                    }
                    if !needsSetup.isEmpty { setupCard }
                    if !movements.isEmpty { recentCard }
                }
                .padding()
            }
            .navigationTitle("STOCKVISION AI")
            .navigationBarTitleDisplayMode(.inline)
            .onAppear(perform: load)
            .onChange(of: refreshToken) { _, _ in load() }
        }
    }

    private var hero: some View {
        VStack(spacing: 14) {
            Image(systemName: "viewfinder")
                .font(.system(size: 56, weight: .light))
                .foregroundStyle(.mint)
            Text("Inventory Scanner").font(.title2.bold())
            Text("Photograph a shelf, review what was found, then confirm the counts. Everything is processed on this device.")
                .font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
            NavigationLink {
                CameraCountView(db: db)
            } label: {
                Label("Start scanning", systemImage: "camera.fill")
                    .font(.headline).frame(maxWidth: .infinity).padding(.vertical, 14)
                    .background(Color.mint, in: RoundedRectangle(cornerRadius: 14))
                    .foregroundStyle(.black)
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity)
        .background(
            LinearGradient(colors: [Color.mint.opacity(0.25), Color.teal.opacity(0.10)], startPoint: .topLeading, endPoint: .bottomTrailing),
            in: RoundedRectangle(cornerRadius: 22))
    }

    private var setupCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("Set opening stock", systemImage: "info.circle").font(.headline).foregroundStyle(.orange)
            Text("A scan can only be confirmed for items that already have a starting quantity.")
                .font(.footnote).foregroundStyle(.secondary)
            ForEach(needsSetup.prefix(3)) { item in
                Text("• \(item.productName) – \(item.variantName)").font(.subheadline)
            }
            if needsSetup.count > 3 {
                Text("+ \(needsSetup.count - 3) more").font(.caption).foregroundStyle(.secondary)
            }
            Button("Open Inventory", action: openInventory).buttonStyle(.bordered).tint(.orange)
        }
        .cardStyle()
    }

    private var recentCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Recent activity").font(.headline)
            ForEach(movements) { movement in
                HStack {
                    VStack(alignment: .leading) {
                        Text(movement.variantName).font(.subheadline)
                        Text(movement.createdAt.formatted(date: .abbreviated, time: .shortened)).font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Text("\(formatQuantity(movement.previousQuantity)) → \(formatQuantity(movement.newQuantity))").font(.subheadline.monospacedDigit())
                }
            }
        }
        .cardStyle()
    }

    private func load() {
        items = (try? db.inventoryOverview()) ?? []
        movements = (try? db.recentMovements(limit: 3)) ?? []
        productCount = (try? db.products().count) ?? 0
    }
}

private struct StatTile: View {
    let title: String
    let value: String
    let icon: String
    let color: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Image(systemName: icon).foregroundStyle(color)
            Text(value).font(.title.bold().monospacedDigit())
            Text(title).font(.caption).foregroundStyle(.secondary)
        }
        .cardStyle()
    }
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
                    ContentUnavailableView("No products yet", systemImage: "shippingbox",
                                           description: Text("Add a product and a variant in the Products tab, then set its stock here."))
                } else {
                    List {
                        Section {
                            Picker("Filter", selection: $filter) {
                                ForEach(Filter.allCases) { Text($0.rawValue).tag($0) }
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
            .navigationTitle("Inventory")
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
            .alert("Inventory", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
                Button("OK", role: .cancel) { errorMessage = nil }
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
                    .background((item.isLow ? Color.red : Color.mint).opacity(0.2), in: Capsule())
                    .foregroundStyle(item.isLow ? Color.red : Color.mint)
            } else {
                Text("Set stock")
                    .font(.caption.bold())
                    .padding(.horizontal, 10).padding(.vertical, 6)
                    .background(Color.orange.opacity(0.2), in: Capsule())
                    .foregroundStyle(.orange)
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
                Section(item.isSetUp ? "Current quantity" : "Opening quantity") {
                    TextField("0", text: $quantityText).keyboardType(.decimalPad)
                }
                Section("Low-stock alert at (optional)") {
                    TextField("e.g. 5", text: $minimumText).keyboardType(.decimalPad)
                }
            }
            .navigationTitle(item.isSetUp ? "Edit stock" : "Set opening stock")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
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

// MARK: - Activity

struct ActivityView: View {
    let db: LocalDatabase
    let refreshToken: Int
    @State private var movements: [StockMovementItem] = []

    var body: some View {
        NavigationStack {
            Group {
                if movements.isEmpty {
                    ContentUnavailableView("No activity yet", systemImage: "clock.arrow.circlepath",
                                           description: Text("Stock changes from scans and manual edits appear here."))
                } else {
                    List(movements) { movement in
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
                            Text("\(movement.reason) · \(movement.createdAt.formatted(date: .abbreviated, time: .shortened))")
                                .font(.caption2).foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 2)
                    }
                }
            }
            .navigationTitle("Activity")
            .onAppear(perform: load)
            .onChange(of: refreshToken) { _, _ in load() }
        }
    }

    private func load() { movements = (try? db.recentMovements(limit: 200)) ?? [] }
}

// MARK: - Settings

struct SettingsView: View {
    let workspace: Workspace
    @ObservedObject var sync: SyncEngine
    let userEmail: String?
    let onSwitchVenue: () -> Void
    let onSignOut: () -> Void
    @State private var joinCode: String?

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
                Section("Venue") {
                    LabeledContent("Name", value: workspace.venueName)
                    LabeledContent("Sync", value: sync.status)
                    if workspace.isOffline {
                        Text("Data stays on this device only. Sign in to share stock live with your team.")
                            .font(.footnote).foregroundStyle(.secondary)
                    } else if let code = joinCode {
                        LabeledContent("Join code") { Text(code).font(.body.monospaced()).textSelection(.enabled) }
                        Text("Give this code to colleagues: they choose “Join with a code” after signing in.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
                Section("Account") {
                    if let email = userEmail { LabeledContent("Signed in as", value: email) }
                    Button(workspace.isOffline ? "Sign in / create account" : "Switch venue", action: onSwitchVenue)
                    if !workspace.isOffline || userEmail != nil {
                        Button("Sign out", role: .destructive, action: onSignOut)
                    }
                }
                Section("Recognition") {
                    LabeledContent("SKU model", value: modelInstalled ? "Installed" : "Not installed")
                    LabeledContent("Object detector", value: GenericObjectDetector.isAvailable ? "Bundled" : "Not bundled")
                    Text(modelInstalled
                         ? "Detections are matched against your catalogue."
                         : "Without a trained SKU model the scanner finds generic objects or regions and photo-similarity suggestions. You confirm every count yourself.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                Section("Privacy") {
                    Label("Photos are analysed on this device", systemImage: "iphone")
                    Label("Stock only changes after you confirm", systemImage: "hand.tap")
                    if !workspace.isOffline {
                        Label("Product, variant, stock and activity data are shared with your venue team; photos are not uploaded", systemImage: "person.2")
                    }
                }
                Section("About") {
                    LabeledContent("Version", value: version)
                }
            }
            .navigationTitle("Settings")
            .task { joinCode = await workspace.fetchJoinCode() }
        }
    }
}
