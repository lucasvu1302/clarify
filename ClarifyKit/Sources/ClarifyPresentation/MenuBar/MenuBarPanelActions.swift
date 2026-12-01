import AppKit

/// What the menu bar panel's buttons do outside it: bring Clarify's main window forward, open Screen Cleaning Mode or
/// Settings, and ask an app to quit. The status item's panel does what it always did (`live`); tests record the calls.
struct MenuBarPanelActions {
    /// Orders Clarify's main window front. The panel has closed and made Clarify active first.
    var showMainWindow: () -> Void
    /// Opens Screen Cleaning Mode's window. The panel has closed first.
    var showScreenCleaningMode: () -> Void
    /// Opens Settings on its Menu tab. The panel has closed first.
    var showMenuSettings: () -> Void
    /// Asks the app with this process ID to quit. A process that is no app, or is gone, is left alone.
    var quitProcess: (Int32) -> Void
    /// Orders Clarify's main window front on one of its screens. The panel has closed first.
    var showSection: (NavigationSection) -> Void = { _ in }
    /// Opens the Trash in Finder. The panel has closed first.
    var openTrash: () -> Void = {}

    static let live = MenuBarPanelActions(
        showMainWindow: {
            for win in NSApp.windows where win.styleMask.contains(.titled) && win.frame.width >= 900 {
                win.makeKeyAndOrderFront(nil)
            }
        },
        showScreenCleaningMode: {
            SettingsWindowController.shared.showScreenCleaningModeWindow()
        },
        showMenuSettings: {
            SettingsWindowController.shared.showSettings(initialTab: .menu)
        },
        quitProcess: { pid in
            NSRunningApplication(processIdentifier: pid)?.terminate()
        },
        showSection: { section in
            NSApp.activate(ignoringOtherApps: true)
            for win in NSApp.windows where win.styleMask.contains(.titled) && win.frame.width >= 900 {
                win.makeKeyAndOrderFront(nil)
            }
            MainShellView.requestSection(section)
        },
        openTrash: {
            NSWorkspace.shared.open(FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".Trash"))
        }
    )
}
