import AppKit
import ClarifyDomain
import SwiftUI

// MARK: - 5 Settings Tabs

public enum SettingsTab: String, CaseIterable, Identifiable {
    case general = "General"
    case scanning = "Scanning"
    case menu = "Menu"
    case permissions = "Permissions"
    case ignoreList = "Ignore List"

    public var id: String { rawValue }

    public var fallbackSymbol: String {
        IconCatalog.settingsTabSymbol(self)
    }
}
