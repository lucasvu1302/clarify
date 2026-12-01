import Foundation
import Testing

@testable import ClarifyPresentation

/// A count of one reads in the singular (LN6). Where the count sits inside a view, the test reads the screen's file.
@Suite("Count wording")
struct CountWordingTests {
    @Test func anItemCountReadsInTheSingularForOne() {
        #expect(ThemeStyle.itemCount(1) == "1 item")
        #expect(ThemeStyle.itemCount(2) == "2 items")
    }

    /// The Uninstaller's selection summary counts its items through `ThemeStyle.itemCount`, never "1 items".
    @Test func theUninstallSummaryCountsItemsInTheSingularForOne() throws {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent(
                "Sources/ClarifyPresentation/Features/Apps/AppsScreen+DetailPane.swift")
        let text = try String(contentsOf: url, encoding: .utf8)
        #expect(text.contains("ThemeStyle.itemCount(targets.count)"))
        #expect(!text.contains("\\(targets.count) items"))
    }
}
