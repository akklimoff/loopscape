import Foundation

/// The system language decides the whole UI; anything other than Russian gets English.
enum Lang {
    static let isRussian = (Locale.preferredLanguages.first ?? "en").hasPrefix("ru")

    static func t(_ en: String, _ ru: String) -> String { isRussian ? ru : en }
}
