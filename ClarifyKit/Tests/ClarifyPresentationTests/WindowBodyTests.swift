import AppKit
import ClarifyDomain
import ClarifyTestSupport
import Foundation
import SwiftUI
import Testing

@testable import ClarifyPresentation

extension HostedViewTests {
    /// Settings on each tab, the windows of the app menu and Settings, onboarding and the menu bar panel, built with
    /// fakes and hosted, so their `body` and `onAppear` run. Opening them reads the current state and asks for no
    /// permission; nothing here presses a button.
    @Suite("Window bodies")
    @MainActor
    struct WindowBodies {
        /// What `PermissionMonitor.refreshAll` reads from the probe. None of it raises a prompt.
        static let permissionChecks = [
            "checkAutomationPermission()", "checkAppManagementPermission(hasFDA:)",
            "checkBackgroundHelperStatus()",
        ]

        /// The windows of the app menu and Settings, at the sizes `SettingsWindowController` opens them with.
        static let modals: [String: (size: NSSize, make: (@escaping () -> Void) -> AnyView)] = [
            "About Clarify": (NSSize(width: 390, height: 320), { AnyView(AboutModalView(onClose: $0)) }),
            "What's New in Clarify": (NSSize(width: 470, height: 370), { AnyView(WhatsNewModalView(onClose: $0)) }),
            "Terms of Service": (
                NSSize(width: 480, height: 390), { AnyView(LegalDocumentModalView(kind: .terms, onClose: $0)) }
            ),
            "Privacy Policy": (
                NSSize(width: 480, height: 390), { AnyView(LegalDocumentModalView(kind: .privacy, onClose: $0)) }
            ),
            "Screen Cleaning Mode": (
                NSSize(width: 520, height: 360), { AnyView(ScreenCleaningModalView(onClose: $0)) }
            ),
        ]

        @Test(arguments: SettingsTab.allCases.map(\.rawValue))
        func settingsTab(_ name: String) async throws {
            try await preservingDefaults {
                let tab = try #require(SettingsTab(rawValue: name))
                let settingsLog = PortCallLog()
                let probeLog = PortCallLog()
                let settings = FakeSettings(
                    enabledNodes: ["junkSweep"], ignored: ["junkSweep": ["/tmp/clarify-tests/keep"]], log: settingsLog)
                let monitor = PermissionMonitor(settings: settings, probe: FakePermissionProbe(log: probeLog))
                let window = HostedView(SettingsScreen(initialTab: tab, settings: settings, permissionMonitor: monitor))
                defer { window.close() }
                await window.settle()

                #expect(window.host.fittingSize == NSSize(width: 684, height: 596))
                #expect(window.drawnColorCount() > HostedView.minimumColors)
                // Each permission is checked when the monitor is made and again when the window opens; nothing
                // else is asked of the probe, so no permission is requested.
                #expect(Set(probeLog.calls) == Set(Self.permissionChecks))
                #expect(Self.permissionChecks.allSatisfy { check in probeLog.calls.filter { $0 == check }.count == 2 })
                // The scanning modules and the ignore list are read when the screen is made and again when it
                // appears, and General reads the apps silenced in the Trash prompt; opening a tab only reads.
                #expect(settingsLog.calls.filter { $0 == "enabledScanningNodes()" }.count == 2)
                #expect(settingsLog.calls.filter { $0 == "loadIgnoredPaths()" }.count == 2)
                #expect(
                    Set(settingsLog.calls).isSubset(of: [
                        "enabledScanningNodes()", "loadIgnoredPaths()", "hasFullDiskAccess()",
                        "loadIgnoredTrashPromptBundleIDs()",
                    ]))
            }
        }

        @Test(arguments: [
            "About Clarify", "What's New in Clarify", "Terms of Service", "Privacy Policy", "Screen Cleaning Mode",
        ])
        func modal(_ title: String) async throws {
            try await preservingDefaults {
                let modal = try #require(Self.modals[title])
                var closed = false
                let window = HostedView(modal.make { closed = true }, size: modal.size)
                defer { window.close() }
                await window.settle()

                #expect(window.drawnColorCount() > HostedView.minimumColors)
                #expect(!closed)
            }
        }

        /// A first launch plays IntroVideo.mp4. The video is one of the missing assets, so the view moves straight on
        /// to the Full Disk Access step and remembers that the video was seen; the next launch opens on that step.
        @Test func onboardingMovesPastTheMissingVideoToFullDiskAccess() async throws {
            try await preservingDefaults {
                let log = PortCallLog()
                let firstLaunch = OnboardingCoordinator(probe: FakePermissionProbe(log: log))
                #expect(firstLaunch.currentStep == .introVideo)
                let first = HostedView(
                    OnboardingFlowView(coordinator: firstLaunch), size: NSSize(width: 1200, height: 720))
                defer { first.close() }
                try await first.wait { firstLaunch.currentStep != .introVideo }

                #expect(firstLaunch.currentStep == .requestFullDiskAccess)
                #expect(UserDefaults.standard.bool(forKey: "clarify.onboarding.introVideoSeen.v2"))

                let nextLaunch = OnboardingCoordinator(probe: FakePermissionProbe(log: log))
                #expect(nextLaunch.currentStep == .requestFullDiskAccess)
                let next = HostedView(
                    OnboardingFlowView(coordinator: nextLaunch), size: NSSize(width: 1200, height: 720))
                defer { next.close() }
                await next.settle()

                #expect(next.drawnColorCount() > HostedView.minimumColors)
                #expect(Set(log.calls) == ["onboardingHasFullDiskAccess()"])
            }
        }

        @Test func onboardingGrantedStep() async throws {
            try await preservingDefaults {
                // Granted, so a tick of the coordinator's poll while the window settles cannot take the step back.
                let probe = SwitchableFullDiskAccessProbe(granted: true)
                let log = probe.log
                let coordinator = OnboardingCoordinator(probe: probe)
                coordinator.currentStep = .fullDiskAccessGranted
                let window = HostedView(
                    OnboardingFlowView(coordinator: coordinator), size: NSSize(width: 1200, height: 720))
                defer { window.close() }
                await window.settle()

                #expect(coordinator.currentStep == .fullDiskAccessGranted)
                #expect(window.drawnColorCount() > HostedView.minimumColors)
                #expect(Set(log.calls) == ["onboardingHasFullDiskAccess()"])
            }
        }

        @Test func menuBarPanelReadsTheFreeDiskSpaceOnOpening() async throws {
            try await preservingDefaults {
                let log = PortCallLog()
                var closed = false
                var detailShown: [Bool] = []
                let panel = HostedView(
                    MenuBarPanelView(
                        onClose: { closed = true }, onDetailSelectionChanged: { detailShown.append($0) },
                        settings: FakeSettings(enabledNodes: [], log: log)))
                defer { panel.close() }
                await panel.settle()

                #expect(panel.host.fittingSize == NSSize(width: 432, height: 708))
                #expect(panel.drawnColorCount() > HostedView.minimumColors)
                #expect(log.calls == ["currentDiskSpace()"])
                #expect(!closed)
                #expect(detailShown.isEmpty)
            }
        }

        /// While the panel shows, it refreshes every 2 seconds. Closing it hides the panel, which keeps its window for
        /// the next opening; the view it showed must stop refreshing, since no one sees it and the next opening builds
        /// a new one. The view goes on the next turn of the main actor, after the click that closed the panel.
        @Test func aClosedMenuBarPanelStopsRefreshing() async throws {
            try await preservingDefaults {
                let log = PortCallLog()
                let panel = Self.offscreenPanel(
                    showing: MenuBarPanelView(
                        onClose: {}, onDetailSelectionChanged: { _ in },
                        settings: FakeSettings(enabledNodes: [], log: log), telemetrySampler: FakeTelemetry(log: log)))
                defer { panel.contentView = nil }

                let samples = { log.calls.filter { $0 == "sampleCurrentTelemetry()" }.count }
                try await Self.waitUntil { samples() == 2 }
                #expect(samples() == 2, "the panel samples once as it opens and again every 2 seconds")

                StatusBarMenuController.releaseContentWhenHidden(panel)
                #expect(panel.contentView != nil, "the view went while the click that closed the panel was handled")
                try await Self.waitUntil { panel.contentView == nil }
                #expect(panel.contentView == nil)
                let callsWhenClosed = log.calls.count
                try await Task.sleep(for: .milliseconds(2_300))
                #expect(log.calls.count == callsWhenClosed, "a closed panel read the disk or sampled telemetry")
            }
        }

        /// A panel shown again before its old view goes, as when the status item is clicked right after a click outside
        /// closed the panel, keeps the view it shows.
        @Test func aPanelShownAgainBeforeTheReleaseKeepsItsView() async throws {
            try await preservingDefaults {
                let panel = Self.offscreenPanel(
                    showing: MenuBarPanelView(
                        onClose: {}, onDetailSelectionChanged: { _ in }, settings: FakeSettings(enabledNodes: [])))
                defer {
                    panel.orderOut(nil)
                    panel.contentView = nil
                }
                StatusBarMenuController.releaseContentWhenHidden(panel)
                panel.orderFrontRegardless()
                for _ in 0..<10 { await Task.yield() }
                #expect(panel.contentView != nil)

                panel.orderOut(nil)
                StatusBarMenuController.releaseContentWhenHidden(panel)
                try await Self.waitUntil { panel.contentView == nil }
                #expect(panel.contentView == nil)
            }
        }

        /// On Storage, every refresh asks for the Trash's size off the main thread. A big Trash can take longer to walk
        /// than the 2 seconds between refreshes; a refresh then waits for the walk in progress instead of starting
        /// another, and the first refresh after it ends starts the next one.
        @Test func theStorageDetailMeasuresTheTrashOneWalkAtATime() async throws {
            try await preservingDefaults {
                try await Self.waitUntil { !MenuBarPanelView.isMeasuringTrash }
                #expect(!MenuBarPanelView.isMeasuringTrash, "an earlier test left a walk of the Trash running")
                let log = PortCallLog()
                let settings = FakeSettings(
                    enabledNodes: [], trashSizeBytes: 2_500_000_000, holdingTrashSize: true, log: log)
                let panel = HostedView(
                    MenuBarPanelView(
                        onClose: {}, onDetailSelectionChanged: { _ in }, settings: settings, initialDetail: .storage))
                defer { panel.close() }
                let diskReads = { log.calls.filter { $0 == "currentDiskSpace()" }.count }

                try await panel.wait { settings.trashSizeCallsOnMainThread.count == 1 }
                #expect(settings.trashSizeCallsOnMainThread == [false])
                // The next refresh, with the first walk still running.
                try await Self.waitUntil { diskReads() == 2 }
                #expect(diskReads() == 2)
                #expect(settings.trashSizeCallsOnMainThread == [false])

                settings.releaseTrashSize()
                try await Self.waitUntil { settings.trashSizeCallsOnMainThread.count == 2 }
                #expect(settings.trashSizeCallsOnMainThread == [false, false])
                settings.releaseTrashSize()
                try await Self.waitUntil { !MenuBarPanelView.isMeasuringTrash }
                #expect(!MenuBarPanelView.isMeasuringTrash, "a walk of the Trash is still running")
            }
        }

        /// A walk goes on after its panel closes. A panel opened again on Storage meanwhile waits for it.
        @Test func aPanelOpenedAgainWaitsForTheLastPanelsWalk() async throws {
            try await preservingDefaults {
                try await Self.waitUntil { !MenuBarPanelView.isMeasuringTrash }
                #expect(!MenuBarPanelView.isMeasuringTrash, "an earlier test left a walk of the Trash running")
                let log = PortCallLog()
                let settings = FakeSettings(
                    enabledNodes: [], trashSizeBytes: 2_500_000_000, holdingTrashSize: true, log: log)
                // The first panel opens on Storage and closes while its walk runs; its view goes, as a closed panel's
                // does.
                let first = Self.offscreenPanel(
                    showing: MenuBarPanelView(
                        onClose: {}, onDetailSelectionChanged: { _ in }, settings: settings, initialDetail: .storage))
                try await Self.waitUntil { settings.trashSizeCallsOnMainThread.count == 1 }
                first.contentView = nil

                let second = HostedView(
                    MenuBarPanelView(
                        onClose: {}, onDetailSelectionChanged: { _ in }, settings: settings, initialDetail: .storage))
                defer { second.close() }
                let diskReads = { log.calls.filter { $0 == "currentDiskSpace()" }.count }
                // The second panel's opening refresh and its next one, both with the first walk still running.
                try await Self.waitUntil { diskReads() == 3 }
                #expect(diskReads() == 3)
                #expect(settings.trashSizeCallsOnMainThread == [false])

                settings.releaseTrashSize()
                try await Self.waitUntil { settings.trashSizeCallsOnMainThread.count == 2 }
                #expect(settings.trashSizeCallsOnMainThread == [false, false])
                settings.releaseTrashSize()
                try await Self.waitUntil { !MenuBarPanelView.isMeasuringTrash }
                #expect(!MenuBarPanelView.isMeasuringTrash, "a walk of the Trash is still running")
            }
        }

        /// A borderless panel far from every screen showing `view`, as the status item's panel shows the menu bar
        /// panel. It is not ordered in.
        private static func offscreenPanel(showing view: some View) -> NSPanel {
            let panel = NSPanel(
                contentRect: NSRect(x: -20_000, y: -20_000, width: 432, height: 708),
                styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            panel.isReleasedWhenClosed = false
            panel.contentView = NSHostingView(rootView: view)
            panel.contentView?.layoutSubtreeIfNeeded()
            return panel
        }

        /// Lets the main actor run until `condition` holds, for about four seconds at most: longer than one 2-second
        /// refresh of the menu bar panel.
        private static func waitUntil(_ condition: () -> Bool) async throws {
            var attempts = 0
            while !condition() && attempts < 200 {
                attempts += 1
                try await Task.sleep(for: .milliseconds(20))
            }
        }
    }
}
