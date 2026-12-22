import XCTest
import SwiftUI
@testable import StockVision

/// Opens every owner tab against a stubbed server, so the real decoding, loading and layout code runs.
/// The sample data below exists only in this test target. Screenshots go to SCREENSHOT_DIR when CI sets it.
@MainActor
final class GoScreensTests: XCTestCase {
    private final class Stub: URLProtocol {
        nonisolated(unsafe) static var fail = false
        nonisolated(unsafe) static var seen: [String] = []
        override class func canInit(with request: URLRequest) -> Bool { request.url?.host == "stub.invalid" }
        override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
        override func stopLoading() {}
        override func startLoading() {
            let path = request.url!.path
            Self.seen.append(path)
            let (code, body): (Int, String) = Self.fail ? (500, "{}") : Self.reply(path)
            client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: code, httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data(body.utf8)); client?.urlProtocolDidFinishLoading(self)
        }
        static func iso(_ minutesAgo: Double) -> String {       // the format Postgres sends, with microseconds
            let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime]
            return f.string(from: Date().addingTimeInterval(-minutesAgo * 60)).replacingOccurrences(of: "Z", with: ".123456+00:00")
        }
        static func reply(_ path: String) -> (Int, String) {
            let a = "a1a1a1a1-0000-0000-0000-000000000001", b = "a2a2a2a2-0000-0000-0000-000000000001"
            func row(_ n: Int, _ cls: String, _ kind: String, _ product: String, _ min: Double, _ status: String) -> String {
                #"{"id":"d0000000-0000-4000-8000-00000000000\#(n)","location_id":"\#(a)","venue_name":"Central Café","camera_id":null,"camera_name":"Counter camera","product_name":\#(product),"classification":"\#(cls)","kind":"\#(kind)","title":"T","description":"D","occurred_at":"\#(iso(min))","confidence":0.94,"status":"\#(status)","has_recording":true}"#
            }
            switch path.components(separatedBy: "/").last ?? "" {
            case "dashboard_summary": return (200, #"{"currency":"EUR","sales_today":1248.5,"sales_today_count":312,"sales_yesterday":1115,"sales_48h":2732.4,"sales_48h_count":690,"sales_previous_48h":2590,"cameras_total":4,"cameras_online":3,"open_risks":2}"#)
            case "venue_overview": return (200, #"[{"id":"\#(a)","name":"Central Café","address":"Rruga B 12, Prishtina","timezone":"Europe/Belgrade","is_active":true,"recognition_enabled":true,"cameras_total":4,"cameras_online":3,"last_activity_at":"\#(iso(2))","open_risks":2},{"id":"\#(b)","name":"Riverside Lounge","address":null,"timezone":"Europe/Belgrade","is_active":false,"recognition_enabled":false,"cameras_total":0,"cameras_online":0,"last_activity_at":null,"open_risks":0}]"#)
            case "activity_counts": return (200, #"{"confirmed_sale":24,"suspicious":6,"action_required":2}"#)
            case "activity_page": return (200, "[" + [row(1, "confirmed_sale", "confirmed_sale", #""Cappuccino — 200 ml""#, 2, "resolved"), row(2, "suspicious", "disappeared", "null", 14, "open"),
                                                       row(3, "action_required", "disappeared", #""Coca-Cola — 330 ml""#, 65, "acknowledged"), row(4, "suspicious", "needs_review", "null", 300, "resolved")].joined(separator: ",") + "]")
            case "activity_detail": return (200, #"{"id":"d0000000-0000-4000-8000-000000000003","location_id":"\#(a)","venue_name":"Central Café","camera_id":null,"camera_name":"Counter camera","product_name":"Coca-Cola — 330 ml","classification":"action_required","kind":"disappeared","title":"Action Required","description":"D","occurred_at":"\#(iso(65))","confidence":0.88,"status":"acknowledged","fill_state":"full","recording":"available","recording_started_at":"\#(iso(66))","timeline":[{"at":"\#(iso(65))","action":"created","actor":"system"},{"at":"\#(iso(20))","action":"acknowledged","actor":"owner"}],"notes":[{"at":"\#(iso(20))","text":"Asked the morning shift."}],"related":[{"id":"d0000000-0000-4000-8000-000000000009","classification":"suspicious","title":"T","occurred_at":"\#(iso(200))","status":"open"}]}"#)
            case "cameras": return (200, #"[{"id":"c1","name":"Counter camera","kind":"rtsp","connection_state":"online","last_seen_at":"\#(iso(0.2))","last_health_check_at":"\#(iso(0.2))","is_active":true},{"id":"c2","name":"Entrance","kind":"onvif","connection_state":"online","last_seen_at":"\#(iso(30))","last_health_check_at":"\#(iso(30))","is_active":true},{"id":"c3","name":"Terrace","kind":"rtsp","connection_state":"unconfigured","last_seen_at":null,"last_health_check_at":null,"is_active":true}]"#)
            case "venues_with_pin": return (200, #"["\#(a)"]"#)
            case "verify_venue_pin": return (200, #"{"status":"wrong","left":4}"#)
            case "owners": return (200, #"[{"display_name":"Arta","currency":"EUR"}]"#)
            case "jpg", "venue.jpg", "profile.jpg": return (404, "{}")
            default: return (200, "[]")
            }
        }
    }

    private var api: BackendAPI!
    private let venue = "a1a1a1a1-0000-0000-0000-000000000001"

    override func setUp() async throws {
        URLProtocol.registerClass(Stub.self); Stub.fail = false; Stub.seen = []
        UserDefaults.standard.set("en", forKey: L10nKeys.language)
        api = BackendAPI(auth: AuthStore(testSession: AuthSession(accessToken: "t", refreshToken: "r", expiresAt: .distantFuture, userId: "aaaaaaaa-0000-0000-0000-000000000001", email: "arta@example.com")))
    }
    override func tearDown() async throws { URLProtocol.unregisterClass(Stub.self) }

    private func shoot<V: View>(_ name: String, _ view: V, seconds: Double = 2.5) async throws {
        let window = UIWindow(frame: UIScreen.main.bounds)
        window.windowScene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        window.rootViewController = UIHostingController(rootView: view.environmentObject(LanguageStore()))
        window.overrideUserInterfaceStyle = .dark
        window.makeKeyAndVisible()
        try await Task.sleep(nanoseconds: UInt64(seconds * 1e9))
        let image = UIGraphicsImageRenderer(bounds: window.bounds, format: { let f = UIGraphicsImageRendererFormat(); f.scale = 1.5; return f }()).image { _ in window.drawHierarchy(in: window.bounds, afterScreenUpdates: true) }
        window.isHidden = true
        if let dir = ProcessInfo.processInfo.environment["SCREENSHOT_DIR"] {
            try image.jpegData(compressionQuality: 0.8)?.write(to: URL(fileURLWithPath: dir).appendingPathComponent(name + ".jpg"))
        }
    }
    private func tabs(_ tab: AppTab) throws -> some View {
        GoTabsView(workspace: try Workspace.openVenue(id: venue, name: "Central Café", api: api, userId: "aaaaaaaa-0000-0000-0000-000000000001"), api: api, venueId: venue,
                   email: "arta@example.com", initialTab: tab, asksForNotifications: false, onOpenVenue: { _, _ in }, onSwitchVenue: {}, onSignOut: {})
            .environment(\.locale, GoFormat.locale)
    }

    func testServerDataDecodes() async throws {
        let s = try await api.dashboard(venueId: venue); XCTAssertEqual(s.sales48h, 2732.4); XCTAssertEqual(s.openRisks, 2)
        let list = try await api.activities(ActivityFilter()); XCTAssertEqual(list.count, 4)
        XCTAssertEqual(list[0].occurredAt.timeIntervalSinceNow, -120, accuracy: 5)
        let d = try await api.activity(id: "x"); XCTAssertEqual(d.related.count, 1); XCTAssertEqual(d.recording, "available")
        let cams = try await api.cameras(venueId: venue)
        XCTAssertEqual(cams.map { $0.isOnline }, [true, false, false], "a camera that stopped reporting is not online, whatever its last state says")
    }

    func testFailuresBecomePlainWords() {
        XCTAssertTrue(goMessage(BackendError.http(404, "Could not find the function public.venue_overview in the schema cache")).contains("database update"))
        XCTAssertFalse(goMessage(BackendError.http(500, "pg_catalog exploded")).contains("pg_"))
    }

    func testOldActivitiesDoNotPopUpAndErrorsShow() async throws {
        let store = GoStore(api: api, venueId: venue)
        await store.refresh()
        XCTAssertTrue(store.loaded); XCTAssertNil(store.banner, "only activities that arrive while the app is open are announced")
        Stub.fail = true; await store.refresh()
        XCTAssertNotNil(store.error); XCTAssertEqual(store.recent.count, 4, "the last known data stays on screen")
    }

    func testTranslationsKeepTheirPlaceholders() {
        for (code, table) in Translations.table { for (key, value) in table {
            let count = { (s: String) in s.components(separatedBy: "%").count }
            XCTAssertEqual(count(key), count(value), "\(code): \(key)")
        } }
    }

    private func database() throws -> LocalDatabase {
        let db = try LocalDatabase(appSupport: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)); try db.seedCategories(); return db
    }

    func testProductIsNameAndPrice() throws {
        let db = try database()
        try db.saveProduct(id: nil, name: "  Cappuccino ", price: 1.5)
        XCTAssertThrowsError(try db.saveProduct(id: nil, name: "cappuccino", price: 2), "no second product with the same name")
        XCTAssertThrowsError(try db.saveProduct(id: nil, name: " ", price: 2))
        var p = try XCTUnwrap(db.simpleProducts().first); XCTAssertEqual(p.name, "Cappuccino"); XCTAssertEqual(p.price, 1.5)
        try db.saveProduct(id: p.id, name: "Cappuccino", price: 1.8)
        let payload = try db.syncPayload(keys: try db.outboxKeys(), locationId: venue, ownerId: "o")
        XCTAssertEqual(payload["products"]?.count, 1); XCTAssertEqual(payload["product_variants"]?.count, 1)
        XCTAssertEqual(payload["location_products"]?.count, 1, "sent once, or the server refuses the batch")
        XCTAssertEqual(payload["location_products"]?.first?["selling_price"] as? Double, 1.8)
        XCTAssertEqual(try db.inventoryOverview().first?.variantName, "Cappuccino", "the technical variant name is never shown")
        // the server's copy comes back: another price wins, nothing is doubled, whatever the letter case of the id
        try db.clearOutbox(try db.outboxKeys())
        try db.applyRemote(products: [["id": p.id.uppercased(), "name": "Cappuccino", "is_active": true]], variants: [], inventory: [], movements: [], prices: [["product_id": p.id, "selling_price": 2.0]])
        XCTAssertEqual(try db.simpleProducts().count, 1); p = try XCTUnwrap(db.simpleProducts().first); XCTAssertEqual(p.price, 2)
        try db.archiveProduct(id: p.id); XCTAssertTrue(try db.simpleProducts().isEmpty)
    }

    func testPriceTyping() {
        XCTAssertEqual(ProductEditor.price("1,50"), 1.5); XCTAssertEqual(ProductEditor.price(" 2.255 "), 2.26); XCTAssertEqual(ProductEditor.price("0"), 0)
        for bad in ["", "1,2,3", "abc", "-1"] { XCTAssertNil(ProductEditor.price(bad), bad) }
    }

    func testPinRules() async throws {
        for weak in ["0000", "1234", "8765"] { XCTAssertTrue(VenuePinView.isWeak(weak), weak) }
        XCTAssertFalse(VenuePinView.isWeak("7391"))
        let r = try await api.verifyVenuePin(venue, "1111"); XCTAssertEqual(r.status, "wrong"); XCTAssertEqual(r.left, 4)
        let withPin = try await api.venuesWithPin(); XCTAssertEqual(withPin, [venue])
    }

    func testNotificationsOnlyForNewAndWanted() async throws {
        let list = try await api.activities(ActivityFilter()); let prefs = NotificationPrefs()
        XCTAssertTrue(GoNotifier.fresh(list, seen: nil, prefs: prefs).isEmpty, "the first check announces nothing")
        XCTAssertEqual(GoNotifier.fresh(list, seen: [list[1].id], prefs: prefs).map { $0.id }, [list[2].id, list[3].id], "sales are off by default, seen ones are skipped")
        var off = prefs; off.enabled = false; XCTAssertTrue(GoNotifier.fresh(list, seen: [], prefs: off).isEmpty)
    }

    func testScreens() async throws {
        try await shoot("1-dashboard", try tabs(.dashboard))
        try await shoot("2-activities", try tabs(.activities))
        try await shoot("3-camera", try tabs(.camera))
        try await shoot("4-venues", try tabs(.venues))
        try await shoot("5-settings", try tabs(.settings))
        let lang = LanguageStore()
        try await shoot("11-choose-venue", VenueGateView(auth: api.auth, api: api, onOpen: { _ in }, onSignOut: {}).environmentObject(lang))
        try await shoot("12-pin", VenuePinView(api: api, venue: VenueRef(id: venue, name: "Central Café"), onDone: {}, onCancel: {}, onForgot: {}))
        let db = try database()
        for (n, p) in [("Cappuccino", 1.5), ("Coca-Cola", 2), ("Macchiato", 1.2)] { try db.saveProduct(id: nil, name: n, price: p) }
        try await shoot("13-products", NavigationStack { GoProductsView(db: db, refreshToken: 0, currency: "EUR") })
        try await shoot("14-product", ProductEditor(db: db, product: try db.simpleProducts()[0], currency: "EUR", onChange: {}))
        try await shoot("6-detail", NavigationStack { ActivityDetailScreen(api: api, id: "x", onChange: {}) })
        try await shoot("7-schedule", NavigationStack { ScheduleScreen(store: GoStore(api: api, venueId: venue), venueId: venue) })
        UserDefaults.standard.set("sq", forKey: L10nKeys.language)
        try await shoot("8-dashboard-sq", try tabs(.dashboard))
        UserDefaults.standard.set("ar", forKey: L10nKeys.language)
        try await shoot("9-activities-ar", try tabs(.activities).environment(\.layoutDirection, .rightToLeft))
        Stub.fail = true
        try await shoot("10-error", try tabs(.dashboard))
        XCTAssertFalse(Stub.seen.isEmpty)
    }
}
