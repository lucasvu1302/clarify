import ClarifyDomain
import Foundation
import Testing

@testable import ClarifyData

/// SettingsStore writes `UserDefaults.standard`. In tests that is the test runner's own domain, never
/// Clarify's; each test puts back what it found.
@Suite("SettingsStore", .serialized)
struct SettingsStoreTests {
    private let keys = [
        "clarify.settings.checkupPillars",
        "clarify.settings.enabledScanningNodes",
        "clarify.settings.ignoredPathsJSON",
        "clarify.updater.skippedVersions",
        "clarify.trashPrompt.ignoredBundleIDs",
    ]

    private func preserving(_ body: () throws -> Void) rethrows {
        let defaults = UserDefaults.standard
        let saved = keys.map { defaults.object(forKey: $0) }
        defer {
            for (key, value) in zip(keys, saved) {
                if let value { defaults.set(value, forKey: key) } else { defaults.removeObject(forKey: key) }
            }
        }
        for key in keys { defaults.removeObject(forKey: key) }
        try body()
    }

    /// The default scanning set is the five modules Checkup reads (ADR-CLARIFY-2026-10-30-002).
    @Test func theDefaultsAreTheFiveModules() {
        let modules: Set<String> = ["junkSweep", "security", "upkeep", "apps", "fileReview"]
        #expect(SettingsStore.defaultScanningNodes == modules)
    }

    @Test func scanningNodesDefaultUntilSaved() {
        preserving {
            let repository = SettingsStoreRepository()
            #expect(repository.enabledScanningNodes() == SettingsStore.defaultScanningNodes)
            repository.saveEnabledScanningNodes(["junkSweep", "privacy"])
            #expect(repository.enabledScanningNodes() == ["junkSweep", "privacy"])
            #expect(repository.enabledScanningNodes().contains("privacy"))
            #expect(!repository.enabledScanningNodes().contains("upkeep"))
        }
    }

    /// A choice saved under the key the pillars had before their rename is not read, and a new one goes under
    /// `clarify.settings.checkupPillars` (SPEC-CLARIFY-2026-12-01-001 R5).
    @Test func aChoiceUnderTheEarlierKeyIsIgnoredAndANewOneGoesUnderTheNewKey() {
        preserving {
            let defaults = UserDefaults.standard
            defaults.set(["upkeep"], forKey: "clarify.settings.enabledScanningNodes")
            #expect(SettingsStore.enabledScanningNodes() == SettingsStore.defaultScanningNodes)
            SettingsStore.saveEnabledScanningNodes(["upkeep"])
            #expect(defaults.stringArray(forKey: "clarify.settings.checkupPillars") == ["upkeep"])
            #expect(SettingsStore.enabledScanningNodes() == ["upkeep"])
        }
    }

    @Test func ignoreListMatchesTheFolderAndWhatIsInsideIt() {
        preserving {
            let repository = SettingsStoreRepository()
            repository.saveIgnoredPaths([
                "cleanup": ["/Users/test/Library/Caches/keep"], "updater": ["/Applications/A.app"],
            ])
            #expect(repository.isPathIgnored("/Users/test/Library/Caches/keep"))
            #expect(repository.isPathIgnored("/Users/test/Library/Caches/keep/inner/file"))
            #expect(!repository.isPathIgnored("/Users/test/Library/Caches/keeper"))
            #expect(repository.isPathIgnored("/Applications/A.app", categoryRawValue: "updater"))
            #expect(!repository.isPathIgnored("/Applications/A.app", categoryRawValue: "cleanup"))
        }
    }

    /// A Trash that cannot be read, as macOS keeps it from an app without Full Disk Access, measures nothing: never an
    /// empty Trash of 0 bytes.
    @Test func anUnreadableTrashMeasuresNothing() throws {
        let folder = try TemporaryFolder()
        let trash = folder.url.appendingPathComponent("Trash")
        _ = try folder.file("Trash/a.bin", bytes: 10_000)
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: trash.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: trash.path) }

        #expect(SettingsStore.trashSize(at: trash) == nil)
    }

    /// A volume's free and total space are read from the volume, and a volume that cannot be read gives none, never a
    /// made-up size (ADR-CLARIFY-2026-10-29-004).
    @Test func theDiskSpaceIsReadOrLeftOut() throws {
        let folder = try TemporaryFolder()
        let space = try #require(SettingsStore.diskSpace(of: folder.url))
        #expect(space.totalBytes > space.freeBytes)
        #expect(space.freeBytes > 0)

        let missing = folder.url.appendingPathComponent("no/such/folder")
        #expect(SettingsStore.diskSpace(of: missing) == nil)
    }

    /// The Trash's size is the disk space its files and folders take, hidden files and the contents of packages
    /// included, added up here from the paths the test made.
    @Test func theTrashSizeAddsUpWhatTheFilesTakeOnDisk() throws {
        let folder = try TemporaryFolder()
        let files = [
            try folder.file("a.bin", bytes: 10_000), try folder.file("Sub/b.bin", bytes: 70_000),
            try folder.file(".hidden", bytes: 5_000), try folder.file("Thing.app/Contents/c.bin", bytes: 1_234),
        ]
        let folders = ["Sub", "Thing.app", "Thing.app/Contents"].map { folder.url.appendingPathComponent($0) }
        var expected: Int64 = 0
        for url in files + folders {
            let values = try url.resourceValues(forKeys: [.totalFileAllocatedSizeKey, .fileSizeKey])
            expected += Int64(values.totalFileAllocatedSize ?? values.fileSize ?? 0)
        }

        #expect(expected >= 86_234)
        #expect(SettingsStore.trashSize(at: folder.url) == expected)
    }

    /// A walk whose task is cancelled before it ends hands back no total, never part of one.
    @Test func aWalkCancelledBeforeItEndsGivesNoTotal() async throws {
        let folder = try TemporaryFolder()
        try folder.file("a.bin", bytes: 10_000)
        try folder.file("Sub/b.bin", bytes: 20_000)
        let url = folder.url
        let walk = Task.detached { () -> Int64? in
            withUnsafeCurrentTask { $0?.cancel() }
            return SettingsStore.trashSize(at: url)
        }

        #expect(await walk.value == nil)
        #expect(SettingsStore.trashSize(at: url) != nil)
    }

    @Test func skippedAppUpdatesAndIgnoredTrashPromptsPersistCleanly() {
        preserving {
            let repo = SettingsStoreRepository()
            #expect(repo.loadSkippedAppUpdates().isEmpty)
            repo.skipAppUpdate(bundleID: "com.Example.App", version: "2.1.0")
            #expect(repo.loadSkippedAppUpdates() == ["com.example.app": "2.1.0"])
            repo.unskipAppUpdate(bundleID: "com.example.app")
            #expect(repo.loadSkippedAppUpdates().isEmpty)

            #expect(repo.loadIgnoredTrashPromptBundleIDs().isEmpty)
            repo.ignoreInTrashPrompt(bundleID: "com.Example.Studio")
            #expect(repo.loadIgnoredTrashPromptBundleIDs() == ["com.example.studio"])
        }
    }

    /// Ask Again takes an app off the Trash prompt's silenced list, whatever its case or spaces, and the saved key
    /// goes once the list is empty (R4.b).
    @Test func askAgainTakesAnAppOffTheSilencedList() {
        preserving {
            let repo = SettingsStoreRepository()
            repo.ignoreInTrashPrompt(bundleID: "com.Example.Studio")
            repo.ignoreInTrashPrompt(bundleID: "com.example.tool")
            repo.askAgainInTrashPrompt(bundleID: " COM.example.studio ")
            #expect(repo.loadIgnoredTrashPromptBundleIDs() == ["com.example.tool"])
            repo.askAgainInTrashPrompt(bundleID: "com.example.tool")
            #expect(repo.loadIgnoredTrashPromptBundleIDs().isEmpty)
            #expect(UserDefaults.standard.object(forKey: "clarify.trashPrompt.ignoredBundleIDs") == nil)
        }
    }
}
