import Foundation
import SwiftUI
import Testing

@testable import ClarifyPresentation

/// `MainShellView` keeps every screen mounted and hides all but one at zero opacity. A continuous animation that
/// does not pause while its screen is hidden keeps drawing 30 times a second unseen: on 2026-10-25 that held the app
/// at 48% CPU, its main thread busy 62% of the time, and made the interface lag.
@Suite("Screen activity")
@MainActor
struct ScreenActivityTests {
    private static var sourcesFolder: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/ClarifyPresentation")
    }

    /// The code of a Presentation file found by name, comments left out.
    private static func code(of fileName: String) throws -> String {
        let url = try #require(
            FileManager.default.enumerator(at: sourcesFolder, includingPropertiesForKeys: nil)?
                .compactMap { $0 as? URL }.first { $0.lastPathComponent == fileName })
        let text = try String(contentsOf: url, encoding: .utf8)
        return text.components(separatedBy: "\n").map { $0.components(separatedBy: "//").first ?? "" }
            .joined(separator: "\n")
    }

    /// Each line of code in Presentation that starts a `TimelineView`, with its file name, comments left out.
    private static func timelineLines() throws -> [(file: String, code: String)] {
        var result: [(file: String, code: String)] = []
        let files = FileManager.default.enumerator(at: sourcesFolder, includingPropertiesForKeys: nil)
        while let url = files?.nextObject() as? URL {
            guard url.pathExtension == "swift" else { continue }
            let text = try String(contentsOf: url, encoding: .utf8)
            for line in text.components(separatedBy: "\n") {
                let code = line.components(separatedBy: "//").first ?? ""
                if code.contains("TimelineView(") {
                    result.append((url.lastPathComponent, code))
                }
            }
        }
        return result
    }

    @Test func viewsOutsideTheShellAnimate() {
        #expect(EnvironmentValues().isScreenActive)
    }

    @Test func noTimelineViewRedrawsAScreen() throws {
        // The hero, the Scan glow and Live Monitor's wave ring, the last three, move through Core Animation
        // (`LayerMotionTests`, "Ambient motion"; `MacStatusWaveTests`, "Wave ring"); a `TimelineView` would have
        // SwiftUI redraw the window on every tick again.
        let timelines = try Self.timelineLines()
        #expect(timelines.isEmpty, "\(timelines.map(\.file))")
        for file in ["HeroArtworkView.swift", "UbiquitousButton.swift", "LiveMonitorScreen.swift"] {
            #expect(try !Self.code(of: file).contains("TimelineView("), "\(file)")
        }
    }

    @Test func theWaveRingStandsStillWhileItsScreenIsHidden() throws {
        // The flag it stops on is the screen's, read from the environment, not a local value.
        let text = try Self.code(of: "LiveMonitorScreen.swift")
        #expect(text.contains("@Environment(\\.isScreenActive) private var isScreenActive"))
        #expect(text.contains("isActive: isScreenActive,"))
    }

    // The shell marks only the shown screen active: `ShellTests` checks `shellScreen(_:selected:)` and that each
    // screen is mounted with its own section.
}
