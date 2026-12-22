import Foundation

/// Server calls for the owner app. Every request carries the owner's token; row level security decides what comes back.
extension BackendAPI {
    static let goDecoder: JSONDecoder = {
        let d = JSONDecoder()
        d.keyDecodingStrategy = .convertFromSnakeCase
        d.dateDecodingStrategy = .custom { decoder in
            let c = try decoder.singleValueContainer()
            // Postgres sends 1-6 fractional digits; ISO8601DateFormatter only reads exactly 3.
            let text = try c.decode(String.self)
            let plain = text.replacingOccurrences(of: #"\.\d+"#, with: "", options: .regularExpression)
            let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime]
            guard let date = f.date(from: plain) else { throw DecodingError.dataCorruptedError(in: c, debugDescription: "bad date " + text) }
            return date
        }
        return d
    }()

    func rpc(_ name: String, _ params: [String: Any?] = [:]) async throws -> Data {
        let body = try JSONSerialization.data(withJSONObject: params.mapValues { $0 ?? NSNull() as Any })
        return try await send(method: "POST", path: "rpc/" + name, body: body)
    }

    // MARK: Reads

    func dashboard(venueId: String?) async throws -> DashboardSummary {
        try JSONDecoder().decode(DashboardSummary.self, from: await rpc("dashboard_summary", ["p_location": venueId]))
    }
    func venues() async throws -> [VenueOverview] { try Self.goDecoder.decode([VenueOverview].self, from: await rpc("venue_overview")) }
    func counts(venueId: String?) async throws -> ActivityCounts { try Self.goDecoder.decode(ActivityCounts.self, from: await rpc("activity_counts", ["p_location": venueId])) }
    func activity(id: String) async throws -> ActivityDetail { try Self.goDecoder.decode(ActivityDetail.self, from: await rpc("activity_detail", ["p_id": id])) }

    func activities(_ filter: ActivityFilter, after last: ActivityItem? = nil, limit: Int = 30) async throws -> [ActivityItem] {
        let iso = ISO8601DateFormatter(); iso.formatOptions = [.withInternetDateTime]
        var params: [String: Any?] = ["p_location": filter.venueId, "p_classifications": filter.classification.map { [$0.rawValue] },
                                      "p_status": filter.status?.rawValue, "p_camera": filter.cameraId, "p_query": filter.query, "p_limit": limit,
                                      "p_from": filter.period.start.map { iso.string(from: $0) }]
        if let last {
            // whole seconds on this side: ask from the end of that second and let the caller drop rows it already has
            params["p_before"] = iso.string(from: last.occurredAt.addingTimeInterval(1))
        }
        return try Self.goDecoder.decode([ActivityItem].self, from: await rpc("activity_page", params))
    }

    func cameras(venueId: String) async throws -> [VenueCamera] {
        let data = try await send(method: "GET", path: "cameras", query: [
            URLQueryItem(name: "select", value: "id,name,kind,connection_state,last_seen_at,last_health_check_at,is_active"),
            URLQueryItem(name: "location_id", value: "eq." + venueId), URLQueryItem(name: "is_active", value: "eq.true"),
            URLQueryItem(name: "order", value: "created_at.asc")])
        return try Self.goDecoder.decode([VenueCamera].self, from: data)
    }

    // MARK: Changes

    func review(id: String, action: String, note: String?) async throws {
        var text = note?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let plain = text, !plain.isEmpty { text = try await sealed(String(plain.prefix(2000))) }
        _ = try await rpc("review_activity", ["p_activity_id": id, "p_action": action, "p_note": text])
    }

    func addCamera(venueId: String, name: String, kind: String) async throws {
        guard let owner = await auth.session?.userId else { throw BackendError.notSignedIn }
        let row: [String: Any] = ["owner_id": owner, "location_id": venueId, "name": name, "kind": kind, "protocol": kind == "phone" ? "managed" : kind]
        _ = try await send(method: "POST", path: "cameras", body: try JSONSerialization.data(withJSONObject: row), prefer: "return=minimal")
    }
    func updateVenue(id: String, _ values: [String: Any]) async throws { try await patch("locations", id: id, values) }

    private func patch(_ table: String, id: String, _ values: [String: Any]) async throws {
        _ = try await send(method: "PATCH", path: table, query: [URLQueryItem(name: "id", value: "eq." + id)],
                           body: try JSONSerialization.data(withJSONObject: values), prefer: "return=minimal")
    }

    func schedule(venueId: String) async throws -> [ScheduleRow] {
        let data = try await send(method: "GET", path: "recognition_schedules", query: [
            URLQueryItem(name: "select", value: "weekday,start_time,end_time"), URLQueryItem(name: "location_id", value: "eq." + venueId),
            URLQueryItem(name: "camera_id", value: "is.null"), URLQueryItem(name: "order", value: "weekday.asc")])
        return try Self.goDecoder.decode([ScheduleRow].self, from: data)
    }
    func setSchedule(venueId: String, enabled: Bool, days: [[String: Any]]?) async throws {
        _ = try await rpc("set_recognition_schedule", ["p_location": venueId, "p_enabled": enabled, "p_days": days])
    }

    func profile() async throws -> OwnerProfile {
        guard let owner = await auth.session?.userId else { throw BackendError.notSignedIn }
        let data = try await send(method: "GET", path: "owners", query: [URLQueryItem(name: "select", value: "display_name,currency"), URLQueryItem(name: "id", value: "eq." + owner)])
        guard let row = try Self.goDecoder.decode([OwnerProfile].self, from: data).first else { throw BackendError.invalidResponse }
        return row
    }
    func updateProfile(_ p: OwnerProfile) async throws {
        guard let owner = await auth.session?.userId else { throw BackendError.notSignedIn }
        try await patch("owners", id: owner, ["display_name": p.displayName, "currency": p.currency])
    }

    func notificationPrefs() async throws -> NotificationPrefs {
        let data = try await send(method: "GET", path: "notification_prefs", query: [
            URLQueryItem(name: "select", value: "enabled,suspicious,action_required,confirmed_sale,camera_offline,sound,muted_location_ids")])
        return try JSONDecoder().decode([NotificationPrefs].self, from: data).first ?? NotificationPrefs()
    }
    func save(_ prefs: NotificationPrefs) async throws {
        guard let owner = await auth.session?.userId else { throw BackendError.notSignedIn }
        var row = (try JSONSerialization.jsonObject(with: JSONEncoder().encode(prefs))) as? [String: Any] ?? [:]
        row["owner_id"] = owner
        _ = try await send(method: "POST", path: "notification_prefs", query: [URLQueryItem(name: "on_conflict", value: "owner_id")],
                           body: try JSONSerialization.data(withJSONObject: row), prefer: "resolution=merge-duplicates,return=minimal")
    }

    // MARK: Outside PostgREST: functions, auth, storage

    func raw(_ method: String, _ path: String, body: Data?, contentType: String = "application/json", upsert: Bool = false) async throws -> Data {
        guard let base = SupabaseConfig.baseString, let key = SupabaseConfig.anonKey, let url = URL(string: base + path) else { throw BackendError.notConfigured }
        var request = URLRequest(url: url, timeoutInterval: 30)
        request.httpMethod = method
        request.setValue(key, forHTTPHeaderField: "apikey")
        request.setValue("Bearer " + (try await accessToken()), forHTTPHeaderField: "Authorization")
        request.setValue(contentType, forHTTPHeaderField: "Content-Type")
        if upsert { request.setValue("true", forHTTPHeaderField: "x-upsert") }
        request.httpBody = body
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw BackendError.invalidResponse }
        guard (200..<300).contains(http.statusCode) else {
            let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
            throw BackendError.http(http.statusCode, (json?["error"] as? String) ?? (json?["msg"] as? String) ?? (json?["message"] as? String) ?? "")
        }
        return data
    }

    /// A link that works for at most 60 seconds, issued only after the server checked access.
    func recordingURL(activityId: String) async throws -> URL {
        struct R: Decodable { let url: String }
        let data = try await raw("POST", "/functions/v1/recording-url", body: try JSONSerialization.data(withJSONObject: ["activityId": activityId]))
        guard let url = URL(string: try JSONDecoder().decode(R.self, from: data).url), url.scheme == "https" else { throw BackendError.invalidResponse }
        return url
    }
    func changePassword(_ new: String) async throws {
        _ = try await raw("PUT", "/auth/v1/user", body: try JSONSerialization.data(withJSONObject: ["password": new, "data": ["must_change_password": false, "invited": false]]))
    }
    /// Private images live under the owner's own folder: "<owner>/profile.jpg", "<owner>/<venue>/venue.jpg".
    func image(_ name: String) async throws -> Data {
        let owner = try await imageOwner()
        return try await raw("GET", "/storage/v1/object/authenticated/reference-images/\(owner)/\(name)", body: nil)
    }
    func uploadImage(_ name: String, jpeg: Data) async throws {
        guard let owner = await auth.session?.userId else { throw BackendError.notSignedIn }
        _ = try await raw("POST", "/storage/v1/object/reference-images/\(owner)/\(name)", body: jpeg, contentType: "image/jpeg", upsert: true)
    }
}

/// What the person sees when a call fails: plain words, never a technical error.
func goMessage(_ error: Error) -> String {
    if error is URLError { return tr("No connection. Check your network and try again.") }
    if case BackendError.http(let code, let text) = error {
        if text.contains("camera limit of the subscription") { return tr("The subscription has no free camera. Add one there first.") }
        if text.contains("location limit reached") { return tr("You have reached the venue limit of your account.") }
        if text.contains("Could not find the") || text.contains("schema cache") || text.contains("does not exist") { return tr("The server needs the latest Gastro Smart database update.") }
        switch code {
        case 401: return tr("Your session has expired. Please sign in again.")
        case 403: return tr("You don't have permission to do this.")
        case 410: return tr("This recording has expired. Recordings are deleted after 48 hours.")
        default: return tr("Something went wrong. Please try again.")
        }
    }
    if case BackendError.notSignedIn = error { return tr("Your session has expired. Please sign in again.") }
    return tr("Something went wrong. Please try again.")
}
