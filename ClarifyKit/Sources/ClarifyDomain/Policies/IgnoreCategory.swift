import Foundation

/// The lists of the ignore list, by the key Settings saves each one under. A check asks the list it means: the
/// Uninstaller's list keeps an app from being uninstalled or reset, the Updater's from update checks.
public enum IgnoreCategory: String, CaseIterable, Identifiable, Sendable {
    case junkFiles = "Junk Files"
    case threatCheck = "Threat Check"
    case uninstaller = "Uninstaller"
    case updater = "Updater"
    case downloads = "Downloads"
    case lookalikePhotos = "Look-alike Photos"
    case duplicates = "Duplicates"
    case aiFiles = "AI Files"

    public var id: String { rawValue }
}
