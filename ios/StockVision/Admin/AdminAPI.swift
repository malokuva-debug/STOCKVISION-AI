import Foundation

// Super Admin: the people who run Gastro Smart. The server refuses every call below for anyone else, and never sends sales.

struct AdminTenant: Decodable, Identifiable, Equatable {
    let id: String, name: String
    let email: String?
    let status: String
    let confirmed: Bool?             // accepted the invitation
    let setupDone: Bool?
    let language: String?
    let announcements: Bool?
    let services: [String]
    let createdAt: Date
    let lastSignInAt: Date?
    let venues: Int, workers: Int, camerasTotal: Int, camerasOnline: Int, openRisks: Int
}
struct AdminCamera: Decodable, Identifiable, Equatable {
    let id: String, name: String, kind: String
    let gatewayId: String?
    let hasAddress: Bool?
    let online: Bool
    let state: String
    let lastError: String?
    let lastSeenAt: Date?
}
struct AdminGateway: Decodable, Identifiable, Equatable { let id: String, name: String; let online: Bool; let lastSeenAt: Date?; let version: String? }
struct AdminVenue: Decodable, Identifiable, Equatable {
    let id: String, name: String
    let address: String?
    let isActive: Bool, hasPin: Bool
    let products: Int?
    let gateways: [AdminGateway]
    let cameras: [AdminCamera]
}
struct AdminWorker: Decodable, Identifiable, Equatable { let id: String, name: String, venue: String; let active: Bool }
struct AIRules: Decodable, Equatable {
    var saleConfidence: Double, reviewConfidence: Double, stableMs: Double, repeatLimit: Double, repeatHours: Double
    var json: [String: Any] { ["sale_confidence": saleConfidence, "review_confidence": reviewConfidence, "stable_ms": stableMs, "repeat_limit": repeatLimit, "repeat_hours": repeatHours] }
}
struct AdminTenantDetail: Decodable, Equatable {
    let id: String, name: String
    let email: String?
    let status: String
    let confirmed: Bool?
    let setupDone: Bool?
    let language: String?
    let announcements: Bool?
    let services: [String]
    let maxVenues: Int
    var teaches: Bool?               // the owner may take the pictures for the camera too
    let note: String
    let ai: AIRules
    let aiCustom: Bool
    let venues: [AdminVenue]
    let workers: [AdminWorker]
    let encrypted: Bool?             // the customer has an own key for names and notes
}
struct AdminSystem: Decodable {
    struct Problem: Decodable { let tenantId: String, tenant: String, venue: String, camera: String, state: String; let error: String?; let lastSeenAt: Date? }
    struct Entry: Decodable { let at: Date; let action: String; let tenant: String? }
    let ai: AIRules
    let tenantsActive: Int, tenantsPending: Int, camerasTotal: Int, camerasOnline: Int, gatewaysTotal: Int, gatewaysOnline: Int, deletionsFailed: Int, recordingsOverdue: Int
    let cameraProblems: [Problem]
    /// Missing until the database has migration 0026.
    struct SilentBox: Decodable { let tenantId: String; let tenant: String?; let venue: String; let box: String; let lastSeenAt: Date?; let toldAt: Date? }
    struct Alerts: Decodable, Equatable { var on: Bool; var language: String }
    var boxesOffline: [SilentBox]?
    var alerts: Alerts?
    let log: [Entry]
}
struct GatewaySecret: Decodable { let id: String, token: String }

extension BackendAPI {
    func adminTenants() async throws -> [AdminTenant] { try Self.goDecoder.decode([AdminTenant].self, from: await rpc("admin_tenants")) }
    func adminTenant(_ id: String) async throws -> AdminTenantDetail { try Self.goDecoder.decode(AdminTenantDetail.self, from: await rpc("admin_tenant", ["p_owner": id])) }
    func adminSystem() async throws -> AdminSystem { try Self.goDecoder.decode(AdminSystem.self, from: await rpc("admin_system")) }
    func adminSetAlerts(_ a: AdminSystem.Alerts) async throws { _ = try await rpc("admin_set_alerts", ["p_on": a.on, "p_language": a.language]) }
    func adminSetTenant(_ id: String, status: String, services: [String], maxVenues: Int, note: String) async throws {
        _ = try await rpc("admin_set_tenant", ["p_owner": id, "p_status": status, "p_services": services, "p_max_venues": maxVenues, "p_note": note])
    }
    func adminSetAI(_ owner: String?, _ rules: AIRules?) async throws {
        _ = try await rpc("admin_set_ai", ["p_owner": owner, "p_ai": rules?.json])
    }
    func adminCreateGateway(venue: String, name: String) async throws -> GatewaySecret { try JSONDecoder().decode(GatewaySecret.self, from: await rpc("admin_create_gateway", ["p_location": venue, "p_name": name])) }
    func adminDeleteGateway(_ id: String) async throws { _ = try await rpc("admin_delete_gateway", ["p_id": id]) }
    func adminSaveCamera(id: String?, venue: String, name: String, kind: String, gateway: String?, url: String?) async throws {
        _ = try await rpc("admin_save_camera", ["p_location": venue, "p_name": name, "p_kind": kind, "p_gateway": gateway, "p_url": url, "p_id": id])
    }
    func adminRemoveCamera(_ id: String) async throws { _ = try await rpc("admin_remove_camera", ["p_id": id]) }
    func adminResetVenuePin(_ venue: String) async throws { _ = try await rpc("admin_reset_venue_pin", ["p_location": venue]) }

    func adminResetPassword(_ owner: String) async throws -> String { try await adminAuth(["action": "reset_password", "ownerId": owner]) }
    private func adminAuth(_ body: [String: Any]) async throws -> String {
        struct R: Decodable { let password: String }
        return try JSONDecoder().decode(R.self, from: await raw("POST", "/functions/v1/platform-admin", body: try JSONSerialization.data(withJSONObject: body))).password
    }
}
