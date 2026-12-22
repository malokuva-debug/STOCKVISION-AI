import SwiftUI
import GRDB

struct SimpleProduct: Identifiable, Equatable { let id: String; let name: String; let price: Double? }

enum ProductError: Error { case duplicate, invalid }

/// A product is a name and a price. The database also needs one variant per product; the app creates it silently with this name and never shows it.
let plainVariantName = "Standard"

extension LocalDatabase {
    func simpleProducts() throws -> [SimpleProduct] {
        try writer.read { db in
            try Row.fetchAll(db, sql: "SELECT id, name, price FROM products WHERE isActive = 1 ORDER BY name COLLATE NOCASE").map { SimpleProduct(id: $0["id"], name: $0["name"], price: $0["price"]) }
        }
    }

    /// Creates (id == nil) or changes a product. The price belongs to this venue: every venue has its own database file.
    func saveProduct(id: String?, name: String, price: Double) throws {
        let clean = String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(120))
        guard !clean.isEmpty, price >= 0, price < 10_000_000 else { throw ProductError.invalid }
        try writer.write { db in
            let others = try String.fetchAll(db, sql: "SELECT name FROM products WHERE isActive = 1 AND id <> ?", arguments: [id ?? ""])
            guard !others.contains(where: { $0.compare(clean, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame }) else { throw ProductError.duplicate }
            let now = Date()
            if let id {
                try db.execute(sql: "UPDATE products SET name = ?, price = ?, updatedAt = ? WHERE id = ?", arguments: [clean, price, now, id])
            } else {
                let new = UUID().uuidString.lowercased()
                guard let category = try String.fetchOne(db, sql: "SELECT id FROM categories WHERE isActive = 1 ORDER BY name = 'General Supplies' DESC, name LIMIT 1") else { throw ProductError.invalid }
                try db.execute(sql: "INSERT INTO products(id, name, categoryId, price, isActive, createdAt, updatedAt) VALUES(?,?,?,?,1,?,?)", arguments: [new, clean, category, price, now, now])
                try db.execute(sql: "INSERT INTO product_variants(id, productId, name, unitOfMeasure, isActive) VALUES(?,?,?,?,1)", arguments: [UUID().uuidString.lowercased(), new, plainVariantName, "unit"])
            }
        }
    }
}

struct GoProductsView: View {
    let db: LocalDatabase
    let refreshToken: Int
    let currency: String
    @State private var products: [SimpleProduct] = []
    @State private var search = ""
    @State private var kind: ProductKind.Group?
    @State private var editing: Target?
    @State private var error: String?
    private struct Target: Identifiable { let id = UUID(); let product: SimpleProduct? }

    private var shown: [SimpleProduct] {
        let q = search.trimmingCharacters(in: .whitespaces)
        return products.filter { (q.isEmpty || $0.name.localizedStandardContains(q)) && (kind == nil || ProductKind.of($0.name).group == kind) }
    }
    private var kinds: [ProductKind.Group] { let have = Set(products.map { ProductKind.of($0.name).group }); return ProductKind.Group.allCases.filter { have.contains($0) } }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 10) {
                GoHeader(title: tr("Products"), subtitle: products.isEmpty ? tr("Name and price, nothing else") : tr("%d products", products.count)) {
                    Button { editing = Target(product: nil) } label: { Label(tr("Add"), systemImage: "plus").font(.footnote.weight(.semibold)).foregroundStyle(SV.onAccent) }.tint(SV.accent).buttonStyle(.borderedProminent).buttonBorderShape(.capsule)
                }.padding(.bottom, 4)
                if let error { GoErrorBar(message: error) { load() } }
                if products.count > 6 {
                    HStack(spacing: 8) {
                        Image(systemName: "magnifyingglass").foregroundStyle(SV.textSecondary)
                        TextField(tr("Search products"), text: $search).autocorrectionDisabled()
                        if !search.isEmpty { Button { search = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(SV.textSecondary) }.accessibilityLabel(tr("Clear search")) }
                    }.padding(12).background(SV.surface, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                }
                if kinds.count > 1 {
                    ScrollView(.horizontal, showsIndicators: false) { HStack(spacing: 8) { chip(tr("All"), nil); ForEach(kinds, id: \.self) { chip($0.title, $0) } } }
                }
                if products.isEmpty {
                    GoEmpty(icon: "cup.and.saucer", title: tr("No products yet"), text: tr("Add what you sell with its price. Sales are calculated from these prices."), action: (tr("Add product"), { editing = Target(product: nil) }))
                } else if shown.isEmpty { Text(tr("Nothing found")).font(.footnote).foregroundStyle(SV.textSecondary).frame(maxWidth: .infinity).padding(30) }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 100, maximum: 180), spacing: 10)], spacing: 10) {
                    ForEach(shown) { p in Button { editing = Target(product: p) } label: { good(p) }.buttonStyle(SVPressStyle()) }
                }
            }.padding(16)
        }
        .scrollDismissesKeyboard(.immediately)
        .svBackdrop()
        .navigationBarTitleDisplayMode(.inline).toolbarBackground(SV.bg, for: .navigationBar)
        .onAppear(perform: load)
        .onChange(of: refreshToken) { _, _ in load() }
        .sheet(item: $editing) { target in ProductEditor(db: db, product: target.product, currency: currency, onChange: load) }
    }

    private func chip(_ title: String, _ group: ProductKind.Group?) -> some View {
        Button { kind = group } label: { Text(title).font(.footnote.weight(.semibold)).foregroundStyle(kind == group ? SV.onAccent : .white).padding(.horizontal, 16).padding(.vertical, 9).background(kind == group ? SV.accent : SV.surface, in: Capsule()).overlay(Capsule().stroke(SV.stroke, lineWidth: 1)) }
            .buttonStyle(.plain).accessibilityAddTraits(kind == group ? .isSelected : [])
    }

    private func good(_ p: SimpleProduct) -> some View {
        VStack(spacing: 5) {
            Image(systemName: ProductKind.of(p.name).icon).font(.system(size: 32, weight: .light)).foregroundStyle(SV.accent).frame(maxWidth: .infinity).frame(height: 82)
                .background { SV.raised; RadialGradient(colors: [SV.accent.opacity(0.22), .clear], center: .center, startRadius: 0, endRadius: 58) }
            Text(p.name).font(.footnote.weight(.semibold)).foregroundStyle(.white).lineLimit(2, reservesSpace: true).multilineTextAlignment(.center).padding(.horizontal, 6).padding(.top, 3)
            if let price = p.price { Text(GoFormat.money(price, currency)).font(.footnote.weight(.semibold).monospacedDigit()).foregroundStyle(.white).lineLimit(1).minimumScaleFactor(0.7) } else { Text(tr("Add price")).font(.caption.weight(.semibold)).foregroundStyle(SV.warn) }
        }
        .padding(.bottom, 11).background(SV.surface).clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(SV.stroke, lineWidth: 1)).contentShape(Rectangle()).accessibilityElement(children: .combine)
    }

    private func load() { do { products = try db.simpleProducts(); error = nil } catch { self.error = goMessage(error) } }
}

struct ProductEditor: View {
    let db: LocalDatabase
    let product: SimpleProduct?
    let currency: String
    let onChange: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var priceText: String
    @State private var message: String?
    @State private var added: String?
    @State private var confirmDelete = false
    @FocusState private var focus: Field?
    private enum Field { case name, price }

    init(db: LocalDatabase, product: SimpleProduct?, currency: String, onChange: @escaping () -> Void) {
        self.db = db; self.product = product; self.currency = currency; self.onChange = onChange
        _name = State(initialValue: product?.name ?? "")
        _priceText = State(initialValue: product?.price.map { $0.formatted(.number.precision(.fractionLength(0...2)).grouping(.never).locale(GoFormat.locale)) } ?? "")
    }

    static func price(_ text: String) -> Double? {
        let t = text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".").replacingOccurrences(of: "٫", with: ".")
        guard !t.isEmpty, t.allSatisfy({ $0.isNumber || $0 == "." }) else { return nil }
        let latin = t.applyingTransform(.toLatin, reverse: false) ?? t       // Arabic keyboards type other digits
        return Double(latin).map { ($0 * 100).rounded() / 100 }
    }
    private var canSave: Bool { !name.trimmingCharacters(in: .whitespaces).isEmpty && Self.price(priceText) != nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text(product == nil ? tr("New product") : tr("Edit product")).font(.title3.bold()).foregroundStyle(.white)
                Spacer()
                Button { dismiss() } label: { Image(systemName: "xmark").font(.footnote.weight(.bold)).foregroundStyle(SV.textSecondary).frame(width: 32, height: 32).background(SV.raised, in: Circle()) }.accessibilityLabel(tr("Cancel"))
            }
            field(tr("Name"), .name) { TextField(tr("e.g. Cappuccino"), text: $name).focused($focus, equals: .name).submitLabel(.next).onSubmit { focus = .price } }
            field(tr("Price"), .price) {
                HStack { TextField("0", text: $priceText).keyboardType(.decimalPad).focused($focus, equals: .price); Text(currency).font(.subheadline.weight(.semibold)).foregroundStyle(SV.textSecondary) }
            }
            if let message { Text(message).font(.footnote).foregroundStyle(SV.danger) }
            else if let added { Label(tr("%@ was added", added), systemImage: "checkmark.circle.fill").font(.footnote).foregroundStyle(SV.ok) }
            Button(tr("Save")) { if save() { dismiss() } }.buttonStyle(SVPrimaryButtonStyle()).disabled(!canSave)
            if product == nil {
                Button(tr("Save and add another")) { let saved = name.trimmingCharacters(in: .whitespaces); if save() { added = saved; name = ""; priceText = ""; focus = .name } }.buttonStyle(SVSecondaryButtonStyle()).disabled(!canSave)
            } else {
                Button(tr("Delete product"), role: .destructive) { confirmDelete = true }.font(.subheadline.weight(.semibold)).tint(SV.danger).frame(maxWidth: .infinity).padding(.top, 2)
            }
            Spacer(minLength: 0)
        }
        .padding(20)
        .svBackdrop()
        .presentationDetents([.height(430), .large]).presentationDragIndicator(.visible).modalRoot()
        .onAppear { if product == nil { focus = .name } }
        .confirmationDialog(tr("Delete this product?"), isPresented: $confirmDelete, titleVisibility: .visible) {
            Button(tr("Delete product"), role: .destructive) { if let p = product { do { try db.archiveProduct(id: p.id); onChange(); dismiss() } catch { message = goMessage(error) } } }
        } message: { Text(tr("It disappears from all your venues. Past sales stay.")) }
    }

    private func field<C: View>(_ title: String, _ f: Field, @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(title).font(.footnote.weight(.medium)).foregroundStyle(SV.textSecondary)
            content().font(.title3.weight(.medium)).foregroundStyle(.white).padding(15)
                .background(SV.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(focus == f ? SV.accent : SV.stroke, lineWidth: focus == f ? 1.5 : 1))
        }
    }

    private func save() -> Bool {
        guard let price = Self.price(priceText) else { return false }
        do { try db.saveProduct(id: product?.id, name: name, price: price); message = nil; onChange(); return true }
        catch ProductError.duplicate { message = tr("You already have a product with this name."); return false }
        catch { message = goMessage(error); return false }
    }
}
