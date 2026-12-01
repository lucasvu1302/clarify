import ClarifyDomain
import ClarifyTestSupport
import Foundation
import Testing

/// The fakes answer the destructive calls the ports used to answer with default bodies, with the same results and
/// without recording them; the ports' harmless defaults stay where they were, and count nothing: no file scanned, no
/// trace (spec 021, R4.e).
@Suite("Fake ports")
struct FakePortsTests {
    @Test func theFakesAnswerAsThePortsDefaultsDid() async {
        let log = PortCallLog()
        let entries = [10, 20].map {
            CloudFileEntry(name: "f\($0)", path: "/f\($0)", provider: "iCloud Drive", sizeBytes: Int64($0))
        }
        let startupItems = ["a", "b"].map {
            StartupItem(name: $0, path: URL(fileURLWithPath: "/\($0)"), iconPath: "", kind: .loginItem)
        }
        let persistence = FakePersistenceScanner(log: log)

        let unsynced = await FakeCloudFiles(log: log).unsyncEntries(entries)
        let removedItems = await FakePerformanceMaintainer(log: log).removeStartupItems(startupItems)
        let removedBytes = await FakeApplicationsManager(log: log).removeApplicationsAndFiles(
            apps: [], leftoverGroups: [])
        let stillHolding = await persistence.clearRecentItems([.servers])
        let deepScan = await persistence.scanDeepMalwareFiles { _, _ in }
        let audit = await persistence.scanProtectionAuditSnapshot()
        let installers = await FakeApplicationsManager(log: log).scanInstallationFiles()

        #expect(unsynced.map(\.status) == [.evicted(bytes: 10), .evicted(bytes: 20)])
        #expect(removedItems.map(\.status) == [.moved(bytes: 0), .moved(bytes: 0)])
        #expect(removedBytes.isEmpty)
        #expect(deepScan.scannedFilesCount == 0)
        #expect(deepScan.threats.isEmpty)
        #expect(stillHolding == [.servers: 0])
        #expect(audit.chromeCookiesCount == nil && audit.cameraAppPaths.isEmpty)
        #expect(installers.isEmpty)
        #expect(log.calls.isEmpty)
    }

    /// The quitter fake keeps `RunningAppQuitter`'s contract (UR22): one row per ticked copy, by that copy's own path
    /// and name, and a request to quit one copy leaves another copy under the same bundle id open.
    @Test func theQuitterFakeAnswersPerCopyAsTheAdapterDoes() async {
        let first = AppBundleTarget(
            bundleID: "com.example.editor", bundleURL: URL(fileURLWithPath: "/Applications/Editor.app"),
            displayName: "Editor")
        let second = AppBundleTarget(
            bundleID: "com.example.editor", bundleURL: URL(fileURLWithPath: "/Users/me/Applications/Editor Beta.app"),
            displayName: "Editor Beta")
        let quitter = FakeAppQuitter(
            running: [
                RunningApp(bundleID: "com.example.editor", name: "Editor Process", path: first.bundleURL.path),
                RunningApp(bundleID: "com.example.editor", name: "Editor Process", path: second.bundleURL.path),
            ],
            quitting: ["com.example.editor"])

        let listed = await quitter.runningApps(matching: [first, first, second])
        #expect(listed.map(\.path) == [first.bundleURL.path, second.bundleURL.path])
        #expect(listed.map(\.name) == ["Editor", "Editor Beta"])

        #expect(await quitter.quit(first, timeout: .seconds(1)))
        #expect(await quitter.runningApps(matching: [first, second]).map(\.path) == [second.bundleURL.path])
    }

    /// The settings fake keys updates and Trash prompts as `SettingsStore` does: trimmed, lowercased, and nothing saved
    /// under an empty id or an empty version (IN27).
    @Test func theSettingsFakeKeysAsTheStoreDoes() {
        let settings = FakeSettings(enabledNodes: [])
        settings.skipAppUpdate(bundleID: "  com.Example.App ", version: "2.0")
        settings.skipAppUpdate(bundleID: "   ", version: "1.0")
        settings.skipAppUpdate(bundleID: "com.example.other", version: "")
        settings.ignoreInTrashPrompt(bundleID: " com.Example.Studio ")
        settings.ignoreInTrashPrompt(bundleID: "  ")
        let silenced = settings.loadIgnoredTrashPromptBundleIDs()
        settings.askAgainInTrashPrompt(bundleID: " COM.EXAMPLE.STUDIO")
        settings.unskipAppUpdate(bundleID: " COM.example.app ")

        #expect(silenced == ["com.example.studio"])
        #expect(settings.loadIgnoredTrashPromptBundleIDs().isEmpty)
        #expect(settings.loadSkippedAppUpdates().isEmpty)
    }
}
