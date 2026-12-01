import AppKit
import ClarifyDomain
import SwiftUI

// MARK: - Standalone Settings, About, Legal & Status Bar Menu Controllers

@MainActor
public final class SettingsWindowController {
    public static let shared = SettingsWindowController()

    private var settingsWindow: NSWindow?
    private var infoModalWindow: NSWindow?
    private var settings: (any SettingsRepository)?
    private var permissions: (any PermissionProbing)?
    private var permissionMonitor: PermissionMonitor?
    private var language: LanguageCoordinator?
    private var settingsCloseObserver: NSObjectProtocol?

    private init() {}

    /// Called once by the composition root, before the first Settings window opens.
    public func configure(
        settings: any SettingsRepository, permissions: any PermissionProbing, language: LanguageCoordinator
    ) {
        self.settings = settings
        self.permissions = permissions
        self.language = language
    }

    /// The Settings screen with what it needs. The permission monitor is made on the first call and kept.
    private func makeSettingsScreen(initialTab: SettingsTab, in window: NSWindow) -> SettingsScreen {
        guard let settings, let permissions else {
            preconditionFailure("SettingsWindowController.configure(settings:permissions:) was not called")
        }
        let monitor = permissionMonitor ?? PermissionMonitor(settings: settings, probe: permissions)
        permissionMonitor = monitor
        return SettingsScreen(
            initialTab: initialTab, settings: settings, permissionMonitor: monitor, language: language,
            windowCanBeSeen: { [weak window] in Self.canBeSeen(window) })
    }

    public func showSettings(initialTab: SettingsTab = .general) {
        if let win = settingsWindow {
            win.contentView = NSHostingView(rootView: makeSettingsScreen(initialTab: initialTab, in: win))
            win.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        let win = NSWindow(
            contentRect: NSRect(origin: .zero, size: Self.settingsWindowSize),
            styleMask: [.titled, .closable, .miniaturizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        win.titlebarAppearsTransparent = true
        win.titleVisibility = .hidden
        win.isMovableByWindowBackground = false
        win.isReleasedWhenClosed = false
        win.backgroundColor = NSColor(srgbRed: 0.13, green: 0.12, blue: 0.14, alpha: 1.0)
        win.contentView = NSHostingView(rootView: makeSettingsScreen(initialTab: initialTab, in: win))
        win.center()
        win.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        settingsCloseObserver = Self.releaseContentOnClose(of: win)
        self.settingsWindow = win
    }

    /// The Settings window's content size, the size of its screen; the snapshot tool finds the window by it.
    public static let settingsWindowSize = NSSize(width: 684, height: 596)

    /// Whether `window` is on screen and not covered.
    static func canBeSeen(_ window: NSWindow?) -> Bool {
        window?.occlusionState.contains(.visible) ?? false
    }

    /// Lets go of `window`'s screen each time the window closes. The caller keeps the observer it returns.
    static func releaseContentOnClose(of window: NSWindow) -> NSObjectProtocol {
        NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: window, queue: .main) {
            [weak window] _ in
            Task { @MainActor in
                if let window { releaseContentWhenClosed(window) }
            }
        }
    }

    /// A closed Settings window keeps its NSWindow for the next opening, which builds a new screen; the old screen would
    /// go on polling the permissions every 1.5 seconds for no one. It is released on the next turn of the main actor,
    /// and only if the window is still closed then.
    static func releaseContentWhenClosed(_ window: NSWindow) {
        Task { @MainActor in
            guard !window.isVisible else { return }
            window.contentView = nil
        }
    }

    public func showAboutWindow() {
        present(.about, AboutModalView(onClose: closeInfoModal))
    }

    public func showWhatsNewWindow() {
        present(.whatsNew, WhatsNewModalView(onClose: closeInfoModal))
    }

    public func showTermsWindow() {
        present(.terms, LegalDocumentModalView(kind: .terms, onClose: closeInfoModal))
    }

    public func showPrivacyPolicyWindow() {
        present(.privacyPolicy, LegalDocumentModalView(kind: .privacy, onClose: closeInfoModal))
    }

    public func showScreenCleaningModeWindow() {
        present(.screenCleaning, ScreenCleaningModalView(onClose: closeInfoModal))
    }

    /// The information windows of the app menu and Settings: each one's title and size.
    enum InfoModal: CaseIterable {
        case about
        case whatsNew
        case terms
        case privacyPolicy
        case screenCleaning

        /// The window's title, in English; the window shows it in the app's language.
        var title: String {
            switch self {
            case .about: return "About Clarify"
            case .whatsNew: return "What's New in Clarify"
            case .terms: return "Terms of Service"
            case .privacyPolicy: return "Privacy Policy"
            case .screenCleaning: return "Screen Cleaning Mode"
            }
        }

        var size: NSSize {
            switch self {
            case .about: return NSSize(width: 390, height: 320)
            case .whatsNew: return NSSize(width: 470, height: 370)
            case .terms: return NSSize(width: 480, height: 390)
            case .privacyPolicy: return NSSize(width: 480, height: 390)
            case .screenCleaning: return NSSize(width: 520, height: 360)
            }
        }
    }

    /// Hides the information window that shows, as each one's close button does.
    private var closeInfoModal: () -> Void {
        { [weak self] in self?.infoModalWindow?.orderOut(nil) }
    }

    /// Shows `content` in `modal`'s window, in place of the information window that showed before.
    private func present<V: View>(_ modal: InfoModal, _ content: V) {
        if let existing = infoModalWindow {
            existing.orderOut(nil)
        }
        let win = Self.makeModalWindow(
            title: modal.title, width: modal.size.width, height: modal.size.height, content: content)
        win.center()
        win.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        self.infoModalWindow = win
    }

    /// A modal's window: `content` fills it under a transparent title bar that shows no title.
    static func makeModalWindow<V: View>(title: String, width: CGFloat, height: CGFloat, content: V) -> NSWindow {
        let win = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: width, height: height),
            styleMask: [.titled, .closable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        win.title = title.translated
        win.titlebarAppearsTransparent = true
        win.titleVisibility = .hidden
        win.isMovableByWindowBackground = false
        win.isReleasedWhenClosed = false
        win.backgroundColor = NSColor(srgbRed: 0.12, green: 0.10, blue: 0.18, alpha: 1.0)
        win.contentView = NSHostingView(rootView: content)
        return win
    }
}
