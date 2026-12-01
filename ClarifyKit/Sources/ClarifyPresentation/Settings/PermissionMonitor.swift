import AppKit
import ClarifyDomain
import Combine
import SwiftUI

// MARK: - Live macOS System Permission & TCC Monitor (Zero Fake State)

@MainActor
public final class PermissionMonitor: ObservableObject {
    @Published public private(set) var fullDiskAccessGranted: Bool = false
    @Published public private(set) var automationGranted: Bool = false
    @Published public private(set) var appManagementGranted: Bool = false
    @Published public private(set) var backgroundHelperStatus: HelperStatus = .notRegistered
    @Published public private(set) var lastVerifiedString: String = "Just now"

    public var backgroundHelperGranted: Bool {
        backgroundHelperStatus == .enabled
    }

    /// Whether the Background Helper applies to this build and its user. The probe answers `.notFound` when it cannot:
    /// no team signature, no Hardened Runtime, a build a debugger may attach to, a user who is not an administrator,
    /// or no helper in the app. The Permissions tab then shows it as unavailable and leaves it out of its count
    /// (spec 30-006, D8).
    public var backgroundHelperApplies: Bool {
        backgroundHelperStatus != .notFound
    }

    /// How many permissions the Permissions tab counts: four, or three when the Background Helper does not apply.
    public var permissionCount: Int {
        backgroundHelperApplies ? 4 : 3
    }
    /// Whether a prompt runs: the Automation request, whose AppleScript holds the main thread, as `NSAppleScript` asks,
    /// until the user answers. The run loop may handle a click meanwhile, so another request does nothing then, and the
    /// Settings tabs turn their request buttons off.
    @Published public private(set) var isRequesting = false

    private let settings: any SettingsRepository
    private let probe: any PermissionProbing
    /// Opens a pane of System Settings by its URL.
    private let openPane: @MainActor (String) -> Void
    /// Drops the clicks queued while a prompt held the main thread.
    private let dropQueuedClicks: @MainActor () -> Void
    /// Counts the refreshes run on the main thread, so a background refresh started before one of them drops its
    /// older answers.
    private var generation = 0
    /// The background refresh in flight, if one is; there is never more than one. The tests wait for it.
    private(set) var backgroundRefresh: Task<Void, Never>?

    /// Checks every permission once. The Settings screen checks them again while it shows: when Clarify becomes
    /// active, and on a timer while its window can be seen. Panes of System Settings open through `openPane`, and the
    /// clicks a prompt held back are dropped through `dropQueuedClicks`, which the tests replace.
    public init(
        settings: any SettingsRepository, probe: any PermissionProbing,
        openPane: @escaping @MainActor (String) -> Void = PermissionMonitor.openInSystemSettings,
        dropQueuedClicks: @escaping @MainActor () -> Void = PermissionMonitor.discardQueuedClicks
    ) {
        self.settings = settings
        self.probe = probe
        self.openPane = openPane
        self.dropQueuedClicks = dropQueuedClicks
        refreshAll(silent: true)
    }

    /// How many of the permissions Clarify uses are granted: Full Disk Access, Automation, App Management and
    /// Background Helper (ADR-CLARIFY-2026-11-30-001).
    public var grantedCount: Int {
        [fullDiskAccessGranted, automationGranted, appManagementGranted, backgroundHelperGranted].filter { $0 }.count
    }

    /// Checks every permission, in this order, and publishes only the answers that changed, so the screen draws again
    /// only when something it shows did.
    public func refreshAll(silent: Bool = false) {
        generation += 1
        let fullDiskAccess = settings.hasFullDiskAccess()
        publish(fullDiskAccess, to: \.fullDiskAccessGranted)
        publish(probe.checkAutomationPermission(), to: \.automationGranted)
        publish(probe.checkAppManagementPermission(hasFDA: fullDiskAccess), to: \.appManagementGranted)
        publish(probe.checkBackgroundHelperStatus(), to: \.backgroundHelperStatus)
        publishVerifiedNow()

        if !silent {
            SoundPlayer.play(.scanCompleted)
        }
    }

    /// Checks the permissions without holding up the main thread, for the timer and for Clarify becoming active.
    /// Full Disk Access, Automation, App Management (given that Full Disk Access answer) and Background Helper are
    /// checked off the main thread, in that order, and every answer is published on the main actor in one turn,
    /// stamped as the checks end. While a background refresh runs, another does nothing; a refresh run on the main
    /// thread meanwhile keeps its answers.
    public func refreshInBackground() {
        guard backgroundRefresh == nil else { return }
        let started = generation
        let settings = settings
        let probe = probe
        backgroundRefresh = Task(priority: .utility) {
            let snapshot = await Self.snapshot(settings: settings, probe: probe)
            self.backgroundRefresh = nil
            guard self.generation == started else { return }
            self.publish(snapshot.fullDiskAccess, to: \.fullDiskAccessGranted)
            self.publish(snapshot.automation, to: \.automationGranted)
            self.publish(snapshot.appManagement, to: \.appManagementGranted)
            self.publish(snapshot.backgroundHelper, to: \.backgroundHelperStatus)
            self.publishVerifiedNow()
        }
    }

    /// What a background refresh learns off the main thread.
    nonisolated struct PermissionSnapshot: Sendable {
        let fullDiskAccess: Bool
        let automation: Bool
        let appManagement: Bool
        let backgroundHelper: HelperStatus
    }

    @concurrent
    nonisolated private static func snapshot(
        settings: any SettingsRepository, probe: any PermissionProbing
    ) async -> PermissionSnapshot {
        let fullDiskAccess = settings.hasFullDiskAccess()
        return PermissionSnapshot(
            fullDiskAccess: fullDiskAccess,
            automation: probe.checkAutomationPermission(),
            appManagement: probe.checkAppManagementPermission(hasFDA: fullDiskAccess),
            backgroundHelper: probe.checkBackgroundHelperStatus())
    }

    /// Publishes the time of the checks just made.
    private func publishVerifiedNow() {
        let df = DateFormatter()
        df.timeStyle = .medium
        publish(df.string(from: Date()), to: \.lastVerifiedString)
    }

    // 1. Full Disk Access: Register in TCC list & open System Settings -> Full Disk Access
    public func requestFullDiskAccess() -> String {
        probe.touchProtectedPathsForFullDiskAccess()

        openSystemPane("x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")
        refreshAll(silent: true)
        return fullDiskAccessGranted
            ? "Full Disk Access is already active for Clarify."
            : "Opened System Settings → Full Disk Access. Toggle Clarify.app ON to grant."
    }

    // 2. Automation (System Events): Launch System Events & send AppleEvent to trigger native TCC consent dialog
    /// Nil when a prompt already runs.
    public func requestAutomation() -> String? {
        guard !isRequesting else { return nil }
        isRequesting = true
        defer { isRequesting = false }
        probe.runSystemEventsAutomationProbe()
        dropQueuedClicks()
        refreshAll(silent: true)
        if !automationGranted {
            openSystemPane("x-apple.systempreferences:com.apple.preference.security?Privacy_Automation")
            return
                "Requested System Events Automation permission. Approve the macOS prompt or enable in System Settings → Automation."
        }
        SoundPlayer.play(.cleanCompleted)
        return "Automation (System Events) permission granted!"
    }

    // 3. App Management (kTCCServiceSystemPolicyAppBundles): Trigger native macOS App Management consent dialog
    public func requestAppManagement() -> String {
        probe.probeAppManagementAccess()
        refreshAll(silent: true)
        if !appManagementGranted {
            openSystemPane("x-apple.systempreferences:com.apple.preference.security?Privacy_AppBundles")
            return "Opened System Settings → App Management. Toggle Clarify.app ON to allow uninstalling/updating apps."
        }
        SoundPlayer.play(.cleanCompleted)
        return "App Management permission granted!"
    }

    // 4. Background Helper (SMAppService launchd daemon): Register once & open Login Items & Extensions
    public func requestBackgroundHelper() -> String {
        let loginItemsPane = "x-apple.systempreferences:com.apple.LoginItems-Settings.extension"
        var registerError: (any Error)?
        if backgroundHelperStatus == .notRegistered {
            do {
                try probe.registerBackgroundHelper()
            } catch {
                registerError = error
            }
        }
        refreshAll(silent: true)
        // A registration that failed says why and opens nothing; a build or user the helper does not serve is told
        // so; otherwise Login Items & Extensions opens, where the user allows the helper or turns it off (US3, US9).
        switch backgroundHelperStatus {
        case .enabled:
            openSystemPane(loginItemsPane)
            return "Opened System Settings → Login Items & Extensions, where you can turn Background Helper off."
        case .requiresApproval:
            openSystemPane(loginItemsPane)
            return "Opened System Settings → Login Items & Extensions. Allow Clarify in the background."
        case .notRegistered:
            if let registerError {
                return String(
                    localized:
                        "Background Helper could not be registered: \(registerError.localizedDescription) Clarify will ask for an administrator's password when needed."
                )
            }
            openSystemPane(loginItemsPane)
            return "Opened System Settings → Login Items & Extensions. Allow Clarify in the background."
        case .notFound:
            return
                "Background Helper works only in a signed Release build of Clarify run by an administrator; Clarify will ask for an administrator's password when needed."
        }
    }

    /// Drops the clicks queued for the app, such as those made while a prompt held the main thread: AppKit would
    /// deliver them once it ends, each starting a request again.
    public static func discardQueuedClicks() {
        NSApplication.shared.discardEvents(matching: [.leftMouseDown, .leftMouseUp], before: nil)
    }

    private func publish<Value: Equatable>(
        _ value: Value, to property: ReferenceWritableKeyPath<PermissionMonitor, Value>
    ) {
        if self[keyPath: property] != value {
            self[keyPath: property] = value
        }
    }

    public func openSystemPane(_ urlString: String) {
        openPane(urlString)
    }

    /// Opens the pane at `urlString` in System Settings, or System Settings itself when the pane does not open.
    public static func openInSystemSettings(_ urlString: String) {
        if let url = URL(string: urlString), NSWorkspace.shared.open(url) {
            return
        }
        NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/System Settings.app"))
    }
}
