import Foundation
import GRDB

/// Keeps the on-device encrypted database and the shared venue data in step.
/// Local edits are captured by SQLite triggers into an outbox, pushed to Supabase, and
/// the server copy is pulled back after realtime events (plus a 20 s safety poll).
/// Conflict rule: last write wins per row; unsent local edits are never overwritten by a pull.
@MainActor
final class SyncEngine: ObservableObject {
    @Published private(set) var status: String
    @Published private(set) var lastSync: Date?
    @Published private(set) var dataVersion = 0

    private let db: LocalDatabase
    private let api: BackendAPI?
    private let venueId: String
    private let userId: String
    private var loop: Task<Void, Never>?
    private var debounce: Task<Void, Never>?
    private var syncing = false
    private var lastHash = 0
    private var observation: AnyDatabaseCancellable?
    private let realtime = RealtimeListener()

    init(db: LocalDatabase, api: BackendAPI?, venueId: String, userId: String) {
        self.db = db; self.api = api; self.venueId = venueId; self.userId = userId
        self.status = api == nil ? "This device only" : "Connecting…"
    }

    func start() {
        guard let api = api, loop == nil else { return }
        observation = DatabaseRegionObservation(tracking: SQLRequest<Row>(sql: "SELECT * FROM sync_outbox"))
            .start(in: db.writer, onError: { _ in }, onChange: { [weak self] _ in
                Task { @MainActor in self?.scheduleSync() }
            })
        realtime.onChange = { [weak self] in
            Task { @MainActor in self?.scheduleSync() }
        }
        realtime.connect(tokenProvider: { [auth = api.auth] in try? await auth.validAccessToken() }, venueId: venueId)
        loop = Task { [weak self] in
            await self?.syncNow()
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 20_000_000_000)
                await self?.syncNow()
            }
        }
    }

    func stop() {
        loop?.cancel(); loop = nil
        debounce?.cancel(); debounce = nil
        observation?.cancel(); observation = nil
        realtime.disconnect()
    }

    private func scheduleSync() {
        debounce?.cancel()
        debounce = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 400_000_000)
            if !Task.isCancelled { await self?.syncNow() }
        }
    }

    func syncNow() async {
        guard let api = api, !syncing else { return }
        syncing = true
        defer { syncing = false }
        do {
            try await push(api: api)
            let changed = try await pull(api: api)
            lastSync = Date()
            status = "Live · synced " + Date().formatted(date: .omitted, time: .shortened)
            if changed { dataVersion += 1 }
        } catch {
            status = "Offline – changes sync when you reconnect"
        }
    }

    private func push(api: BackendAPI) async throws {
        let keys = try db.outboxKeys()
        if keys.isEmpty { return }
        let payload = try db.syncPayload(keys: keys, venueId: venueId, userId: userId)
        for table in ["products", "product_variants", "inventory", "stock_movements"] {
            guard let rows = payload[table], !rows.isEmpty else { continue }
            let body = try JSONSerialization.data(withJSONObject: rows)
            let prefer = table == "stock_movements" ? "resolution=ignore-duplicates,return=minimal" : "resolution=merge-duplicates,return=minimal"
            _ = try await api.send(method: "POST", path: table, query: [URLQueryItem(name: "on_conflict", value: "id")], body: body, prefer: prefer)
        }
        try db.clearOutbox(keys)
    }

    private func pull(api: BackendAPI) async throws -> Bool {
        let base = [URLQueryItem(name: "venue_id", value: "eq." + venueId), URLQueryItem(name: "select", value: "*")]
        let productsData = try await api.send(method: "GET", path: "products", query: base)
        let variantsData = try await api.send(method: "GET", path: "product_variants", query: base)
        let inventoryData = try await api.send(method: "GET", path: "inventory", query: base)
        let movementsData = try await api.send(method: "GET", path: "stock_movements", query: base + [
            URLQueryItem(name: "order", value: "created_at.desc"), URLQueryItem(name: "limit", value: "500")])

        func rows(_ data: Data) -> [[String: Any]] {
            ((try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]]) ?? []
        }
        try db.applyRemote(products: rows(productsData), variants: rows(variantsData),
                           inventory: rows(inventoryData), movements: rows(movementsData))

        var hasher = Hasher()
        hasher.combine(productsData); hasher.combine(variantsData)
        hasher.combine(inventoryData); hasher.combine(movementsData)
        let hash = hasher.finalize()
        defer { lastHash = hash }
        return hash != lastHash
    }
}
