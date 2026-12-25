import SwiftUI

/// The default products of the library arrive without a price. The owner enters it for what is sold and deletes the rest.
struct UnpricedProducts: View {
    struct Item: Identifiable, Equatable { let id: String; let name: String }
    let items: [Item]
    let api: BackendAPI?
    /// Only for the Super Admin.
    var owner: String?
    /// Products belong to all venues of an owner: what another one sells cannot be deleted here. Nil = not known, then nothing can.
    let elsewhere: Set<String>?
    let save: (Item, Double) async throws -> Void
    let remove: (Item) async throws -> Void
    /// After saving or deleting: read the list again.
    let onChange: () -> Void
    @State private var prices: [String: String] = [:]
    @State private var busy = false
    @State private var error: String?
    @State private var confirmAll = false
    @FocusState private var focus: String?
    private func mayGo(_ p: Item) -> Bool { elsewhere.map { !$0.contains(p.id.lowercased()) } ?? false }
    private var entered: Bool { items.contains { !(prices[$0.id] ?? "").trimmingCharacters(in: .whitespaces).isEmpty } }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(tr("Without a price: %d", items.count)).font(.headline).foregroundStyle(.white)
                Spacer()
                if items.contains(where: mayGo) { Button(tr("Delete all"), role: .destructive) { confirmAll = true }.font(.footnote.weight(.semibold)).foregroundStyle(SV.danger).disabled(busy) }
            }
            Text(tr("Enter the price of what you sell and delete the rest. Only products with a price are counted.")).font(.footnote).foregroundStyle(SV.textSecondary)
            VStack(spacing: 0) {
                ForEach(items) { p in
                    HStack(spacing: 12) {
                        ProductArt(api: api, id: p.id, name: p.name, owner: owner).frame(width: 44, height: 44).clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                        VStack(alignment: .leading, spacing: 2) {
                            Text(p.name).font(.subheadline.weight(.semibold)).foregroundStyle(.white).lineLimit(2)
                            if elsewhere != nil, !mayGo(p) { Text(tr("Sold at another venue")).font(.caption).foregroundStyle(SV.textSecondary) }
                        }.frame(maxWidth: .infinity, alignment: .leading)
                        TextField("0", text: Binding(get: { prices[p.id] ?? "" }, set: { prices[p.id] = $0 })).keyboardType(.decimalPad).multilineTextAlignment(.trailing).focused($focus, equals: p.id)
                            .foregroundStyle(.white).padding(10).frame(width: 84).background(SV.raised, in: RoundedRectangle(cornerRadius: 11, style: .continuous)).accessibilityLabel(tr("Price") + " " + p.name)
                        if mayGo(p) { Button { run { try await remove(p); prices[p.id] = nil } } label: { Image(systemName: "xmark").font(.footnote.weight(.bold)).foregroundStyle(SV.danger).frame(width: 34, height: 40).contentShape(Rectangle()) }.accessibilityLabel(tr("Remove %@", p.name)).disabled(busy) }
                    }.padding(.vertical, 8)
                    if p.id != items.last?.id { Divider().overlay(SV.stroke) }
                }
            }
            if let error { Text(error).font(.footnote).foregroundStyle(SV.warn) }
            Button { focus = nil; run(savePrices) } label: { if busy { ProgressView().tint(SV.onAccent) } else { Text(tr("Save prices")) } }.buttonStyle(SVPrimaryButtonStyle()).disabled(busy || !entered)
        }
        .buttonStyle(.plain).svCard()
        .confirmationDialog(tr("Delete all without a price?"), isPresented: $confirmAll, titleVisibility: .visible) {
            Button(tr("Delete all"), role: .destructive) { run { for p in items where mayGo(p) { try await remove(p) } } }
        } message: { Text(tr("You can add them again at any time.")) }
    }

    private func savePrices() async throws {
        var wrong = false
        for p in items {
            let text = (prices[p.id] ?? "").trimmingCharacters(in: .whitespaces)
            if text.isEmpty { continue }
            guard let value = ProductEditor.price(text) else { wrong = true; continue }
            try await save(p, value); prices[p.id] = nil
        }
        if wrong { error = tr("Some prices are not a number.") }
    }
    private func run(_ work: @escaping () async throws -> Void) {
        Task {
            busy = true; error = nil
            do { try await work() } catch { self.error = goMessage(error) }
            busy = false; onChange()
        }
    }
}

extension BackendAPI {
    /// Default products that are not for this venue. Nil without an answer.
    func hiddenProducts(venue: String) async -> Set<String>? {
        guard let data = try? await rpc("hidden_products", ["p_location": venue]), let ids = try? JSONDecoder().decode([String].self, from: data) else { return nil }
        return Set(ids.map { $0.lowercased() })
    }
    /// Products other venues of the same owner have a price for. Nil when it is not known, for example without a connection.
    func soldElsewhere(venue: String) async -> Set<String>? {
        guard let data = try? await rpc("sold_elsewhere", ["p_location": venue]), let ids = try? JSONDecoder().decode([String].self, from: data) else { return nil }
        return Set(ids.map { $0.lowercased() })
    }
}
