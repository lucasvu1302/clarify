import ClarifyDomain
import Foundation
import Testing

@testable import ClarifyData

/// A second copy of Clarify that hands over to an earlier one passes on what it was launched to open, a `clarify://`
/// link or an app, instead of dropping it; with nothing to pass on, the earlier copy reopens its window (lane B, SH8;
/// SPEC-CLARIFY-2026-11-30-004 R6.d). The tests hand the hand-over fakes: no app is opened and no process ends.
@Suite("SingleCopyLaunch hand-over", .serialized)
@MainActor
struct SingleCopyLaunchTests {
    private final class Record {
        var forwarded: [([URL], URL)] = []
        var reopened: [Int32] = []
        var ended = 0
    }

    private static let running = URL(fileURLWithPath: "/Applications/Clarify.app")

    private static func handOver(_ record: Record) -> SingleCopyLaunch.HandOver {
        SingleCopyLaunch.HandOver(
            targetPID: 400, targetBundleURL: running,
            forward: { urls, app, done in
                record.forwarded.append((urls, app))
                done()
            },
            reopen: { record.reopened.append($0) }, end: { record.ended += 1 })
    }

    @Test func whatTheSecondCopyWasAskedToOpenGoesToTheRunningCopy() {
        let record = Record()
        SingleCopyLaunch.pending = Self.handOver(record)
        defer { SingleCopyLaunch.pending = nil }
        let link = URL(string: "clarify://reset?bundleid=com.example.Studio")!
        let app = URL(fileURLWithPath: "/Applications/Studio.app")

        let taken = SingleCopyLaunch.handOverOpenedURLs([link, app])
        SingleCopyLaunch.pending?.finish()
        SingleCopyLaunch.pending?.finish()

        #expect(taken)
        #expect(record.forwarded.map(\.0) == [[link, app]])
        #expect(record.forwarded.map(\.1) == [Self.running])
        #expect(record.reopened.isEmpty)
        #expect(record.ended == 1)
    }

    @Test func withNothingToOpenTheRunningCopyReopensItsWindow() {
        let record = Record()
        let handOver = Self.handOver(record)

        handOver.finish()

        #expect(record.forwarded.isEmpty)
        #expect(record.reopened == [400])
        #expect(record.ended == 1)
    }

    @Test func aCopyThatRunsOnItsOwnOpensItsURLsItself() {
        SingleCopyLaunch.pending = nil
        #expect(!SingleCopyLaunch.handOverOpenedURLs([URL(string: "clarify://updater")!]))
        #expect(!SingleCopyLaunch.isHandingOver)
    }
}
