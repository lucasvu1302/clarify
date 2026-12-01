import ClarifyDomain
import Foundation
import Testing

@testable import ClarifyPresentation

/// The apps a quit prompt may ask to quit before Uninstall or Reset: never Clarify, an app the system restricts, an
/// app Clarify protects or one on an Ignore List, which the removal refuses anyway (lane B, UR3).
@Suite("Applications quit targets")
@MainActor
struct AppsQuitTargetTests {
    private static func app(_ name: String, id: String, restricted: Bool = false) -> InstalledAppInfo {
        InstalledAppInfo(
            bundleURL: URL(fileURLWithPath: "/Applications/\(name).app"), bundleIdentifier: id, displayName: name,
            version: "1.0", vendor: "Test", totalSizeBytes: 1, serviceFiles: [], isSystemRestricted: restricted)
    }

    @Test func clarifyAndProtectedAppsAreNeverAskedToQuit() {
        let apps = [
            Self.app("Clarify", id: "com.lucasvu-labs.clarify"),
            Self.app("Falcon", id: "com.crowdstrike.falcon.App"),
            Self.app("Restricted", id: "com.test.restricted", restricted: true),
            Self.app("Ignored", id: "com.test.ignored"),
            Self.app("Keka", id: "com.aone.keka"),
        ]
        let ignoreList = IgnoreList(["Uninstaller": ["/Applications/Ignored.app"]])

        let targets = AppsListing.quitTargets(of: apps, ignoreList: ignoreList)

        #expect(targets.map(\.bundleID) == ["com.aone.keka"])
    }

    /// Quit asks the copy the prompt listed, by its path, though another ticked copy shares its bundle id; a listed app
    /// with no path is matched by its id (lane B, review F1).
    @Test func quitAsksTheCopyThePromptListed() {
        let beta = AppBundleTarget(
            bundleID: "com.apple.dt.Xcode", bundleURL: URL(fileURLWithPath: "/Applications/Xcode-beta.app"),
            displayName: "Xcode-beta")
        let xcode = AppBundleTarget(
            bundleID: "com.apple.dt.Xcode", bundleURL: URL(fileURLWithPath: "/Applications/Xcode.app"),
            displayName: "Xcode")
        let listed = RunningApp(bundleID: "com.apple.dt.Xcode", name: "Xcode", path: "/Applications/Xcode.app")
        let noPath = RunningApp(bundleID: "COM.APPLE.DT.XCODE", name: "Xcode", path: nil)

        #expect(AppsListing.quitTarget(for: listed, among: [beta, xcode])?.bundleURL == xcode.bundleURL)
        #expect(AppsListing.quitTarget(for: noPath, among: [beta, xcode])?.bundleURL == beta.bundleURL)
    }
}
