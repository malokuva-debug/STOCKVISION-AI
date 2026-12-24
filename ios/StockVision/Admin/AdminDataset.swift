import SwiftUI

/// Which restaurants have the trained default products of the library.
struct DatasetOverview: Decodable {
    struct Restaurant: Decodable, Identifiable {
        let id: String
        let name: String?
        let email: String
        let venues: [String]
        let have: Int
        let missing: Int
        let deleted: Int
        var title: String { name.flatMap { $0.isEmpty ? nil : $0 } ?? email }
        func matches(_ q: String) -> Bool { q.isEmpty || ([name ?? "", email] + venues).contains { $0.localizedStandardContains(q) } }
    }
    let ready: Int
    let tenants: [Restaurant]
}

extension BackendAPI {
    func datasetOverview() async throws -> DatasetOverview { try Self.goDecoder.decode(DatasetOverview.self, from: await rpc("admin_library_tenants")) }
    func importDataset(into ids: [String], deleted: Bool) async throws -> (restaurants: Int, products: Int) {
        struct Reply: Decodable { let tenants: Int; let products: Int }
        let r = try JSONDecoder().decode(Reply.self, from: await rpc("admin_import_library", ["p_owners": ids, "p_deleted": deleted]))
        return (r.tenants, r.products)
    }
}

/// AI > Import default dataset: search, filter, select restaurants, apply.
struct AdminDatasetView: View {
    let api: BackendAPI
    private enum Filter: CaseIterable, Hashable {
        case all, without, with
        var title: String { switch self { case .all: return tr("All"); case .without: return tr("Without dataset"); case .with: return tr("With dataset") } }
        func includes(_ r: DatasetOverview.Restaurant) -> Bool { switch self { case .all: return true; case .without: return r.have == 0; case .with: return r.have > 0 } }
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
    /// How many products this restaurant would get.
    private func open(_ r: DatasetOverview.Restaurant) -> Int { r.missing + (deleted ? r.deleted : 0) }
    private var selected: [String] { restaurants.filter { chosen.contains($0.id) && open($0) > 0 }.map { $0.id } }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 14) {
                GoHeader(title: tr("Import default dataset"), subtitle: data.map { tr("%d trained products in the library", $0.ready) } ?? "")
                if let error { GoErrorBar(message: error) { Task { await load() } } }
                if let done { Label(done, systemImage: "checkmark.circle.fill").font(.footnote).foregroundStyle(SV.ok) }
                if let data {
                    if data.ready == 0 {
                        GoEmpty(icon: "cup.and.saucer", title: tr("No trained products yet"), text: tr("Add drinks to the library first: at least 5 full and 3 empty pictures each."))
                        NavigationLink { LibraryView(api: api) } label: { SettingsRow(icon: "cup.and.saucer.fill", color: SV.accent, title: tr("Product library")).svCard(padding: 0) }.buttonStyle(SVPressStyle())
                    } else { content }
                } else if error == nil { ProgressView().tint(SV.accent).frame(maxWidth: .infinity).padding(50) }
            }.padding(16)
        }
        .scrollDismissesKeyboard(.immediately)
        .refreshable { await load() }
        .svBackdrop().navigationBarTitleDisplayMode(.inline).toolbarBackground(SV.bg, for: .navigationBar)
        .task { await load() }
    }

    @ViewBuilder private var content: some View {
        Text(tr("Selected restaurants get the trained products they do not have yet. They only enter the prices.")).font(.footnote).foregroundStyle(SV.textSecondary)
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(SV.textSecondary)
            TextField(tr("Search restaurants"), text: $search).autocorrectionDisabled()
            if !search.isEmpty { Button { search = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(SV.textSecondary) }.accessibilityLabel(tr("Clear search")) }
        }.padding(12).background(SV.surface, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
        ScrollView(.horizontal, showsIndicators: false) { HStack(spacing: 8) { ForEach(Filter.allCases, id: \.self) { chip($0) } } }
        let can = shown.filter { open($0) > 0 }.map { $0.id }, every = !can.isEmpty && can.allSatisfy(chosen.contains)
        if !can.isEmpty {
            Button(every ? tr("Select none") : tr("Select all (%d)", can.count)) { if every { chosen.subtract(can) } else { chosen.formUnion(can) } }.font(.footnote.weight(.semibold)).tint(SV.accent).frame(maxWidth: .infinity, alignment: .trailing)
        }
        if shown.isEmpty { Text(tr("Nothing found")).font(.footnote).foregroundStyle(SV.textSecondary).frame(maxWidth: .infinity).padding(24) }
        VStack(spacing: 0) {
            ForEach(shown) { r in
                Button { if chosen.contains(r.id) { chosen.remove(r.id) } else { chosen.insert(r.id) } } label: { line(r) }.buttonStyle(.plain).disabled(open(r) == 0 || working)
                if r.id != shown.last?.id { SettingsDivider() }
            }
        }.svCard(padding: 0)
        Toggle(isOn: $deleted) {
            VStack(alignment: .leading, spacing: 3) { Text(tr("Also bring back deleted products")).foregroundStyle(.white); Text(tr("Products a restaurant deleted because it does not sell them.")).font(.caption).foregroundStyle(SV.textSecondary) }
        }.tint(SV.accent).svCard()
        Button { Task { await apply() } } label: { if working { ProgressView().tint(SV.onAccent) } else { Text(selected.isEmpty ? tr("Select restaurants") : tr("Apply to %d restaurants", selected.count)) } }
            .buttonStyle(SVPrimaryButtonStyle()).disabled(selected.isEmpty || working)
    }
    private func chip(_ f: Filter) -> some View {
        Button { filter = f } label: {
            Text("\(f.title) (\(restaurants.filter(f.includes).count))").font(.footnote.weight(.semibold)).foregroundStyle(filter == f ? SV.onAccent : .white).padding(.horizontal, 16).padding(.vertical, 9)
                .background(filter == f ? SV.accent : SV.surface, in: Capsule()).overlay(Capsule().stroke(SV.stroke, lineWidth: 1))
        }.buttonStyle(.plain).accessibilityAddTraits(filter == f ? .isSelected : [])
    }
    private func line(_ r: DatasetOverview.Restaurant) -> some View {
        let on = chosen.contains(r.id) && open(r) > 0
        return HStack(spacing: 13) {
            Image(systemName: on ? "checkmark.square.fill" : "square").font(.title3).foregroundStyle(on ? SV.accent : SV.textSecondary).opacity(open(r) == 0 ? 0.35 : 1)
            VStack(alignment: .leading, spacing: 3) {
                Text(r.title).foregroundStyle(.white).lineLimit(1)
                Text(r.venues.joined(separator: ", ")).font(.caption).foregroundStyle(SV.textSecondary).lineLimit(2)
                if r.deleted > 0 { Text(tr("%d deleted by the restaurant", r.deleted)).font(.caption).foregroundStyle(SV.textSecondary) }
            }
            Spacer(minLength: 8)
            GoPill(text: tr("%@ of %@", "\(r.have)", "\(data?.ready ?? 0)"), color: r.have == 0 ? SV.warn : r.missing > 0 ? SV.accent : SV.ok)
        }.padding(14).contentShape(Rectangle()).accessibilityElement(children: .combine).accessibilityAddTraits(on ? .isSelected : [])
    }

    private func load() async { do { data = try await api.datasetOverview(); error = nil } catch { if !Task.isCancelled { self.error = goMessage(error) } } }
    private func apply() async {
        working = true; error = nil; done = nil
        defer { working = false }
        do {
            let r = try await api.importDataset(into: selected, deleted: deleted)
            chosen = []; done = tr("%d products imported into %d restaurants.", r.products, r.restaurants); await load()
        } catch { self.error = goMessage(error) }
    }
}
