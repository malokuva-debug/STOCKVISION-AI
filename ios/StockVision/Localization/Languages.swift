import Foundation

/// The languages of the app, Albanian first.
struct AppLanguage: Identifiable, Hashable {
    let code: String
    let nativeName: String
    var id: String { code }

    static let all = [AppLanguage(code: "sq", nativeName: "Shqip"), AppLanguage(code: "en", nativeName: "English")]
    /// The chosen language. Anything else, also a language that was removed, is Albanian.
    static func valid(_ code: String?) -> String { all.contains { $0.code == code } ? code! : "sq" }
}
