import SwiftUI

/// Whether the screen a view belongs to is the one the shell shows.
///
/// `MainShellView` keeps every screen mounted, the hidden ones at zero opacity, so a scan's results survive a tab
/// switch. Their continuous animations (`TimelineView`) pause on this value instead of drawing 30 times a second
/// unseen; the animations are functions of the time, so a screen shown again draws the same frame it would have.
nonisolated private struct ScreenActiveKey: EnvironmentKey {
    static let defaultValue = true
}

extension EnvironmentValues {
    /// False for the screens `MainShellView` hides. True everywhere else (onboarding, Settings, the menu bar panel),
    /// so those views animate as before.
    nonisolated public var isScreenActive: Bool {
        get { self[ScreenActiveKey.self] }
        set { self[ScreenActiveKey.self] = newValue }
    }
}

/// The width the shell's sidebar takes now, with its separator: 253 points open, 85 collapsed for results.
nonisolated private struct ShellSidebarWidthKey: EnvironmentKey {
    static let defaultValue: CGFloat = 252
}

extension EnvironmentValues {
    /// Where the content beside the sidebar starts, from the window's left edge, so a hero tilts toward the pointer
    /// over the content the window shows (DS11).
    nonisolated public var shellSidebarWidth: CGFloat {
        get { self[ShellSidebarWidthKey.self] }
        set { self[ShellSidebarWidthKey.self] = newValue }
    }
}
