import Foundation

/// Every language the operating system knows a name for (ISO 639), with its own native name.
struct AppLanguage: Identifiable, Hashable {
    let code: String
    let nativeName: String
    let englishName: String
    var id: String { code }

    var isRTL: Bool { AppLanguage.rtlCodes.contains(code) }
    /// True when the app ships translated strings for this language. Others fall back to English.
    var hasTranslation: Bool { code == "en" || Translations.table[code] != nil }

    static let rtlCodes: Set<String> = ["ar", "he", "fa", "ur", "ps", "sd", "ug", "yi", "dv", "ckb"]

    static let all: [AppLanguage] = {
        let english = Locale(identifier: "en")
        var byEnglishName: [String: AppLanguage] = [:]
        for language in Locale.LanguageCode.isoLanguageCodes {
            let code = language.identifier
            guard let englishName = english.localizedString(forLanguageCode: code),
                  englishName.lowercased() != code.lowercased() else { continue }
            let native = Locale(identifier: code).localizedString(forLanguageCode: code) ?? englishName
            let item = AppLanguage(code: code, nativeName: native.prefix(1).uppercased() + native.dropFirst(), englishName: englishName)
            // ISO 639-2 and 639-1 codes can name the same language: keep the shortest code.
            if let existing = byEnglishName[englishName], existing.code.count <= code.count { continue }
            byEnglishName[englishName] = item
        }
        var list = Array(byEnglishName.values)
        // Make sure the app's own translated languages are always present.
        for code in ["en"] + Translations.table.keys.sorted() where !list.contains(where: { $0.code == code }) {
            let name = english.localizedString(forLanguageCode: code) ?? code
            let native = Locale(identifier: code).localizedString(forLanguageCode: code) ?? name
            list.append(AppLanguage(code: code, nativeName: native, englishName: name))
        }
        return list.sorted { $0.englishName.localizedCaseInsensitiveCompare($1.englishName) == .orderedAscending }
    }()

    /// Languages from the device settings, in the user's order, limited to ones we can list.
    static func suggested() -> [AppLanguage] {
        var seen = Set<String>()
        var result: [AppLanguage] = []
        for identifier in Locale.preferredLanguages {
            let code = Locale(identifier: identifier).language.languageCode?.identifier ?? String(identifier.prefix(2))
            guard seen.insert(code).inserted, let match = all.first(where: { $0.code == code }) else { continue }
            result.append(match)
        }
        if !seen.contains("en"), let english = all.first(where: { $0.code == "en" }) { result.append(english) }
        return result
    }
}
