import SwiftUI

/// Which venues have the trained default products of the library.
struct DatasetOverview: Decodable {
    struct Venue: Decodable, Identifiable { let id: String; let name: String; let have: Int; let missing: Int; let deleted: Int }
    struct Restaurant: Decodable, Identifiable {
        let id: String
        let name: String?
        let email: String
        let venues: [Venue]
        var title: String { name.flatMap { $0.isEmpty ? nil : $0 } ?? email }
        func matches(_ q: String) -> Bool { q.isEmpty || ([name ?? "", email] + venues.map { $0.name }).contains { $0.localizedStandardContains(q) } }
    }
    let ready: Int
    let tenants: [Restaurant]
}

/// A drink a venue added itself. The cameras of that customer know it by its own pictures.
struct OwnProduct: Decodable, Identifiable { let id: String; let name: String; let ownerId: String; let tenant: String; let full: Int; let half: Int; let empty: Int; let ready: Bool }

extension BackendAPI {
    func datasetOverview() async throws -> DatasetOverview { try Self.goDecoder.decode(DatasetOverview.self, from: await rpc("admin_dataset_venues")) }
    func importDataset(into venues: [String], deleted: Bool) async throws -> (venues: Int, products: Int) {
        struct Reply: Decodable { let venues: Int; let products: Int }
        let r = try JSONDecoder().decode(Reply.self, from: await rpc("admin_import_dataset", ["p_venues": venues, "p_deleted": deleted]))
        return (r.venues, r.products)
    }
    func ownProducts() async throws -> [OwnProduct] { try Self.goDecoder.decode([OwnProduct].self, from: await rpc("admin_own_products")) }
}

/// AI > Import default dataset: search, filter, select restaurants or single venues, apply.
struct AdminDatasetView: View {
    let api: BackendAPI
    private enum Filter: CaseIterable, Hashable {
        case all, without, with
        var title: String { switch self { case .all: return tr("All"); case .without: return tr("Without dataset"); case .with: return tr("With dataset") } }
        func includes(_ r: DatasetOverview.Restaurant) -> Bool { switch self { case .all: return true; case .without: return r.venues.contains { $0.have == 0 }; case .with: return r.venues.contains { $0.have > 0 } } }
    }
    @State private var data: DatasetOverview?
    @State private var filter = Filter.all
    @State private var search = ""
    @State private var chosen: Set<String> = []
    @State private var deleted = false
    @State private var working = false
    @State private var error: String?
    @State private var done: String?

    private var restaurants: [DatasetOverview.Restaurant] { data?.tenants ?? [] }
    private var shown: [DatasetOverview.Restaurant] { let q = search.trimmingCharacters(in: .whitespaces); return restaurants.filter { filter.includes($0) && $0.matches(q) } }
    /// The venues that would get something.
    private func open(_ v: DatasetOverview.Venue) -> Bool { v.missing + (deleted ? v.deleted : 0) > 0 }
    private func open(in list: [DatasetOverview.Restaurant]) -> [String] { list.flatMap { $0.venues }.filter { open($0) }.map { $0.id } }
    private var selected: [String] { open(in: restaurants).filter(chosen.contains) }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 14) {
                GoHeader(title: "", subtitle: data.map { tr("%d trained products in the library", $0.ready) } ?? "")
                if let error { GoErrorBar(message: error) { Task { await load() } } }
                if let done { Label(done, systemImage: "checkmark.circle.fill").font(.footnote).foregroundStyle(SV.ok) }
                if let data {
                    if data.ready == 0 {
                        GoEmpty(icon: "cup.and.saucer", title: tr("No trained products yet"), text: tr("Photograph the drinks in the library, then run “Save and measure dataset” on GitHub. Drinks recognised at 93% or better can be imported."))
                        NavigationLink { LibraryView(api: api) } label: { SettingsRow(icon: "cup.and.saucer.fill", color: SV.accent, title: tr("Product library")).svCard(padding: 0) }.buttonStyle(SVPressStyle())
                    } else { content }
                } else if error == nil { ProgressView().tint(SV.accent).frame(maxWidth: .infinity).padding(50) }
            }.padding(16)
        }
        .scrollDismissesKeyboard(.immediately)
        .refreshable { await load() }
        .svBackdrop().navigationTitle(tr("Import default dataset")).navigationBarTitleDisplayMode(.inline).toolbarBackground(SV.bg, for: .navigationBar)
        .task { await load() }
    }

    @ViewBuilder private var content: some View {
        Text(tr("Selected venues get the trained products they do not have yet. They only enter the prices.")).font(.footnote).foregroundStyle(SV.textSecondary)
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(SV.textSecondary)
            TextField(tr("Search restaurants"), text: $search).autocorrectionDisabled()
            if !search.isEmpty { Button { search = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(SV.textSecondary) }.accessibilityLabel(tr("Clear search")) }
        }.padding(12).background(SV.surface, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
        ScrollView(.horizontal, showsIndicators: false) { HStack(spacing: 8) { ForEach(Filter.allCases, id: \.self) { chip($0) } } }
        let can = open(in: shown), every = !can.isEmpty && can.allSatisfy(chosen.contains)
        if !can.isEmpty {
            Button(every ? tr("Select none") : tr("Select all (%d)", can.count)) { set(can, !every) }.font(.footnote.weight(.semibold)).tint(SV.accent).frame(maxWidth: .infinity, alignment: .trailing)
        }
        if shown.isEmpty { Text(tr("Nothing found")).font(.footnote).foregroundStyle(SV.textSecondary).frame(maxWidth: .infinity).padding(24) }
        VStack(spacing: 0) {
            ForEach(shown) { r in
                restaurant(r)
                if r.id != shown.last?.id { SettingsDivider() }
            }
        }.svCard(padding: 0)
        Toggle(isOn: $deleted) {
            VStack(alignment: .leading, spacing: 3) { Text(tr("Also bring back deleted products")).foregroundStyle(.white); Text(tr("Products a restaurant deleted because it does not sell them.")).font(.caption).foregroundStyle(SV.textSecondary) }
        }.tint(SV.accent).svCard()
        Button { Task { await apply() } } label: { if working { ProgressView().tint(SV.onAccent) } else { Text(selected.isEmpty ? tr("Select venues") : tr("Apply to %d venues", selected.count)) } }
            .buttonStyle(SVPrimaryButtonStyle()).disabled(selected.isEmpty || working)
    }
    private func chip(_ f: Filter) -> some View {
        Button { filter = f } label: {
            Text("\(f.title) (\(restaurants.filter(f.includes).count))").font(.footnote.weight(.semibold)).foregroundStyle(filter == f ? SV.onAccent : .white).padding(.horizontal, 16).padding(.vertical, 9)
                .background(filter == f ? SV.accent : SV.surface, in: Capsule()).overlay(Capsule().stroke(SV.stroke, lineWidth: 1))
        }.buttonStyle(.plain).accessibilityAddTraits(filter == f ? .isSelected : [])
    }
    private func set(_ ids: [String], _ on: Bool) { if on { chosen.formUnion(ids) } else { chosen.subtract(ids) } }
    @ViewBuilder private func restaurant(_ r: DatasetOverview.Restaurant) -> some View {
        let single = r.venues.count == 1 ? r.venues.first : nil
        line(open(in: [r]), title: r.title, detail: single?.name ?? tr("%d venues", r.venues.count), venue: single)
        if single == nil { ForEach(r.venues) { v in line(open(v) ? [v.id] : [], title: v.name, detail: nil, venue: v).padding(.leading, 34) } }
    }
    private func line(_ ids: [String], title: String, detail: String?, venue: DatasetOverview.Venue?) -> some View {
        let n = ids.filter(chosen.contains).count, on = n > 0 && n == ids.count
        return Button { set(ids, !on) } label: {
            HStack(spacing: 13) {
                Image(systemName: on ? "checkmark.square.fill" : n > 0 ? "minus.square.fill" : "square").font(.title3).foregroundStyle(n > 0 ? SV.accent : SV.textSecondary).opacity(ids.isEmpty ? 0.35 : 1)
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).fontWeight(detail == nil ? .regular : .semibold).foregroundStyle(.white).lineLimit(1)
                    if let detail { Text(detail).font(.caption).foregroundStyle(SV.textSecondary).lineLimit(1) }
                    if let venue, venue.deleted > 0 { Text(tr("%d deleted by the restaurant", venue.deleted)).font(.caption).foregroundStyle(SV.textSecondary) }
                }
                Spacer(minLength: 8)
                if let venue { GoPill(text: tr("%@ of %@", "\(venue.have)", "\(data?.ready ?? 0)"), color: venue.have == 0 ? SV.warn : venue.missing > 0 ? SV.accent : SV.ok) }
            }.padding(.horizontal, 14).padding(.vertical, detail == nil ? 10 : 14).contentShape(Rectangle())
        }.buttonStyle(.plain).disabled(ids.isEmpty || working).accessibilityElement(children: .combine).accessibilityAddTraits(on ? .isSelected : [])
    }

    private func load() async { do { data = try await api.datasetOverview(); error = nil } catch { if !Task.isCancelled { self.error = goMessage(error) } } }
    private func apply() async {
        working = true; error = nil; done = nil
        defer { working = false }
        do {
            let r = try await api.importDataset(into: selected, deleted: deleted)
            chosen = []; done = tr("%d products imported into %d venues.", r.products, r.venues); await load()
        } catch { self.error = goMessage(error) }
    }
}

/// AI > Own drinks of the venues: tapping one adds pictures for that customer.
struct AdminOwnProductsView: View {
    let api: BackendAPI
    @State private var list: [OwnProduct]?
    @State private var error: String?
    @State private var teach: OwnProduct?
    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 14) {
                GoHeader(title: "", subtitle: tr("Not in the default dataset. The cameras know them by the pictures taken for that customer."))
                if let error { GoErrorBar(message: error) { Task { await load() } } }
                if let list {
                    if list.isEmpty { GoEmpty(icon: "cup.and.saucer", title: tr("No own drinks yet"), text: tr("They appear here when a venue adds a drink that is not in the default dataset.")) }
                    else {
                        VStack(spacing: 0) {
                            ForEach(list) { p in
                                Button { teach = p } label: {
                                    HStack(spacing: 13) {
                                        ProductArt(api: api, id: p.id, name: p.name, owner: p.ownerId).frame(width: 44, height: 44).clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                                        VStack(alignment: .leading, spacing: 3) { Text(p.name).fontWeight(.semibold).foregroundStyle(.white).lineLimit(2); Text(p.tenant).font(.caption).foregroundStyle(SV.textSecondary).lineLimit(1) }
                                        Spacer(minLength: 8)
                                        GoPill(text: p.ready ? tr("Trained") : tr("%d pictures", p.full + p.half + p.empty), color: p.ready ? SV.ok : SV.warn)
                                    }.padding(12).contentShape(Rectangle())
                                }.buttonStyle(.plain)
                                if p.id != list.last?.id { SettingsDivider() }
                            }
                        }.svCard(padding: 0)
                    }
                } else if error == nil { ProgressView().tint(SV.accent).frame(maxWidth: .infinity).padding(50) }
            }.padding(16)
        }
        .refreshable { await load() }
        .svBackdrop().navigationTitle(tr("Own drinks of the venues")).navigationBarTitleDisplayMode(.inline).toolbarBackground(SV.bg, for: .navigationBar)
        .task { await load() }
        .sheet(item: $teach) { p in ProductTeachView(api: api, owner: p.ownerId, productId: p.id, name: p.name) { Task { await load() } } }
    }
    private func load() async { do { list = try await api.ownProducts(); error = nil } catch { if !Task.isCancelled { self.error = goMessage(error) } } }
}
