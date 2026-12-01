import AppKit
import ClarifyDomain
import ClarifyTestSupport
import Combine
import Foundation
import SwiftUI
import Testing

@testable import ClarifyPresentation

/// Counts the times the app became active from now until `stop()`. The system can make the test runner active at any
/// moment, and Clarify checks permissions as it becomes active, so tests that count checks tell those apart.
nonisolated final class ActivationCount: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    private var observer: NSObjectProtocol?

    init() {
        observer = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification, object: nil, queue: nil
        ) { [weak self] _ in
            self?.increment()
        }
    }

    var value: Int { lock.withLock { count } }

    func stop() {
        if let observer { NotificationCenter.default.removeObserver(observer) }
    }

    private func increment() {
        lock.withLock { count += 1 }
    }
}

/// What a refresh asks and publishes, and on which thread, as the monitor had it on 2026-10-28.
@Suite("Permission monitor refresh")
@MainActor
struct PermissionMonitorRefreshTests {
    static let checksInOrder = [
        "hasFullDiskAccess()", "checkAutomationPermission()", "checkAppManagementPermission(hasFDA:)",
        "checkBackgroundHelperStatus()",
    ]

    /// A refresh checks Full Disk Access, then each permission in turn, all on the main thread, and gives App
    /// Management that refresh's Full Disk Access answer.
    @Test func aRefreshChecksEachPermissionInOrderOnTheMainThread() {
        let log = PortCallLog()
        let settings = FakeSettings(enabledNodes: [], fullDiskAccess: true, log: log)
        let probe = FakePermissionProbe(log: log)
        let monitor = PermissionMonitor(settings: settings, probe: probe)
        #expect(log.calls == Self.checksInOrder)
        #expect(probe.checks.map(\.onMainThread) == [true, true, true])
        #expect(settings.fullDiskAccessCallsOnMainThread == [true])

        settings.fullDiskAccess = false
        monitor.refreshAll(silent: true)
        #expect(log.calls == Self.checksInOrder + Self.checksInOrder)
        #expect(probe.appManagementFullDiskAccess == [true, false])
    }

    /// Each flag is the answer its check gave, and the granted count counts the flags that are on.
    @Test func eachFlagIsTheAnswerItsCheckGave() {
        let probe = FakePermissionProbe(answers: .init(automation: false, appManagement: true))
        let monitor = PermissionMonitor(settings: FakeSettings(enabledNodes: [], fullDiskAccess: true), probe: probe)
        #expect(monitor.fullDiskAccessGranted)
        #expect(!monitor.automationGranted)
        #expect(monitor.appManagementGranted)
        #expect(monitor.grantedCount == 2)
    }

    /// Lets the main actor run until `condition` holds, for about two seconds at most.
    private static func waitUntil(_ condition: () -> Bool) async throws {
        var attempts = 0
        while !condition() && attempts < 100 {
            attempts += 1
            try await Task.sleep(for: .milliseconds(20))
        }
    }

    /// A background refresh checks Full Disk Access, Automation and App Management off the main thread, and publishes
    /// every answer on the main actor.
    @Test func aBackgroundRefreshChecksOffTheMainThreadAndPublishesTheAnswers() async throws {
        let settings = FakeSettings(enabledNodes: [])
        let probe = FakePermissionProbe()
        let monitor = PermissionMonitor(settings: settings, probe: probe)
        let before = probe.checks.count
        settings.fullDiskAccess = true
        probe.answers = .init(automation: true, appManagement: true, backgroundHelper: .enabled)

        monitor.refreshInBackground()
        let refresh = try #require(monitor.backgroundRefresh)
        await refresh.value

        let background = Array(probe.checks.dropFirst(before))
        #expect(
            background.map(\.check) == [
                "checkAutomationPermission()", "checkAppManagementPermission(hasFDA:)",
                "checkBackgroundHelperStatus()",
            ])
        #expect(background.map(\.onMainThread) == [false, false, false])
        #expect(settings.fullDiskAccessCallsOnMainThread == [true, false])
        #expect(probe.appManagementFullDiskAccess == [false, true])
        #expect(monitor.grantedCount == 4)
        #expect(monitor.backgroundRefresh == nil)
    }

    /// A refresh run on the main thread while a background one waits keeps its answers: the older background answers
    /// are dropped.
    @Test func aRefreshOnTheMainThreadKeepsItsAnswersOverAnOlderBackgroundOne() async throws {
        let settings = FakeSettings(enabledNodes: [])
        let probe = FakePermissionProbe(holdingAutomation: true)
        let monitor = PermissionMonitor(settings: settings, probe: probe)
        defer { probe.releaseAutomation() }
        monitor.refreshInBackground()
        let refresh = try #require(monitor.backgroundRefresh)
        try await Self.waitUntil {
            probe.checks.contains { $0.check == "checkAutomationPermission()" && !$0.onMainThread }
        }

        settings.fullDiskAccess = true
        probe.answers = .init(automation: true, appManagement: true)
        monitor.refreshAll(silent: true)
        let afterTheRefresh = probe.checks.count
        settings.fullDiskAccess = false
        probe.answers = .init()
        probe.releaseAutomation()
        await refresh.value

        #expect(monitor.fullDiskAccessGranted)
        #expect(monitor.automationGranted)
        #expect(monitor.appManagementGranted)
        #expect(probe.checks.dropFirst(afterTheRefresh).allSatisfy { !$0.onMainThread })
    }

    /// While a background refresh runs, asking for another does nothing.
    @Test func onlyOneBackgroundRefreshRunsAtATime() async throws {
        let probe = FakePermissionProbe(holdingAutomation: true)
        let monitor = PermissionMonitor(settings: FakeSettings(enabledNodes: []), probe: probe)
        defer { probe.releaseAutomation() }
        monitor.refreshInBackground()
        let refresh = try #require(monitor.backgroundRefresh)
        monitor.refreshInBackground()
        #expect(monitor.backgroundRefresh == refresh)

        probe.releaseAutomation()
        await refresh.value
        #expect(probe.checks.filter { $0.check == "checkAutomationPermission()" && !$0.onMainThread }.count == 1)
    }
}

extension HostedViewTests {
    /// Settings checks the permissions when it opens, on a 1.5-second timer while it shows General or Permissions, and
    /// when Clarify becomes active. Some of the checks read the TCC database and list /Applications on the main thread,
    /// so they run only while someone can see Settings.
    @Suite("Settings permission checks")
    @MainActor
    struct SettingsPermissionChecks {
        /// The refreshes so far: each checks Automation once, on the main thread or off it.
        private static func checks(_ log: PortCallLog) -> Int {
            log.calls.filter { $0 == "checkAutomationPermission()" }.count
        }

        /// The refreshes Automation was checked in: on the main thread as the monitor is made and as the screen
        /// appears, and in the background on the timer and as Clarify becomes active.
        private static func refreshes(_ probe: FakePermissionProbe, onMainThread: Bool) -> Int {
            probe.checks.filter { $0.check == "checkAutomationPermission()" && $0.onMainThread == onMainThread }.count
        }

        @Test func thePermissionsArePolledOnlyWhileTheWindowCanBeSeen() async throws {
            try await preservingDefaults {
                let settings = FakeSettings(enabledNodes: [])
                let probe = FakePermissionProbe()
                let monitor = PermissionMonitor(settings: settings, probe: probe)
                var visible = true
                // Clarify becoming active refreshes the permissions too, seen or not, and the system can make the test
                // runner active at any moment: those refreshes are counted apart.
                let activations = ActivationCount()
                defer { activations.stop() }
                let window = HostedView(
                    SettingsScreen(
                        initialTab: .general, settings: settings, permissionMonitor: monitor,
                        windowCanBeSeen: { visible }))
                defer { window.close() }
                await window.settle()
                // As the monitor is made and as the screen appears. Other suites' tests on the main actor can hold
                // this one up past the timer's first tick, so the background refreshes are counted from here.
                #expect(Self.refreshes(probe, onMainThread: true) == 2)
                let opened = Self.refreshes(probe, onMainThread: false) - activations.value
                try await window.wait { Self.refreshes(probe, onMainThread: false) > opened + activations.value }
                #expect(
                    Self.refreshes(probe, onMainThread: false) == opened + activations.value + 1,
                    "a Settings window that can be seen polls every 1.5 seconds")

                visible = false
                let whenHidden = Self.refreshes(probe, onMainThread: false) - activations.value
                try await Task.sleep(for: .milliseconds(3_400))
                #expect(
                    Self.refreshes(probe, onMainThread: false) == whenHidden + activations.value,
                    "a Settings window no one can see polled the permissions")

                visible = true
                try await window.wait { Self.refreshes(probe, onMainThread: false) > whenHidden + activations.value }
                #expect(Self.refreshes(probe, onMainThread: false) == whenHidden + activations.value + 1)
            }
        }

        /// Closing Settings keeps its window for the next opening, which builds a new screen; the old screen goes, so
        /// its timer stops. It goes on the next turn of the main actor.
        @Test func aClosedSettingsWindowLetsGoOfItsScreen() async throws {
            try await preservingDefaults {
                let log = PortCallLog()
                let settings = FakeSettings(enabledNodes: [])
                let monitor = PermissionMonitor(settings: settings, probe: FakePermissionProbe(log: log))
                let window = Self.offscreenWindow(
                    showing: SettingsScreen(initialTab: .general, settings: settings, permissionMonitor: monitor))
                defer { window.contentView = nil }
                try await Self.waitUntil { Self.checks(log) == 3 }
                #expect(Self.checks(log) == 3)

                SettingsWindowController.releaseContentWhenClosed(window)
                #expect(window.contentView != nil)
                try await Self.waitUntil { window.contentView == nil }
                #expect(window.contentView == nil)
                let whenClosed = Self.checks(log)
                try await Task.sleep(for: .milliseconds(3_400))
                #expect(Self.checks(log) == whenClosed, "a closed Settings window polled the permissions")
            }
        }

        /// The Settings window's own observer lets go of its screen when the window closes, and a window that is not on
        /// screen cannot be seen.
        @Test func closingTheSettingsWindowLetsGoOfItsScreen() async throws {
            try await preservingDefaults {
                let settings = FakeSettings(enabledNodes: [])
                let monitor = PermissionMonitor(settings: settings, probe: FakePermissionProbe())
                let window = Self.offscreenWindow(
                    showing: SettingsScreen(initialTab: .scanning, settings: settings, permissionMonitor: monitor))
                let observer = SettingsWindowController.releaseContentOnClose(of: window)
                defer {
                    NotificationCenter.default.removeObserver(observer)
                    window.contentView = nil
                }
                #expect(!SettingsWindowController.canBeSeen(window))
                #expect(!SettingsWindowController.canBeSeen(nil))

                window.close()
                try await Self.waitUntil { window.contentView == nil }
                #expect(window.contentView == nil)
            }
        }

        /// A Settings window shown again before its old screen goes keeps the screen it shows.
        @Test func aSettingsWindowShownAgainBeforeTheReleaseKeepsItsScreen() async throws {
            try await preservingDefaults {
                let settings = FakeSettings(enabledNodes: [])
                let monitor = PermissionMonitor(settings: settings, probe: FakePermissionProbe())
                let window = Self.offscreenWindow(
                    showing: SettingsScreen(initialTab: .scanning, settings: settings, permissionMonitor: monitor))
                defer {
                    window.orderOut(nil)
                    window.contentView = nil
                }
                SettingsWindowController.releaseContentWhenClosed(window)
                window.orderFrontRegardless()
                for _ in 0..<10 { await Task.yield() }
                #expect(window.contentView != nil)

                window.orderOut(nil)
                SettingsWindowController.releaseContentWhenClosed(window)
                try await Self.waitUntil { window.contentView == nil }
                #expect(window.contentView == nil)
            }
        }

        @Test func activatingClarifyChecksThePermissionsOnlyWhileSettingsShows() async throws {
            try await preservingDefaults {
                let log = PortCallLog()
                let settings = FakeSettings(enabledNodes: [])
                let monitor = PermissionMonitor(settings: settings, probe: FakePermissionProbe(log: log))
                #expect(Self.checks(log) == 1)
                NotificationCenter.default.post(name: NSApplication.didBecomeActiveNotification, object: nil)
                try await Task.sleep(for: .milliseconds(200))
                #expect(
                    Self.checks(log) == 1, "Clarify checked the permissions as it became active with Settings closed")

                // The Scanning tab: the timer does not poll there.
                let window = HostedView(
                    SettingsScreen(initialTab: .scanning, settings: settings, permissionMonitor: monitor))
                defer { window.close() }
                await window.settle()
                let whenOpen = Self.checks(log)
                NotificationCenter.default.post(name: NSApplication.didBecomeActiveNotification, object: nil)
                try await window.wait { Self.checks(log) == whenOpen + 1 }
                #expect(Self.checks(log) == whenOpen + 1)
            }
        }

        /// The screen draws again whenever the monitor publishes. A refresh whose answers did not change publishes
        /// nothing for them, and the checks still run in the same order.
        @Test func aRefreshPublishesOnlyTheAnswersThatChanged() async throws {
            try await preservingDefaults {
                let log = PortCallLog()
                let monitor = PermissionMonitor(
                    settings: FakeSettings(enabledNodes: []), probe: FakePermissionProbe(log: log))
                var published = 0
                let subscription = monitor.$fullDiskAccessGranted.dropFirst().sink { _ in published += 1 }
                defer { subscription.cancel() }

                monitor.refreshAll(silent: true)
                monitor.refreshAll(silent: true)
                #expect(published == 0)
                #expect(Array(log.calls.suffix(WindowBodies.permissionChecks.count)) == WindowBodies.permissionChecks)
            }
        }

        /// The timer checks Full Disk Access, Automation and App Management off the main thread; opening Settings
        /// checks them on it.
        @Test func thePollChecksOffTheMainThread() async throws {
            try await preservingDefaults {
                let settings = FakeSettings(enabledNodes: [])
                let probe = FakePermissionProbe()
                let monitor = PermissionMonitor(settings: settings, probe: probe)
                let window = HostedView(
                    SettingsScreen(initialTab: .general, settings: settings, permissionMonitor: monitor))
                defer { window.close() }
                await window.settle()
                #expect(settings.fullDiskAccessCallsOnMainThread == [true, true])
                try await window.wait { settings.fullDiskAccessCallsOnMainThread.count >= 3 }
                #expect(settings.fullDiskAccessCallsOnMainThread.dropFirst(2).allSatisfy { !$0 })
                #expect(
                    probe.checks.filter { $0.check == "checkAutomationPermission()" }.map(\.onMainThread).prefix(3)
                        == [true, true, false])
            }
        }

        /// A borderless window far from every screen showing `view`. It is not ordered in.
        private static func offscreenWindow(showing view: some View) -> NSWindow {
            let window = NSWindow(
                contentRect: NSRect(x: -20_000, y: -20_000, width: 684, height: 596), styleMask: [.borderless],
                backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = NSHostingView(rootView: view)
            window.contentView?.layoutSubtreeIfNeeded()
            return window
        }

        /// Lets the main actor run until `condition` holds, for about four seconds at most.
        private static func waitUntil(_ condition: () -> Bool) async throws {
            var attempts = 0
            while !condition() && attempts < 200 {
                attempts += 1
                try await Task.sleep(for: .milliseconds(20))
            }
        }
    }
}
