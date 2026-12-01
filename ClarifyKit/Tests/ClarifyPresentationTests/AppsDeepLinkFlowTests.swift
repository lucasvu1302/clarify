import AppKit
import ClarifyDomain
import ClarifyTestSupport
import Foundation
import SwiftUI
import Testing

@testable import ClarifyPresentation

extension HostedViewTests {
    /// Links from other apps and pages (`clarify://`, Open With, a drop) on the Applications screen: they never change
    /// the ticks, a link that needs a scan lands where it asked once the scan ends, and a link that comes while a
    /// removal waits starts no scan until the removal is done (lane B, UA1, UA4, UA12; SPEC-CLARIFY-2026-11-30-004 R1.a,
    /// R6.a, R6.b).
    @Suite("Applications deep links")
    @MainActor
    struct AppsDeepLinkFlows {
        private static let size = NSSize(width: 947, height: 720)
        private static let uninstall = NSPoint(x: 872, y: 720 - 684)
        private static let done = NSPoint(x: 473.5, y: 720 - 669)
        /// Cancel on the Reset confirmation.
        private static let resetCancel = NSPoint(x: 479.5, y: 720 - 510)

        private static func blankIcons() -> FileIconCache {
            FileIconCache(fetch: { _ in NSImage(size: NSSize(width: 16, height: 16)) })
        }

        private static func post(_ link: DeepLink) {
            NotificationCenter.default.post(name: MainShellView.appsDeepLinkNotification, object: link)
        }

        /// An uninstall link, and an Open With of an app, leave the user's ticks as they were: Uninstall then takes
        /// those ticks, not the linked app (R1.a).
        @Test(arguments: [false, true])
        func aLinkNeverChangesTheTicks(openWith: Bool) async throws {
            try await preservingDefaults {
                let apps = AppsFixtures.apps
                let ticked: Set<UUID> = [apps[4].id, apps[9].id, apps[10].id]
                let linked = apps[2]
                let engine = RecordingApplicationsManager()
                let window = HostedView(
                    AppsScreen(
                        engine: engine, initialStage: .focusedReview(.uninstaller), apps: apps,
                        selectedAppIDs: ticked, icons: Self.blankIcons()),
                    size: Self.size)
                defer { window.close() }
                await window.settle()

                Self.post(
                    openWith
                        ? .inspectApplicationBundle(linked.bundleURL)
                        : .applicationAction(bundleID: linked.bundleIdentifier, reset: false))
                try await Task.sleep(for: .milliseconds(100))
                await window.settle()
                window.click(at: Self.uninstall)
                try await window.wait { !engine.removals.isEmpty }

                #expect(Set(engine.removals.first?.apps.map(\.id) ?? []) == ticked)
            }
        }

        /// A link that comes on the overview while a search typed in the manager is still there shows the linked app:
        /// the search the Uninstaller would apply is cleared, so Uninstall then takes the ticked app (T11 review).
        @Test func aLinkFromTheOverviewClearsASearchThatWouldHideTheApp() async throws {
            try await preservingDefaults {
                let apps = AppsFixtures.apps
                let raycast = try #require(apps.first { $0.displayName == "Raycast" })
                let engine = RecordingApplicationsManager()
                let window = HostedView(
                    AppsScreen(
                        engine: engine, initialStage: .bentoSummary, apps: apps, selectedAppIDs: [raycast.id],
                        icons: Self.blankIcons(), showingSearch: true, searchText: "Notion"),
                    size: Self.size)
                defer { window.close() }
                await window.settle()

                Self.post(.applicationAction(bundleID: raycast.bundleIdentifier, reset: false))
                try await Task.sleep(for: .milliseconds(100))
                await window.settle()
                window.click(at: Self.uninstall)
                try await window.wait { !engine.removals.isEmpty }

                #expect(engine.removals.map { $0.apps.map(\.displayName) } == [["Raycast"]])
            }
        }

        /// What the screen told the shell, each time it said whether it shows its results.
        private final class ResultStates {
            var states: [Bool] = []
        }

        /// A link to the Updater on a screen not scanned yet scans, then opens the Updater: a results screen, neither
        /// the intro nor the scanning screen (T11 review F12), and not the bento (R6.a).
        @Test func aLinkThatNeedsAScanLandsWhereItAsked() async throws {
            try await preservingDefaults {
                let apps = AppsFixtures.apps
                let engine = RecordingApplicationsManager(apps: apps)
                let results = ResultStates()
                let window = HostedView(
                    AppsScreen(
                        engine: engine, initialStage: .intro, apps: [], icons: Self.blankIcons(),
                        onResultsStateChanged: { results.states.append($0) }),
                    size: Self.size)
                defer { window.close() }
                await window.settle()

                Self.post(.appsTab(.updater))
                try await window.wait { engine.calls.contains("scanInstallationFiles()") }
                let shown = try await window.settledPixels()

                #expect(results.states.last == true, "the link left the screen on the intro or the scanning screen")
                let bento = HostedView(
                    AppsScreen(
                        engine: RecordingApplicationsManager(), initialStage: .bentoSummary, apps: apps,
                        icons: Self.blankIcons()),
                    size: Self.size)
                defer { bento.close() }
                await bento.settle()

                #expect(shown != (try await bento.settledPixels()), "the scan ended on the bento")
                // Nor on another manager tab: the Uninstaller and Leftovers with the same apps look otherwise.
                for tab in [AppsScreen.SubModuleTab.uninstaller, .leftovers] {
                    let other = HostedView(
                        AppsScreen(
                            engine: RecordingApplicationsManager(), initialStage: .fullManager(tab), apps: apps,
                            icons: Self.blankIcons()),
                        size: Self.size)
                    defer { other.close() }
                    await other.settle()
                    #expect(shown != (try await other.settledPixels()), "the scan ended on \(tab)")
                }
            }
        }

        /// A link that comes while a removal waits starts no scan; once the removal is done and the user leaves its
        /// completion, the link goes on (R6.b).
        @Test func aLinkWaitsForTheRemovalToEnd() async throws {
            try await preservingDefaults {
                let apps = AppsFixtures.apps
                let gate = CallGate(shut: true)
                let engine = RecordingApplicationsManager(apps: apps, gate: gate)
                let window = HostedView(
                    AppsScreen(
                        engine: engine, initialStage: .focusedReview(.uninstaller), apps: apps,
                        selectedAppIDs: [apps[9].id], icons: Self.blankIcons()),
                    size: Self.size)
                defer { window.close() }
                await window.settle()

                window.click(at: Self.uninstall)
                try await window.wait { gate.heldCount == 1 }
                Self.post(.applicationAction(bundleID: "com.example.NotListed", reset: false))
                try await Task.sleep(for: .milliseconds(150))
                await window.settle()
                let scannedWhileRemoving = engine.calls.contains("scanInstalledApplications(onProgress:)")
                gate.releaseOldest()
                try await window.wait { engine.removals.count == 1 }
                try await Task.sleep(for: .milliseconds(100))
                await window.settle()
                window.click(at: Self.done)
                try await window.wait { engine.calls.contains("scanInstalledApplications(onProgress:)") }

                #expect(!scannedWhileRemoving)
                #expect(engine.calls.contains("scanInstalledApplications(onProgress:)"))
            }
        }

        /// A link that comes while the Reset confirmation is open goes on once the user cancels it, not at some later
        /// end of another step (lane B, review F6).
        @Test func aLinkWaitingOnTheResetConfirmationGoesOnAfterCancel() async throws {
            try await preservingDefaults {
                let apps = AppsFixtures.apps
                let engine = RecordingApplicationsManager(apps: apps)
                let window = HostedView(
                    AppsScreen(
                        engine: engine, initialStage: .focusedReview(.uninstaller), apps: apps,
                        icons: Self.blankIcons()),
                    size: Self.size)
                defer { window.close() }
                await window.settle()

                Self.post(.applicationAction(bundleID: apps[9].bundleIdentifier, reset: true))
                try await Task.sleep(for: .milliseconds(100))
                await window.settle()
                Self.post(.applicationAction(bundleID: "com.example.NotListed", reset: false))
                try await Task.sleep(for: .milliseconds(100))
                _ = try await window.settledPixels()
                let scannedWhileConfirming = engine.calls.contains("scanInstalledApplications(onProgress:)")
                window.click(at: Self.resetCancel)
                try await window.wait { engine.calls.contains("scanInstalledApplications(onProgress:)") }

                #expect(!scannedWhileConfirming)
                #expect(engine.calls.contains("scanInstalledApplications(onProgress:)"))
            }
        }
    }
}
