import Foundation

/// The switches Settings keeps in the standard defaults that the shell, the sounds and the app read too.
public enum InterfacePreferenceKey {
    /// Whether Clarify shows its menu bar item.
    public static let enableMenu = "clarify.settings.enableMenu"
    /// Whether Clarify plays its sounds.
    public static let playSounds = "clarify.settings.playSounds"
    /// Whether Live Monitor shows the suggestions.
    public static let showSuggestions = "clarify.settings.showSuggestions"
    /// Whether Clarify watches the Trash to prompt about leftover files of trashed apps.
    public static let watchTrash = "clarify.settings.watchTrash"

    /// Whether the switch `key` is on in `defaults`: on unless a Bool turned it off.
    public static func isOn(_ key: String, in defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: key) as? Bool ?? true
    }
}
