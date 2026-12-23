import SwiftUI

/// `activities` has no place in the bar: it opens from the dashboard and goes back to it.
enum AppTab: Hashable { case dashboard, activities, camera, products, venues, settings }

private func formatQuantity(_ value: Double) -> String {
    value.formatted(.number.precision(.fractionLength(0...2)))
}

// MARK: - Inventory

struct InventoryView: View {
    let db: LocalDatabase
    let refreshToken: Int
    var api: BackendAPI?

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
                                           description: Text(tr("Add a product first, then set its stock here.")))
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
                                Button { editing = item } label: { InventoryRow(item: item, api: api) }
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
    let api: BackendAPI?

    var body: some View {
        HStack {
            ProductArt(api: api, id: item.productId, name: item.productName).frame(width: 46, height: 46).clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous)).padding(.trailing, 4)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.variantName).font(.headline)
                if item.productName != item.variantName { Text(item.productName).font(.caption).foregroundStyle(.secondary) }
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
            SVForm {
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
