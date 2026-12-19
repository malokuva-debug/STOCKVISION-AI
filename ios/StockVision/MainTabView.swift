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
                .tabItem { Label(tr("Scan"), systemImage: "viewfinder") }
                .tag(AppTab.scan)
            InventoryView(db: db, refreshToken: sync.dataVersion)
                .tabItem { Label(tr("Inventory"), systemImage: "shippingbox") }
                .tag(AppTab.inventory)
            ContentView(db: db, refreshToken: sync.dataVersion)
                .tabItem { Label(tr("Products"), systemImage: "square.grid.2x2") }
                .tag(AppTab.products)
            ActivityView(db: db, refreshToken: sync.dataVersion)
                .tabItem { Label(tr("Activity"), systemImage: "clock.arrow.circlepath") }
                .tag(AppTab.activity)
            SettingsView(workspace: workspace, sync: sync, userEmail: userEmail,
                         onSwitchVenue: onSwitchVenue, onSignOut: onSignOut)
                .tabItem { Label(tr("Settings"), systemImage: "gearshape") }
                .tag(AppTab.settings)
        }
        .tint(SV.accent)
        .toolbarBackground(SV.surface, for: .tabBar)
        .toolbarBackground(.visible, for: .tabBar)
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
                        SVStatTile(title: tr("Products"), value: "\(productCount)", icon: "square.grid.2x2", color: SV.accent)
                        SVStatTile(title: tr("Tracked items"), value: "\(trackedCount)", icon: "checkmark.circle", color: SV.ok)
                        SVStatTile(title: tr("Low stock"), value: "\(lowCount)", icon: "exclamationmark.triangle", color: lowCount > 0 ? SV.danger : Color.gray)
                        SVStatTile(title: tr("Need setup"), value: "\(needsSetup.count)", icon: "square.and.pencil", color: needsSetup.isEmpty ? Color.gray : SV.warn)
                    }
                    if !needsSetup.isEmpty { setupCard }
                    if !movements.isEmpty { recentCard }
                }
                .padding()
            }
            .svBackdrop()
            .navigationTitle("STOCKVISION AI")
            .navigationBarTitleDisplayMode(.inline)
            .onAppear(perform: load)
            .onChange(of: refreshToken) { _, _ in load() }
        }
    }

    private var hero: some View {
        VStack(spacing: 14) {
            SVLogo(size: 64)
            Text(tr("Inventory Scanner")).font(SV.display(26)).foregroundStyle(.white)
            Text(tr("Photograph a shelf, review what was found, then confirm the counts. Everything is processed on this device."))
                .font(.subheadline).foregroundStyle(SV.textSecondary).multilineTextAlignment(.center)
            NavigationLink {
                CameraCountView(db: db)
            } label: {
                Label(tr("Start scanning"), systemImage: "camera.fill")
                    .font(.headline).frame(maxWidth: .infinity).padding(.vertical, 14)
                    .background(SV.accent, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .foregroundStyle(Color.black.opacity(0.88))
            }
        }
        .padding(22)
        .frame(maxWidth: .infinity)
        .background(
            LinearGradient(colors: [SV.accent.opacity(0.20), SV.surface], startPoint: .topLeading, endPoint: .bottomTrailing),
            in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).stroke(SV.stroke, lineWidth: 1))
    }

    private var setupCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(tr("Set opening stock"), systemImage: "info.circle").font(.headline).foregroundStyle(SV.warn)
            Text(tr("A scan can only be confirmed for items that already have a starting quantity."))
                .font(.footnote).foregroundStyle(SV.textSecondary)
            ForEach(needsSetup.prefix(3)) { item in
                Text("• \(item.productName) – \(item.variantName)").font(.subheadline)
            }
            if needsSetup.count > 3 {
                Text("+ \(needsSetup.count - 3) more").font(.caption).foregroundStyle(.secondary)
            }
            Button(tr("Open Inventory"), action: openInventory).buttonStyle(.bordered).tint(SV.warn)
        }
        .svCard()
    }

    private var recentCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(tr("Recent activity")).font(.headline)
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
        .svCard()
    }

    private func load() {
        items = (try? db.inventoryOverview()) ?? []
        movements = (try? db.recentMovements(limit: 3)) ?? []
        productCount = (try? db.products().count) ?? 0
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
                    .background((item.isLow ? SV.danger : SV.accent).opacity(0.18), in: Capsule())
                    .foregroundStyle(item.isLow ? SV.danger : SV.accent)
            } else {
                Text("Set stock")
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
            .svScreen()
            .navigationTitle(tr("Activity"))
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
                Section(tr("Language")) {
                    NavigationLink {
                        LanguagePickerView(store: language, isFirstLaunch: false, onDone: nil)
                            .navigationBarTitleDisplayMode(.inline)
                    } label: {
                        LabeledContent(tr("Language"), value: AppLanguage.all.first(where: { $0.code == language.effective })?.nativeName ?? language.effective)
                    }
                }
                Section("Recognition") {
                    LabeledContent("Smart product recognition", value: modelInstalled ? "Installed" : "Not installed yet")
                    LabeledContent("Object detector", value: GenericObjectDetector.isAvailable ? "Ready" : "Not bundled")
                    Text(modelInstalled
                         ? "Detections are matched against your catalogue."
                         : "Product recognition needs a model trained on your own products, which this build doesn't include yet. Until then the scanner outlines items and suggests matches from your reference photos, and you confirm every count yourself.")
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
            .svScreen()
            .navigationTitle(tr("Settings"))
            .task { joinCode = await workspace.fetchJoinCode() }
        }
    }
}
