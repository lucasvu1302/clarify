import Foundation

/// The app's version as its bundle states it, which Settings and About show (ADR-CLARIFY-2026-10-30-001).
enum AppVersion {
    /// The version (`CFBundleShortVersionString`) in `info`, nil when it states none.
    static func version(in info: [String: Any]?) -> String? {
        info?["CFBundleShortVersionString"] as? String
    }

    /// The build (`CFBundleVersion`) in `info`, nil when it states none.
    static func build(in info: [String: Any]?) -> String? {
        info?["CFBundleVersion"] as? String
    }

    /// About's line: the version, with the build when `info` states one; nil when it states no version.
    static func aboutLine(in info: [String: Any]?) -> String? {
        guard let version = version(in: info) else { return nil }
        if let build = build(in: info) {
            return String(localized: "Version \(version) (Build \(build)) — By Lucas")
        }
        return String(localized: "Version \(version) — By Lucas")
    }
}
