import AppKit
import ClarifyDomain
import ClarifyTestSupport
import Foundation
import SwiftUI
import Testing

@testable import ClarifyPresentation

/// Upkeep's bento, drawn with Clarify's own symbols: its headline in regular weight (spec 30-014, R5).
@Suite("Performance bento")
@MainActor
struct UpkeepBentoTests {
    /// The two headline lines are regular, not bold (R5.a).
    @Test func theHeadlineIsRegular() {
        #expect(UpkeepScreen.headlineWeight == .regular)
    }
}

extension HostedViewTests {
    /// The bento's cards draw their symbols in Upkeep's orange tiles, where the prototype's artwork, which Clarify
    /// does not ship, drew nothing (spec 30-014, R4).
    @Suite("Performance bento flows")
    @MainActor
    struct UpkeepBentoFlows {
        private static let size = NSSize(width: 947, height: 720)

        /// How much of `rect`, in points from the top left, `window` draws in the tiles' orange, in square points.
        /// The bento's brown wash, its white text and buttons and the cards' backgrounds are not that orange.
        private static func orange(_ window: HostedView, in rect: NSRect) throws -> Int {
            window.host.layoutSubtreeIfNeeded()
            let rep = try #require(window.host.bitmapImageRepForCachingDisplay(in: window.host.bounds))
            window.host.cacheDisplay(in: window.host.bounds, to: rep)
            let scale = CGFloat(rep.pixelsWide) / window.host.bounds.width
            let red = rep.bitmapFormat.contains(.alphaFirst) ? 1 : 0
            var pixel = [Int](repeating: 0, count: rep.samplesPerPixel)
            var count = 0
            for y in Int(rect.minY * scale)..<Int(rect.maxY * scale) {
                for x in Int(rect.minX * scale)..<Int(rect.maxX * scale) {
                    rep.getPixel(&pixel, atX: x, y: y)
                    let (r, g, b) = (pixel[red], pixel[red + 1], pixel[red + 2])
                    if r > 150 && g > 30 && g < 170 && b < 100 && r - b > 120 {
                        count += 1
                    }
                }
            }
            return Int(CGFloat(count) / (scale * scale))
        }

        /// Blank icons, so the login items' icons draw nothing and these tests never ask macOS for real ones.
        private static func blankIcons() -> FileIconCache {
            FileIconCache(fetch: { _ in NSImage(size: NSSize(width: 16, height: 16)) })
        }

        /// The maintenance card draws each of its three tasks' symbols, Flush DNS Cache's the largest in the middle, and
        /// the Background Items card one symbol at its top right, while the Login Items card above it draws none (R4.a,
        /// R4.b).
        @Test func theCardsDrawTheirSymbols() async throws {
            try await preservingDefaults {
                let window = HostedView(
                    UpkeepScreen(
                        engine: RecordingPerformanceMaintainer(), helperClient: FakeCommandRunner(),
                        appQuitter: FakeAppQuitter(),
                        initialStage: .bentoSummary, tasks: JunkSweepUpkeepFixtures.tasks,
                        startupItems: JunkSweepUpkeepFixtures.startupItems, icons: Self.blankIcons()),
                    size: Self.size)
                defer { window.close() }
                await window.settle()
                _ = try await window.settledPixels()

                // The maintenance card is the column from x = 42 to 358, its three symbols centred in it; the right
                // column's cards meet at y = 496.
                let mail = try Self.orange(window, in: NSRect(x: 42, y: 0, width: 108, height: 720))
                let dns = try Self.orange(window, in: NSRect(x: 150, y: 0, width: 100, height: 720))
                let spotlight = try Self.orange(window, in: NSRect(x: 250, y: 0, width: 108, height: 720))
                let loginItems = try Self.orange(window, in: NSRect(x: 640, y: 300, width: 265, height: 196))
                let backgroundItems = try Self.orange(window, in: NSRect(x: 640, y: 496, width: 265, height: 224))

                #expect(mail > 1_000, "\(mail)")
                #expect(dns > 3_000, "\(dns)")
                #expect(spotlight > 1_000, "\(spotlight)")
                #expect(backgroundItems > 1_300, "\(backgroundItems)")
                #expect(loginItems < 50, "\(loginItems)")
            }
        }
    }
}
