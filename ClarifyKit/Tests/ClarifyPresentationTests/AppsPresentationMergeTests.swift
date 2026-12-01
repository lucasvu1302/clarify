import AppKit
import ClarifyDomain
import ClarifyTestSupport
import Foundation
import SwiftUI
import Testing

@testable import ClarifyPresentation

extension HostedViewTests {
    @Suite("Applications Purgr Merge UI & Listing")
    @MainActor
    struct AppsPresentationMergeTests {
        @Test func expertModeResolvesNestedFolderDeselectionWithoutDroppingSiblingFiles() {
            let bundle = URL(fileURLWithPath: "/Applications/Studio.app")
            let support = URL(fileURLWithPath: "/Users/test/Library/Application Support/Studio")
            let keepPlugin = support.appendingPathComponent("Plugins")
            let dropCache = support.appendingPathComponent("TempCache")
            let prefs = URL(fileURLWithPath: "/Users/test/Library/Preferences/com.example.Studio.plist")
            let sharedGroup = URL(fileURLWithPath: "/Users/test/Library/Group Containers/group.com.example")

            let app = InstalledAppInfo(
                bundleURL: bundle,
                bundleIdentifier: "com.example.Studio",
                displayName: "Studio",
                version: "2.0",
                vendor: "Example",
                totalSizeBytes: 2_500,
                serviceFiles: [support, prefs],
                fileSizes: [bundle: 1_000, support: 1_200, prefs: 300, sharedGroup: 400],
                detailedServiceFiles: [
                    ServiceFile(url: bundle, kind: .bundle, size: 1_000),
                    ServiceFile(
                        url: support, kind: .applicationSupport, size: 1_200,
                        counts: ItemCounts(files: 4, folders: 2)),
                    ServiceFile(url: prefs, kind: .preferences, size: 300),
                    ServiceFile(url: sharedGroup, kind: .groupContainer, size: 400, isShared: true),
                ]
            )

            var selection = AppsListing.defaultExpertSelection(for: app)
            // Shared items are unchecked by default
            #expect(selection.state(sharedGroup) == .off)
            #expect(selection.state(support) == .on)

            // Drill into support folder and uncheck Plugins while keeping TempCache
            selection.record([keepPlugin, dropCache], in: support)
            selection.set(keepPlugin, false)
            #expect(selection.state(support) == .mixed)

            let loadedFolders: [URL: [FolderItem]] = [
                support: [
                    FolderItem(url: keepPlugin, size: 700),
                    FolderItem(url: dropCache, size: 500),
                ]
            ]

            let bytesInExpertMode = AppsListing.selectedBytes(
                tab: .uninstaller,
                apps: [app],
                leftovers: [],
                installers: [],
                selectedAppIDs: [app.id],
                selectedLeftoverIDs: [],
                deselectedSubcategoryIDs: [],
                selectedInstallerIDs: [],
                expertMode: true,
                expertSelections: [app.id: selection],
                loadedFolderItems: loadedFolders
            )
            // 1_000 bundle + 500 dropCache + 300 prefs = 1_800 (reflecting unchecked 700 keepPlugin!)
            #expect(bytesInExpertMode == 1_800)

            let request = AppsListing.removalRequest(
                tab: .uninstaller,
                apps: [app],
                leftovers: [],
                installers: [],
                selectedAppIDs: [app.id],
                selectedLeftoverIDs: [],
                deselectedSubcategoryIDs: [],
                selectedInstallerIDs: [],
                expertMode: true,
                expertSelections: [app.id: selection],
                loadedFolderItems: loadedFolders
            )

            #expect(request.apps.count == 1)
            #expect(request.apps[0].id == app.id)
            #expect(request.apps[0].serviceFiles == [dropCache, prefs])
            #expect(request.apps[0].totalSizeBytes == 1_800)

            // App Reset strips moved files & subtracts bytes while keeping bundle & unmoved items
            let afterReset = AppsListing.applyingReset(
                to: app,
                outcomes: [
                    RemovalOutcome(url: support, status: .moved(bytes: 1_200)),
                    RemovalOutcome(url: prefs, status: .refused(.protectedLocation)),
                ]
            )
            #expect(afterReset.serviceFiles == [prefs])
            #expect(afterReset.totalSizeBytes == 1_300)
            #expect(afterReset.detailedServiceFiles.map(\.kind) == [.bundle, .preferences, .groupContainer])
        }

        @Test func updaterFiltersSkippedVersionsShowsThemWhenToggledAndRestoresCleanly() {
            let ice = AppsFixtures.apps[0]  // 1.0 -> 2.0
            let keka = AppsFixtures.apps[4]  // 1.0 -> 2.0
            var skipped = [ice.bundleIdentifier.lowercased(): "2.0"]

            let visible = AppsListing.updatable([ice, keka], skippedVersions: skipped, includeSkipped: false)
            #expect(visible.map(\.displayName) == ["Keka"])

            let withSkipped = AppsListing.updatable(
                [ice, keka], skippedVersions: skipped, includeSkipped: true)
            #expect(withSkipped.map(\.displayName) == ["Ice", "Keka"])

            skipped.removeValue(forKey: ice.bundleIdentifier.lowercased())
            let restored = AppsListing.updatable([ice, keka], skippedVersions: skipped, includeSkipped: false)
            #expect(restored.map(\.displayName) == ["Ice", "Keka"])
        }

        @Test func defaultAppsStageRendersAndLoadsBindingsFromEngine() async throws {
            try await preservingDefaults {
                let safari = DefaultAppOption(
                    bundleURL: URL(fileURLWithPath: "/Applications/Safari.app"),
                    bundleIdentifier: "com.apple.Safari",
                    displayName: "Safari"
                )
                let chrome = DefaultAppOption(
                    bundleURL: URL(fileURLWithPath: "/Applications/Google Chrome.app"),
                    bundleIdentifier: "com.google.Chrome",
                    displayName: "Google Chrome"
                )
                let engine = RecordingApplicationsManager()
                engine.defaultAppBindings = [
                    DefaultAppBinding(role: .webBrowser, currentHandler: safari, candidates: [safari, chrome])
                ]
                let window = HostedView(
                    AppsScreen(
                        engine: engine,
                        initialStage: .fullManager(.defaultApps),
                        apps: AppsFixtures.apps,
                        icons: FileIconCache(fetch: { _ in NSImage(size: NSSize(width: 16, height: 16)) })
                    ),
                    size: NSSize(width: 947, height: 720)
                )
                defer { window.close() }
                try await window.wait { engine.calls.contains("loadDefaultAppBindings()") }

                #expect(window.drawnColorCount() > HostedView.minimumColors)
                #expect(engine.calls.contains("loadDefaultAppBindings()"))
            }
        }
    }
}
