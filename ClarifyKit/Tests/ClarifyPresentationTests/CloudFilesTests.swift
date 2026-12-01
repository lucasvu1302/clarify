import AppKit
import ClarifyDomain
import ClarifyTestSupport
import Foundation
import SwiftUI
import Testing

@testable import ClarifyPresentation

/// What an Unsync leaves, from the scanner's outcomes.
@Suite("Cloud Files rules")
@MainActor
struct CloudFilesRulesTests {
    private static func entry(_ name: String, _ bytes: Int64) -> CloudFileEntry {
        CloudFileEntry(name: name, path: "/cloud/\(name)", provider: "iCloud Drive", sizeBytes: bytes)
    }

    /// Only the evicted rows leave; the freed bytes are what the evicted files took on the disk, never the expected
    /// size; the others keep their reason.
    @Test func anUnsyncsOutcomesDecideWhatStays() {
        let a = Self.entry("a", 50_000_000)
        let b = Self.entry("b", 60_000_000)
        let c = Self.entry("c", 70_000_000)
        let outcomes = [
            CloudUnsyncOutcome(entryID: a.id, status: .evicted(bytes: 40_000_000)),
            CloudUnsyncOutcome(entryID: b.id, status: .failed(.notEvicted)),
            CloudUnsyncOutcome(entryID: c.id, status: .failed(.gone)),
        ]

        let result = CloudFilesScreen.unsyncResult(of: [a, b, c], outcomes: outcomes)
        let none = CloudFilesScreen.unsyncResult(
            of: [b], outcomes: [CloudUnsyncOutcome(entryID: b.id, status: .failed(.protectedLocation))])

        #expect(result.evictedIDs == [a.id])
        #expect(result.freedBytes == 40_000_000)
        #expect(
            result.notes == [
                b.id: "macOS did not remove this file's copy from this Mac. It may not be synced to the cloud.",
                c.id: "This file is no longer on this Mac.",
            ])
        #expect(none.evictedIDs.isEmpty)
        #expect(none.freedBytes == 0)
        #expect(none.notes == [b.id: "Clarify does not unsync files from this location."])
    }

    /// The line shown when some files stayed: what was freed, and how many stayed.
    @Test func theSummarySaysWhatWasFreedAndWhatStayed() {
        #expect(
            [
                CloudFilesScreen.summaryLine(freedBytes: 40_000_000, failedCount: 1),
                CloudFilesScreen.summaryLine(freedBytes: 0, failedCount: 2),
            ] == ["Freed 40 MB. One file could not be unsynced.", "Freed 0 KB. 2 files could not be unsynced."])
    }
}

extension HostedViewTests {
    /// Cloud Files's scan through a fake that unsyncs nothing: the results and their Unsync button.
    @Suite("Cloud Files")
    @MainActor
    struct CloudFilesTests {
        private static let size = CGSize(width: 1_100, height: 760)

        private static func entry(_ name: String, _ bytes: Int64, selected: Bool) -> CloudFileEntry {
            CloudFileEntry(
                name: name, path: "/cloud/\(name)", provider: "iCloud Drive", sizeBytes: bytes, isSelected: selected)
        }

        /// The scan lists the entries, and Unsync offers the selected ones' size.
        @Test func theScanOffersToUnsyncTheSelectedFiles() async throws {
            try await preservingDefaults {
                let files = FakeCloudFiles(entries: [
                    Self.entry("a", 120_000, selected: true), Self.entry("b", 60_000, selected: true),
                    Self.entry("c", 70_000, selected: false),
                ])
                let window = HostedView(CloudFilesScreen(cloudFiles: files), size: Self.size)
                defer { window.close() }
                await window.settle()
                let scan = try #require(window.scanButtons.first?.action)

                scan()
                let unsync = UbiquitousButton.Mode.action(
                    title: "Unsync", subtitleBadge: ThemeStyle.formatBytes(180_000))
                try await window.wait { window.scanButtons.first?.mode == unsync }

                #expect(window.scanButtons.first?.mode == unsync)
                #expect(window.scanButtons.first?.isEnabled == true)
            }
        }

        /// Waits until the screen's orb shows `mode`; true when it does.
        private static func shows(_ mode: UbiquitousButton.Mode, in window: HostedView) async throws -> Bool {
            for _ in 0..<150 where window.scanButtons.first?.mode != mode {
                try await Task.sleep(for: .milliseconds(20))
            }
            return window.scanButtons.first?.mode == mode
        }

        /// A file that could not be unsynced keeps its row, still ticked, and the screen stays on its results: Unsync
        /// now offers only that file. `ScreenBitmapCapture.cloudFiles` draws the reason and the summary line.
        @Test func aFileThatCouldNotBeUnsyncedStays() async throws {
            try await preservingDefaults {
                let files = FakeCloudFiles(
                    entries: [Self.entry("a", 120_000, selected: true), Self.entry("b", 60_000, selected: true)],
                    statuses: ["b": .failed(.notEvicted)])
                let window = HostedView(CloudFilesScreen(cloudFiles: files), size: Self.size)
                defer { window.close() }
                await window.settle()
                let scan = try #require(window.scanButtons.first?.action)
                scan()
                let both = UbiquitousButton.Mode.action(title: "Unsync", subtitleBadge: ThemeStyle.formatBytes(180_000))
                #expect(try await Self.shows(both, in: window))

                let unsync = try #require(window.scanButtons.first?.action)
                unsync()
                let left = UbiquitousButton.Mode.action(title: "Unsync", subtitleBadge: ThemeStyle.formatBytes(60_000))

                #expect(try await Self.shows(left, in: window))
                #expect(files.unsyncedNames == [["a", "b"]])
            }
        }

        /// The results' Start Over, in the window's points from the bottom left.
        private static let startOver = NSPoint(x: 52, y: 760 - 46)

        /// An Unsync that ends after Start Over and a new scan leaves the new scan's results as they are: no
        /// completion, and the new scan's file still offered.
        @Test func anUnsyncThatEndsAfterANewScanLeavesItsResults() async throws {
            try await preservingDefaults {
                let files = FakeCloudFiles(entries: [Self.entry("a", 120_000, selected: true)], holdsUnsyncs: true)
                let window = HostedView(CloudFilesScreen(cloudFiles: files), size: Self.size)
                defer { window.close() }
                await window.settle()
                let scan = try #require(window.scanButtons.first?.action)
                scan()
                let results = UbiquitousButton.Mode.action(
                    title: "Unsync", subtitleBadge: ThemeStyle.formatBytes(120_000))
                #expect(try await Self.shows(results, in: window))
                let unsync = try #require(window.scanButtons.first?.action)
                unsync()
                try await window.wait { files.isHoldingUnsync }
                window.click(at: Self.startOver)
                let intro = UbiquitousButton.Mode.action(title: "Scan")
                #expect(try await Self.shows(intro, in: window))
                let scanAgain = try #require(window.scanButtons.first { $0.mode == intro }?.action)
                scanAgain()
                #expect(try await Self.shows(results, in: window))

                files.finishUnsync()
                for _ in 0..<150 where window.scanButtons.first?.mode == results {
                    try await Task.sleep(for: .milliseconds(20))
                }

                #expect(window.scanButtons.first?.mode == results)
                #expect(files.unsyncedNames == [["a"]])
            }
        }

        /// An Unsync that ends after Start Over leaves the intro showing: its completion never appears there.
        @Test func anUnsyncThatEndsAfterStartOverLeavesTheIntro() async throws {
            try await preservingDefaults {
                let files = FakeCloudFiles(entries: [Self.entry("a", 120_000, selected: true)], holdsUnsyncs: true)
                let window = HostedView(CloudFilesScreen(cloudFiles: files), size: Self.size)
                defer { window.close() }
                await window.settle()
                let scan = try #require(window.scanButtons.first?.action)
                scan()
                let results = UbiquitousButton.Mode.action(
                    title: "Unsync", subtitleBadge: ThemeStyle.formatBytes(120_000))
                #expect(try await Self.shows(results, in: window))
                let unsync = try #require(window.scanButtons.first?.action)
                unsync()
                try await window.wait { files.isHoldingUnsync }
                window.click(at: Self.startOver)
                let intro = UbiquitousButton.Mode.action(title: "Scan")
                #expect(try await Self.shows(intro, in: window))

                files.finishUnsync()
                for _ in 0..<150 where window.scanButtons.first?.mode == intro {
                    try await Task.sleep(for: .milliseconds(20))
                }

                #expect(window.scanButtons.first?.mode == intro)
            }
        }

        /// Stop during the scan goes back to the intro, and the scan's results, when they come, are dropped.
        @Test func stopDropsTheScansResults() async throws {
            try await preservingDefaults {
                let files = FakeCloudFiles(entries: [Self.entry("a", 120_000, selected: true)], holdsScans: true)
                let window = HostedView(CloudFilesScreen(cloudFiles: files), size: Self.size)
                defer { window.close() }
                await window.settle()
                let scan = try #require(window.scanButtons.first?.action)
                scan()
                try await window.wait { files.isHoldingScan }
                try await window.wait { window.scanButtons.contains(where: Self.isStop) }

                let stop = try #require(window.scanButtons.first(where: Self.isStop)?.action)
                stop()
                await window.settle()
                files.finishScan()
                await window.settle()

                // The results' Unsync orb never appears, though the screen's transitions keep an orb a moment.
                let results = UbiquitousButton.Mode.action(
                    title: "Unsync", subtitleBadge: ThemeStyle.formatBytes(120_000))
                for _ in 0..<150 where !window.scanButtons.contains(where: { $0.mode == results }) {
                    try await Task.sleep(for: .milliseconds(20))
                }
                #expect(!window.scanButtons.contains { $0.mode == results })
                #expect(window.scanButtons.contains { $0.mode == .action(title: "Scan") })
            }
        }

        /// Whether `button` is the scanning screen's orb, which stops the scan. The intro's Scan orb stays a moment
        /// beside it, so Stop is found by its mode.
        private static func isStop(_ button: UbiquitousAnchorNSView) -> Bool {
            if case .scanning = button.mode { true } else { false }
        }

        /// A scan stopped before a new one began never shows its results, though they come while the new scan runs;
        /// the new scan's results show.
        @Test func aStoppedScansResultsNeverShowDuringTheNextScan() async throws {
            try await preservingDefaults {
                let files = FakeCloudFiles(entries: [Self.entry("a", 120_000, selected: true)], holdsScans: true)
                let window = HostedView(CloudFilesScreen(cloudFiles: files), size: Self.size)
                defer { window.close() }
                await window.settle()
                let scan = try #require(window.scanButtons.first?.action)
                scan()
                try await window.wait { files.heldScanCount == 1 }
                try await window.wait { window.scanButtons.contains(where: Self.isStop) }
                let stop = try #require(window.scanButtons.first(where: Self.isStop)?.action)
                stop()
                let intro = UbiquitousButton.Mode.action(title: "Scan")
                try await window.wait { window.scanButtons.contains { $0.mode == intro } }
                let scanAgain = try #require(window.scanButtons.first { $0.mode == intro }?.action)
                scanAgain()
                try await window.wait { files.heldScanCount == 2 }

                files.finishScan()
                let results = UbiquitousButton.Mode.action(
                    title: "Unsync", subtitleBadge: ThemeStyle.formatBytes(120_000))
                for _ in 0..<150 where !window.scanButtons.contains(where: { $0.mode == results }) {
                    try await Task.sleep(for: .milliseconds(20))
                }
                let stoppedScanShowedResults = window.scanButtons.contains { $0.mode == results }
                files.finishScan()

                #expect(!stoppedScanShowedResults)
                #expect(try await Self.shows(results, in: window))
            }
        }

        /// A second Unsync while one runs does nothing: the scanner is asked once.
        @Test func aSecondUnsyncDoesNothing() async throws {
            try await preservingDefaults {
                let files = FakeCloudFiles(entries: [Self.entry("a", 120_000, selected: true)], holdsUnsyncs: true)
                let window = HostedView(CloudFilesScreen(cloudFiles: files), size: Self.size)
                defer { window.close() }
                await window.settle()
                let scan = try #require(window.scanButtons.first?.action)
                scan()
                let offer = UbiquitousButton.Mode.action(
                    title: "Unsync", subtitleBadge: ThemeStyle.formatBytes(120_000))
                #expect(try await Self.shows(offer, in: window))

                let unsync = try #require(window.scanButtons.first?.action)
                unsync()
                try await window.wait { files.isHoldingUnsync }
                unsync()
                await window.settle()
                files.finishUnsync()
                await window.settle()

                #expect(files.unsyncedNames == [["a"]])
            }
        }

        /// With nothing selected, Unsync cannot be pressed.
        @Test func unsyncWaitsForASelection() async throws {
            try await preservingDefaults {
                let files = FakeCloudFiles(entries: [Self.entry("a", 120_000, selected: false)])
                let window = HostedView(CloudFilesScreen(cloudFiles: files), size: Self.size)
                defer { window.close() }
                await window.settle()
                let scan = try #require(window.scanButtons.first?.action)

                scan()
                let unsync = UbiquitousButton.Mode.action(title: "Unsync", subtitleBadge: ThemeStyle.formatBytes(0))
                try await window.wait { window.scanButtons.first?.mode == unsync }

                #expect(window.scanButtons.first?.isEnabled == false)
            }
        }
    }
}
