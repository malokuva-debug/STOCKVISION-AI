import AVFoundation
import PhotosUI
import SwiftUI

/// Which products the cameras can recognise already. `allowed` is decided by the server.
struct Teaching: Decodable, Equatable {
    struct Count: Decodable, Equatable { let full: Int; let half: Int; let empty: Int; let ready: Bool }
    let allowed: Bool
    private let products: [String: Count]?
    private let boxCount: Int?
    private let readyCount: Int?
    var boxes: Int { boxCount ?? 0 }
    var boxesReady: Int { readyCount ?? 0 }
    func isReady(_ id: String) -> Bool { products?[id.lowercased()]?.ready == true }
    enum CodingKeys: String, CodingKey { case allowed, products, boxCount = "boxes", readyCount = "boxes_ready" }
}

/// One picture the recorder box compares with.
struct TeachPicture: Decodable, Identifiable, Equatable {
    enum State: String, Codable, CaseIterable, Identifiable {
        case full, empty, half
        var id: String { rawValue }
        var title: String { switch self { case .full: return tr("Full"); case .empty: return tr("Empty"); case .half: return tr("Half full") } }
        var goal: Int { self == .full ? 10 : 5 }
        var hint: String {
            switch self {
            case .full: return tr("As it is served: closed or freshly poured, with the empty glass next to it if you serve it like that.")
            case .empty: return tr("As it comes back. Without these pictures an empty bottle would count as a sale.")
            case .half: return tr("Optional, helps when guests drink at the counter.")
            }
        }
    }
    let id: String
    let path: String
    let state: State
}

extension BackendAPI {
    /// Nil when it is not known, for example without a connection.
    func teaching(owner: String?) async -> Teaching? {
        var body: [String: Any?] = [:]
        if let owner { body["p_owner"] = owner }
        guard let data = try? await rpc("teach_overview", body) else { return nil }
        return try? JSONDecoder().decode(Teaching.self, from: data)
    }
    func setTeaching(owner: String, on: Bool) async throws { _ = try await rpc("admin_set_teaching", ["p_owner": owner, "p_on": on]) }
    func teachPictures(_ product: String) async throws -> [TeachPicture] { try JSONDecoder().decode([TeachPicture].self, from: await rpc("teach_pictures", ["p_product": product])) }
    func teachAdd(owner: String?, product: String, state: TeachPicture.State, image: UIImage) async throws -> TeachPicture {
        let folder: String
        if let owner { folder = owner.lowercased() } else { folder = try await imageOwner().lowercased() }
        guard let jpeg = image.svDownscaled(maxDimension: 1000).jpegData(compressionQuality: 0.85) else { throw BackendError.invalidResponse }
        let path = "\(folder)/products/\(product.lowercased())/\(UUID().uuidString.lowercased()).jpg"
        _ = try await raw("POST", "/storage/v1/object/reference-images/" + path, body: jpeg, contentType: "image/jpeg")
        do { return TeachPicture(id: try JSONDecoder().decode(String.self, from: await rpc("teach_add", ["p_product": product, "p_path": path, "p_state": state.rawValue])), path: path, state: state) }
        catch { _ = try? await raw("DELETE", "/storage/v1/object/reference-images/" + path, body: nil); throw error }
    }
    func teachRemove(_ p: TeachPicture) async throws {
        _ = try await rpc("teach_remove", ["p_id": p.id])
        _ = try? await raw("DELETE", "/storage/v1/object/reference-images/" + p.path, body: nil)
    }
    func teachImage(_ p: TeachPicture) async -> UIImage? { (try? await raw("GET", "/storage/v1/object/authenticated/reference-images/" + p.path, body: nil)).flatMap { UIImage(data: $0) } }
}

/// The small sign on a product: green when the cameras can recognise it.
struct TaughtSign: View {
    let ready: Bool
    var body: some View {
        Image(systemName: ready ? "checkmark" : "camera.fill").font(.system(size: 10, weight: .bold)).foregroundStyle(.white).frame(width: 23, height: 23).background(ready ? SV.ok : SV.warn, in: Circle())
            .accessibilityLabel(ready ? tr("The camera knows this product") : tr("The camera does not know this product yet"))
    }
}

/// A few pictures of one product, full, empty and half full. New products need nothing more: the recorder box compares what it sees with these.
struct ProductTeachView: View {
    let api: BackendAPI
    /// Only for the Super Admin: the customer the product belongs to.
    let owner: String?
    let productId: String
    let name: String
    let onDone: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var pictures: [TeachPicture] = []
    @State private var images: [String: UIImage] = [:]
    @State private var loaded = false
    @State private var error: String?
    @State private var saving = 0
    @State private var camera: TeachPicture.State?

    private func of(_ s: TeachPicture.State) -> [TeachPicture] { pictures.filter { $0.state == s } }
    private var ready: Bool { of(.full).count >= 5 && of(.empty).count >= 3 }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text(tr("Take them where the camera looks, from its side and height. Turn the product a little for every picture and show the label. Only this product in the picture.")).font(.subheadline).foregroundStyle(SV.textSecondary)
                    if loaded {
                        if ready { Label(tr("The camera can recognise this product. The recorder box loads new pictures within a minute."), systemImage: "checkmark.circle.fill").font(.footnote).foregroundStyle(SV.ok) }
                        else { Label(tr("Needed: at least 5 full and 3 empty. Better 10 and 5."), systemImage: "camera.viewfinder").font(.footnote).foregroundStyle(SV.warn) }
                    }
                    if let error { Text(error).font(.footnote).foregroundStyle(SV.warn) }
                    if saving > 0 { HStack(spacing: 8) { ProgressView().tint(SV.accent); Text(tr("Saving…")).font(.footnote).foregroundStyle(SV.textSecondary) } }
                    if loaded { ForEach(TeachPicture.State.allCases) { section($0) } } else if error == nil { ProgressView().tint(SV.accent).frame(maxWidth: .infinity).padding(50) }
                }.padding(16)
            }
            .svBackdrop()
            .navigationTitle(name).navigationBarTitleDisplayMode(.inline).toolbarBackground(SV.bg, for: .navigationBar)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button(tr("Done")) { dismiss() }.disabled(saving > 0) } }
        }
        .modalRoot()
        .interactiveDismissDisabled(saving > 0)
        .task { await load() }
        .onDisappear(perform: onDone)
        .fullScreenCover(item: $camera) { state in TeachCamera(state: state, already: of(state).count) { image in add(image, state) } }
    }

    private func section(_ s: TeachPicture.State) -> some View {
        let have = of(s)
        return VStack(alignment: .leading, spacing: 10) {
            HStack { Text(s.title).font(.headline).foregroundStyle(.white); Spacer(); GoPill(text: tr("%@ of %@", "\(have.count)", "\(s.goal)"), color: have.count >= s.goal ? SV.ok : s == .half ? SV.textSecondary : SV.warn) }
            Text(s.hint).font(.caption).foregroundStyle(SV.textSecondary)
            if !have.isEmpty { LazyVGrid(columns: [GridItem(.adaptive(minimum: 66), spacing: 7)], spacing: 7) { ForEach(have) { thumb($0) } } }
            HStack(spacing: 18) {
                Button { camera = s } label: { Label(tr("Take pictures"), systemImage: "camera.fill") }
                LibraryChoice { image in if let image { add(image, s) } else { error = tr("This image could not be read.") } }
            }.font(.subheadline.weight(.semibold)).tint(SV.accent).padding(.top, 2)
        }.svCard()
    }
    private func thumb(_ p: TeachPicture) -> some View {
        Color.clear.aspectRatio(1, contentMode: .fit)
            .overlay { if let i = images[p.id] { Image(uiImage: i).resizable().scaledToFill() } else { SV.raised } }
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(alignment: .topTrailing) {
                Button { remove(p) } label: { Image(systemName: "xmark").font(.system(size: 10, weight: .bold)).foregroundStyle(.white).frame(width: 28, height: 28).background(.black.opacity(0.55), in: Circle()) }.buttonStyle(.plain).padding(2).accessibilityLabel(tr("Delete"))
            }
            .task(id: p.id) { if images[p.id] == nil, let i = await api.teachImage(p) { images[p.id] = i.svDownscaled(maxDimension: 240) } }
    }

    private func load() async { do { pictures = try await api.teachPictures(productId); loaded = true; error = nil } catch { if !Task.isCancelled { self.error = goMessage(error) } } }
    private func add(_ image: UIImage, _ state: TeachPicture.State) {
        saving += 1
        Task {
            defer { saving -= 1 }
            do {
                let new = try await api.teachAdd(owner: owner, product: productId, state: state, image: image)
                images[new.id] = image.svDownscaled(maxDimension: 240); pictures.append(new); error = nil
            } catch BackendError.http(_, let text) where text.contains("enough pictures") { error = tr("That is enough: 40 pictures are the limit.") }
            catch { self.error = goMessage(error) }
        }
    }
    private func remove(_ p: TeachPicture) { Task { do { try await api.teachRemove(p); pictures.removeAll { $0.id == p.id }; images[p.id] = nil } catch { self.error = goMessage(error) } } }
}

/// Several photos at once from the library.
private struct LibraryChoice: View {
    let got: (UIImage?) -> Void
    @State private var items: [PhotosPickerItem] = []
    var body: some View {
        PhotosPicker(selection: $items, maxSelectionCount: 20, matching: .images) { Text(tr("From the photo library")) }
            .onChange(of: items) { _, new in
                guard !new.isEmpty else { return }
                items = []
                Task { for i in new { let data = try? await i.loadTransferable(type: Data.self); got(data.flatMap { UIImage(data: $0) }?.svDownscaled(maxDimension: 1000)) } }
            }
    }
}

/// One picture after the other without leaving the camera.
private struct TeachCamera: View {
    let state: TeachPicture.State
    let already: Int
    let got: (UIImage) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var camera = CameraSessionManager()
    @State private var taken = 0
    @State private var refused = false
    @State private var flash = false

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if refused {
                VStack(spacing: 16) {
                    Text(tr("Allow the camera in the iPhone settings.")).foregroundStyle(.white).multilineTextAlignment(.center)
                    if let url = URL(string: UIApplication.openSettingsURLString) { Link(tr("Settings"), destination: url).tint(SV.accent) }
                }.padding(40)
            } else { CameraPreview(session: camera.session).ignoresSafeArea() }
            Color.white.opacity(flash ? 0.55 : 0).ignoresSafeArea().allowsHitTesting(false)
            VStack {
                HStack {
                    Text("\(state.title) · \(already + taken)").font(.subheadline.weight(.semibold)).foregroundStyle(.white).padding(.horizontal, 14).padding(.vertical, 8).background(.black.opacity(0.5), in: Capsule())
                    Spacer()
                    Button(tr("Done")) { dismiss() }.font(.subheadline.weight(.semibold)).foregroundStyle(SV.onAccent).padding(.horizontal, 16).padding(.vertical, 8).background(SV.accent, in: Capsule())
                }
                Spacer()
                if !refused {
                    Text(tr("Turn it a little after every picture")).font(.footnote).foregroundStyle(.white).padding(.horizontal, 14).padding(.vertical, 8).background(.black.opacity(0.5), in: Capsule())
                    Button { shoot() } label: { Circle().fill(.white).frame(width: 66, height: 66).overlay(Circle().stroke(SV.accent, lineWidth: 4).frame(width: 80, height: 80)) }.padding(.top, 16).accessibilityLabel(tr("Take pictures"))
                }
            }.padding(20)
        }
        .task {
            guard await AVCaptureDevice.requestAccess(for: .video) else { refused = true; return }
            camera.configureIfNeeded(); camera.start()
        }
        .onDisappear { camera.stop() }
    }

    private func shoot() {
        camera.capture { image in
            guard let image else { return }
            taken += 1; got(image)
            flash = true
            withAnimation(.easeOut(duration: 0.25)) { flash = false }
        }
    }
}
