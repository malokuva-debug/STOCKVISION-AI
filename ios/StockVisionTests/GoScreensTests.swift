import XCTest
import SwiftUI
@testable import StockVision

/// Opens every owner tab against a stubbed server, so the real decoding, loading and layout code runs.
/// The sample data below exists only in this test target. Screenshots go to SCREENSHOT_DIR when CI sets it.
@MainActor
final class GoScreensTests: XCTestCase {
    private final class Stub: URLProtocol {
        nonisolated(unsafe) static var fail = false
        nonisolated(unsafe) static var closed = false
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
            func sub(_ id: String, _ name: String, _ state: String, _ open: Int) -> String {
                #"{"location_id":"\#(id)","venue":"\#(name)","state":"\#(state)","until":\#(state == "none" ? "null" : "\"\(iso(-20000))\""),"auto_renew":true,"cameras":2,"monthly":200,"currency":"EUR","open_amount":\#(open),"due_at":\#(open == 0 ? "null" : "\"\(iso(state == "unpaid" ? 60 : -9000))\""),"payments":[{"id":1002,"kind":"month","from":"\#(iso(3000))","to":"\#(iso(-20000))","cameras":2,"amount":200,"currency":"EUR","status":"open","due_at":"\#(iso(-9000))","closed_at":null},{"id":1001,"kind":"gift","from":"\#(iso(50000))","to":"\#(iso(3000))","cameras":1,"amount":0,"currency":"EUR","status":"waived","due_at":"\#(iso(50000))","closed_at":"\#(iso(50000))"}],"tenant_id":"t","tenant":"Kafe Group"}"#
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
            case "my_subscriptions": return (200, #"{"contact":"+383 44 000 000","base":150,"camera":50,"currency":"EUR","venues":[\#(sub(a, "Central Café", Self.closed ? "unpaid" : "active", 200)),\#(sub(b, "Riverside Lounge", "none", 0))]}"#)
            case "admin_billing": return (200, #"{"settings":{"base":150,"camera":50,"included":1,"grace_days":7,"trial_days":0,"currency":"EUR","contact":""},"monthly_total":350,"received_this_month":150,"venues":[\#(sub(a, "Central Café", "active", 200)),\#(sub(b, "Riverside Lounge", "none", 0))]}"#)
            case "gateway_outages": return (200, #"[{"id":"o1","kind":"network","started_at":"\#(iso(400))","ended_at":"\#(iso(320))"},{"id":"o2","kind":"power","started_at":"\#(iso(900))","ended_at":"\#(iso(870))"}]"#)
            case "admin_dataset_venues": return (200, #"{"ready":12,"tenants":[{"id":"\#(a)","name":"Kafe Group","email":"arta@example.com","venues":[{"id":"v1","name":"Central Café","have":0,"missing":12,"deleted":0},{"id":"v2","name":"Riverside","have":3,"missing":9,"deleted":0}]},{"id":"\#(b)","name":null,"email":"b@example.com","venues":[{"id":"v3","name":"Bar Blu","have":12,"missing":0,"deleted":0}]}]}"#)
            case "admin_venue_dataset": return (200, #"{"owner":"\#(a)","missing":12,"deleted":0,"products":[{"id":"p1","name":"Coca-Cola 220ml","default":true,"recognise":true,"priced":true,"full":20,"half":8,"empty":10,"ready":true,"measured":0.968},{"id":"p2","name":"Boza","default":false,"recognise":false,"priced":false,"full":2,"half":0,"empty":1,"ready":false,"measured":null}]}"#)
            case "admin_own_products": return (200, #"[{"id":"p9","name":"Boza","owner_id":"\#(a)","tenant":"Kafe Group","full":2,"half":0,"empty":1,"ready":false}]"#)
            case "admin_import_dataset": return (200, #"{"venues":2,"products":21}"#)
            case "admin_products": return (200, #"[{"id":"p1","name":"Espresso","price":1.2},{"id":"p2","name":"Cola","price":null}]"#)
            case "account-link": return (200, #"{"type":"invite","token_hash":"abc"}"#)
            case "admin_mail": return (200, #"{"host":"smtp.gmail.com","port":2525,"security":"starttls","username":"team@example.com","from_email":"team@example.com","from_name":"Gastro Smart","has_password":true}"#)
            case "admin_announcement_audience": return (200, #"{"sq":12,"en":3}"#)
            case "admin_announcements": return (200, #"[{"id":"n1","title":"Monthly reports are here","created_at":"\#(iso(90))","sent":14,"waiting":0,"failed":[{"name":"New Bar","error":"recipient"}]},{"id":"n2","title":"Maintenance on Sunday","created_at":"\#(iso(4000))","sent":9,"waiting":6,"failed":[]}]"#)
            case "platform-admin": return (200, #"{"to":"team@example.com","left":0,"html":"<p>x</p>","reason":"not_set_up","id":"\#(a)","emailed":false,"code":"123456","link":"https://stub.invalid/functions/v1/open?t=x&k=invite"}"#)
            case "verify": return (200, #"{"access_token":"h.\#(Data(#"{"sub":"u1","email":"new@example.com"}"#.utf8).base64EncodedString().replacingOccurrences(of: "=", with: "")).s","refresh_token":"r","expires_in":3600}"#)
            case "my_account": return (200, #"{"role":"super_admin","status":"active","services":[],"must_change_password":false}"#)
            case "admin_tenants": return (200, #"[{"id":"\#(a)","name":"Kafe Group","email":"arta@example.com","status":"active","services":["cameras","workers"],"created_at":"\#(iso(9000))","last_sign_in_at":null,"venues":2,"workers":3,"cameras_total":4,"cameras_online":3,"open_risks":1},{"id":"\#(b)","name":"New Bar","email":"b@example.com","status":"active","confirmed":false,"setup_done":false,"services":[],"created_at":"\#(iso(5))","last_sign_in_at":"\#(iso(4))","venues":0,"workers":0,"cameras_total":0,"cameras_online":0,"open_risks":0}]"#)
            case "admin_tenant": return (200, #"{"id":"\#(a)","name":"Kafe Group","email":"arta@example.com","status":"active","services":["cameras","workers"],"max_venues":14,"note":"","ai":{"sale_confidence":0.9,"review_confidence":0.5,"stable_ms":3000,"repeat_limit":3,"repeat_hours":24},"ai_custom":false,"venues":[{"id":"\#(a)","name":"Central Café","address":null,"is_active":true,"has_pin":true,"gateways":[{"id":"gw-1","name":"Main gateway","online":true,"last_seen_at":"\#(iso(0.1))","version":"0.5.0"}],"cameras":[{"id":"c1","name":"Counter","kind":"rtsp","gateway_id":"gw-1","has_address":true,"online":true,"state":"online","last_error":null,"last_seen_at":"\#(iso(0.1))"},{"id":"c2","name":"Terrace","kind":"onvif","gateway_id":null,"has_address":null,"online":false,"state":"unconfigured","last_error":null,"last_seen_at":null}]}],"workers":[{"id":"w1","name":"Ben","venue":"Central Café","active":true}]}"#)
            case "admin_system": return (200, #"{"ai":{"sale_confidence":0.9,"review_confidence":0.5,"stable_ms":3000,"repeat_limit":3,"repeat_hours":24},"tenants_active":1,"tenants_pending":1,"cameras_total":4,"cameras_online":3,"gateways_total":1,"gateways_online":1,"deletions_failed":0,"recordings_overdue":0,"camera_problems":[{"tenant_id":"\#(a)","tenant":"Kafe Group","venue":"Central Café","camera":"Terrace","state":"offline","error":"NO_PICTURES","last_seen_at":"\#(iso(90))"}],"log":[{"at":"\#(iso(3))","action":"tenant.changed","tenant":"Kafe Group","details":{}}]}"#)
            case "locations": return (200, #"[{"name":"Central Café","address":"Rruga B 12"}]"#)
            case "products": return (200, #"[{"id":"p1","name":"Cappuccino","location_products":[{"selling_price":1.5}]}]"#)
            case "owners": return (200, #"[{"display_name":"Arta","currency":"EUR"}]"#)
            case "jpg", "venue.jpg", "profile.jpg": return (404, "{}")
            default: return (200, "[]")
            }
        }
    }

    private var api: BackendAPI!
    private let venue = "a1a1a1a1-0000-0000-0000-000000000001"

    override func setUp() async throws {
        URLProtocol.registerClass(Stub.self); Stub.fail = false; Stub.closed = false; Stub.seen = []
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
        let set = try await api.datasetOverview(); XCTAssertEqual(set.tenants[0].venues[1].missing, 9); XCTAssertEqual(set.tenants[1].title, "b@example.com")
        let known = try await api.venueDataset(venue); XCTAssertTrue(known.products[0].good && known.products[0].isDefault); XCTAssertNil(known.products[1].measured)
        let own = try await api.ownProducts(); XCTAssertEqual(own[0].ownerId, venue); let done = try await api.importDataset(into: ["v1"], deleted: false); XCTAssertEqual(done.products, 21)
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

    private var employee: WorkerSession {
        let claims = Data(#"{"owner_id":"aaaaaaaa-0000-0000-0000-000000000001"}"#.utf8).base64EncodedString().replacingOccurrences(of: "=", with: "")
        return WorkerSession(accessToken: "h.\(claims).s", expiresAt: Date().addingTimeInterval(3600), locationId: venue, locationName: "Central Café", permissions: ["activities.view", "activities.acknowledge", "camera.view", "inventory.view"], employeeId: "e", employeeName: "Ben")
    }

    func testThreeRoles() async throws {
        let me = try await api.account(); XCTAssertEqual(me.role, .superAdmin)
        let tenants = try await api.adminTenants(); XCTAssertEqual(tenants.map { $0.confirmed }, [nil, false])
        let t = try await api.adminTenant(venue); XCTAssertEqual(t.venues[0].cameras.count, 2); XCTAssertEqual(t.ai.stableMs, 3000); XCTAssertEqual(t.ai.json.count, 5)
        let s = try await api.adminSystem(); XCTAssertEqual(s.cameraProblems.count, 1); XCTAssertEqual(s.log.count, 1)
        let store = EmployeeStore(session: employee); await store.refresh()
        XCTAssertNil(store.error); XCTAssertFalse(store.ended); XCTAssertEqual(store.recent.count, 4); XCTAssertEqual(store.products.first?.name, "Cappuccino")
        let folder = try await store.api.imageOwner(); XCTAssertEqual(folder, "aaaaaaaa-0000-0000-0000-000000000001")
    }

    func testSubscriptionClosesTheVenue() async throws {
        let mine = try await api.subscriptions(); XCTAssertEqual(mine?.venues.map { $0.state }, ["active", "none"]); XCTAssertEqual(mine?.venues[0].payments.count, 2)
        let all = try await api.adminBilling(); XCTAssertEqual(all.monthlyTotal, 350); XCTAssertEqual(all.settings.graceDays, 7)
        let store = GoStore(api: api, venueId: venue); await store.refresh()
        XCTAssertEqual(store.subscription?.isOn, true); XCTAssertEqual(store.recent.count, 4)
        Stub.closed = true; Stub.seen = []; await store.refresh()
        XCTAssertEqual(store.subscription?.state, "unpaid"); XCTAssertFalse(Stub.seen.contains { $0.contains("activity_page") }, "a closed venue asks for nothing else")
    }

    func testInvitationSignsInAndAsksForAPassword() async throws {
        let auth = AuthStore(testSession: AuthSession(accessToken: "", refreshToken: "", expiresAt: .distantPast, userId: "", email: nil)); auth.signOut()
        try await auth.accept(kind: "invite", link: "abc")
        XCTAssertEqual(auth.session?.email, "new@example.com"); XCTAssertTrue(auth.mustChoosePassword, "no way past choosing a password")
        auth.passwordChosen(); XCTAssertFalse(auth.mustChoosePassword); auth.signOut()
        let invite = try await api.adminInvite(name: "Bar", email: "new@example.com", language: "sq"); XCTAssertEqual(invite.code, "123456"); XCTAssertFalse(invite.emailed)
        let products = try await api.adminProducts(venue); XCTAssertEqual(products.map { $0.price }, [1.2, nil])
    }

    func testAnnouncementDraft() async throws {
        var d = AnnouncementDraft(); d.main = "en"; XCTAssertNotNil(d.problem)
        d.texts["en"] = AnnouncementText(title: "Hi", body: "Text"); XCTAssertNil(d.problem)
        d.texts["sq"] = AnnouncementText(title: "Lajm"); XCTAssertNotNil(d.problem, "half written")
        d.texts["sq"] = AnnouncementText(); XCTAssertNil(d.problem); XCTAssertEqual((d.json["texts"] as? [String: Any])?.keys.sorted(), ["en"])
        d.texts["en"]?.button = "Open"; XCTAssertNotNil(d.problem); d.url = "http://x.com"; XCTAssertNotNil(d.problem); d.url = "https://x.com"; XCTAssertNil(d.problem)
        try await api.adminCreateAnnouncement(d); var left = -1; try await api.adminSendAnnouncement(d.id) { left = $0 }; XCTAssertEqual(left, 0)
        let mail = try await api.adminMail(); XCTAssertTrue(mail.hasPassword); XCTAssertEqual(mail.port, 2525); XCTAssertEqual(mail.fromName, "Gastro Smart")
        XCTAssertEqual(CustomerLanguage.all, ["sq", "en"], "Albanian first"); XCTAssertEqual(AppLanguage.valid("de"), "sq")
    }

    func testPriceTyping() {
        XCTAssertEqual(ProductEditor.price("1,50"), 1.5); XCTAssertEqual(ProductEditor.price(" 2.256 "), 2.26); XCTAssertEqual(ProductEditor.price("0"), 0)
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
        let shared = GoStore(api: api, venueId: venue); await shared.refresh()
        let space = try Workspace.openVenue(id: venue, name: "Central Café", api: api, userId: "aaaaaaaa-0000-0000-0000-000000000001")
        try await shoot("4-venue", NavigationStack { VenueDetailScreen(store: shared, workspace: space, venueId: venue, openWorkspace: { _, _ in }, openActivities: { _ in }, onSignOut: {}) })
        try await shoot("4-venue-details", NavigationStack { VenueInfoScreen(store: shared, venueId: venue, openWorkspace: { _, _ in }, openActivities: { _ in }) })
        try await shoot("26-admin-dataset", NavigationStack { AdminDatasetView(api: api) })
        try await shoot("28-venue-dataset", NavigationStack { VenueDatasetView(api: api, venue: VenueRef(id: venue, name: "Central Café")) })
        try await shoot("27-admin-own", NavigationStack { AdminOwnProductsView(api: api) })
        let lang = LanguageStore()
        try await shoot("11-choose-venue", VenueGateView(auth: api.auth, api: api, onOpen: { _ in }, onSignOut: {}).environmentObject(lang))
        try await shoot("12-pin", VenuePinView(api: api, venue: VenueRef(id: venue, name: "Central Café"), onDone: {}, onCancel: {}, onForgot: {}))
        let db = try database()
        for (n, p) in [("Cappuccino", 1.5), ("Coca-Cola", 2), ("Macchiato", 1.2)] { try db.saveProduct(id: nil, name: n, price: p) }
        try await shoot("13-products", NavigationStack { GoProductsView(db: db, refreshToken: 0, currency: "EUR") })
        try await shoot("14-product", ProductEditor(db: db, product: try db.simpleProducts()[0], currency: "EUR", onChange: {}))
        for (n, t) in [("20-admin-tenants", AdminShellView.Tab.tenants), ("21-admin-system", .system), ("22-admin-ai", .ai), ("23-admin-account", .account)] { try await shoot(n, AdminShellView(api: api, email: "team@example.com", initialTab: t, onSignOut: {})) }
        try await shoot("24-admin-tenant", NavigationStack { AdminTenantView(api: api, id: venue) })
        try await shoot("25-admin-venue", NavigationStack { AdminVenueView(api: api, tenantId: venue, venueId: venue) })
        for (n, t) in [("30-employee", EmployeeShellView.Tab.home), ("31-employee-activities", .activities), ("32-employee-account", .account)] { try await shoot(n, EmployeeShellView(session: employee, initialTab: t, onSignOut: {})) }
        try await shoot("33-paused", AccountClosedView(status: "suspended", email: "arta@example.com", onRetry: {}, onSignOut: {}))
        try await shoot("40-admin-billing", AdminShellView(api: api, email: nil, initialTab: .billing, onSignOut: {}))
        try await shoot("41-admin-subscription", NavigationStack { AdminSubscriptionView(api: api, venueId: venue) })
        try await shoot("42-subscription", NavigationStack { OwnerSubscriptionScreen(api: api) })
        Stub.closed = true; try await shoot("43-closed", try tabs(.dashboard)); Stub.closed = false
        let store = AuthStore(testSession: AuthSession(accessToken: "", refreshToken: "", expiresAt: .distantPast, userId: "", email: nil)); store.signOut()
        try await shoot("50-login", LoginView(auth: store, worker: WorkerSessionStore()))
        for s in AdminSetupView.Step.allCases { try await shoot("51-setup-\(s.rawValue)", AdminSetupView(api: api, tenantId: s == .tenant ? nil : venue, step: s, onClose: {})) }
        try await shoot("60-invite", InviteCard(api: api, ownerId: venue, email: "new@example.com", result: try await api.adminInviteAgain(venue, byHand: true)).padding().svBackdrop())
        try await shoot("61-mail", NavigationStack { AdminMailView(api: api) })
        try await shoot("62-announcements", NavigationStack { AdminAnnouncementsView(api: api) })
        var draft = AnnouncementDraft(); draft.main = "en"; draft.texts["en"] = AnnouncementText(title: "Monthly reports are here", body: "From today you find a monthly report in Settings.")
        try await shoot("63-announcement", AnnouncementEditor(api: api, draft: draft, onClose: {}))
        try await shoot("6-detail", NavigationStack { ActivityDetailScreen(api: api, id: "x", onChange: {}) })
        try await shoot("7-schedule", NavigationStack { ScheduleScreen(store: GoStore(api: api, venueId: venue), venueId: venue) })
        UserDefaults.standard.set("sq", forKey: L10nKeys.language)
        try await shoot("8-dashboard-sq", try tabs(.dashboard))
        try await shoot("9-tenants-sq", AdminShellView(api: api, email: "team@example.com", onSignOut: {}))
        for s in AdminSetupView.Step.allCases { try await shoot("9-setup-sq-\(s.rawValue)", AdminSetupView(api: api, tenantId: s == .tenant ? nil : venue, step: s, onClose: {})) }
        try await shoot("9-language", LanguagePickerView(store: LanguageStore()))
        Stub.fail = true
        try await shoot("10-error", try tabs(.dashboard))
        XCTAssertFalse(Stub.seen.isEmpty)
    }
}
