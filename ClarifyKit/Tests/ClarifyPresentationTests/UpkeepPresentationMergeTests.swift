import AppKit
import ClarifyDomain
import ClarifyTestSupport
import Foundation
import SwiftUI
import Testing

@testable import ClarifyPresentation

extension HostedViewTests {
    @Suite("Performance Purgr Merge UI & Extensions")
    @MainActor
    struct UpkeepPresentationMergeTests {
        @Test func extensionsFilteringSelectionAndCompletionFollowTruthfulRules() {
            let plugins = [
                PluginItem(
                    url: URL(fileURLWithPath: "/Library/Audio/Plug-Ins/VST3/Zebra.vst3"),
                    name: "Zebra",
                    kind: .audioPlugin,
                    sizeBytes: 4_096,
                    isSystemWide: true,
                    isSelectedForRemoval: true
                ),
                PluginItem(
                    url: URL(fileURLWithPath: "/Users/test/Library/QuickLook/AlphaPreview.qlgenerator"),
                    name: "AlphaPreview",
                    kind: .quickLook,
                    sizeBytes: 2_048,
                    isSystemWide: false,
                    isSelectedForRemoval: false
                ),
            ]

            let visibleAll = UpkeepScreen.visiblePlugins(plugins, searchText: "")
            #expect(visibleAll.map(\.element.name) == ["AlphaPreview", "Zebra"])

            let filtered = UpkeepScreen.visiblePlugins(plugins, searchText: "zebra")
            #expect(filtered.map(\.element.name) == ["Zebra"])

            let filteredTranslated = UpkeepScreen.visiblePlugins(
                plugins, searchText: "xem nhanh",
                shownKind: { $0 == .quickLook ? "Bộ tạo Xem nhanh" : $0.rawValue }
            )
            #expect(filteredTranslated.map(\.element.name) == ["AlphaPreview"])

            let targets = UpkeepScreen.pluginRemovalTargets(plugins)
            #expect(targets.map(\.name) == ["Zebra"])

            let partial = UpkeepScreen.pluginsCompletion(removed: ["Zebra"], notRemoved: ["Protected.saver"])
            #expect(partial.title == "Extensions partly removed")
            #expect(partial.metric == "1 Item")
            #expect(partial.subtitle == "moved to the Trash")
        }

        @Test func extensionsTabRendersInFullManagerAndRemovesSelectedPlugins() async throws {
            try await preservingDefaults {
                let plugin = PluginItem(
                    url: URL(fileURLWithPath: "/Library/QuickLook/SamplePreview.qlgenerator"),
                    name: "SamplePreview",
                    kind: .quickLook,
                    sizeBytes: 8_192,
                    isSystemWide: true,
                    isSelectedForRemoval: true
                )
                let engine = RecordingPerformanceMaintainer()
                let window = HostedView(
                    UpkeepScreen(
                        engine: engine,
                        helperClient: FakeCommandRunner(),
                        appQuitter: FakeAppQuitter(),
                        initialStage: .fullManager(.extensions),
                        tasks: JunkSweepUpkeepFixtures.tasks,
                        startupItems: JunkSweepUpkeepFixtures.startupItems,
                        plugins: [plugin],
                        icons: FileIconCache(fetch: { _ in NSImage(size: NSSize(width: 16, height: 16)) })
                    ),
                    size: NSSize(width: 947, height: 720)
                )
                defer { window.close() }
                await window.settle()
                #expect(window.drawnColorCount() > HostedView.minimumColors)

                // Click Remove button in footer
                window.click(at: NSPoint(x: 875, y: 720 - 684))
                try await window.wait { !engine.pluginRemovals.isEmpty }
                #expect(engine.pluginRemovals.first?.map(\.name) == ["SamplePreview"])
            }
        }
    }
}
