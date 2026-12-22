import Foundation

/// One open venue: a local encrypted copy with live sync.
@MainActor
final class Workspace {
    let db: LocalDatabase
    let sync: SyncEngine
    let venueId: String?
    let venueName: String
    let api: BackendAPI?

    private init(db: LocalDatabase, sync: SyncEngine, venueId: String?, venueName: String, api: BackendAPI?) {
        self.db = db; self.sync = sync; self.venueId = venueId; self.venueName = venueName; self.api = api
    }

    private static func supportDirectory() throws -> URL {
        try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
    }

    static func openVenue(id: String, name: String, api: BackendAPI, userId: String) throws -> Workspace {
        let db = try LocalDatabase(appSupport: try supportDirectory(), fileName: "venue-\(id).sqlite")
        try db.seedCategories()
        let sync = SyncEngine(db: db, api: api, locationId: id, ownerId: userId)
        sync.start()
        return Workspace(db: db, sync: sync, venueId: id, venueName: name, api: api)
    }

    func close() { sync.stop() }
}
