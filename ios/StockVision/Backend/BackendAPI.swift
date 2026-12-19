import Foundation

struct VenueMembership: Decodable, Identifiable {
    struct VenueInfo: Decodable {
        let id: String
        let name: String
        let join_code: String?
    }
    let role: String
    let venues: VenueInfo
    var id: String { venues.id }
}

/// Minimal PostgREST client (Supabase) authenticated with the signed-in user's JWT.
final class BackendAPI {
    let auth: AuthStore
    init(auth: AuthStore) { self.auth = auth }

    func send(method: String, path: String, query: [URLQueryItem] = [], body: Data? = nil, prefer: String? = nil) async throws -> Data {
        guard let base = SupabaseConfig.baseString, let key = SupabaseConfig.anonKey,
              var comps = URLComponents(string: base + "/rest/v1/" + path) else { throw BackendError.notConfigured }
        if !query.isEmpty { comps.queryItems = query }
        guard let url = comps.url else { throw BackendError.invalidResponse }
        let token = try await auth.validAccessToken()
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

    func listVenues(userId: String) async throws -> [VenueMembership] {
        let data = try await send(method: "GET", path: "venue_members", query: [
            URLQueryItem(name: "select", value: "role,venues(id,name,join_code)"),
            URLQueryItem(name: "user_id", value: "eq." + userId)
        ])
        return try JSONDecoder().decode([VenueMembership].self, from: data)
    }

    func createVenue(name: String) async throws -> String {
        let body = try JSONSerialization.data(withJSONObject: ["venue_name": name])
        let data = try await send(method: "POST", path: "rpc/create_venue", body: body)
        return try Self.uuidString(from: data)
    }

    func joinVenue(code: String) async throws -> String {
        let body = try JSONSerialization.data(withJSONObject: ["code": code])
        let data = try await send(method: "POST", path: "rpc/join_venue", body: body)
        return try Self.uuidString(from: data)
    }

    func joinCode(venueId: String) async throws -> String? {
        let data = try await send(method: "GET", path: "venues", query: [
            URLQueryItem(name: "select", value: "join_code"),
            URLQueryItem(name: "id", value: "eq." + venueId)
        ])
        let rows = (try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]]
        return rows?.first?["join_code"] as? String
    }

    private static func uuidString(from data: Data) throws -> String {
        // PostgREST returns a bare JSON string for scalar RPC results.
        if let text = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) as? String { return text }
        throw BackendError.invalidResponse
    }
}
