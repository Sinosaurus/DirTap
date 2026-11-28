import Foundation

extension Notification.Name {
    static let pathLanguageChanged = Notification.Name("MenuLanguageChanged")
}

enum L10n {
    enum Language: String, CaseIterable {
        case system
        case zhHans = "zh-Hans"
        case english = "en"
    }

    private static let resources: [Language: Bundle] = {
        var result: [Language: Bundle] = [:]
        for option in [Language.english, .zhHans] {
            if let url = Bundle.main.url(forResource: option.rawValue, withExtension: "lproj") {
                result[option] = Bundle(url: url)
            }
        }
        return result
    }()

    static var language: Language {
        let saved = (try? MenuPreferences.value(for: .language)) as? String
        return Language(rawValue: saved ?? "") ?? .system
    }

    static func setLanguage(_ option: Language) throws {
        try MenuPreferences.set(option.rawValue, for: .language)
        NotificationCenter.default.post(name: .pathLanguageChanged, object: nil)
    }

    static var brand: String { shared("brand.name") }

    static func text(_ key: String, _ arguments: CVarArg...) -> String {
        translate(key, table: "Localizable", arguments: arguments)
    }

    static func shared(_ key: String, _ arguments: CVarArg...) -> String {
        translate(key, table: "Shared", arguments: arguments)
    }

    private static func translate(_ key: String, table: String, arguments: [CVarArg]) -> String {
        let bundle = resources[language] ?? Bundle.main
        let template = bundle.localizedString(forKey: key, value: nil, table: table)
        return arguments.isEmpty ? template : String(format: template, locale: Locale.current, arguments: arguments)
    }
}
