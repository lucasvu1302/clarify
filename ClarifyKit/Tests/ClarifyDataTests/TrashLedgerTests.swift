import ClarifyDomain
import Foundation
import Testing

@testable import ClarifyData

/// What Clarify moves to the Trash is written down where it landed, so the Trash watcher never prompts for Clarify's
/// own removals (R1.b). The movers here never reach the owner's Trash.
@Suite("Trash ledger")
struct TrashLedgerTests {
    /// The live mover's way of trashing: each item's landing place goes into the ledger, not the place it left.
    @Test func aRecordingMoverWritesDownWhereEachItemLanded() throws {
        let folder = try TemporaryFolder()
        let item = try folder.file("Studio.app/Contents/Info.plist", bytes: 64).deletingLastPathComponent()
            .deletingLastPathComponent()
        let landed = folder.url.appendingPathComponent(".Trash/Studio 2.app")
        let ledger = TrashLedger()
        let mover = TrashMover(recordingInto: ledger) { _ in landed }

        let status = mover.remove(item, measure: { 64 })

        #expect(status == .moved(bytes: 64))
        #expect(ledger.contains(landed))
        #expect(!ledger.contains(item))
    }

    /// An entry lasts its lifetime, then the same bundle prompts again if the user trashes it once more.
    @Test func entriesLastTheirLifetime() {
        let ledger = TrashLedger(lifetime: 10)
        let url = URL(fileURLWithPath: "/Users/someone/.Trash/Studio.app")
        let start = Date(timeIntervalSince1970: 1_000)

        ledger.record(url, at: start)

        #expect(ledger.contains(url, at: start.addingTimeInterval(5)))
        #expect(!ledger.contains(url, at: start.addingTimeInterval(11)))
    }

    /// A removal of thousands of items keeps every entry still within its lifetime as the book sweeps (review F4).
    @Test func aLargeRemovalKeepsEveryFreshEntry() {
        let ledger = TrashLedger(lifetime: 600)
        let start = Date(timeIntervalSince1970: 1_000)
        let urls = (0..<9_000).map { URL(fileURLWithPath: "/Users/someone/.Trash/Item \($0)") }

        for (index, url) in urls.enumerated() {
            ledger.record(url, at: start.addingTimeInterval(Double(index) / 100))
        }
        let end = start.addingTimeInterval(91)

        #expect(urls.allSatisfy { ledger.contains($0, at: end) })
        #expect(!ledger.contains(urls[0], at: start.addingTimeInterval(601)))
    }

    /// A path recorded through a link, or in another case, is the same entry: FSEvents reports real paths.
    @Test func pathsMatchThroughLinksAndCase() throws {
        let folder = try TemporaryFolder()
        let bundle = try folder.file(".Trash/Studio.app/Contents/Info.plist", bytes: 64).deletingLastPathComponent()
            .deletingLastPathComponent()
        let ledger = TrashLedger()

        ledger.record(bundle)

        #expect(ledger.contains(bundle.resolvingSymlinksInPath()))
        #expect(ledger.contains(URL(fileURLWithPath: bundle.path.uppercased())))
    }

    /// A bundle Clarify itself moved to the Trash, under the name Finder gave it, never prompts (R1.b).
    @Test func theWatcherNeverPromptsForABundleClarifyTrashed() async throws {
        let fixture = try TrashWatcherFixture()
        let studio = try fixture.app(
            fixture.trash.appendingPathComponent("Studio 2.app"), id: "com.example.Studio", name: "Studio")
        try fixture.homeFile("Library/Preferences/com.example.Studio.plist", bytes: 512)
        let ledger = TrashLedger()
        ledger.record(studio)

        let candidates = await fixture.watcher(ledger: ledger).inspectTrashedBundles([studio], ignoredBundleIDs: [])
        let unrecorded = await fixture.watcher().inspectTrashedBundles([studio], ignoredBundleIDs: [])

        #expect(candidates.isEmpty)
        #expect(unrecorded.count == 1)
    }
}
