import Foundation
import SwiftUI

enum AppLanguage: String, CaseIterable, Identifiable {
    static let storageKey = "minus.appLanguage"

    case system
    case simplifiedChinese = "zh-Hans"
    case english = "en"
    case russian = "ru"
    case japanese = "ja"
    case korean = "ko"

    var id: String { rawValue }

    var titleKey: LocalizedStringKey {
        switch self {
        case .system: "跟随系统"
        case .simplifiedChinese: "简体中文"
        case .english: "English"
        case .russian: "Русский"
        case .japanese: "日本語"
        case .korean: "한국어"
        }
    }

    var resolvedIdentifier: String {
        guard self == .system else { return rawValue }
        guard let preferred = Locale.preferredLanguages.first,
              let code = Locale(identifier: preferred).language.languageCode?.identifier else {
            return Self.english.rawValue
        }

        let identifier = code == "zh" ? Self.simplifiedChinese.rawValue : code
        return Self.allCases.first { $0 != .system && $0.rawValue == identifier }?.rawValue ?? Self.english.rawValue
    }

    static var selected: AppLanguage {
        guard let rawValue = UserDefaults.standard.string(forKey: storageKey),
              let language = AppLanguage(rawValue: rawValue) else {
            return .system
        }
        return language
    }
}

enum L10n {
    static var locale: Locale {
        Locale(identifier: AppLanguage.selected.resolvedIdentifier)
    }

    static func text(_ key: String) -> String {
        text(key, language: .selected)
    }

    static func text(_ key: String, language: AppLanguage) -> String {
        localizedBundle(for: language).localizedString(forKey: key, value: key, table: nil)
    }

    static func format(_ key: String, _ arguments: CVarArg...) -> String {
        String(format: text(key), locale: locale, arguments: arguments)
    }

    static func date(_ date: Date, template: String) -> String {
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.setLocalizedDateFormatFromTemplate(template)
        return formatter.string(from: date)
    }

    static func time(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.timeStyle = .short
        formatter.dateStyle = .none
        return formatter.string(from: date)
    }

    private static func localizedBundle(for language: AppLanguage) -> Bundle {
        let identifier = language.resolvedIdentifier
        guard let path = Bundle.main.path(forResource: identifier, ofType: "lproj"),
              let bundle = Bundle(path: path) else {
            return .main
        }
        return bundle
    }
}
