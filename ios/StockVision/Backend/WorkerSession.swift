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
    let employeeName: String?

    var isExpired: Bool { expiresAt <= Date() }
    func allows(_ permission: String) -> Bool { !isExpired && permissions.contains(permission) }
}

@MainActor
final class WorkerSessionStore: ObservableObject {
    @Published private(set) var session: WorkerSession?
    private let key = "stockvision-worker-session-v1"

    init() {
        if let data = KeychainStore.load(account: key),
           let saved = try? JSONDecoder().decode(WorkerSession.self, from: data), !saved.isExpired {
            session = saved
        } else {
            KeychainStore.delete(account: key)
        }
    }

    func signIn(locationId: String, pin: String, deviceId: String) async throws {
        guard let base = SupabaseConfig.baseString, let anon = SupabaseConfig.anonKey,
              let url = URL(string: base + "/functions/v1/employee-pin-login") else {
            throw BackendError.notConfigured
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 20
        request.setValue(anon, forHTTPHeaderField: "apikey")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: [
            "locationId": locationId, "pin": pin, "deviceId": deviceId
        ])
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw BackendError.invalidResponse }
        let payload = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        guard (200..<300).contains(http.statusCode), let token = payload["token"] as? String,
              let seconds = payload["expiresInSeconds"] as? NSNumber,
              let location = payload["location"] as? [String: Any],
              let returnedId = location["id"] as? String,
              let returnedName = location["name"] as? String else {
            let message = payload["error"] as? String ?? "Employee sign-in failed (\(http.statusCode))."
            throw BackendError.http(http.statusCode, message)
        }
        // Do not trust a response for a different venue than the one selected by the user.
        guard returnedId.lowercased() == locationId.lowercased() else { throw BackendError.invalidResponse }
        let employee = payload["employee"] as? [String: Any]
        let grants = Set(payload["permissions"] as? [String] ?? [])
        let newSession = WorkerSession(accessToken: token,
            expiresAt: Date().addingTimeInterval(seconds.doubleValue),
            locationId: returnedId, locationName: returnedName, permissions: grants,
            employeeId: employee?["id"] as? String, employeeName: (employee?["name"] as? String) ?? (employee?["id"] as? String).flatMap { WorkerNames.name($0) })
        session = newSession
        if let encoded = try? JSONEncoder().encode(newSession) { KeychainStore.save(encoded, account: key) }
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
