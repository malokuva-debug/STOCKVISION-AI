import Foundation

struct AuthSession: Codable, Equatable {
    var accessToken: String
    var refreshToken: String
    var expiresAt: Date
    var userId: String
    var email: String?
}

enum BackendError: LocalizedError {
    case notConfigured, notSignedIn, invalidResponse, cancelled
    case http(Int, String)

    var errorDescription: String? {
        switch self {
        case .notConfigured: return "The online backend is not configured in this build."
        case .notSignedIn: return "You are not signed in."
        case .invalidResponse: return "The server sent an unexpected response."
        case .cancelled: return "Sign-in was cancelled."
        case .http(_, let message): return message
        }
    }
}

/// Supabase (GoTrue) authentication over plain REST. No third-party SDK.
@MainActor
final class AuthStore: NSObject, ObservableObject {
    /// One store for the whole app: two would each use up the same refresh token and sign the owner out.
    static let shared = AuthStore()
    @Published private(set) var session: AuthSession?
    @Published var isWorking = false
    @Published var errorMessage: String?
    /// Stays set when the app is closed in between: whoever came through an email link has to choose a password.
    @Published private(set) var mustChoosePassword = UserDefaults.standard.bool(forKey: "mustChoosePassword") { didSet { UserDefaults.standard.set(mustChoosePassword, forKey: "mustChoosePassword") } }

    private let account = "supabase-session"
    private var refreshing: Task<Void, Error>?

    override init() {
        super.init()
        if let data = KeychainStore.load(account: account),
           let stored = try? JSONDecoder().decode(AuthSession.self, from: data) {
            session = stored
        }
    }

    #if DEBUG
    /// Tests only: a signed-in store without a server.
    init(testSession: AuthSession) { super.init(); session = testSession }
    #endif

    // MARK: Email + password

    func signIn(email: String, password: String) async {
        errorMessage = nil
        isWorking = true
        defer { isWorking = false }
        do {
            let json = try await authRequest(path: "auth/v1/token?grant_type=password",
                                             body: ["email": email, "password": password])
            PrivateData.shared.password = password          // opens the owner's private data, then it is forgotten
            try applyTokenResponse(json)
        } catch BackendError.http(let code, _) where code == 400 { errorMessage = tr("Wrong email or password.") } catch { errorMessage = goMessage(error) }
    }

    /// Whether this is the password of the person who is signed in. Error 400 when it is not.
    func check(password: String) async throws {
        guard let email = session?.email else { throw BackendError.notSignedIn }
        try applyTokenResponse(try await authRequest(path: "auth/v1/token?grant_type=password", body: ["email": email, "password": password]))
    }

    func sendPasswordEmail(_ email: String) async throws { _ = try await authRequest(path: "functions/v1/account-link", body: ["action": "forgot", "email": email]) }

    /// Invitation or password email: with its link, or with the code the team passed on. Afterwards a new password is asked for.
    func accept(kind: String, link token: String) async throws {
        let r = try await authRequest(path: "functions/v1/account-link", body: ["action": "use", "kind": kind, "token": token])
        guard let type = r["type"] as? String, let hash = r["token_hash"] as? String else { throw BackendError.invalidResponse }
        try await accept(["type": type, "token_hash": hash], type)
    }
    func accept(kind: String, email: String, code: String) async throws { try await accept(["type": kind, "email": email, "token": code], kind) }
    private func accept(_ body: [String: Any], _ kind: String) async throws {
        let json = try await authRequest(path: "auth/v1/verify", body: body)
        mustChoosePassword = true          // before the session, so no other screen flashes up
        do { try applyTokenResponse(json) } catch { mustChoosePassword = false; throw error }
    }
    func passwordChosen() { mustChoosePassword = false }

    // MARK: Session

    func signOut() {
        session = nil; mustChoosePassword = false
        PrivateData.shared.forget()
        KeychainStore.delete(account: account)
    }

    func validAccessToken() async throws -> String {
        guard let current = session else { throw BackendError.notSignedIn }
        if current.expiresAt > Date() { return current.accessToken }
        // Several requests can find the token expired at the same moment; they share one refresh.
        if refreshing == nil {
            refreshing = Task {
                defer { refreshing = nil }
                do {
                    let json = try await authRequest(path: "auth/v1/token?grant_type=refresh_token",
                                                     body: ["refresh_token": current.refreshToken])
                    if session?.refreshToken == current.refreshToken { try applyTokenResponse(json) }     // not after a sign-out meanwhile
                } catch BackendError.http(let code, let message) where code == 400 || code == 401 {
                    if session?.refreshToken == current.refreshToken { signOut() }
                    throw BackendError.http(code, message)
                }
            }
        }
        try await refreshing?.value
        guard let refreshed = session else { throw BackendError.notSignedIn }
        return refreshed.accessToken
    }

    private func applyTokenResponse(_ json: [String: Any]) throws {
        guard let access = json["access_token"] as? String, let refresh = json["refresh_token"] as? String else {
            throw BackendError.invalidResponse
        }
        let expires = (json["expires_in"] as? NSNumber)?.doubleValue ?? 3600
        try store(accessToken: access, refreshToken: refresh, expiresIn: expires)
    }

    private func store(accessToken: String, refreshToken: String, expiresIn: Double) throws {
        guard let claims = Self.jwtClaims(accessToken), let sub = claims["sub"] as? String else {
            throw BackendError.invalidResponse
        }
        let newSession = AuthSession(accessToken: accessToken, refreshToken: refreshToken,
                                     expiresAt: Date().addingTimeInterval(max(60, expiresIn - 60)),
                                     userId: sub, email: claims["email"] as? String)
        session = newSession
        if let data = try? JSONEncoder().encode(newSession) { KeychainStore.save(data, account: account) }
    }

    static func jwtClaims(_ token: String) -> [String: Any]? {
        let parts = token.split(separator: ".")
        guard parts.count >= 2 else { return nil }
        var b64 = String(parts[1]).replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while b64.count % 4 != 0 { b64 += "=" }
        guard let data = Data(base64Encoded: b64),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        return object
    }

    private func authRequest(path: String, body: [String: Any]) async throws -> [String: Any] {
        guard let base = SupabaseConfig.baseString, let key = SupabaseConfig.anonKey,
              let url = URL(string: base + "/" + path) else { throw BackendError.notConfigured }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue(key, forHTTPHeaderField: "apikey")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw BackendError.invalidResponse }
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        guard (200..<300).contains(http.statusCode) else {
            let message = (json["error_description"] as? String) ?? (json["msg"] as? String)
                ?? (json["message"] as? String) ?? "Request failed (\(http.statusCode))."
            throw BackendError.http(http.statusCode, message)
        }
        return json
    }
}
