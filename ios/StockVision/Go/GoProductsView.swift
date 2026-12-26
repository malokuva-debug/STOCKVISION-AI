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
    @discardableResult
    func saveProduct(id: String?, name: String, price: Double) throws -> String {
        let clean = String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(120))
        guard !clean.isEmpty, price >= 0, price < 10_000_000 else { throw ProductError.invalid }
        return try writer.write { db in
            let others = try String.fetchAll(db, sql: "SELECT name FROM products WHERE isActive = 1 AND id <> ?", arguments: [id ?? ""])
            guard !others.contains(where: { $0.compare(clean, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame }) else { throw ProductError.duplicate }
            let now = Date()
            if let id {
                try db.execute(sql: "UPDATE products SET name = ?, price = ?, updatedAt = ? WHERE id = ?", arguments: [clean, price, now, id])
                return id
            } else {
                let new = UUID().uuidString.lowercased()
                guard let category = try String.fetchOne(db, sql: "SELECT id FROM categories WHERE isActive = 1 ORDER BY name = 'General Supplies' DESC, name LIMIT 1") else { throw ProductError.invalid }
                try db.execute(sql: "INSERT INTO products(id, name, categoryId, price, isActive, createdAt, updatedAt) VALUES(?,?,?,?,1,?,?)", arguments: [new, clean, category, price, now, now])
                try db.execute(sql: "INSERT INTO product_variants(id, productId, name, unitOfMeasure, isActive) VALUES(?,?,?,?,1)", arguments: [UUID().uuidString.lowercased(), new, plainVariantName, "unit"])
                return new
            }
        }
    }
}

struct GoProductsView: View {
    let db: LocalDatabase
    var api: BackendAPI?
    var venueId: String?
    let refreshToken: Int
    let currency: String
    var titled = true
    @State private var everything: [SimpleProduct] = []
    private var products: [SimpleProduct] { everything.filter { $0.price != nil } }
    private var unpriced: [UnpricedProducts.Item] { everything.filter { $0.price == nil }.map { UnpricedProducts.Item(id: $0.id, name: $0.name) } }
    @State private var search = ""
    @State private var kind: ProductKind.Group?
    @State private var editing: Target?
    @State private var error: String?
    private struct Target: Identifiable { let id = UUID(); let product: SimpleProduct? }
    @State private var teaching: Teaching?
    private var untaught: Int { teaching.map { t in products.filter { !t.isReady($0.id) }.count } ?? 0 }

    private var shown: [SimpleProduct] {
        let q = search.trimmingCharacters(in: .whitespaces)
        return products.filter { (q.isEmpty || $0.name.localizedStandardContains(q)) && (kind == nil || ProductKind.of($0.name).group == kind) }
    }
    private var kinds: [ProductKind.Group] { let have = Set(products.map { ProductKind.of($0.name).group }); return ProductKind.Group.allCases.filter { have.contains($0) } }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 10) {
                GoHeader(title: titled ? tr("Products") : "", subtitle: products.isEmpty ? tr("Name and price, nothing else") : tr("%d products", products.count)) {
                    Button { editing = Target(product: nil) } label: { RoundPlus() }.accessibilityLabel(tr("Add product"))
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
                if !unpriced.isEmpty { UnpricedProducts(items: unpriced, api: api, save: { try db.saveProduct(id: $0.id, name: $0.name, price: $1) }, remove: { try db.archiveProduct(id: $0.id) }, onChange: load) }
                if everything.isEmpty {
                    GoEmpty(icon: "cup.and.saucer", title: tr("No products yet"), text: tr("Add what you sell with its price. Sales are calculated from these prices."), action: (tr("Add product"), { editing = Target(product: nil) }))
                } else if shown.isEmpty, !products.isEmpty { Text(tr("Nothing found")).font(.footnote).foregroundStyle(SV.textSecondary).frame(maxWidth: .infinity).padding(30) }
                if let teaching, teaching.allowed, !products.isEmpty {
                    Label(untaught > 0 ? tr("Products that still need pictures for the camera: %d", untaught) : teaching.boxesReady < teaching.boxes ? tr("All products have pictures. The recorder box is loading them.") : tr("The camera knows all products."), systemImage: "camera.viewfinder").font(.footnote).foregroundStyle(SV.textSecondary)
                }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 100, maximum: 180), spacing: 10)], spacing: 10) {
                    ForEach(shown) { p in Button { editing = Target(product: p) } label: { ProductTile(api: api, id: p.id, name: p.name) { if let price = p.price { Text(GoFormat.money(price, currency)).foregroundStyle(.white) } else { Text(tr("Add price")).foregroundStyle(SV.warn) } }
                        .overlay(alignment: .topTrailing) { if let teaching, teaching.allowed { TaughtSign(ready: teaching.isReady(p.id)).padding(8) } } }.buttonStyle(SVPressStyle()) }
                }
            }.padding(16)
        }
        .scrollDismissesKeyboard(.immediately)
        .svBackdrop()
        .navigationBarTitleDisplayMode(.inline).toolbarBackground(SV.bg, for: .navigationBar)
        .onAppear(perform: load)
        .onChange(of: refreshToken) { _, _ in load() }
        .task { await loadTeaching() }
        .sheet(item: $editing, onDismiss: { Task { await loadTeaching() } }) { target in ProductEditor(db: db, api: api, product: target.product, currency: currency, onChange: load, canTeach: teaching?.allowed == true) }
    }

    private func chip(_ title: String, _ group: ProductKind.Group?) -> some View {
        Button { kind = group } label: { Text(title).font(.footnote.weight(.semibold)).foregroundStyle(kind == group ? SV.onAccent : .white).padding(.horizontal, 16).padding(.vertical, 9).background(kind == group ? SV.accent : SV.surface, in: Capsule()).overlay(Capsule().stroke(SV.stroke, lineWidth: 1)) }
            .buttonStyle(.plain).accessibilityAddTraits(kind == group ? .isSelected : [])
    }

    private func loadTeaching() async { if let api { teaching = await api.teaching(owner: nil) } }
    private func load() { do { everything = try db.simpleProducts(); error = nil } catch { self.error = goMessage(error) } }
}

struct ProductEditor: View {
    let db: LocalDatabase
    let api: BackendAPI?
    let product: SimpleProduct?
    let currency: String
    let onChange: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var priceText: String
    @State private var message: String?
    @State private var added: String?
    @State private var confirmDelete = false
    @State private var photo: UIImage?
    @State private var removed = false
    @State private var had = false
    @State private var showTeach = false
    @State private var library: [LibraryProduct] = []
    let canTeach: Bool
    @State private var busy = false
    /// A new product that is saved already, while its photo still has to be sent.
    @State private var savedId: String?
    @FocusState private var focus: Field?
    private enum Field { case name, price }

    init(db: LocalDatabase, api: BackendAPI? = nil, product: SimpleProduct?, currency: String, onChange: @escaping () -> Void, canTeach: Bool = false) {
        self.db = db; self.api = api; self.canTeach = canTeach; self.product = product; self.currency = currency; self.onChange = onChange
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
            if api != nil { photoRow }
            field(tr("Name"), .name) { TextField(tr("e.g. Cappuccino"), text: $name).focused($focus, equals: .name).submitLabel(.next).onSubmit { focus = .price } }
            if product == nil, let api, !library.isEmpty { LibraryPicker(api: api, list: library, query: name) { choose($0) } }
            field(tr("Price"), .price) {
                HStack { TextField("0", text: $priceText).keyboardType(.decimalPad).focused($focus, equals: .price); Text(currency).font(.subheadline.weight(.semibold)).foregroundStyle(SV.textSecondary) }
            }
            if let message { Text(message).font(.footnote).foregroundStyle(SV.danger) }
            else if let added { Label(tr("%@ was added", added), systemImage: "checkmark.circle.fill").font(.footnote).foregroundStyle(SV.ok) }
            if product == nil, canTeach, let api {
                Button { Task { if await save(), let id = savedId, await arrived(api, id) { showTeach = true } } } label: { Label(tr("Save and take pictures"), systemImage: "camera.fill") }.buttonStyle(SVPrimaryButtonStyle()).disabled(!canSave || busy)
                Text(tr("Not in the default dataset? Photograph it full, half and empty with the phone and the cameras of this venue learn it.")).font(.footnote).foregroundStyle(SV.textSecondary)
            }
            Button { Task { if await save() { dismiss() } } } label: { if busy { ProgressView().tint(SV.onAccent) } else { Text(tr("Save")) } }.buttonStyle(SVPrimaryButtonStyle()).disabled(!canSave || busy)
            if product == nil {
                Button(tr("Save and add another")) { Task { let saved = name.trimmingCharacters(in: .whitespaces); if await save() { added = saved; name = ""; priceText = ""; photo = nil; savedId = nil; focus = .name; await loadLibrary() } } }.buttonStyle(SVSecondaryButtonStyle()).disabled(!canSave || busy)
            } else {
                if canTeach { Button { showTeach = true } label: { Label(tr("Teach the camera"), systemImage: "camera.viewfinder") }.buttonStyle(SVSecondaryButtonStyle()) }
                Button(tr("Delete product"), role: .destructive) { confirmDelete = true }.font(.subheadline.weight(.semibold)).tint(SV.danger).frame(maxWidth: .infinity).padding(.top, 2)
            }
            Spacer(minLength: 0)
        }
        .padding(20)
        .svBackdrop()
        .presentationDetents([.height(api == nil ? 430 : canTeach && product != nil ? 610 : library.isEmpty ? 550 : 670), .large]).presentationDragIndicator(.visible).modalRoot()
        .onAppear { if product == nil { focus = .name } }
        .sheet(isPresented: $showTeach, onDismiss: { if product == nil { dismiss() } }) { if let api, let id = product?.id ?? savedId { ProductTeachView(api: api, owner: nil, productId: id, name: product?.name ?? name) {} } }
        .task { await loadLibrary() }
        .task { if let api, let id = product?.id { had = await ProductPhotos.shared.has(api, owner: nil, id: id) } }
        .confirmationDialog(tr("Delete this product?"), isPresented: $confirmDelete, titleVisibility: .visible) {
            Button(tr("Delete product"), role: .destructive) { if let p = product { do { try db.archiveProduct(id: p.id); onChange(); dismiss() } catch { message = goMessage(error) } } }
        } message: { Text(tr("It disappears from this venue only. Past sales stay.")) }
    }

    private func field<C: View>(_ title: String, _ f: Field, @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(title).font(.footnote.weight(.medium)).foregroundStyle(SV.textSecondary)
            content().font(.title3.weight(.medium)).foregroundStyle(.white).padding(15)
                .background(SV.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(focus == f ? SV.accent : SV.stroke, lineWidth: focus == f ? 1.5 : 1))
        }
    }

    /// How the product looks. It is shown in lists and next to every sale.
    private var photoRow: some View {
        let some = photo != nil || (had && !removed)
        return HStack(spacing: 16) {
            Group { if let photo { Image(uiImage: photo).resizable().scaledToFill() } else { ProductArt(api: api, id: removed ? nil : product?.id, name: name, symbol: 34) } }
                .frame(width: 88, height: 88).clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            VStack(alignment: .leading, spacing: 10) {
                PhotoChoice(got: { if let image = $0 { photo = image; removed = false; message = nil } else { message = tr("This image could not be read.") } }) { Label(some ? tr("Change photo") : tr("Add photo"), systemImage: "camera").font(.subheadline.weight(.semibold)) }
                if some { Button(tr("Remove photo"), role: .destructive) { photo = nil; removed = true }.font(.subheadline.weight(.semibold)).tint(SV.danger) }
            }.tint(SV.accent)
            Spacer(minLength: 0)
        }
    }

    /// What this owner does not sell yet.
    private func loadLibrary() async {
        guard product == nil, let api, let all = try? await api.library() else { return }
        let have = (try? db.simpleProducts()) ?? []
        library = all.filter { l in !have.contains { l.isCalled($0.name) } }
    }
    private func choose(_ l: LibraryProduct) {
        name = l.name; focus = .price; message = nil
        Task { if let api, let image = await ProductPhotos.shared.image(api, owner: LibraryProduct.folder, id: l.id), name == l.name { photo = image; removed = false } }
    }

    /// A new product travels with the next sync. Its pictures can only follow it.
    private func arrived(_ api: BackendAPI, _ id: String) async -> Bool {
        busy = true; defer { busy = false }
        for _ in 0..<12 { if (try? await api.teachPictures(id)) != nil { return true }; try? await Task.sleep(nanoseconds: 700_000_000) }
        message = tr("The product is saved. Take its pictures when there is a connection: Products, then Teach the camera."); return false
    }

    private func save() async -> Bool {
        guard let price = Self.price(priceText) else { return false }
        busy = true; message = nil
        defer { busy = false }
        let id: String
        do { id = try db.saveProduct(id: product?.id ?? savedId, name: name, price: price); savedId = id; onChange() }
        catch ProductError.duplicate { message = tr("You already have a product with this name."); return false }
        catch { message = goMessage(error); return false }
        guard let api else { return true }
        do {
            if let photo { try await ProductPhotos.shared.save(api, owner: nil, id: id, image: photo) } else if removed, had { try await ProductPhotos.shared.remove(api, owner: nil, id: id) }
            return true
        } catch { message = tr("The product is saved, but not its photo.") + " " + goMessage(error); return false }
    }
}

/// A product in a grid: photo, name, price.
struct ProductTile<Price: View>: View {
    let api: BackendAPI?
    let id: String
    let name: String
    var owner: String? = nil
    @ViewBuilder let price: Price
    var body: some View {
        VStack(spacing: 5) {
            ProductArt(api: api, id: id, name: name, owner: owner, symbol: 32).frame(maxWidth: .infinity).frame(height: 96)
            Text(name).font(.footnote.weight(.semibold)).foregroundStyle(.white).lineLimit(2, reservesSpace: true).multilineTextAlignment(.center).padding(.horizontal, 6).padding(.top, 3)
            price.font(.footnote.weight(.semibold).monospacedDigit()).lineLimit(1).minimumScaleFactor(0.7)
        }
        .padding(.bottom, 11).background(SV.surface).clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous)).contentShape(Rectangle()).accessibilityElement(children: .combine)
    }
}
