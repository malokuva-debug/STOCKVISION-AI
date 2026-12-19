import Foundation

enum SupabaseConfig {
    private static func plistString(_ key: String) -> String? {
        guard let value = Bundle.main.object(forInfoDictionaryKey: key) as? String else { return nil }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty || trimmed.contains("$(") { return nil }
        return trimmed
    }

    static var url: URL? { plistString("SupabaseURL").flatMap { URL(string: $0) } }
    static var anonKey: String? { plistString("SupabaseAnonKey") }
    static var isConfigured: Bool { url != nil && anonKey != nil }

    static let callbackScheme = "stockvision"
    static let redirectURL = "stockvision://login-callback"

    /// Base URL without a trailing slash.
    static var baseString: String? {
        guard let url = url else { return nil }
        var s = url.absoluteString
        while s.hasSuffix("/") { s.removeLast() }
        return s
    }
}
