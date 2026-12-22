import Foundation

/// A location (bar, restaurant, shop) owned by the signed-in owner. The UI still calls it a "venue".
struct LocationInfo: Decodable, Identifiable {
    let id: String
    let name: String
    let code: String?
}

struct CameraOption: Decodable, Identifiable, Hashable {
    let id: String
    let name: String
    let kind: String
}

/// Minimal PostgREST client (Supabase) authenticated with the signed-in user's JWT.
final class BackendAPI {
    let auth: AuthStore
    /// Set for an employee: their own short-lived token instead of the owner's session.
    private let employeeToken: String?
    init(auth: AuthStore, employeeToken: String? = nil) { self.auth = auth; self.employeeToken = employeeToken }

    func accessToken() async throws -> String { if let employeeToken { return employeeToken }; return try await auth.validAccessToken() }
    /// First folder of private images: the business the images belong to.
    func imageOwner() async throws -> String {
        if let employeeToken { guard let id = await AuthStore.jwtClaims(employeeToken)?["owner_id"] as? String else { throw BackendError.notSignedIn }; return id }
        guard let id = await auth.session?.userId else { throw BackendError.notSignedIn }
        return id
    }

    func send(method: String, path: String, query: [URLQueryItem] = [], body: Data? = nil, prefer: String? = nil) async throws -> Data {
        guard let base = SupabaseConfig.baseString, let key = SupabaseConfig.anonKey,
              var comps = URLComponents(string: base + "/rest/v1/" + path) else { throw BackendError.notConfigured }
        if !query.isEmpty { comps.queryItems = query }
        guard let url = comps.url else { throw BackendError.invalidResponse }
        let token = try await accessToken()
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.timeoutInterval = 25
        request.setValue(key, forHTTPHeaderField: "apikey")
        request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let prefer = prefer { request.setValue(prefer, forHTTPHeaderField: "Prefer") }
        request.httpBody = body
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw BackendError.invalidResponse }
        guard (200..<300).contains(http.statusCode) else {
            let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
            let message = (json?["message"] as? String) ?? "Request failed (\(http.statusCode))."
            throw BackendError.http(http.statusCode, message)
        }
        return data
    }

    func listLocations(ownerId: String) async throws -> [LocationInfo] {
        let data = try await send(method: "GET", path: "locations", query: [
            URLQueryItem(name: "select", value: "id,name,code"),
            URLQueryItem(name: "owner_id", value: "eq." + ownerId),
            URLQueryItem(name: "is_active", value: "eq.true"),
            URLQueryItem(name: "order", value: "created_at.asc")
        ])
        return try JSONDecoder().decode([LocationInfo].self, from: data)
    }

    func listPhoneCameras(locationId: String) async throws -> [CameraOption] {
        let data = try await send(method: "GET", path: "cameras", query: [
            URLQueryItem(name: "select", value: "id,name,kind"),
            URLQueryItem(name: "location_id", value: "eq." + locationId),
            URLQueryItem(name: "kind", value: "eq.phone"),
            URLQueryItem(name: "is_active", value: "eq.true"),
            URLQueryItem(name: "order", value: "created_at.asc")
        ])
        return try JSONDecoder().decode([CameraOption].self, from: data)
    }

    /// Sends one on-device movement event to the trusted ingestion function.
    /// The Edge Function derives owner/location from the authenticated camera row.
    func ingestCameraEvent(cameraId: String, event: StoredEvent, locationId: String) async throws {
        guard let base = SupabaseConfig.baseString, let key = SupabaseConfig.anonKey,
              let url = URL(string: base + "/functions/v1/camera-activity-ingest") else { throw BackendError.notConfigured }
        let token = try await accessToken()
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let payload: [String: Any] = [
            "sourceEventId": event.id,
            "cameraId": cameraId,
            "locationId": locationId,
            "eventType": event.event.type.rawValue,
            "variantId": event.variantId.map { $0 as Any } ?? NSNull(),
            "confidence": min(1, max(0, event.event.confidence)),
            "occurredAt": formatter.string(from: event.occurredAt),
            "verification": event.operatorConfirmed ? "confirmed" : event.event.verification.rawValue
        ]
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 20
        request.setValue(key, forHTTPHeaderField: "apikey")
        request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: payload)
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw BackendError.invalidResponse }
        guard (200..<300).contains(http.statusCode) else {
            let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
            throw BackendError.http(http.statusCode, (json?["error"] as? String) ?? "Activity upload failed.")
        }
    }

    /// Makes sure the signed-in user has an owners row (the locations table points at it).
    func ensureOwner(userId: String, email: String?) async throws {
        let name = email?.split(separator: "@").first.map(String.init) ?? ""
        let body = try JSONSerialization.data(withJSONObject: ["id": userId, "display_name": name])
        _ = try await send(method: "POST", path: "owners",
                           query: [URLQueryItem(name: "on_conflict", value: "id")],
                           body: body, prefer: "resolution=ignore-duplicates,return=minimal")
    }

    func createLocation(ownerId: String, email: String?, name: String) async throws -> String {
        try await ensureOwner(userId: ownerId, email: email)
        let code = String(UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(8)).uppercased()
        let body = try JSONSerialization.data(withJSONObject: [
            "owner_id": ownerId, "code": code, "name": String(name.prefix(120))
        ])
        let data = try await send(method: "POST", path: "locations", body: body, prefer: "return=representation")
        guard let rows = (try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]],
              let id = rows.first?["id"] as? String else { throw BackendError.invalidResponse }
        return id
    }
}
