import ClarifyDomain
import Foundation

/// The language macOS keeps for one app, the one System Settings › General › Language & Region › Applications sets:
/// `AppleLanguages` in the app's own preferences, read when the app starts (ADR-CLARIFY-2026-10-26-004). Clarify's
/// own settings keys and their reset never touch it.
public struct AppLanguageStore: InterfaceLanguageStoring {
    static let key = "AppleLanguages"
    public let available: [String]
    public let systemLanguage: String?
    /// The preferences domain: the app's bundle identifier, or the suite a test uses.
    private let domain: String
    private let suite: String?

    public init(bundle: Bundle = .main) {
        let available = InterfaceLanguages.shipped(
            localizations: bundle.localizations, development: bundle.developmentLocalization)
        self.available = available
        // The languages set for the whole Mac; the app's own list would include its choice and launch arguments.
        let languages = UserDefaults.standard.persistentDomain(forName: UserDefaults.globalDomain)?[Self.key]
        systemLanguage = InterfaceLanguages.match(languages as? [String] ?? [], in: available)
        domain = bundle.bundleIdentifier ?? ""
        suite = nil
    }

    /// Tests keep the choice in a suite of their own.
    init(suite: String, available: [String], systemLanguage: String? = nil) {
        self.available = available
        self.systemLanguage = systemLanguage
        domain = suite
        self.suite = suite
    }

    /// Looked up on every call: UserDefaults is not Sendable.
    private var defaults: UserDefaults {
        suite.flatMap { UserDefaults(suiteName: $0) } ?? .standard
    }

    public func chosen() -> String? {
        // Only the app's own domain: the merged value also holds the languages of macOS and those of a
        // `-AppleLanguages` launch argument.
        let stored = defaults.persistentDomain(forName: domain)?[Self.key] as? [String] ?? []
        return InterfaceLanguages.match(stored, in: available)
    }

    public func choose(_ language: String?) {
        if let language {
            defaults.set([language], forKey: Self.key)
        } else {
            defaults.removeObject(forKey: Self.key)
        }
    }
}
