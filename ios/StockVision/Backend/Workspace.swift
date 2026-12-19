import Foundation

/// One open data set: either this device only, or a shared venue (local encrypted copy + live sync).
@MainActor
final class Workspace {
    let db: LocalDatabase
    let sync: SyncEngine
    let venueId: String?
    let venueName: String
    let api: BackendAPI?

    var isOffline: Bool { venueId == nil }

    private init(db: LocalDatabase, sync: SyncEngine, venueId: String?, venueName: String, api: BackendAPI?) {
        self.db = db; self.sync = sync; self.venueId = venueId; self.venueName = venueName; self.api = api
    }

    private static func supportDirectory() throws -> URL {
        try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
    }

    /// Single-device mode (the original local database file).
    static func openOffline() throws -> Workspace {
        let db = try LocalDatabase(appSupport: try supportDirectory())
        try db.seedCategories()
        let sync = SyncEngine(db: db, api: nil, venueId: "", userId: "")
        return Workspace(db: db, sync: sync, venueId: nil, venueName: "This device", api: nil)
    }

    static func openVenue(id: String, name: String, api: BackendAPI, userId: String) throws -> Workspace {
        let db = try LocalDatabase(appSupport: try supportDirectory(), fileName: "venue-\(id).sqlite")
        try db.seedCategories()
        let sync = SyncEngine(db: db, api: api, venueId: id, userId: userId)
        sync.start()
        return Workspace(db: db, sync: sync, venueId: id, venueName: name, api: api)
    }

    func close() { sync.stop() }

    func fetchJoinCode() async -> String? {
        guard let api = api, let venueId = venueId else { return nil }
        return try? await api.joinCode(venueId: venueId)
    }
}
