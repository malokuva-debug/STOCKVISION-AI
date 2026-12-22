import SwiftUI

enum L10nKeys {
    static let language = "appLanguageCode"
    static let onboardingDone = "appLanguageOnboardingDone"
}

/// Holds the app language. Picking a language applies it immediately everywhere;
/// `onboardingDone` only records that the first-launch picker has been completed.
@MainActor
final class LanguageStore: ObservableObject {
    @Published private(set) var code: String?
    @Published private(set) var onboardingDone: Bool

    init() {
        let stored = UserDefaults.standard.string(forKey: L10nKeys.language)
        code = stored.map { AppLanguage.valid($0) }
        onboardingDone = UserDefaults.standard.bool(forKey: L10nKeys.onboardingDone)
    }

    var hasChosen: Bool { onboardingDone }
    var effective: String { AppLanguage.valid(code) }
    var layoutDirection: LayoutDirection { .leftToRight }
    var locale: Locale { Locale(identifier: effective) }

    /// Applies the language right away: every screen re-renders in it.
    func select(_ newCode: String) {
        UserDefaults.standard.set(newCode, forKey: L10nKeys.language)
        code = newCode
    }

    func finishOnboarding() {
        UserDefaults.standard.set(true, forKey: L10nKeys.onboardingDone)
        onboardingDone = true
    }
}

private var currentLanguage: String { AppLanguage.valid(UserDefaults.standard.string(forKey: L10nKeys.language)) }

/// Translates an English UI string into the chosen language. Falls back to the English text,
/// so a missing translation never shows a blank or a raw key.
func tr(_ english: String) -> String {
    Translations.table[currentLanguage]?[english] ?? english
}

/// The same text in a given language, for what is sent to a customer.
func tr(_ english: String, in language: String) -> String { Translations.table[language]?[english] ?? english }

func tr(_ english: String, _ args: CVarArg...) -> String {
    String(format: tr(english), locale: Locale(identifier: currentLanguage), arguments: args)
}
