import SwiftUI

enum L10nKeys { static let language = "appLanguageCode" }

/// Holds the language the person picked on first launch (and can change later in Settings).
@MainActor
final class LanguageStore: ObservableObject {
    @Published private(set) var code: String?

    init() { code = UserDefaults.standard.string(forKey: L10nKeys.language) }

    var hasChosen: Bool { code != nil }
    var effective: String { code ?? "en" }
    var layoutDirection: LayoutDirection { AppLanguage.rtlCodes.contains(effective) ? .rightToLeft : .leftToRight }
    var locale: Locale { Locale(identifier: effective) }

    func choose(_ newCode: String) {
        UserDefaults.standard.set(newCode, forKey: L10nKeys.language)
        code = newCode
    }
}

/// Translates an English UI string into the chosen language. Falls back to the English text,
/// so a missing translation never shows a blank or a raw key.
func tr(_ english: String) -> String {
    let code = UserDefaults.standard.string(forKey: L10nKeys.language) ?? "en"
    return Translations.table[code]?[english] ?? english
}

func tr(_ english: String, _ args: CVarArg...) -> String {
    String(format: tr(english), locale: Locale(identifier: UserDefaults.standard.string(forKey: L10nKeys.language) ?? "en"), arguments: args)
}
