import AppKit
import ClarifyDomain
import ClarifyTestSupport
import Foundation
import SwiftUI
import Testing

@testable import ClarifyPresentation

extension HostedViewTests {
    /// Security's prompt to quit the apps whose files it cleans, through the screen, with a scanner that holds its
    /// deep scan and a quitter that quits no real app (spec 30-015, R2).
    @Suite("Protection quit prompt")
    @MainActor
    struct SecurityQuitPrompt {
        private static let chrome = RunningApp(
            bundleID: "com.google.Chrome", name: "Google Chrome", path: "/Applications/Google Chrome.app")

        /// Where the prompt's buttons are in Security's window, from the bottom left, for a prompt listing `apps`: the
        /// prompt sits in the window's middle, its Ignore and Quit All 31 points above its bottom edge and 22 points in
        /// from its sides, and its last app's Quit 89 points above that edge.
        private static func points(for apps: [RunningApp]) -> (quit: NSPoint, ignore: NSPoint, quitAll: NSPoint) {
            let prompt = NSHostingView(
                rootView: QuitAppsPrompt(
                    apps: apps, icon: { _ in NSImage() }, accent: .pink, isQuitting: false, onQuit: { _ in },
                    onQuitAll: {}, onIgnore: {}))
            let size = prompt.fittingSize
            let left = (SecurityFixtures.size.width - size.width) / 2
            let bottom = (SecurityFixtures.size.height - size.height) / 2
            return (
                NSPoint(x: left + size.width - 42, y: bottom + 89), NSPoint(x: left + 42, y: bottom + 31),
                NSPoint(x: left + size.width - 42, y: bottom + 31)
            )
        }

        /// A Protection screen whose scan started with `quitter`, the deep scan held on `scanner`, its drawing settled.
        private static func scanning(_ quitter: FakeAppQuitter, scanner: GatedPersistenceScanner) async throws
            -> HostedView
        {
            let window = HostedView(
                SecurityScreen(
                    scanner: scanner, fileSystem: FakeFileSystem(existing: SecurityFixtures.existing),
                    appQuitter: quitter),
                size: SecurityFixtures.size)
            try await window.startProtectionScan(with: scanner)
            _ = try await window.settledPixels()
            return window
        }

        /// While Chrome is open, the scan asks to quit it: Quit All asks the quitter once, and once Chrome has quit the
        /// prompt is gone, so Quit All's place asks nothing more (spec 30-015, R2.a, R2.c).
        @Test func aScanAsksToQuitChromeAndQuitAllQuitsIt() async throws {
            try await preservingDefaults {
                let quitter = FakeAppQuitter(running: [Self.chrome], quitting: [Self.chrome.bundleID])
                let window = try await Self.scanning(quitter, scanner: GatedPersistenceScanner())
                defer { window.close() }
                let points = Self.points(for: [Self.chrome])

                window.click(at: points.quitAll)
                try await window.wait { quitter.quitRequests.count == 1 }
                _ = try await window.settledPixels()
                window.click(at: points.quitAll)
                await window.settle()

                #expect(quitter.quitRequests == ["com.google.Chrome"])
            }
        }

        /// With no app open that Protection cleans, the scan asks once which are open, and shows no prompt to quit
        /// (spec 30-015, R2.b).
        @Test func aScanWithNoAppOpenShowsNoPrompt() async throws {
            try await preservingDefaults {
                let log = PortCallLog()
                let quitter = FakeAppQuitter(log: log)
                let window = try await Self.scanning(quitter, scanner: GatedPersistenceScanner())
                defer { window.close() }

                window.click(at: Self.points(for: [Self.chrome]).quitAll)
                await window.settle()

                #expect(log.calls == ["runningApps(among:)"])
                #expect(quitter.quitRequests.isEmpty)
            }
        }

        /// Ignore closes the prompt and asks no app to quit: the screen draws differently once it is gone, and Quit
        /// All's place asks nothing (spec 30-015, R2.d).
        @Test func ignoreClosesThePromptAndQuitsNothing() async throws {
            try await preservingDefaults {
                let quitter = FakeAppQuitter(running: [Self.chrome], quitting: [Self.chrome.bundleID])
                let window = try await Self.scanning(quitter, scanner: GatedPersistenceScanner())
                defer { window.close() }
                let points = Self.points(for: [Self.chrome])
                let prompted = try window.pixels()

                window.click(at: points.ignore)
                let ignored = try await window.settledPixels(after: prompted)
                window.click(at: points.quitAll)
                await window.settle()

                #expect(ignored != prompted)
                #expect(quitter.quitRequests.isEmpty)
            }
        }

        /// An app that stays open after its Quit stays in the prompt, so Quit All asks it again (spec 30-015, Q2).
        @Test func anAppThatStaysOpenStaysInThePrompt() async throws {
            try await preservingDefaults {
                let quitter = FakeAppQuitter(running: [Self.chrome])
                let window = try await Self.scanning(quitter, scanner: GatedPersistenceScanner())
                defer { window.close() }
                let points = Self.points(for: [Self.chrome])

                window.click(at: points.quit)
                try await window.wait { quitter.quitRequests.count == 1 }
                _ = try await window.settledPixels()
                window.click(at: points.quitAll)
                try await window.wait { quitter.quitRequests.count == 2 }

                #expect(quitter.quitRequests == ["com.google.Chrome", "com.google.Chrome"])
            }
        }

        /// The cards' Stop ends the scan and closes its prompt: Quit All's place asks nothing afterwards (spec 30-015,
        /// R2).
        @Test func stopClosesThePrompt() async throws {
            try await preservingDefaults {
                let quitter = FakeAppQuitter(running: [Self.chrome], quitting: [Self.chrome.bundleID])
                let window = try await Self.scanning(quitter, scanner: GatedPersistenceScanner())
                defer { window.close() }
                let prompted = try window.pixels()

                window.click(at: SecurityFixtures.stop)
                _ = try await window.settledPixels(after: prompted)
                window.click(at: Self.points(for: [Self.chrome]).quitAll)
                await window.settle()

                #expect(quitter.quitRequests.isEmpty)
            }
        }
    }

    /// The Chrome card's Remove through the screen, with a scanner that removes nothing and a quitter that quits no real
    /// app (spec 30-015, R3).
    @Suite("Protection Chrome removal")
    @MainActor
    struct SecurityChromeRemoval {
        private static let chrome = RunningApp(
            bundleID: "com.google.Chrome", name: "Google Chrome", path: "/Applications/Google Chrome.app")

        /// What the screen told the shell, each time it said whether it shows its results.
        private final class States {
            var values: [Bool] = []
        }

        /// A scanned bento with the fixture's audit, its deep scan ended, and `quitter` for the apps.
        private static func scannedBento(
            _ scanner: GatedPersistenceScanner, quitter: FakeAppQuitter, states: States
        ) async throws -> HostedView {
            let window = HostedView(
                SecurityScreen(
                    scanner: scanner, fileSystem: FakeFileSystem(existing: SecurityFixtures.existing),
                    appQuitter: quitter, onResultsStateChanged: { states.values.append($0) }),
                size: SecurityFixtures.size)
            try await window.startProtectionScan(with: scanner)
            let running = try await window.settledPixels()
            scanner.finishDeepScan(scannedFilesCount: 400_000)
            _ = try await window.settledPixels(after: running)
            return window
        }

        /// With Chrome closed, the card's Remove asks the scanner once for Chrome's cookies and downloads history, the
        /// ticked rows, then shows the completion (spec 30-015, R3.g).
        @Test func theChromeCardRemovesItsCookiesAndDownloadsOnce() async throws {
            try await preservingDefaults {
                let scanner = GatedPersistenceScanner(snapshot: SecurityFixtures.snapshot)
                let states = States()
                let window = try await Self.scannedBento(scanner, quitter: FakeAppQuitter(), states: states)
                defer { window.close() }

                window.click(at: SecurityFixtures.chromeRemove)
                try await window.wait { states.values.count == 4 }

                #expect(scanner.removedChromeTraces == [[.cookies, .downloadsHistory]])
                #expect(states.values == [false, false, true, true])
            }
        }

        /// When the scanner leaves Chrome's traces, as when Chrome opened after Remove looked, the card's Remove asks once
        /// more whether Chrome is open, to say why each one stayed (spec 30-015, R3.h).
        @Test func aTraceLeftAsksAgainWhetherChromeIsOpen() async throws {
            try await preservingDefaults {
                let scanner = GatedPersistenceScanner(
                    snapshot: SecurityFixtures.snapshot, chromeLeft: [.cookies, .downloadsHistory])
                let log = PortCallLog()
                let states = States()
                let window = try await Self.scannedBento(scanner, quitter: FakeAppQuitter(log: log), states: states)
                defer { window.close() }

                window.click(at: SecurityFixtures.chromeRemove)
                try await window.wait { states.values.count == 4 }

                #expect(scanner.removedChromeTraces == [[.cookies, .downloadsHistory]])
                #expect(log.calls == ["runningApps(among:)", "runningApps(among:)", "runningApps(among:)"])
            }
        }

        /// With Chrome still open after Ignore, the card's Remove asks which apps are open again, asks nothing to quit
        /// and has the scanner remove nothing of Chrome's (spec 30-015, R3.a).
        @Test func theChromeCardRemovesNothingWhileChromeIsOpen() async throws {
            try await preservingDefaults {
                let scanner = GatedPersistenceScanner(snapshot: SecurityFixtures.snapshot)
                let log = PortCallLog()
                let quitter = FakeAppQuitter(running: [Self.chrome], log: log)
                let states = States()
                let window = try await Self.scannedBento(scanner, quitter: quitter, states: states)
                defer { window.close() }

                window.click(at: SecurityFixtures.chromeRemove)
                try await window.wait { log.calls.count == 2 && states.values.count == 4 }

                #expect(log.calls == ["runningApps(among:)", "runningApps(among:)"])
                #expect(quitter.quitRequests.isEmpty)
                #expect(scanner.removedChromeTraces.isEmpty)
            }
        }
    }

    /// The artwork of Security's cards (ADR-CLARIFY-2026-11-26-002).
    @Suite("Protection card artwork")
    @MainActor
    struct SecurityCardArtworkDrawing {
        /// How many near-white and pure red pixels `SecurityCardArtwork` draws in `style` over black.
        private static func whiteAndRed(style: SecurityCardArtwork.Style) async throws -> (
            white: Int, red: Int
        ) {
            let window = HostedView(
                SecurityCardArtwork(symbol: "video.fill", size: 46, style: style)
                    .frame(width: 100, height: 100)
                    .background(Color.black),
                size: NSSize(width: 100, height: 100))
            defer { window.close() }
            await window.settle()
            _ = try await window.settledPixels()
            return try SecurityFixtures.whiteAndRedPixels(window)
        }

        /// Both `.tile` and `.hero` card styles render crisp white SF Symbols without missing prototype asset lookups.
        @Test func cardDrawsCrispWhiteSFSymbolInTileAndHeroStyles() async throws {
            for style in [SecurityCardArtwork.Style.tile, .hero] {
                let drawn = try await Self.whiteAndRed(style: style)
                #expect(drawn.white > 100, "\(style)")
                #expect(drawn.red == 0, "\(style)")
            }
        }
    }
}
