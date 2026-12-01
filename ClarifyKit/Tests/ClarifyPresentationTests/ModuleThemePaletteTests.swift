import AppKit
import ClarifyDomain
import Foundation
import SwiftUI
import Testing

@testable import ClarifyPresentation

extension HostedViewTests {
    @Suite("Per-page optical gem palette and live background")
    @MainActor
    struct ModuleThemePaletteTests {
        @Test func allTenSectionsKeepDistinctPerPageOpticalGemThemesWithoutLegacyNeonHexes() {
            let sections = NavigationSection.allCases
            #expect(sections.count == 10)

            let bgHexes = sections.map { $0.theme.backgroundHex }
            let layerTriples = sections.map { $0.theme.gradientLayerHexes }
            #expect(Set(bgHexes).count == 10, "Each of the 10 pages must keep its own distinct background color")
            #expect(
                Set(layerTriples).count == 10, "Each of the 10 pages must keep its own distinct 3-lobe ambient mesh")
            #expect(layerTriples.allSatisfy { $0.count == 3 })

            // The colors of the first port's themes, which another app's look decided (ADR-CLARIFY-2026-11-26-002).
            let retiredBorrowedHexes: Set<UInt32> = [
                0x090048, 0x4F0038, 0xDF35E8, 0xED2EFF, 0xFF42B5, 0xFF54F7, 0x85C200, 0xFF38DE,
            ]
            for section in sections {
                let theme = section.theme
                #expect(!retiredBorrowedHexes.contains(theme.backgroundHex), "\(section) backgroundHex")
                for layerHex in theme.gradientLayerHexes {
                    #expect(!retiredBorrowedHexes.contains(layerHex), "\(section) layerHex")
                }
            }

            // Checkup uses Sapphire Optical (blue > red * 1.8) instead of neon magenta
            let checkupAccent = NSColor(ModuleTheme.checkup.primaryAccent).usingColorSpace(.sRGB)
            #expect((checkupAccent?.blueComponent ?? 0) > (checkupAccent?.redComponent ?? 1) * 1.8)
        }

        @Test func mainShellUnifiesStorageMapIntoLiveBackgroundView() throws {
            let shellURL = URL(fileURLWithPath: #filePath)
                .deletingLastPathComponent()
                .deletingLastPathComponent()
                .deletingLastPathComponent()
                .appendingPathComponent("Sources/ClarifyPresentation/Shell/MainShellView.swift")
            let code = try String(contentsOf: shellURL, encoding: .utf8)
            #expect(code.contains("LiveBackgroundView(theme: selectedSection.theme)"))
            #expect(!code.contains("if selectedSection == .storageMap"))
        }

        @Test func liveBackgroundPausesWhenWindowIsOccludedAndResumesWhenVisible() async throws {
            let savedCheck = LiveBackgroundNSView.windowCanBeSeen
            var visible = true
            LiveBackgroundNSView.windowCanBeSeen = { _ in visible }
            defer { LiveBackgroundNSView.windowCanBeSeen = savedCheck }

            let hosted = HostedView(LiveBackgroundView(theme: .checkup), size: NSSize(width: 240, height: 160))
            defer { hosted.close() }
            await hosted.settle()

            let bgView = try #require(Self.findLiveBackground(in: hosted.host))
            let win = try #require(bgView.window)
            #expect(!bgView.isLayersPaused)

            visible = false
            NotificationCenter.default.post(name: NSWindow.didChangeOcclusionStateNotification, object: win)
            try await hosted.wait { bgView.isLayersPaused }
            #expect(bgView.isLayersPaused)

            // Switching themes while paused updates model colors directly without queuing frozen transition animations.
            bgView.applyTheme(.junkSweep, animated: true)
            let container = try #require(bgView.layer?.sublayers?.first)
            #expect(container.animation(forKey: "bgColorTransition") == nil)
            for sub in container.sublayers ?? [] {
                #expect(sub.animation(forKey: "colorsTransition") == nil)
            }

            visible = true
            NotificationCenter.default.post(name: NSWindow.didChangeOcclusionStateNotification, object: win)
            try await hosted.wait { !bgView.isLayersPaused }
            #expect(!bgView.isLayersPaused)
        }

        @Test func noGlobalSingleColorThemeSwitchIsAddedToPreferences() {
            let themeKeys = PresentationDefaults.keys.filter { key in
                let lower = key.lowercased()
                return lower.contains("theme") || lower.contains("palette") || lower.contains("accent")
            }
            #expect(themeKeys.isEmpty, "Unexpected global color keys: \(themeKeys)")
        }

        private static func findLiveBackground(in view: NSView) -> LiveBackgroundNSView? {
            if let found = view as? LiveBackgroundNSView { return found }
            return view.subviews.lazy.compactMap(findLiveBackground(in:)).first
        }
    }
}
