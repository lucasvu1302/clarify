import ClarifyDomain
import Foundation
import Testing

@testable import ClarifyPresentation

/// What the screen asks a Reset to move and what it says after: the Expert Mode ticks the policy allows, no Reset for
/// a protected app, and the bundle's refusal for files the engine did not answer for (lane B, UA6, UA8;
/// SPEC-CLARIFY-2026-11-30-004 R1.c, R5.d).
@Suite("Applications reset logic")
@MainActor
struct AppsResetLogicTests {
    private static let bundle = URL(fileURLWithPath: "/Applications/Studio.app")
    private static let support = URL(fileURLWithPath: "/Users/test/Library/Application Support/Studio")
    private static let cache = URL(fileURLWithPath: "/Users/test/Library/Caches/com.example.Studio")

    private static func studio(id: String = "com.example.Studio") -> InstalledAppInfo {
        InstalledAppInfo(
            bundleURL: bundle, bundleIdentifier: id, displayName: "Studio", version: "1.0", vendor: "Example",
            totalSizeBytes: 1_600, serviceFiles: [support, cache],
            fileSizes: [bundle: 1_000, support: 400, cache: 200],
            detailedServiceFiles: [
                ServiceFile(url: bundle, kind: .bundle, size: 1_000),
                ServiceFile(url: support, kind: .applicationSupport, size: 400),
                ServiceFile(url: cache, kind: .caches, size: 200),
            ])
    }

    /// A folder unticked in Expert Mode is not in the Reset, whatever the mode shows (R1.c).
    @Test func aResetTakesOnlyTheExpertTicks() {
        let app = Self.studio()
        var selection = AppsListing.defaultExpertSelection(for: app)
        selection.set(Self.support, false)

        let urls = AppsListing.resetURLs(
            for: app, selections: [app.id: selection], loaded: [:], keepPreferences: false)

        #expect(urls == [Self.cache])
    }

    /// A protected app offers no Reset; another app does (R5.d).
    @Test func aProtectedAppOffersNoReset() {
        let ignoreList = IgnoreList([:])
        #expect(!AppsListing.canReset(Self.studio(id: "com.crowdstrike.falcon.App"), ignoreList: ignoreList))
        #expect(AppsListing.canReset(Self.studio(), ignoreList: ignoreList))
        #expect(
            !AppsListing.canReset(Self.studio(), ignoreList: IgnoreList(["Uninstaller": [Self.bundle.path]])))
    }

    /// A file the engine said nothing about stays for the reason it gave the bundle (UA8).
    @Test func aFileWithNoOutcomeTakesTheBundlesReason() {
        let tally = AppsListing.resetTally(
            files: [Self.support, Self.cache],
            outcomes: [RemovalOutcome(url: Self.bundle, status: .refused(.protectedLocation))], bundle: Self.bundle)

        #expect(tally.filesLeft.map(\.note) == [RemovalNotes.note(for: .refused(.protectedLocation)) ?? ""])
    }
}
