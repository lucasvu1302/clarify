import AppKit
import ClarifyComposition
import ClarifyDomain
import ClarifyPresentation
import SwiftUI

@MainActor
public final class ClarifyAppDelegate: NSObject, NSApplicationDelegate {
    private var handOverObserver: NSObjectProtocol?

    /// A copy that hands over to an earlier Clarify (`SingleCopyLaunch`) sets up nothing of its own: no window, status
    /// item or Trash watcher, and no activation.
    public func applicationDidFinishLaunching(_ notification: Notification) {
        if ClarifyRuntime.isHandingOver { return }
        NSApp.setActivationPolicy(.regular)
        NSApp.appearance = NSAppearance(named: .darkAqua)
        if let iconURL = Bundle.main.url(forResource: "AppIcon", withExtension: "icns"),
            let appIcon = NSImage(contentsOf: iconURL)
        {
            NSApp.applicationIconImage = appIcon
        }

        for window in NSApp.windows {
            guard window.parent == nil, window.styleMask.contains(.titled) else { continue }
            window.titlebarAppearsTransparent = true
            window.titleVisibility = .hidden
            window.styleMask.insert(.fullSizeContentView)
            window.isMovableByWindowBackground = false
            window.backgroundColor = NSColor(srgbRed: 0.02, green: 0.055, blue: 0.14, alpha: 1.0)

            // Match Clarify's exact 1200x720 window frame
            var frame = window.frame
            if abs(frame.width - 1200) > 2 || abs(frame.height - 720) > 2 {
                let centerX = frame.midX
                let topY = frame.maxY
                frame.size = NSSize(width: 1200, height: 720)
                frame.origin = NSPoint(x: round(centerX - 600), y: round(topY - 720))
                window.setFrame(frame, display: true, animate: false)
            }
        }

        // A deep link or Shortcut that finds no window asks for one, as a click on the Dock icon does
        MainShellView.openMainWindow = { Self.reopenMainWindow() }

        // Sync macOS Menu Bar Status Item
        let enableMenu = InterfacePreferenceKey.isOn(InterfacePreferenceKey.enableMenu)
        StatusBarMenuController.shared.syncStatusBarItem(enabled: enableMenu)

        // Start single-copy hand-over listener and Trash leftover watcher only in the live app bundle
        if Bundle.main.bundleIdentifier == "com.lucasvu-labs.clarify" {
            handOverObserver = ClarifyRuntime.observeHandOvers()
            TrashWatchController.shared.syncFromPreferences()
        }

        NSApp.activate(ignoringOtherApps: true)
    }

    /// A copy that hands over keeps the links and apps it was launched to open for the earlier copy.
    public func application(_ application: NSApplication, open urls: [URL]) {
        if ClarifyRuntime.handOverOpenedURLs(urls) { return }
        // Each link reaches one shell, whose window comes forward, or waits for the window it asks for.
        for url in urls {
            guard let link = DeepLink.parse(url) else { continue }
            MainShellView.requestDeepLink(link)
        }
        NSApp.activate(ignoringOtherApps: true)
    }

    /// Asks this process to reopen its window with the reopen event a click on the Dock icon sends: SwiftUI opens the
    /// main window when none shows.
    private static func reopenMainWindow() {
        let event = NSAppleEventDescriptor(
            eventClass: AEEventClass(kCoreEventClass),
            eventID: AEEventID(kAEReopenApplication),
            targetDescriptor: .currentProcess(),
            returnID: AEReturnID(kAutoGenerateReturnID),
            transactionID: AETransactionID(kAnyTransactionID)
        )
        _ = try? event.sendEvent(options: .noReply, timeout: 5)
        NSApp.activate(ignoringOtherApps: true)
    }

    public func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        let keepInDock = UserDefaults.standard.bool(forKey: "clarify.settings.keepInDock")
        return !keepInDock
    }

    public func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag {
            for window in sender.windows where window.styleMask.contains(.titled) && window.frame.width >= 1000 {
                window.makeKeyAndOrderFront(nil)
                return true
            }
        }
        return true
    }
}
