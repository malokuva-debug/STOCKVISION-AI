import SwiftUI

/// A default product of Gastro Smart. The Super Admin takes its pictures once; every venue can choose it and its cameras know it.
struct LibraryProduct: Decodable, Identifiable, Equatable {
    let id: String
    let name: String
    let otherNames: [String]
    let ready: Bool
    /// Only for the Super Admin.
    var full: Int?
    var half: Int?
    var empty: Int?
    var used: Int?
    /// How many of 100 looks at new pictures were recognised correctly, 0 to 1. Below 0.93 no venue gets it.
    var measured: Double?
    var pictures: Int { (full ?? 0) + (half ?? 0) + (empty ?? 0) }
    static let folder = "library"

    static func plain(_ t: String) -> String { t.split(whereSeparator: \.isWhitespace).joined(separator: " ").lowercased() }
    func matches(_ query: String) -> Bool { let q = Self.plain(query); return q.isEmpty || ([name] + otherNames).contains { Self.plain($0).contains(q) } }
    func isCalled(_ name: String) -> Bool { let n = Self.plain(name); return ([self.name] + otherNames).contains { Self.plain($0) == n } }
}

extension BackendAPI {
    func library() async throws -> [LibraryProduct] { try Self.goDecoder.decode([LibraryProduct].self, from: await rpc("library_list")) }
    func librarySave(id: String?, name: String, otherNames: [String]) async throws -> String {
        try JSONDecoder().decode(String.self, from: await rpc("library_save", ["p_id": id, "p_name": name, "p_other_names": otherNames]))
    }
    func libraryRemove(_ id: String) async throws { _ = try await rpc("library_remove", ["p_id": id]) }
}

/// To choose from while adding a product.
struct LibraryPicker: View {
    let api: BackendAPI
    let list: [LibraryProduct]
    let query: String
    let pick: (LibraryProduct) -> Void
    var body: some View {
        let hits = list.filter { $0.matches(query) }
        if !hits.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text(tr("Choose from the library")).font(.footnote.weight(.medium)).foregroundStyle(SV.textSecondary)
                ScrollView(.horizontal, showsIndicators: false) { LazyHStack(spacing: 9) { ForEach(hits) { l in Button { pick(l) } label: { tile(l) }.buttonStyle(.plain) } } }.frame(height: 104)
            }
        } else if !list.isEmpty { Text(tr("Not in the library. Save it as your own product.")).font(.footnote).foregroundStyle(SV.textSecondary) }
    }
    private func tile(_ l: LibraryProduct) -> some View {
        VStack(spacing: 5) {
            ProductArt(api: api, id: l.id, name: l.name, owner: LibraryProduct.folder).frame(width: 90, height: 62)
                .overlay(alignment: .topTrailing) { if l.ready { TaughtSign(ready: true).scaleEffect(0.8).padding(3) } }
            Text(l.name).font(.caption.weight(.semibold)).foregroundStyle(.white).lineLimit(2).multilineTextAlignment(.center).padding(.horizontal, 5)
            Spacer(minLength: 0)
        }
        .frame(width: 90, height: 104).background(SV.surface).clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 13, style: .continuous).stroke(l.isCalled(query) ? SV.accent : SV.stroke, lineWidth: 1)).contentShape(Rectangle())
    }
}

/// Super Admin: the default products and their pictures.
struct LibraryView: View {
    let api: BackendAPI
    @State private var list: [LibraryProduct] = []
    @State private var loaded = false
    @State private var error: String?
    @State private var search = ""
    @State private var editing: Target?
    @State private var teach: Teach?
    private struct Target: Identifiable { let id = UUID(); let product: LibraryProduct? }
    private struct Teach: Identifiable { let id: String; let name: String }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 12) {
                GoHeader(title: "", subtitle: tr("%d products", list.count)) {
                    Button { editing = Target(product: nil) } label: { RoundPlus() }.accessibilityLabel(tr("Add"))
                }
                Text(tr("Default products for every venue. Take the pictures once, the cameras of all venues know them.")).font(.footnote).foregroundStyle(SV.textSecondary)
                if let error { GoErrorBar(message: error) { Task { await load() } } }
                if list.count > 6 { TextField(tr("Search products"), text: $search).autocorrectionDisabled().padding(12).background(SV.surface, in: RoundedRectangle(cornerRadius: 13, style: .continuous)) }
                if loaded && list.isEmpty { GoEmpty(icon: "cup.and.saucer", title: tr("The library is empty"), text: tr("Add the drinks nearly every café sells: espresso, macchiato, cola, water."), action: (tr("Add product"), { editing = Target(product: nil) })) }
                if !loaded && error == nil { ProgressView().tint(SV.accent).frame(maxWidth: .infinity).padding(50) }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 100, maximum: 180), spacing: 10)], spacing: 10) {
                    ForEach(list.filter { $0.matches(search) }) { l in
                        Button { editing = Target(product: l) } label: {
                            ProductTile(api: api, id: l.id, name: l.name, owner: LibraryProduct.folder) { Text(l.measured.map(GoFormat.percent) ?? tr("%d pictures", l.pictures)).foregroundStyle(SV.textSecondary) }
                                .overlay(alignment: .topTrailing) { TaughtSign(ready: l.ready).padding(8) }
                        }.buttonStyle(SVPressStyle())
                    }
                }
            }.padding(16)
        }
        .refreshable { await load() }
        .svBackdrop().navigationTitle(tr("Product library")).navigationBarTitleDisplayMode(.inline).toolbarBackground(SV.bg, for: .navigationBar)
        .task { await load() }
        .sheet(item: $editing) { t in
            LibraryEditor(api: api, product: t.product) { id, name, pictures in
                Task {
                    await load()
                    guard pictures, let id else { return }
                    try? await Task.sleep(nanoseconds: 600_000_000)          // the first sheet has to be gone before the next one opens
                    teach = Teach(id: id, name: name)
                }
            }
        }
        .sheet(item: $teach) { t in ProductTeachView(api: api, owner: LibraryProduct.folder, productId: t.id, name: t.name) { Task { await load() } } }
    }
    private func load() async { ProductPhotos.shared.forgetLibrary(); do { list = try await api.library(); loaded = true; error = nil } catch { if !Task.isCancelled { self.error = goMessage(error) } } }
}

private struct LibraryEditor: View {
    let api: BackendAPI
    let product: LibraryProduct?
    /// The id, the name and whether to go on with the pictures for the cameras.
    let onDone: (String?, String, Bool) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var others: String
    @State private var photo: UIImage?
    @State private var savedId: String?
    @State private var busy = false
    @State private var error: String?
    @State private var confirmRemove = false

    init(api: BackendAPI, product: LibraryProduct?, onDone: @escaping (String?, String, Bool) -> Void) {
        self.api = api; self.product = product; self.onDone = onDone
        _name = State(initialValue: product?.name ?? ""); _others = State(initialValue: product?.otherNames.joined(separator: ", ") ?? "")
    }
    private var clean: String { name.trimmingCharacters(in: .whitespaces) }

    var body: some View {
        NavigationStack {
            SVForm {
                Section {
                    HStack(spacing: 16) {
                        Group { if let photo { Image(uiImage: photo).resizable().scaledToFill() } else { ProductArt(api: api, id: product?.id, name: name, owner: LibraryProduct.folder, symbol: 32) } }
                            .frame(width: 80, height: 80).clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                        PhotoChoice(got: { if let image = $0 { photo = image; error = nil } else { error = tr("This image could not be read.") } }) { Label(photo != nil || product != nil ? tr("Change photo") : tr("Add photo"), systemImage: "camera").font(.subheadline.weight(.semibold)) }.tint(SV.accent)
                    }
                    TextField(tr("Name"), text: $name)
                }
                Section { TextField(tr("Other names"), text: $others, prompt: Text(verbatim: "Kafe e vogël, Makiato")) } footer: { Text(tr("How else cafés call it, separated by commas. Their products are connected by these names.")) }
                if let error { Text(error).font(.footnote).foregroundStyle(SV.warn) }
                Section {
                    Button { Task { await save(pictures: true) } } label: { HStack { if busy { ProgressView() }; Label(tr("Save and take pictures"), systemImage: "camera.viewfinder").fontWeight(.semibold) } }.disabled(busy || clean.isEmpty)
                    Button(tr("Save")) { Task { await save(pictures: false) } }.disabled(busy || clean.isEmpty)
                }
                if product != nil { Section { Button(tr("Remove from the library"), role: .destructive) { confirmRemove = true }.disabled(busy) } }
            }
            .navigationTitle(product == nil ? tr("New library product") : tr("Library product")).navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button(tr("Cancel")) { dismiss() } } }
            .confirmationDialog(tr("Remove from the library?"), isPresented: $confirmRemove, titleVisibility: .visible) {
                Button(tr("Remove"), role: .destructive) { Task { busy = true; do { if let p = product { try await api.libraryRemove(p.id) }; onDone(nil, clean, false); dismiss() } catch { self.error = goMessage(error) }; busy = false } }
            } message: { Text(tr("Nobody can choose it any more. Venues that already use it keep it.")) }
        }.modalRoot()
    }

    private func save(pictures: Bool) async {
        busy = true; error = nil
        defer { busy = false }
        do {
            let id = try await api.librarySave(id: product?.id ?? savedId, name: clean, otherNames: others.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty })
            savedId = id
            if let photo {
                do { try await ProductPhotos.shared.save(api, owner: LibraryProduct.folder, id: id, image: photo) }
                catch { self.error = tr("The product is saved, but not its photo.") + " " + goMessage(error); return }
            }
            onDone(id, clean, pictures); dismiss()
        } catch BackendError.http(409, _) { error = tr("This name is already in the library.") }
        catch { self.error = goMessage(error) }
    }
}
