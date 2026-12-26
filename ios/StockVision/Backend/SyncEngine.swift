import Foundation
import GRDB

/// Keeps the on-device encrypted database and the shared location data in step.
/// Local edits are captured by SQLite triggers into an outbox, pushed to Supabase, and
/// the server copy is pulled back after realtime events (plus a 20 s safety poll).
/// Conflict rule: last write wins per row; unsent local edits are never overwritten by a pull.
@MainActor
final class SyncEngine: ObservableObject {
    @Published private(set) var status: String
    @Published private(set) var lastSync: Date?
    @Published private(set) var dataVersion = 0
    /// Counts realtime messages, so screens that read from the server know when to refresh.
    @Published private(set) var remoteTick = 0

    private let db: LocalDatabase
    private let api: BackendAPI?
    private let locationId: String
    private let ownerId: String
    private var loop: Task<Void, Never>?
    private var debounce: Task<Void, Never>?
    private var syncing = false
    private var lastHash = 0
    private var observation: AnyDatabaseCancellable?
    private let realtime = RealtimeListener()

    init(db: LocalDatabase, api: BackendAPI?, locationId: String, ownerId: String) {
        self.db = db; self.api = api; self.locationId = locationId; self.ownerId = ownerId
        self.status = api == nil ? tr("This device only") : tr("Connecting…")
    }

    func start() {
        guard let api = api, loop == nil else { return }
        observation = DatabaseRegionObservation(tracking: SQLRequest<Row>(sql: "SELECT * FROM sync_outbox"))
            .start(in: db.writer, onError: { _ in }, onChange: { [weak self] _ in
                Task { @MainActor in self?.scheduleSync() }
            })
        realtime.onChange = { [weak self] in
            Task { @MainActor in self?.remoteTick += 1; self?.scheduleSync() }
        }
        realtime.connect(tokenProvider: { [auth = api.auth] in try? await auth.validAccessToken() }, locationId: locationId)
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
            status = tr("Live · synced %@", Date().formatted(date: .omitted, time: .shortened))
            if changed { dataVersion += 1 }
        } catch {
            status = tr("Offline – changes sync when you reconnect")
        }
    }

    private func push(api: BackendAPI) async throws {
        let keys = try db.outboxKeys()
        if keys.isEmpty { return }
        let payload = try db.syncPayload(keys: keys, locationId: locationId, ownerId: ownerId)
        // Parents first: products -> variants -> per-location settings -> ledger events.
        let targets: [(table: String, conflict: String, prefer: String)] = [
            ("products", "id", "resolution=merge-duplicates,return=minimal"),
            ("product_variants", "id", "resolution=merge-duplicates,return=minimal"),
            ("location_products", "location_id,variant_id", "resolution=merge-duplicates,return=minimal"),
            ("inventory_events", "id", "resolution=ignore-duplicates,return=minimal")
        ]
        for target in targets {
            guard let rows = payload[target.table], !rows.isEmpty else { continue }
            let body = try JSONSerialization.data(withJSONObject: rows)
            _ = try await api.send(method: "POST", path: target.table,
                                   query: [URLQueryItem(name: "on_conflict", value: target.conflict)],
                                   body: body, prefer: target.prefer)
        }
        try db.clearOutbox(keys)
    }

    private func pull(api: BackendAPI) async throws -> Bool {
        let owned = [URLQueryItem(name: "owner_id", value: "eq." + ownerId), URLQueryItem(name: "select", value: "*")]
        let here = [URLQueryItem(name: "location_id", value: "eq." + locationId), URLQueryItem(name: "select", value: "*")]
        let productsData = try await api.send(method: "GET", path: "products", query: here)        // every product belongs to one venue
        let variantsData = try await api.send(method: "GET", path: "product_variants", query: owned)
        let inventoryData = try await api.send(method: "GET", path: "inventory", query: here)
        let movementsData = try await api.send(method: "GET", path: "inventory_events", query: here + [
            URLQueryItem(name: "event_type", value: "eq.adjustment"),
            URLQueryItem(name: "verification_status", value: "eq.confirmed"),
            URLQueryItem(name: "order", value: "occurred_at.desc"), URLQueryItem(name: "limit", value: "500")])

        let pricesData = try await api.send(method: "GET", path: "location_products", query: [
            URLQueryItem(name: "location_id", value: "eq." + locationId), URLQueryItem(name: "select", value: "product_id,selling_price"),
            URLQueryItem(name: "selling_price", value: "not.is.null"), URLQueryItem(name: "order", value: "variant_id")])

        func rows(_ data: Data) -> [[String: Any]] {
            ((try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]]) ?? []
        }
        guard (try? JSONSerialization.jsonObject(with: productsData)) is [[String: Any]] else { throw BackendError.invalidResponse }       // what is missing is removed below
        try db.applyRemote(products: rows(productsData), variants: rows(variantsData),
                           inventory: rows(inventoryData), movements: rows(movementsData), prices: rows(pricesData))

        var hasher = Hasher()
        hasher.combine(productsData); hasher.combine(variantsData)
        hasher.combine(inventoryData); hasher.combine(movementsData); hasher.combine(pricesData)
        let hash = hasher.finalize()
        defer { lastHash = hash }
        return hash != lastHash
    }
}
