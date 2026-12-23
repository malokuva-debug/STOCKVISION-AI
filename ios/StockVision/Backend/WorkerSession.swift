import Foundation
import Combine

/// Short-lived venue-scoped employee session returned by employee-pin-login.
/// Stored separately from the owner's GoTrue session.
struct WorkerSession: Codable, Equatable {
    let accessToken: String
    let expiresAt: Date
    let locationId: String
    let locationName: String
    let permissions: Set<String>
    let employeeId: String?
    /// Only when the owner's names are not encrypted; otherwise the app shows the email.
    let employeeName: String?
    var employeeEmail: String?

    var isExpired: Bool { expiresAt <= Date() }
    func allows(_ permission: String) -> Bool { !isExpired && permissions.contains(permission) }
}

@MainActor
final class WorkerSessionStore: ObservableObject {
    @Published private(set) var session: WorkerSession?
    private let key = "stockvision-worker-session-v1"

    init() {
        WorkerAccess.forgetOldVersions()
        if let data = KeychainStore.load(account: key),
           let saved = try? JSONDecoder().decode(WorkerSession.self, from: data), !saved.isExpired {
            session = saved
        } else {
            KeychainStore.delete(account: key)
        }
    }

    /// Signs in with email and PIN. Somebody who works at several venues gets them back to choose from, and calls again with one.
    func signIn(email: String, pin: String, venueId: String? = nil) async throws -> [WorkerAccess.Venue] {
        struct Reply: Decodable {
            struct Employee: Decodable { let id: String; let name: String? }
            let venues: [WorkerAccess.Venue]?, token: String?, expiresInSeconds: Double?, location: WorkerAccess.Venue?, permissions: [String]?, employee: Employee?
        }
        let address = email.trimmingCharacters(in: .whitespaces).lowercased()
        var body: [String: Any] = ["email": address, "pin": pin]
        if let venueId { body["locationId"] = venueId }
        let reply = try JSONDecoder().decode(Reply.self, from: await WorkerAccess.call("employee-pin-login", body))
        if let venues = reply.venues, venueId == nil { return venues }
        guard let token = reply.token, let seconds = reply.expiresInSeconds, let place = reply.location else { throw BackendError.invalidResponse }
        // Do not trust a response for a different venue than the one that was chosen.
        if let venueId, venueId.lowercased() != place.id.lowercased() { throw BackendError.invalidResponse }
        let new = WorkerSession(accessToken: token, expiresAt: Date().addingTimeInterval(seconds), locationId: place.id, locationName: place.name, permissions: Set(reply.permissions ?? []),
                                employeeId: reply.employee?.id, employeeName: reply.employee?.name, employeeEmail: address)
        session = new
        if let encoded = try? JSONEncoder().encode(new) { KeychainStore.save(encoded, account: key) }
        return []
    }

    func signOut() {
        session = nil
        KeychainStore.delete(account: key)
    }

    func require(_ permission: String) throws {
        guard let session, !session.isExpired, session.allows(permission) else {
            signOut()
            throw BackendError.http(403, "Your employee session is expired or does not include this permission.")
        }
    }
}
