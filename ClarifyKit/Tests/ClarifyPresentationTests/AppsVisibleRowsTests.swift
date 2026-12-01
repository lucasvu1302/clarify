import AppKit
import ClarifyDomain
import ClarifyTestSupport
import Foundation
import SwiftUI
import Testing

@testable import ClarifyPresentation

extension HostedViewTests {
    /// Apps' Remove and Uninstall act only on the ticked rows the search shows: a ticked row the search hides
    /// stays where it is (SPEC-CLARIFY-2026-11-30-001, R5). The fake engine records what it is asked to remove and moves
    /// nothing.
    @Suite("Applications visible rows")
    @MainActor
    struct AppsVisibleRowsFlows {
        private static let size = NSSize(width: 947, height: 720)
        /// The manager footer's Remove or Uninstall.
        private static let act = NSPoint(x: 872, y: 720 - 684)

        private static func blankIcons() -> FileIconCache {
            FileIconCache(fetch: { _ in NSImage(size: NSSize(width: 16, height: 16)) })
        }

        /// Every leftover group is ticked after the scan; with "Gone" typed in the search, Remove takes only the group
        /// the search shows.
        @Test func removeTakesOnlyTheLeftoverGroupsTheSearchShows() async throws {
            try await preservingDefaults {
                let groups = AppsFixtures.leftovers
                let engine = RecordingApplicationsManager(leftovers: groups)
                let window = HostedView(
                    AppsScreen(
                        engine: engine, initialStage: .fullManager(.leftovers), apps: [], leftovers: groups,
                        selectedLeftoverIDs: Set(groups.map(\.id)), icons: Self.blankIcons(), showingSearch: true,
                        searchText: "Gone"),
                    size: Self.size)
                defer { window.close() }
                await window.settle()

                window.click(at: Self.act)
                try await window.wait { !engine.removals.isEmpty }

                #expect(engine.removals.map { $0.groups.map(\.expectedBundleID) } == [["com.example.Gone"]])
            }
        }

        /// Notion and Raycast are ticked; with "Notion" typed in the search, Uninstall takes Notion alone.
        @Test func uninstallTakesOnlyTheAppsTheSearchShows() async throws {
            try await preservingDefaults {
                let apps = AppsFixtures.apps
                let notion = try #require(apps.first { $0.displayName == "Notion" })
                let raycast = try #require(apps.first { $0.displayName == "Raycast" })
                let engine = RecordingApplicationsManager(apps: apps)
                let window = HostedView(
                    AppsScreen(
                        engine: engine, initialStage: .fullManager(.uninstaller), apps: apps,
                        selectedAppIDs: [notion.id, raycast.id], icons: Self.blankIcons(), showingSearch: true,
                        searchText: "Notion"),
                    size: Self.size)
                defer { window.close() }
                await window.settle()

                window.click(at: Self.act)
                try await window.wait { !engine.removals.isEmpty }

                #expect(engine.removals.map { $0.apps.map(\.displayName) } == [["Notion"]])
            }
        }

        /// Every installer is ticked; with "Setup" typed in the search, Remove takes only the installer the search
        /// shows (T11 review F8).
        @Test func removeTakesOnlyTheInstallersTheSearchShows() async throws {
            try await preservingDefaults {
                let installers = AppsFixtures.installers
                let engine = RecordingApplicationsManager(installers: installers)
                let window = HostedView(
                    AppsScreen(
                        engine: engine, initialStage: .fullManager(.installers), apps: [], installers: installers,
                        selectedInstallerIDs: Set(installers.map(\.id)), icons: Self.blankIcons(),
                        showingSearch: true, searchText: "Setup"),
                    size: Self.size)
                defer { window.close() }
                await window.settle()

                window.click(at: Self.act)
                try await window.wait { !engine.removals.isEmpty }

                #expect(engine.removals.map { $0.groups.map(\.expectedBundleID) } == [["Setup.dmg"]])
            }
        }
    }
}
