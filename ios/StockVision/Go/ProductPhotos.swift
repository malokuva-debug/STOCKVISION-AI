import PhotosUI
import SwiftUI

/// What the products look like: <owner>/products/<product>.jpg in the private pictures. The list says which products have a photo,
/// so nothing is asked for in vain. Photos are only for the eye; they are never used to train anything.
@MainActor
final class ProductPhotos: ObservableObject {
    static let shared = ProductPhotos()
    /// Counts up when a photo was added or removed here, so every list draws it again.
    @Published private(set) var change = 0
    private struct Known { let at: Date; let names: [String: String] }
    private var known: [String: Known] = [:]
    private var asking: [String: Task<[String: String], Error>] = [:]
    private let cache = NSCache<NSString, UIImage>()

    private static func file(_ id: String) -> String { id.lowercased() + ".jpg" }
    private func names(_ api: BackendAPI, _ owner: String) async -> [String: String] {
        if let k = known[owner], Date().timeIntervalSince(k.at) < 120 { return k.names }
        let task = asking[owner] ?? Task { try await api.productPhotoNames(owner: owner) }
        asking[owner] = task
        defer { asking[owner] = nil }
        guard let fresh = try? await task.value else { return known[owner]?.names ?? [:] }
        known[owner] = Known(at: Date(), names: fresh)
        return fresh
    }
    func has(_ api: BackendAPI, owner: String?, id: String) async -> Bool {
        guard let folder = await folder(api, owner) else { return false }
        return await names(api, folder)[Self.file(id)] != nil
    }
    func image(_ api: BackendAPI, owner: String?, id: String) async -> UIImage? {
        guard let folder = await folder(api, owner), let version = await names(api, folder)[Self.file(id)] else { return nil }
        let key = "\(folder)/\(id.lowercased())/\(version)" as NSString
        if let have = cache.object(forKey: key) { return have }
        guard let data = try? await api.productPhoto(owner: folder, file: Self.file(id)), let image = UIImage(data: data) else { return nil }
        cache.setObject(image, forKey: key)
        return image
    }
    func save(_ api: BackendAPI, owner: String?, id: String, image: UIImage) async throws {
        guard let folder = await folder(api, owner), let jpeg = image.jpegData(compressionQuality: 0.82) else { throw BackendError.invalidResponse }
        _ = try await api.raw("POST", "/storage/v1/object/reference-images/\(folder)/products/\(Self.file(id))", body: jpeg, contentType: "image/jpeg", upsert: true)
        known[folder] = nil; change += 1
    }
    func remove(_ api: BackendAPI, owner: String?, id: String) async throws {
        guard let folder = await folder(api, owner) else { throw BackendError.notSignedIn }
        _ = try await api.raw("DELETE", "/storage/v1/object/reference-images/\(folder)/products/\(Self.file(id))", body: nil)
        known[folder] = nil; change += 1
    }
    /// The photo of the library product with this name, for products without an own one.
    func libraryImage(_ api: BackendAPI, name: String) async -> UIImage? {
        if libraryAt.map({ Date().timeIntervalSince($0) > 300 }) ?? true { libraryAt = Date(); let task = Task { (try? await api.library()) ?? [] }; libraryTask = task }
        guard let l = await libraryTask?.value.first(where: { $0.isCalled(name) }) else { return nil }
        return await image(api, owner: LibraryProduct.folder, id: l.id)
    }
    private var libraryAt: Date?
    private var libraryTask: Task<[LibraryProduct], Never>?
    /// Somebody else signed in, or the library was changed here.
    func forgetLibrary() { libraryAt = nil; known[LibraryProduct.folder] = nil }

    private func folder(_ api: BackendAPI, _ owner: String?) async -> String? { if let owner { return owner }; return try? await api.imageOwner() }
}

extension BackendAPI {
    /// File name and when it last changed.
    func productPhotoNames(owner: String) async throws -> [String: String] {
        struct Item: Decodable { let name: String; let updated_at: String? }
        let data = try await raw("POST", "/storage/v1/object/list/reference-images", body: try JSONSerialization.data(withJSONObject: ["prefix": owner + "/products", "limit": 1000, "offset": 0] as [String: Any]))
        return Dictionary(try JSONDecoder().decode([Item].self, from: data).map { ($0.name, $0.updated_at ?? "") }, uniquingKeysWith: { a, _ in a })
    }
    func productPhoto(owner: String, file: String) async throws -> Data { try await raw("GET", "/storage/v1/object/authenticated/reference-images/\(owner)/products/\(file)", body: nil) }
}

/// The photo of a product, or a drawing of its kind until there is one. The caller sets the size and the shape.
struct ProductArt: View {
    let api: BackendAPI?
    let id: String?
    let name: String
    /// Only for the Super Admin, who looks at products of a customer.
    var owner: String?
    var symbol: CGFloat = 20
    @ObservedObject private var photos = ProductPhotos.shared
    @State private var image: UIImage?
    var body: some View {
        Color.clear.overlay {
            if let image { Image(uiImage: image).resizable().scaledToFill() } else {
                ZStack {
                    SV.raised
                    RadialGradient(colors: [SV.accent.opacity(0.22), .clear], center: .center, startRadius: 0, endRadius: symbol * 1.8)
                    Image(systemName: ProductKind.of(name).icon).font(.system(size: symbol, weight: .light)).foregroundStyle(SV.accent)
                }
            }
        }
        .clipped().accessibilityHidden(true)
        .task(id: "\(id ?? "")/\(photos.change)") {
            guard let api, let id else { image = nil; return }
            var found = await photos.image(api, owner: owner, id: id)
            if found == nil, owner != LibraryProduct.folder { found = await photos.libraryImage(api, name: name) }
            if !Task.isCancelled { image = found }
        }
    }
}

/// Lets the person choose a photo and hands it over small.
struct PhotoChoice<Label: View>: View {
    let got: (UIImage?) -> Void
    @ViewBuilder var label: Label
    @State private var item: PhotosPickerItem?
    var body: some View {
        PhotosPicker(selection: $item, matching: .images) { label }
            .onChange(of: item) { _, new in
                guard let new else { return }
                Task {
                    let data = try? await new.loadTransferable(type: Data.self)
                    got(data.flatMap { UIImage(data: $0) }?.svDownscaled(maxDimension: 900))
                    item = nil
                }
            }
    }
}
