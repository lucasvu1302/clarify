import Foundation
import Testing

/// The app target has no test bundle of its own, so these tests read its files, as `WindowRootFrameTests` does, to
/// pin the calls that wire the package's behavior into it.
@Suite("App target wiring")
struct AppTargetWiringTests {
    private static func appSource(_ name: String) throws -> String {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Clarify/\(name)")
        return try String(contentsOf: url, encoding: .utf8)
    }

    /// A second copy that hands over to the running Clarify sets up nothing of its own, and passes the links and apps
    /// it was launched to open to that copy instead of opening them itself (SH8).
    @Test func aSecondCopyHandsItsLaunchAndLinksOver() throws {
        let text = try Self.appSource("ClarifyAppDelegate.swift")
        #expect(
            text.contains(
                "public func applicationDidFinishLaunching(_ notification: Notification) {\n"
                    + "        if ClarifyRuntime.isHandingOver { return }\n"))
        #expect(
            text.contains(
                "public func application(_ application: NSApplication, open urls: [URL]) {\n"
                    + "        if ClarifyRuntime.handOverOpenedURLs(urls) { return }\n"))
    }

    /// A second copy that hands over configures nothing and shows an empty window content, so SwiftUI never builds a
    /// shell that would add a status item in a process about to end (T11 review, trash-ui-links#4).
    @Test func aSecondCopyBuildsNoShell() throws {
        let text = try Self.appSource("ClarifyApp.swift")
        #expect(
            text.contains("if !ClarifyRuntime.isHandingOver {\n            ClarifyRuntime.configure(dependencies)\n"))
        #expect(text.contains("if ClarifyRuntime.isHandingOver {\n                    Color.clear\n"))
    }

    /// Counting the installed apps from Shortcuts checks no app for updates, so it reaches no feed on the network
    /// (IN24).
    @Test func countingInstalledAppsChecksNoUpdates() throws {
        let text = try Self.appSource("ClarifyIntents.swift")
        let start = try #require(text.range(of: "struct CountInstalledAppsIntent"))
        let end =
            text.range(of: "nonisolated struct", range: start.upperBound..<text.endIndex)?.lowerBound ?? text.endIndex
        let intent = text[start.lowerBound..<end]
        #expect(intent.contains("scanInstalledApplications(onProgress: nil, checkingUpdates: false)"))
        #expect(!text.contains("scanInstalledApplications(onProgress: nil)"))
    }

    /// The Shortcuts answer a count of one in the singular (LN6), and Count Installed Applications says it counts the
    /// apps the Uninstaller lists (LN9).
    @Test func theShortcutsSayWhatTheyCountInTheRightNumber() throws {
        let text = try Self.appSource("ClarifyIntents.swift")
        #expect(text.contains("\"Clarify found 1 installed application.\""))
        #expect(text.contains("\"Clarify found 1 leftover group (\\(formatted)).\""))
        #expect(text.contains("IntentDescription(\"Counts the applications Clarify's Uninstaller lists.\")"))
    }
}
