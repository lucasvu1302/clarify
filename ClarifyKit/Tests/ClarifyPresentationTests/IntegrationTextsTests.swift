import ClarifyDomain
import ClarifyTestSupport
import Foundation
import Testing

@testable import ClarifyPresentation

/// Completions say what a removal did and show names as they are; counts of one read in the singular
/// (SPEC-CLARIFY-2026-10-30-003; ADR-CLARIFY-2026-10-29-004).
@Suite("Integration texts")
struct IntegrationTextsTests {
    /// A completion line's label is Clarify's words and is translated; its value is a number or a name, shown as it
    /// is, so an app or a file named like one of Clarify's words keeps its own name (R1.a, INV1).
    @Test func aCompletionLineKeepsItsValueAsItIs() {
        let shown = JunkSweepCompleteView.shownLines(
            [("Removed", "Trash"), ("Not removed", "12 KB")], translate: { "<\($0)>" })

        #expect(shown.map(\.label) == ["<Removed>", "<Not removed>"])
        #expect(shown.map(\.value) == ["Trash", "12 KB"])
    }

    /// File Review's completion says whether a removal moved everything, part or nothing (R2.a, R2.c).
    @Test func fileReviewSaysWhatTheRemovalDid() {
        let none = FileReviewScreen.completionText(movedCount: 0, keptCount: 2)
        let part = FileReviewScreen.completionText(movedCount: 1, keptCount: 1)
        let all = FileReviewScreen.completionText(movedCount: 3, keptCount: 0)

        #expect(none.title == "Nothing was removed")
        #expect(none.subtitle == "moved to the Trash")
        #expect(part.title == "Files partly removed")
        #expect(part.subtitle == "moved to Trash safely")
        #expect(all.title == "Files removed!")
        #expect(all.subtitle == "moved to Trash safely")
    }

    /// Storage Map's completion says whether a removal moved everything, part or nothing (R2.b, R2.c).
    @Test func storageMapSaysWhatTheRemovalDid() {
        let none = StorageMapScreen.completionText(movedCount: 0, keptCount: 1)
        let part = StorageMapScreen.completionText(movedCount: 1, keptCount: 1)
        let all = StorageMapScreen.completionText(movedCount: 2, keptCount: 0)

        #expect(none.title == "Nothing was removed")
        #expect(none.subtitle == "moved to the Trash")
        #expect(part.title == "Storage partly cleaned")
        #expect(part.subtitle == "reclaimed via Storage Map")
        #expect(all.title == "Storage cleaned!")
        #expect(all.subtitle == "reclaimed via Storage Map")
    }

    /// The camera and microphone card's title reads in the singular for one app (R4.a, R4.b).
    @Test func theCameraCardCountsOneAppInTheSingular() {
        #expect(SecurityScreen.cameraMicTitle(count: 1, allowed: false) == "1 App Can Ask for Your Mic and Camera")
        #expect(SecurityScreen.cameraMicTitle(count: 3, allowed: false) == "3 Apps Can Ask for Your Mic and Camera")
    }

    /// Storage Map shows an empty folder as 0 items and an empty file as 0 KB, with no floor of one (R4;
    /// ADR-CLARIFY-2026-10-29-004).
    @MainActor @Test func storageMapShowsZeroAsZero() {
        let screen = StorageMapScreen(engine: FakeStorageMapScanner())

        #expect(screen.formatItemCount(0) == "0")
        #expect(screen.formatItemCount(7) == "7")
        #expect(screen.formatStorageMapBytes(0) == "0 KB")
        #expect(screen.formatStorageMapBytes(5_000) == "5 KB")
    }

    /// A count of items reads "1 item" for one and "N items" otherwise (R4).
    @Test func anItemCountReadsInTheSingularForOne() {
        #expect(ThemeStyle.itemCount(1) == "1 item")
        #expect(ThemeStyle.itemCount(0) == "0 items")
        #expect(ThemeStyle.itemCount(42) == "42 items")
    }
}
