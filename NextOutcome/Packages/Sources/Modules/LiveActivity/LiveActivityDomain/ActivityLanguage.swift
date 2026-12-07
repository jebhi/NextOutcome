import Foundation

/// The app's chosen display language, frozen into the activity at start.
///
/// The widget extension runs in the system locale and cannot read the in-app language
/// setting, so labels are picked from inline pairs instead of the app's string tables.
public enum ActivityLanguage: String, Codable, Hashable, Sendable {
    case english = "en"
    case simplifiedChinese = "zh-Hans"

    /// Maps a locale identifier ("zh-Hans-CN", "en_US", …) to a supported language.
    public init(localeIdentifier: String) {
        self = localeIdentifier.lowercased().hasPrefix("zh") ? .simplifiedChinese : .english
    }

    public var locale: Locale { Locale(identifier: rawValue) }

    public func text(_ english: String, _ chinese: String) -> String {
        self == .simplifiedChinese ? chinese : english
    }
}
