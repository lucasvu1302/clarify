import ClarifyDomain
import Foundation

/// Apps and groups for the Applications tests: updates (two copies of one app among them, one in /Applications), each
/// vendor and store, and leftover and installer groups whose sizes tie. Their files are under
/// `/tmp/clarify-tests-applications` or in /Applications, and nothing reads them.
nonisolated enum AppsFixtures {
    static let root = URL(fileURLWithPath: "/tmp/clarify-tests-applications")

    static func app(
        _ name: String, bundleID: String, vendor: String = "Other", bytes: Int64, update: Bool = false,
        appStore: Bool = false, folder: String = "Applications", updateBytes: Int64? = nil, days: Double = 30,
        services: [String] = [], bundlePath: String? = nil
    ) -> InstalledAppInfo {
        InstalledAppInfo(
            bundleURL: bundlePath.map { URL(fileURLWithPath: $0) }
                ?? root.appendingPathComponent("\(folder)/\(name).app"),
            bundleIdentifier: bundleID,
            displayName: name, version: "1.0", vendor: vendor, totalSizeBytes: bytes,
            serviceFiles: services.map { root.appendingPathComponent($0) }, hasUpdateAvailable: update,
            isAppStore: appStore, lastUsedDate: Date(timeIntervalSince1970: 1_790_000_000 - days * 86_400),
            updateNewVersion: update ? "2.0" : nil, updateSizeBytes: updateBytes)
    }

    static func group(_ bundleID: String, name: String? = nil, bytes: Int64, files: [String]) -> LeftoverGroup {
        LeftoverGroup(
            expectedBundleID: bundleID, serviceFiles: files.map { root.appendingPathComponent($0) },
            totalSizeBytes: bytes, displayName: name)
    }

    static let apps: [InstalledAppInfo] = [
        app(
            "Ice", bundleID: "com.jordanbaird.Ice", bytes: 40_000_000, update: true, updateBytes: 9_000_000,
            services: ["Library/Preferences/com.jordanbaird.Ice.plist"]),
        app(
            "App Cleaner & Uninstaller", bundleID: "com.nektony.App-Cleaner", bytes: 90_000_000, update: true,
            appStore: true, services: ["Library/Application Support/App Cleaner"]),
        app("Tunnelblick", bundleID: "net.tunnelblick.tunnelblick", bytes: 60_000_000, update: true),
        app(
            "Tunnelblick", bundleID: "NET.TUNNELBLICK.TUNNELBLICK", bytes: 61_000_000, update: true,
            bundlePath: "/Applications/Tunnelblick.app"),
        app("Keka", bundleID: "com.aone.keka", bytes: 30_000_000, update: true, appStore: true),
        app("Zed", bundleID: "dev.zed.Zed", bytes: 300_000_000, update: true, days: 400),
        app("Safari", bundleID: "com.apple.Safari", vendor: "Apple", bytes: 15_000_000),
        app("Xcode", bundleID: "com.apple.dt.Xcode", vendor: "Apple", bytes: 9_000_000_000, appStore: true),
        app("Google Chrome", bundleID: "com.google.Chrome", vendor: "Google", bytes: 1_000_000_000),
        app("Notion", bundleID: "notion.id", bytes: 400_000_000, days: 900),
        app("Raycast", bundleID: "com.raycast.macos", bytes: 400_000_000),
    ]

    static let leftovers: [LeftoverGroup] = [
        group("com.example.Gone", bytes: 5_000_000, files: ["Library/Caches/com.example.Gone", "Library/Logs/Gone"]),
        group("org.sample.Tool", bytes: 5_000_000, files: ["Library/Preferences/org.sample.Tool.plist"]),
        group("com.vendor.Big", bytes: 80_000_000, files: ["Library/Application Support/Big"]),
    ]

    static let installers: [LeftoverGroup] = [
        group("Setup.dmg", name: "Setup.dmg", bytes: 200_000_000, files: ["Downloads/Setup.dmg"]),
        group("Driver.pkg", name: "Driver.pkg", bytes: 200_000_000, files: ["Downloads/Driver.pkg"]),
        group("Tiny.dmg", name: "Tiny.dmg", bytes: 1_000, files: ["Downloads/Tiny.dmg"]),
    ]
}
