import ClarifyDomain
import Foundation
import Testing

@Suite("AppProcessMatch and AppResetPolicy")
struct AppProcessAndResetPolicyTests {
    @Test func appProcessMatchFindsBundleHelpersAndTranslocatedCopiesWithoutMatchingSiblings() {
        let target = AppBundleTarget(
            bundleID: "com.vendor.Studio",
            bundleURL: URL(fileURLWithPath: "/Applications/Studio.app"),
            displayName: "Studio"
        )

        // 1. Exact case-insensitive bundle identifier match
        #expect(
            AppProcessMatch.belongs(
                processBundleID: "COM.VENDOR.STUDIO",
                processBundleURL: URL(fileURLWithPath: "/Applications/Studio.app"),
                executableURL: nil,
                to: target
            ))

        // 2. Nested helper executable inside the app bundle with nil or distinct bundle ID
        #expect(
            AppProcessMatch.belongs(
                processBundleID: "com.vendor.Studio.Helper",
                processBundleURL: URL(
                    fileURLWithPath: "/Applications/Studio.app/Contents/Frameworks/Studio Helper.app"),
                executableURL: URL(
                    fileURLWithPath:
                        "/Applications/Studio.app/Contents/Frameworks/Studio Helper.app/Contents/MacOS/Studio Helper"),
                to: target
            ))
        #expect(
            AppProcessMatch.belongs(
                processBundleID: nil,
                processBundleURL: nil,
                executableURL: URL(fileURLWithPath: "/Applications/Studio.app/Contents/MacOS/studio-daemon"),
                to: target
            ))

        // 3. Gatekeeper AppTranslocation copy with nil bundle ID
        #expect(
            AppProcessMatch.belongs(
                processBundleID: nil,
                processBundleURL: URL(
                    fileURLWithPath: "/private/var/folders/xx/yy/T/AppTranslocation/1234-ABCD/d/Studio.app"),
                executableURL: URL(
                    fileURLWithPath:
                        "/private/var/folders/xx/yy/T/AppTranslocation/1234-ABCD/d/Studio.app/Contents/MacOS/Studio"),
                to: target
            ))

        // 4. (neg) Unrelated sibling app sharing vendor prefix or similar folder prefix must not match
        #expect(
            !AppProcessMatch.belongs(
                processBundleID: "com.vendor.StudioPro",
                processBundleURL: URL(fileURLWithPath: "/Applications/StudioPro.app"),
                executableURL: URL(fileURLWithPath: "/Applications/StudioPro.app/Contents/MacOS/StudioPro"),
                to: target
            ))
    }

    private static let studio = AppBundleTarget(
        bundleID: "com.vendor.Studio", bundleURL: URL(fileURLWithPath: "/Applications/Studio.app"),
        displayName: "Studio")

    /// Another copy of an app, running from another place under the same bundle id, is not the target: Quit for
    /// Xcode-beta never asks Xcode to quit (lane B, UR2).
    @Test func anotherCopyUnderTheSameBundleIDIsNotTheTarget() {
        let beta = AppBundleTarget(
            bundleID: "com.apple.dt.Xcode", bundleURL: URL(fileURLWithPath: "/Applications/Xcode-beta.app"),
            displayName: "Xcode-beta")
        #expect(
            !AppProcessMatch.belongs(
                processBundleID: "com.apple.dt.Xcode",
                processBundleURL: URL(fileURLWithPath: "/Applications/Xcode.app"),
                executableURL: URL(fileURLWithPath: "/Applications/Xcode.app/Contents/MacOS/Xcode"), to: beta))
        let homeCopy = AppBundleTarget(
            bundleID: "com.google.Chrome",
            bundleURL: URL(fileURLWithPath: "/Users/test/Applications/Google Chrome.app"), displayName: "Google Chrome")
        #expect(
            !AppProcessMatch.belongs(
                processBundleID: "com.google.Chrome",
                processBundleURL: URL(fileURLWithPath: "/Applications/Google Chrome.app"), executableURL: nil,
                to: homeCopy))
    }

    /// The target's bundle id alone makes a process the target only when the process has no bundle, runs from a
    /// translocated copy, or its bundle is gone (lane B, UR2).
    @Test func theBundleIDAloneCountsOnlyWithoutAnotherBundleThatExists() {
        let old = URL(fileURLWithPath: "/Volumes/Old/Studio.app")
        #expect(
            AppProcessMatch.belongs(
                processBundleID: "com.vendor.studio", processBundleURL: nil, executableURL: nil, to: Self.studio))
        #expect(
            AppProcessMatch.belongs(
                processBundleID: "com.vendor.Studio",
                processBundleURL: URL(fileURLWithPath: "/private/var/folders/x/T/AppTranslocation/U/d/Studio.app"),
                executableURL: nil, to: Self.studio))
        #expect(
            AppProcessMatch.belongs(
                processBundleID: "com.vendor.Studio", processBundleURL: old, executableURL: nil, to: Self.studio,
                bundleExists: { _ in false }))
        #expect(
            !AppProcessMatch.belongs(
                processBundleID: "com.vendor.Studio", processBundleURL: old, executableURL: nil, to: Self.studio,
                bundleExists: { _ in true }))
    }

    /// A translocated app of another vendor with the same file name, or a translocated suite that holds an app of the
    /// target's name, is not the target (lane B, UR4).
    @Test func aTranslocatedAppOfAnotherVendorIsNotTheTarget() {
        let setup = AppBundleTarget(
            bundleID: "com.vendorA.setup", bundleURL: URL(fileURLWithPath: "/Applications/Setup.app"),
            displayName: "Setup")
        #expect(
            !AppProcessMatch.belongs(
                processBundleID: "com.vendorB.setup",
                processBundleURL: URL(fileURLWithPath: "/private/var/folders/x/T/AppTranslocation/U/d/Setup.app"),
                executableURL: nil, to: setup))
        let editor = AppBundleTarget(
            bundleID: "com.vendor.editor", bundleURL: URL(fileURLWithPath: "/Applications/Editor.app"),
            displayName: "Editor")
        #expect(
            !AppProcessMatch.belongs(
                processBundleID: "com.vendor.suite",
                processBundleURL: URL(fileURLWithPath: "/private/var/folders/x/T/AppTranslocation/U/d/Suite.app"),
                executableURL: URL(
                    fileURLWithPath:
                        "/private/var/folders/x/T/AppTranslocation/U/d/Suite.app/Contents/Helpers/Editor.app/Contents/MacOS/Editor"
                ), to: editor))
    }

    @Test func appResetPolicyKeepsBundleSharedContainersReceiptsCLILinksAndOptionalPreferences() {
        let bundle = URL(fileURLWithPath: "/Applications/Demo.app")
        let cache = ServiceFile(
            url: URL(fileURLWithPath: "/Users/test/Library/Caches/com.example.Demo"), kind: .caches, size: 100)
        let support = ServiceFile(
            url: URL(fileURLWithPath: "/Users/test/Library/Application Support/Demo"), kind: .applicationSupport,
            size: 200)
        let prefs = ServiceFile(
            url: URL(fileURLWithPath: "/Users/test/Library/Preferences/com.example.Demo.plist"), kind: .preferences,
            size: 50)
        let sharedGroup = ServiceFile(
            url: URL(fileURLWithPath: "/Users/test/Library/Group Containers/group.com.example"),
            kind: .groupContainer, size: 300, isShared: true)
        let sharedHelper = ServiceFile(
            url: URL(fileURLWithPath: "/Users/test/Library/Caches/com.example.shared"),
            kind: .caches, size: 150, isShared: true)
        let receipt = ServiceFile(
            url: URL(fileURLWithPath: "/private/var/db/receipts/com.example.Demo.bom"), kind: .receipt, size: 20)
        let cli = ServiceFile(
            url: URL(fileURLWithPath: "/usr/local/bin/demo"), kind: .commandLineTool, size: 0, isSymbolicLink: true)
        let archive = ServiceFile(
            url: URL(fileURLWithPath: "/Users/test/Library/Developer/Xcode/Archives"),
            kind: .developerData, size: 900, selectedByDefault: false)
        let bundleEntry = ServiceFile(url: bundle, kind: .bundle, size: 5_000)

        let app = InstalledAppInfo(
            bundleURL: bundle, bundleIdentifier: "com.example.Demo", displayName: "Demo", version: "1.0",
            vendor: "Example", totalSizeBytes: 5_350,
            serviceFiles: [cache.url, support.url, prefs.url, receipt.url, cli.url],
            detailedServiceFiles: [
                bundleEntry, cache, support, prefs, sharedGroup, sharedHelper, receipt, cli, archive,
            ])

        let fullReset = AppResetPolicy.resettableFiles(for: app, keepPreferences: false)
        #expect(fullReset.map(\.url) == [cache.url, support.url, prefs.url])

        let keepPrefsReset = AppResetPolicy.resettableFiles(for: app, keepPreferences: true)
        #expect(keepPrefsReset.map(\.url) == [cache.url, support.url])

        // (neg) Never allow resetting the bundle itself, inside the bundle, or OS protected locations
        #expect(!AppResetPolicy.isAllowedResetTarget(bundle, of: app))
        #expect(!AppResetPolicy.isAllowedResetTarget(bundle.appendingPathComponent("Contents/Info.plist"), of: app))
        #expect(!AppResetPolicy.isAllowedResetTarget(URL(fileURLWithPath: "/System/Library/Caches/x"), of: app))
        #expect(AppResetPolicy.isAllowedResetTarget(cache.url, of: app))
    }

    private static func resetFixture() -> (app: InstalledAppInfo, files: [String: ServiceFile]) {
        let bundle = URL(fileURLWithPath: "/Applications/VPN.app")
        let files: [String: ServiceFile] = [
            "cache": ServiceFile(
                url: URL(fileURLWithPath: "/Users/test/Library/Caches/com.vendor.vpn"), kind: .caches, size: 10),
            "support": ServiceFile(
                url: URL(fileURLWithPath: "/Users/test/Library/Application Support/VPN"), kind: .applicationSupport,
                size: 10),
            "prefs": ServiceFile(
                url: URL(fileURLWithPath: "/Users/test/Library/Preferences/com.vendor.vpn.plist"), kind: .preferences,
                size: 10),
            "container": ServiceFile(
                url: URL(fileURLWithPath: "/Users/test/Library/Containers/com.vendor.vpn"), kind: .container, size: 10),
            "state": ServiceFile(
                url: URL(fileURLWithPath: "/Users/test/Library/Saved Application State/com.vendor.vpn.savedState"),
                kind: .savedState, size: 10),
            "web": ServiceFile(
                url: URL(fileURLWithPath: "/Users/test/Library/WebKit/com.vendor.vpn"), kind: .webData, size: 10),
            "logs": ServiceFile(url: URL(fileURLWithPath: "/Users/test/Library/Logs/VPN"), kind: .logs, size: 10),
            "daemon": ServiceFile(
                url: URL(fileURLWithPath: "/Library/LaunchDaemons/com.vendor.vpn.helper.plist"), kind: .launchItem,
                size: 10),
            "tool": ServiceFile(
                url: URL(fileURLWithPath: "/Library/PrivilegedHelperTools/com.vendor.vpn.helper"), kind: .launchItem,
                size: 10),
            "driver": ServiceFile(
                url: URL(fileURLWithPath: "/Library/Audio/Plug-Ins/HAL/VPN.driver"), kind: .applicationSupport,
                size: 10, isFromReceipt: true),
            "developer": ServiceFile(
                url: URL(fileURLWithPath: "/Users/test/Library/Developer/VPN"), kind: .developerData, size: 10),
        ]
        let order = [
            "cache", "support", "prefs", "container", "state", "web", "logs", "daemon", "tool", "driver", "developer",
        ]
        let app = InstalledAppInfo(
            bundleURL: bundle, bundleIdentifier: "com.vendor.vpn", displayName: "VPN", version: "1.0",
            vendor: "Vendor", totalSizeBytes: 100, serviceFiles: order.compactMap { files[$0]?.url },
            detailedServiceFiles: [ServiceFile(url: bundle, kind: .bundle, size: 10)] + order.compactMap { files[$0] })
        return (app, files)
    }

    /// A Reset moves the app's user data alone: caches, preferences, saved state, web data, logs, its container and
    /// the support files Clarify found by name or id; never a launch item, what a package installed, or developer
    /// data (lane B, UL5, UA10).
    @Test func aResetMovesOnlyTheAppsUserData() {
        let (app, files) = Self.resetFixture()
        let reset = AppResetPolicy.resettableFiles(for: app, keepPreferences: false).map(\.url)
        #expect(
            reset == ["cache", "support", "prefs", "container", "state", "web", "logs"].compactMap { files[$0]?.url })
    }

    /// With preferences kept, a sandboxed app keeps its whole container, where its preferences are (lane B, UL16).
    @Test func keepingPreferencesKeepsTheContainer() {
        let (app, files) = Self.resetFixture()
        let reset = AppResetPolicy.resettableFiles(for: app, keepPreferences: true).map(\.url)
        #expect(reset == ["cache", "support", "state", "web", "logs"].compactMap { files[$0]?.url })
    }

    /// Of the URLs a Reset is handed, only those the policy allows, or inside one, are kept (lane B, UA6, UL30).
    @Test func resetURLsKeepOnlyWhatThePolicyAllows() throws {
        let (app, files) = Self.resetFixture()
        let cache = try #require(files["cache"]?.url)
        let child = cache.appendingPathComponent("blobs")
        let chosen = [
            child, try #require(files["support"]?.url), try #require(files["daemon"]?.url),
            try #require(files["prefs"]?.url),
        ]
        #expect(
            AppResetPolicy.resetURLs(for: app, chosen: chosen, keepPreferences: true)
                == [child, try #require(files["support"]?.url)])
    }

    @Test func defaultAppRolesCoverAllFiveDocumentAndSchemeHandlers() {
        #expect(DefaultAppRole.allCases.count == 5)
        #expect(
            DefaultAppRole.allCases.map(\.rawValue) == [
                "Web Browser", "Email", "PDF Documents", "Archives", "Plain Text",
            ])
    }
}
