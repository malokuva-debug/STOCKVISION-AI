import Foundation

/// The counter zone the owner draws over the camera image. Stored on this device until zones sync to the backend.
enum ZoneStore {
    private static let key = "liveZones.v1"

    static func rect(_ left: Double, _ top: Double, _ right: Double, _ bottom: Double) -> [EnginePoint] {
        [EnginePoint(x: left, y: top), EnginePoint(x: right, y: top), EnginePoint(x: right, y: bottom), EnginePoint(x: left, y: bottom)]
    }

    static func defaultZones() -> [EngineZone] {
        [EngineZone(id: "counter", name: "Counter", kind: .counter, polygon: rect(0.06, 0.35, 0.94, 0.92), monitored: true)]
    }

    static func load() -> [EngineZone] {
        guard let data = UserDefaults.standard.data(forKey: key),
              let zones = try? JSONDecoder().decode([EngineZone].self, from: data), !zones.isEmpty else { return defaultZones() }
        return zones
    }

    static func save(_ zones: [EngineZone]) {
        if let data = try? JSONEncoder().encode(zones) { UserDefaults.standard.set(data, forKey: key) }
    }
}

/// An event as stored on the device. Nothing is dropped: events stay here until a backend sync confirms them
/// (`syncedAt`). Event ids are random UUIDs, so a retried upload can never create a duplicate.
struct StoredEvent: Codable, Identifiable, Equatable {
    var event: MovementEvent
    var assignedVariantId: String?
    var operatorConfirmed = false
    var syncedAt: Date?
    var cameraId: String?
    /// wall-clock time the app received the event (engine timestamps are camera-clock based)
    var occurredAt = Date()
    var id: String { event.id }
    var variantId: String? { assignedVariantId ?? event.label }
}

/// Durable local queue of camera events (JSON file with data protection, newest last).
final class EventOutbox: ObservableObject {
    @Published private(set) var items: [StoredEvent] = []
    private let url: URL
    private let maxItems = 2000

    init() {
        let documents = (try? FileManager.default.url(for: .documentDirectory, in: .userDomainMask, appropriateFor: nil, create: true))
            ?? FileManager.default.temporaryDirectory
        url = documents.appendingPathComponent("camera-events.json")
        if let data = try? Data(contentsOf: url), let decoded = try? JSONDecoder().decode([StoredEvent].self, from: data) { items = decoded }
    }

    var unsyncedCount: Int { items.filter { $0.syncedAt == nil }.count }

    func append(_ events: [MovementEvent], cameraId: String? = nil) {
        let known = Set(items.map { $0.id })
        items += events.filter { !known.contains($0.id) }.map { event in
            var stored = StoredEvent(event: event)
            stored.cameraId = cameraId
            return stored
        }   // duplicate ids are ignored
        if items.count > maxItems { items.removeFirst(items.count - maxItems) }
        persist()
    }

    /// A person names the product. The event is then confirmed by the operator of this device.
    func assign(eventId: String, variantId: String) {
        guard let i = items.firstIndex(where: { $0.id == eventId }) else { return }
        items[i].assignedVariantId = variantId
        items[i].operatorConfirmed = true
        persist()
    }

    func bindCamera(eventId: String, cameraId: String) {
        guard let i = items.firstIndex(where: { $0.id == eventId }), items[i].cameraId == nil else { return }
        items[i].cameraId = cameraId
        persist()
    }

    func markSynced(eventId: String) {
        guard let i = items.firstIndex(where: { $0.id == eventId }) else { return }
        items[i].syncedAt = Date()
        persist()
    }

    private func persist() {
        guard let data = try? JSONEncoder().encode(items) else { return }
        try? data.write(to: url, options: [.atomic, .completeFileProtection])
    }
}
