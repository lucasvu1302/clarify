import Foundation

/// How Settings lists, names and matches interface languages (ADR-CLARIFY-2026-10-26-004).
public enum InterfaceLanguages {
    /// The languages a bundle ships: its localizations and its development language, without Base, by code.
    public static func shipped(localizations: [String], development: String?) -> [String] {
        Set(localizations + [development].compactMap { $0 }).subtracting(["Base"]).sorted()
    }

    /// The language among `available` that macOS would pick for these preferences, or `nil` without any.
    public static func match(_ preferences: [String], in available: [String]) -> String? {
        guard !preferences.isEmpty, !available.isEmpty else { return nil }
        return Bundle.preferredLocalizations(from: available, forPreferences: preferences).first
    }

    /// The language's name in that language, starting with a capital as in a menu: "English", "Tiếng Việt".
    public static func name(of language: String) -> String {
        let locale = Locale(identifier: language)
        guard let name = locale.localizedString(forIdentifier: language), let first = name.first else {
            return language
        }
        return String(first).uppercased(with: locale) + name.dropFirst()
    }
}
