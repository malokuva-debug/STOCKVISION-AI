import Foundation
import AuthenticationServices
import UIKit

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
final class AuthStore: NSObject, ObservableObject, ASWebAuthenticationPresentationContextProviding {
    /// One store for the whole app: two would each use up the same refresh token and sign the owner out.
    static let shared = AuthStore()
    @Published private(set) var session: AuthSession?
    @Published var isWorking = false
    @Published var errorMessage: String?
    @Published var infoMessage: String?

    private let account = "supabase-session"
    private var webSession: ASWebAuthenticationSession?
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

    // MARK: Google (browser OAuth – needs no Apple capability, works with sideloaded builds)

    func signInWithGoogle() async {
        errorMessage = nil; infoMessage = nil
        guard let base = SupabaseConfig.baseString,
              var comps = URLComponents(string: base + "/auth/v1/authorize") else {
            errorMessage = BackendError.notConfigured.localizedDescription; return
        }
        comps.queryItems = [URLQueryItem(name: "provider", value: "google"),
                            URLQueryItem(name: "redirect_to", value: SupabaseConfig.redirectURL)]
        guard let url = comps.url else { return }
        isWorking = true
        defer { isWorking = false }
        do {
            let callback = try await startWebAuth(url: url)
            try handleCallback(callback)
        } catch {
            if let authError = error as? ASWebAuthenticationSessionError, authError.code == .canceledLogin { return }
            errorMessage = error.localizedDescription
        }
    }

    private func startWebAuth(url: URL) async throws -> URL {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<URL, Error>) in
            let authSession = ASWebAuthenticationSession(url: url, callbackURLScheme: SupabaseConfig.callbackScheme) { callbackURL, error in
                if let callbackURL = callbackURL {
                    continuation.resume(returning: callbackURL)
                } else {
                    continuation.resume(throwing: error ?? BackendError.cancelled)
                }
            }
            authSession.presentationContextProvider = self
            authSession.prefersEphemeralWebBrowserSession = false
            self.webSession = authSession
            authSession.start()
        }
    }

    private func handleCallback(_ url: URL) throws {
        var items: [String: String] = [:]
        let raw = url.fragment ?? url.query ?? ""
        for pair in raw.split(separator: "&") {
            let parts = pair.split(separator: "=", maxSplits: 1).map(String.init)
            if parts.count == 2 { items[parts[0]] = parts[1].removingPercentEncoding ?? parts[1] }
        }
        if let problem = items["error_description"] ?? items["error"] {
            throw BackendError.http(400, problem.replacingOccurrences(of: "+", with: " "))
        }
        guard let access = items["access_token"], let refresh = items["refresh_token"] else {
            throw BackendError.invalidResponse
        }
        try store(accessToken: access, refreshToken: refresh, expiresIn: Double(items["expires_in"] ?? "3600") ?? 3600)
    }

    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        return scene?.windows.first(where: { $0.isKeyWindow }) ?? scene?.windows.first ?? ASPresentationAnchor()
    }

    // MARK: Email + password

    func signIn(email: String, password: String) async {
        errorMessage = nil; infoMessage = nil
        isWorking = true
        defer { isWorking = false }
        do {
            let json = try await authRequest(path: "auth/v1/token?grant_type=password",
                                             body: ["email": email, "password": password])
            try applyTokenResponse(json)
        } catch { errorMessage = error.localizedDescription }
    }

    func signUp(email: String, password: String) async {
        errorMessage = nil; infoMessage = nil
        isWorking = true
        defer { isWorking = false }
        do {
            let json = try await authRequest(path: "auth/v1/signup", body: ["email": email, "password": password])
            if json["access_token"] != nil {
                try applyTokenResponse(json)
            } else {
                infoMessage = "Account created. Check your email to confirm it, then sign in."
            }
        } catch { errorMessage = error.localizedDescription }
    }

    // MARK: Session

    func signOut() {
        session = nil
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

    private static func jwtClaims(_ token: String) -> [String: Any]? {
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
