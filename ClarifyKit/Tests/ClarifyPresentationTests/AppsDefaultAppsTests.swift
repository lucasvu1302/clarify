import ClarifyDomain
import ClarifyTestSupport
import Foundation
import Testing

@testable import ClarifyPresentation

/// A change of a default app on the screen: the bindings are read again whatever happened, a change that did not take
/// says so, and choosing the current app sends nothing (lane B, UR9; SPEC-CLARIFY-2026-11-30-004 R8).
@Suite("Applications default apps")
@MainActor
struct AppsDefaultAppsTests {
    private static let safari = DefaultAppOption(
        bundleURL: URL(fileURLWithPath: "/Applications/Safari.app"), bundleIdentifier: "com.apple.Safari",
        displayName: "Safari")
    private static let chrome = DefaultAppOption(
        bundleURL: URL(fileURLWithPath: "/Applications/Google Chrome.app"), bundleIdentifier: "com.google.Chrome",
        displayName: "Google Chrome")
    private static let binding = DefaultAppBinding(
        role: .webBrowser, currentHandler: safari, candidates: [safari, chrome])

    @Test func aFailedChangeStillReadsTheBindingsAgainAndSaysSo() async {
        let engine = RecordingApplicationsManager()
        engine.defaultAppBindings = [Self.binding]
        engine.defaultAppChangeSucceeds = false

        let result = await AppsListing.changingDefaultApp(
            Self.chrome.bundleURL, binding: Self.binding, engine: engine)

        #expect(result.failed)
        #expect(result.bindings == [Self.binding])
    }

    @Test func choosingTheCurrentAppSendsNothing() async {
        let engine = RecordingApplicationsManager()
        engine.defaultAppBindings = [Self.binding]

        let result = await AppsListing.changingDefaultApp(
            Self.safari.bundleURL, binding: Self.binding, engine: engine)

        #expect(!result.failed)
        #expect(!engine.calls.contains("setDefaultApplication(_:for:)"))
    }
}
