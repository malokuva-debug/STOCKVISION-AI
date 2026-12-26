import SwiftUI

/// What the cameras of one venue know. Every venue has its own, also those of the same owner.
struct VenueDataset: Decodable {
    struct Product: Decodable, Identifiable, Equatable {
        let id: String
        let name: String
        let isDefault: Bool
        /// Whether the cameras look for it.
        let recognise: Bool
        let priced: Bool
        let full: Int
        let half: Int
        let empty: Int
        let ready: Bool
        /// How many of 100 looks at new pictures are right, 0 to 1. Nil until somebody measured.
        let measured: Double?
        var good: Bool { measured.map { $0 >= 0.93 } ?? false }
        enum CodingKeys: String, CodingKey { case id, name, isDefault = "default", recognise, priced, full, half, empty, ready, measured }
    }
    let owner: String
    let missing: Int
    let deleted: Int
    let products: [Product]
}

extension BackendAPI {
    func venueDataset(_ venue: String) async throws -> VenueDataset { try JSONDecoder().decode(VenueDataset.self, from: await rpc("admin_venue_dataset", ["p_location": venue])) }
    func setRecognised(_ product: String, _ on: Bool) async throws { _ = try await rpc("admin_set_recognised", ["p_product": product, "p_on": on]) }
}

/// The two buttons on the page of a venue: import the default dataset, and look at what the venue has.
struct VenueRecognitionGroup: View {
    let api: BackendAPI
    let venue: VenueRef
    @State private var data: VenueDataset?
    @State private var asking = false
    @State private var message: String?
    @State private var busy = false
    var body: some View {
        SettingsGroup(title: tr("Recognition of this venue"), footer: message ?? tr("Only for this venue. Other venues, also of the same owner, have their own.")) {
            Button { if let d = data, d.missing + d.deleted > 0 { asking = true } else { message = tr("This venue already has the whole default dataset. Drinks below 93% are not imported.") } } label: {
                SettingsRow(icon: "square.and.arrow.down.fill", color: SV.accent, title: tr("Import default dataset"), value: data.map { $0.missing > 0 ? tr("%d new", $0.missing) : tr("Up to date") })
            }.disabled(busy || data == nil)
            SettingsDivider()
            NavigationLink { VenueDatasetView(api: api, venue: venue) } label: { SettingsRow(icon: "camera.viewfinder", color: SV.accent, title: tr("View dataset"), value: data.map { tr("%d products", $0.products.filter { $0.recognise }.count) }) }
        }
        .buttonStyle(.plain)
        .onAppear { Task { await load() } }
        .confirmationDialog(tr("Import default dataset"), isPresented: $asking, titleVisibility: .visible) {
            if let d = data {
                if d.missing > 0 { Button(tr("Import") + " (\(d.missing))") { run(false) } }
                if d.deleted > 0 { Button(tr("Also bring back deleted products") + " (\(d.missing + d.deleted))") { run(true) } }
            }
        } message: { Text(tr("Into %@ only. The venue then has its own copy: nobody at another venue can change or delete it.", venue.name)) }
    }
    private func load() async { do { data = try await api.venueDataset(venue.id) } catch { if !Task.isCancelled { message = goMessage(error) } } }
    private func run(_ deleted: Bool) {
        Task { busy = true; defer { busy = false }
            do { let r = try await api.importDataset(into: [venue.id], deleted: deleted); message = tr("%d products imported.", r.products) + " " + tr("The owner enters the prices. A drink without a price is not counted."); await load() } catch { message = goMessage(error) }
        }
    }
}

/// The dataset of a venue with its product images. Taking one out of the recognition does not delete the product.
struct VenueDatasetView: View {
    let api: BackendAPI
    let venue: VenueRef
    @State private var data: VenueDataset?
    @State private var open: VenueDataset.Product?
    @State private var teach: VenueDataset.Product?
    @State private var error: String?
    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 14) {
                GoHeader(title: "", subtitle: venue.name)
                if let error { GoErrorBar(message: error) { Task { await load() } } }
                if let data {
                    let on = data.products.filter { $0.recognise }, off = data.products.filter { !$0.recognise }
                    if data.products.isEmpty { GoEmpty(icon: "cup.and.saucer", title: tr("No trained products yet"), text: tr("Import the default dataset into this venue, or add its own drinks with pictures.")) }
                    grid(on, data.owner)
                    if !off.isEmpty { Text(tr("Removed from recognition")).font(.headline).foregroundStyle(.white).padding(.top, 8); grid(off, data.owner).opacity(0.55) }
                } else if error == nil { ProgressView().tint(SV.accent).frame(maxWidth: .infinity).padding(50) }
            }.padding(16)
        }
        .refreshable { await load() }
        .svBackdrop().navigationTitle(tr("Dataset")).navigationBarTitleDisplayMode(.inline).toolbarBackground(SV.bg, for: .navigationBar)
        .task { await load() }
        .sheet(item: $open) { p in
            VenueDatasetCard(api: api, owner: data?.owner, product: p, onPictures: { open = nil; Task { try? await Task.sleep(nanoseconds: 600_000_000); teach = p } }, onChange: { open = nil; Task { await load() } })
        }
        .sheet(item: $teach) { p in ProductTeachView(api: api, owner: data?.owner, productId: p.id, name: p.name) { Task { await load() } } }
    }
    private func grid(_ list: [VenueDataset.Product], _ owner: String) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 100, maximum: 180), spacing: 10)], spacing: 10) {
            ForEach(list) { p in
                Button { open = p } label: {
                    ProductTile(api: api, id: p.id, name: p.name, owner: owner) { Text(!p.recognise ? tr("Removed") : p.measured.map(GoFormat.percent) ?? tr("%d pictures", p.full + p.half + p.empty)).foregroundStyle(!p.recognise ? SV.textSecondary : p.good ? SV.ok : SV.warn) }
                        .overlay(alignment: .topTrailing) { if p.recognise { TaughtSign(ready: p.ready && (p.measured == nil || p.good)).padding(8) } }
                }.buttonStyle(SVPressStyle())
            }
        }
    }
    private func load() async { do { data = try await api.venueDataset(venue.id); error = nil } catch { if !Task.isCancelled { self.error = goMessage(error) } } }
}

private struct VenueDatasetCard: View {
    let api: BackendAPI
    let owner: String?
    let product: VenueDataset.Product
    let onPictures: () -> Void
    let onChange: () -> Void
    @State private var busy = false
    @State private var error: String?
    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                ProductArt(api: api, id: product.id, name: product.name, owner: owner, symbol: 60).frame(height: 190).clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
                VStack(spacing: 6) { Text(product.name).font(.title3.weight(.semibold)).foregroundStyle(.white).multilineTextAlignment(.center); GoPill(text: product.isDefault ? tr("Default dataset") : tr("Own drink"), color: SV.accent) }
                VStack(spacing: 11) {
                    fact(tr("Recognised correctly"), product.measured.map(GoFormat.percent) ?? tr("Not measured yet"), product.good ? SV.ok : SV.warn)
                    fact(tr("Full"), "\(product.full)"); fact(tr("Half full"), "\(product.half)"); fact(tr("Empty"), "\(product.empty)")
                    fact(tr("Price"), product.priced ? tr("Entered") : tr("Missing: not counted yet"), product.priced ? .white : SV.warn)
                }.svCard()
                if let error { Text(error).font(.footnote).foregroundStyle(SV.warn) }
                if !product.isDefault { Button { onPictures() } label: { Label(tr("Take pictures"), systemImage: "camera.fill") }.buttonStyle(SVPrimaryButtonStyle()) }
                Button { set(!product.recognise) } label: { Text(product.recognise ? tr("Remove from recognition") : tr("Add to recognition again")).foregroundStyle(product.recognise ? SV.danger : SV.accent) }.buttonStyle(SVSecondaryButtonStyle()).disabled(busy)
                Text(product.recognise ? tr("The cameras of this venue stop looking for it. The product, its price and past sales stay.") : tr("The cameras of this venue do not look for it.")).font(.footnote).foregroundStyle(SV.textSecondary).multilineTextAlignment(.center)
            }.padding(20)
        }.svBackdrop().modalRoot().presentationDetents([.large])
    }
    private func fact(_ k: String, _ v: String, _ color: Color = .white) -> some View { HStack { Text(k).foregroundStyle(SV.textSecondary); Spacer(); Text(v).foregroundStyle(color) }.font(.subheadline) }
    private func set(_ on: Bool) { Task { busy = true; do { try await api.setRecognised(product.id, on); onChange() } catch { self.error = goMessage(error) }; busy = false } }
}
