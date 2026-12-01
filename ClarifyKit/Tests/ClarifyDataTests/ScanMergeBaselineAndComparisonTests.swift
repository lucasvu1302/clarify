import ClarifyDomain
import Darwin
import Foundation
import Testing

@testable import ClarifyData

/// Pins and compares scan outputs before and after merging Purgr's scan clusters into Clarify on deterministic,
/// realistic fixture trees in temporary directories.
@Suite("ScanMergeVerification")
struct ScanMergeVerificationTests {
    /// Seeds a realistic multi-app temporary Mac layout exercising all 5 scan/safety clusters:
    /// - Cluster 3 (`DirectoryMetrics`): hard-linked files sharing one inode + nested subfolders + symlinks.
    /// - Cluster 4 (`SafetyExclusionPolicy`): `/private/var/db/receipts/*.bom|.plist` vs `/private/var/db/TCC.db`.
    /// - Cluster 1 & 2 (`ApplicationsService` + `LeftoverFinder`):
    ///   - `ProStudio.app` (`com.acme.prostudio`, bundleName `ProStudio`, executable `prostudio`, embedded helper
    ///     `com.acme.prostudio.agent`) with files across Application Support (by app name), Preferences, ByHost,
    ///     Caches, `/Library/Application Support`, `/Library/LaunchDaemons`, `/usr/local/bin/prostudio` CLI symlink,
    ///     `/private/var/db/receipts`, user cache/temp dirs, crash `.ips` report, `~/Library/Developer` (`DerivedData`
    ///     + user-made `Archives`), and a shared `Group Containers/TEAM123456.group.com.acme.shared`.
    ///   - `AcmeCompanion.app` (`com.acme.companion`) sharing the same group container and vendor folder `Google` test.
    ///   - Orphan leftovers in `~/Library`: true orphan `org.removed.legacy`, shared framework `org.sparkle-project.Sparkle`,
    ///     Shortcuts workflow `is.workflow.actions`, and deep embedded helper `com.acme.prostudio.cli-helper`.
    /// - Cluster 6 (`Sparkle Update`): appcast with a macOS 99 future item, an arm64/macOS 26 compatible item, and
    ///   pre-release version ordering (`2.0b1` vs `2.0`).
    struct Fixture {
        let folder: TemporaryFolder
        let roots: ApplicationsService.Roots
        let hardLinkDir: URL
        let userCacheDir: URL
        let userTempDir: URL
        let binDir: URL
        let receiptsDir: URL
        let sharedLibraryDir: URL

        init() throws {
            let folder = try TemporaryFolder()
            self.folder = folder
            for dir in [
                "home", "Applications", "System/Applications", "Library", "Shared/Library",
                "var/folders/u/C", "var/folders/u/T", "usr/local/bin", "private/var/db/receipts",
            ] {
                try FileManager.default.createDirectory(
                    at: folder.url.appendingPathComponent(dir), withIntermediateDirectories: true)
            }
            self.roots = ApplicationsService.Roots(
                home: folder.url.appendingPathComponent("home"),
                applications: folder.url.appendingPathComponent("Applications"),
                systemApplications: folder.url.appendingPathComponent("System/Applications"),
                library: folder.url.appendingPathComponent("Library"),
                sharedLibrary: folder.url.appendingPathComponent("Shared/Library"),
                userCache: folder.url.appendingPathComponent("var/folders/u/C"),
                userTemp: folder.url.appendingPathComponent("var/folders/u/T"),
                commandLineFolders: [folder.url.appendingPathComponent("usr/local/bin")],
                receipts: folder.url.appendingPathComponent("private/var/db/receipts"),
                systemRoot: folder.url)
            self.userCacheDir = folder.url.appendingPathComponent("var/folders/u/C")
            self.userTempDir = folder.url.appendingPathComponent("var/folders/u/T")
            self.binDir = folder.url.appendingPathComponent("usr/local/bin")
            self.receiptsDir = folder.url.appendingPathComponent("private/var/db/receipts")
            self.sharedLibraryDir = folder.url.appendingPathComponent("Shared/Library")

            // 1. Hard-linked directory fixture (two names pointing to the same 16 KiB inode + one 8 KiB file in sub/)
            let hardDir = folder.url.appendingPathComponent("hardlinks")
            try FileManager.default.createDirectory(
                at: hardDir.appendingPathComponent("sub"), withIntermediateDirectories: true)
            let original = try folder.file("hardlinks/blobA.bin", bytes: 16_384)
            let twin = hardDir.appendingPathComponent("blobB.bin")
            try FileManager.default.linkItem(at: original, to: twin)
            _ = try folder.file("hardlinks/sub/nested.bin", bytes: 8_192)
            self.hardLinkDir = hardDir

            // 2. ProStudio.app + embedded helper + service files across 12 locations
            try Self.writePlist(
                folder, "Applications/ProStudio.app/Contents/Info.plist",
                [
                    "CFBundleIdentifier": "com.acme.prostudio",
                    "CFBundleName": "ProStudio",
                    "CFBundleDisplayName": "Pro Studio",
                    "CFBundleExecutable": "prostudio",
                    "CFBundleShortVersionString": "1.0",
                    "CFBundleVersion": "100",
                    "SUFeedURL": "https://updates.invalid/prostudio.xml",
                ])
            let execURL = try folder.file("Applications/ProStudio.app/Contents/MacOS/prostudio", bytes: 32_768)
            try Self.writePlist(
                folder, "Applications/ProStudio.app/Contents/Helpers/DeepNest/Agent.app/Contents/Info.plist",
                [
                    "CFBundleIdentifier": "io.helper.deepagent",
                    "CFBundleExecutable": "deepagent",
                ])
            _ = try folder.file("home/Library/Application Support/Pro Studio/workspace.db", bytes: 12_288)
            _ = try folder.file("home/Library/Caches/com.acme.prostudio/http.cache", bytes: 8_192)
            _ = try folder.file("home/Library/Caches/io.helper.deepagent/agent.cache", bytes: 4_096)
            try Self.writePlist(folder, "home/Library/Preferences/com.acme.prostudio.plist", ["Theme": "Light"])
            try Self.writePlist(
                folder,
                "home/Library/Preferences/ByHost/com.acme.prostudio.0A1B2C3D-4E5F-6A7B-8C9D-0E1F2A3B4C5D.plist",
                ["Window": "Main"])
            _ = try folder.file(
                "home/Library/Saved Application State/com.acme.prostudio.savedState/data.data", bytes: 4_096)
            _ = try folder.file("Library/Application Support/ProStudio/plugins.pak", bytes: 16_384)
            try Self.writePlist(
                folder, "Library/LaunchDaemons/com.acme.prostudio.daemon.plist",
                ["Label": "com.acme.prostudio.daemon"])
            _ = try folder.file("var/folders/u/C/com.acme.prostudio/shader.bin", bytes: 8_192)
            _ = try folder.file("var/folders/u/T/prostudio-Ab12Cd/scratch.tmp", bytes: 4_096)
            try FileManager.default.createSymbolicLink(
                at: binDir.appendingPathComponent("prostudio"), withDestinationURL: execURL)
            try Self.writePlist(
                folder, "private/var/db/receipts/com.acme.prostudio.pkg.plist",
                [
                    "PackageIdentifier": "com.acme.prostudio.pkg",
                    "InstallPrefixPath": "Applications/ProStudio.app",
                    "InstallProcessName": "Installer",
                ])
            _ = try folder.file("private/var/db/receipts/com.acme.prostudio.pkg.bom", bytes: 4_096)
            let crashURL = try folder.file(
                "home/Library/Logs/DiagnosticReports/prostudio-2026-11-20-120000.ips", bytes: 0)
            let appBundlePath = folder.url.appendingPathComponent("Applications/ProStudio.app").standardizedFileURL.path
            try Data(
                #"{"procPath":"\#(appBundlePath)/Contents/MacOS/prostudio","bundleID":"com.acme.prostudio"}"#.utf8
            ).write(to: crashURL)
            _ = try folder.file("home/Library/Developer/Pro Studio/DerivedCache/index.bin", bytes: 8_192)
            _ = try folder.file("home/Library/Developer/Pro Studio/Archives/2026-11-Release.xcarchive", bytes: 24_576)
            _ = try folder.file(
                "home/Library/Group Containers/TEAM123456.com.acme.prostudio/shared.sqlite", bytes: 12_288)

            // 3. Companion installed app + orphan leftovers in ~/Library
            try Self.writePlist(
                folder, "Applications/NotePad.app/Contents/Info.plist",
                [
                    "CFBundleIdentifier": "io.notes.pad",
                    "CFBundleShortVersionString": "2.0",
                    "CFBundleVersion": "200",
                    "SUFeedURL": "https://updates.invalid/notepad.xml",
                ])
            _ = try folder.file("home/Library/Caches/org.removed.legacy/old.cache", bytes: 12_288)
            _ = try folder.file("home/Library/Caches/org.sparkle-project.Sparkle/persist.cache", bytes: 8_192)
            _ = try folder.file("home/Library/Containers/is.workflow.my.shortcut/Data/state.plist", bytes: 4_096)
        }

        static func writePlist(_ folder: TemporaryFolder, _ relativePath: String, _ dict: [String: Any]) throws {
            let url = try folder.file(relativePath, bytes: 0)
            let data = try PropertyListSerialization.data(fromPropertyList: dict, format: .xml, options: 0)
            try data.write(to: url)
        }

        func relative(_ url: URL) -> String {
            let bases = [folder.url.path, "/private" + folder.url.path]
            let match = bases.first { url.path.hasPrefix($0 + "/") }
            return match.map { String(url.path.dropFirst($0.count + 1)) } ?? url.path
        }
    }

    @Test func baselineBeforeMergeIsDocumentedAndDeterministic() async throws {
        let fx = try Fixture()

        // Baseline 1: DirectoryMetrics.measure kept for JunkScanner counts both hard links (2 * 16 KiB + 8 KiB = 40 KiB, 3 files)
        let junkMeasure = DirectoryMetrics.measure(fx.hardLinkDir, maxFiles: .max)
        #expect(junkMeasure == (bytes: 40_960, count: 3))

        // Baseline 2: SafetyExclusionPolicy blocks /private/var/db/TCC.db
        #expect(SafetyExclusionPolicy.isProtected(url: URL(fileURLWithPath: "/private/var/db/TCC.db")))

        // Baseline 3: ApplicationsService & LeftoverFinder run deterministically on the seeded fixture
        let installedProStudio = fx.folder.url.appendingPathComponent("Applications/ProStudio.app")
        let service = ApplicationsService(
            roots: fx.roots,
            fetch: { request in
                let url = try #require(request.url)
                let xml: String
                if url.absoluteString.contains("prostudio") {
                    // Feed offers 3.0 requiring macOS 99.0 (incompatible!) first, then 1.5 compatible with macOS 26
                    xml = """
                        <rss xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle"><channel>
                        <item><title>Pro Studio 3.0</title><sparkle:minimumSystemVersion>99.0</sparkle:minimumSystemVersion><enclosure url="https://updates.invalid/3.zip" sparkle:version="300" sparkle:shortVersionString="3.0" length="50000"/></item>
                        <item><title>Pro Studio 1.5</title><sparkle:minimumSystemVersion>26.0</sparkle:minimumSystemVersion><enclosure url="https://updates.invalid/15.zip" sparkle:version="150" sparkle:shortVersionString="1.5" length="25000"/></item>
                        </channel></rss>
                        """
                } else {
                    // Pre-release 2.0b1 vs installed 2.0: NOT newer!
                    xml = """
                        <rss xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle"><channel>
                        <item><title>NotePad 2.0b1</title><enclosure url="https://updates.invalid/np.zip" sparkle:version="200b1" sparkle:shortVersionString="2.0b1" length="10000"/></item>
                        </channel></rss>
                        """
                }
                let response = try #require(
                    HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil))
                return (Data(xml.utf8), response)
            },
            selfBundleID: "com.lucasvu-labs.clarify",
            spotlight: { _ in [] },
            lastUsed: { _ in nil },
            installedApps: { [installedProStudio] },
            runningBundleIDs: { [] },
            trashMover: .refusing)

        let apps = await service.scanInstalledApplications(onProgress: nil)
        let proStudio = try #require(apps.first { $0.bundleIdentifier == "com.acme.prostudio" })
        let notePad = try #require(apps.first { $0.bundleIdentifier == "io.notes.pad" })
        let leftovers = try #require(
            await service.scanOrphanLeftovers(allInstalledBundleIDs: Set(apps.map(\.bundleIdentifier))))

        // Print exact scan snapshot so logs capture before/after comparison clearly
        print(
            """
            [SCAN SNAPSHOT]
            ProStudio serviceFiles (\(proStudio.serviceFiles.count)): \(proStudio.serviceFiles.map(fx.relative).sorted())
            ProStudio update: hasUpdate=\(proStudio.hasUpdateAvailable) newVersion=\(proStudio.updateNewVersion ?? "nil")
            NotePad (installed 2.0 vs feed 2.0b1) update: hasUpdate=\(notePad.hasUpdateAvailable) newVersion=\(notePad.updateNewVersion ?? "nil")
            Leftovers (\(leftovers.count)): \(leftovers.map(\.expectedBundleID).sorted())
            """)
        #expect(!proStudio.serviceFiles.isEmpty)
        #expect(proStudio.hasUpdateAvailable)
        #expect(proStudio.updateNewVersion == "1.5")
        #expect(proStudio.updateSizeBytes == 25_000)
        #expect(!notePad.hasUpdateAvailable)
        #expect(notePad.updateNewVersion == nil)
        #expect(leftovers.map(\.expectedBundleID) == ["org.removed.legacy"])
    }

    @Test func cluster3DirectoryMetricsDeduplicatesHardLinksAndSkipsSymlinks() throws {
        let fx = try Fixture()
        let external = try fx.folder.file("external/huge.bin", bytes: 65_536)
        try FileManager.default.createSymbolicLink(
            at: fx.hardLinkDir.appendingPathComponent("ext-link"),
            withDestinationURL: external.deletingLastPathComponent())

        // Before merge (`measure`): counts both hard links = 40,960 bytes.
        let legacy = DirectoryMetrics.measure(fx.hardLinkDir, maxFiles: .max)
        #expect(legacy == (bytes: 40_960, count: 3))

        // After merge (`measureTree` & `folderItems`): deduplicates hard-linked 16 KiB inode -> 24,576 bytes,
        // counts 2 unique regular files + 1 symlink inside tree, 1 subfolder, and excludes symlink from folderItems.
        let merged = DirectoryMetrics.measureTree(fx.hardLinkDir)
        #expect(merged.allocatedBytes == 24_576)
        #expect(merged.logicalBytes == 24_576)
        #expect(merged.counts?.folders == 1)

        let children = DirectoryMetrics.folderItems(in: fx.hardLinkDir)
        #expect(children.map { $0.url.lastPathComponent }.contains("ext-link") == false)
        #expect(children.first { $0.url.lastPathComponent == "sub" }?.isFolder == true)
    }

    @Test func cluster4SafetyPolicyAndRemovalGuardAllowThirdPartyReceiptsAndBlockSystemDatabases() {
        let receiptBom = URL(fileURLWithPath: "/private/var/db/receipts/com.acme.prostudio.pkg.bom")
        let receiptPlist = URL(fileURLWithPath: "/var/db/receipts/com.acme.prostudio.pkg.plist")
        let appleReceipt = URL(fileURLWithPath: "/private/var/db/receipts/com.apple.pkg.Core.bom")
        let tccDB = URL(fileURLWithPath: "/private/var/db/TCC.db")

        #expect(!RemovalGuard.isProtected(receiptBom))
        #expect(!RemovalGuard.isProtected(receiptPlist))
        #expect(RemovalGuard.isProtected(appleReceipt))
        #expect(RemovalGuard.isProtected(tccDB))
    }

    @Test func cluster1And2DeepServiceFileDiscoveryAndPrecisionLeftovers() async throws {
        let fx = try Fixture()
        let installedProStudio = fx.folder.url.appendingPathComponent("Applications/ProStudio.app")
        let service = ApplicationsService(
            roots: fx.roots,
            fetch: { _ in throw URLError(.notConnectedToInternet) },
            selfBundleID: "com.lucasvu-labs.clarify",
            spotlight: { _ in [] },
            lastUsed: { _ in nil },
            installedApps: { [installedProStudio] },
            runningBundleIDs: { [] },
            trashMover: .refusing)

        let apps = await service.scanInstalledApplications(onProgress: nil)
        let proStudio = try #require(apps.first { $0.bundleIdentifier == "com.acme.prostudio" })

        let defaultSelected = Set(proStudio.serviceFiles.map(fx.relative))
        let allDetailed = Dictionary(
            uniqueKeysWithValues: proStudio.detailedServiceFiles.map { (fx.relative($0.url), $0) })

        // Selected by default: app-name Application Support, System Application Support, ByHost prefs, Saved State,
        // Darwin user cache & mkdtemp folder, CLI symlink, installer receipts, crash report, Developer DerivedCache. The
        // deep embedded helper's cache is listed but not ticked, as its id is outside ProStudio's family (lane B, UL4,
        // UL10, UL28; SPEC-CLARIFY-2026-11-30-004 D5).
        let expectedSelected: Set<String> = [
            "home/Library/Application Support/Pro Studio",
            "Library/Application Support/ProStudio",
            "home/Library/Caches/com.acme.prostudio",
            "var/folders/u/C/com.acme.prostudio",
            "var/folders/u/T/prostudio-Ab12Cd",
            "home/Library/Preferences/com.acme.prostudio.plist",
            "home/Library/Preferences/ByHost/com.acme.prostudio.0A1B2C3D-4E5F-6A7B-8C9D-0E1F2A3B4C5D.plist",
            "home/Library/Saved Application State/com.acme.prostudio.savedState",
            "Library/LaunchDaemons/com.acme.prostudio.daemon.plist",
            "home/Library/Logs/DiagnosticReports/prostudio-2026-11-20-120000.ips",
            "usr/local/bin/prostudio",
            "home/Library/Developer/Pro Studio/DerivedCache",
            "private/var/db/receipts/com.acme.prostudio.pkg.plist",
            "private/var/db/receipts/com.acme.prostudio.pkg.bom",
        ]
        #expect(defaultSelected == expectedSelected)
        #expect(allDetailed["home/Library/Caches/io.helper.deepagent"]?.selectedByDefault == false)

        // Group container and user-created Developer Archives MUST stay unchecked by default!
        let groupContainer = try #require(allDetailed["home/Library/Group Containers/TEAM123456.com.acme.prostudio"])
        #expect(groupContainer.isShared)
        #expect(!groupContainer.selectedByDefault)

        let archives = try #require(allDetailed["home/Library/Developer/Pro Studio/Archives"])
        #expect(!archives.selectedByDefault)
        #expect(!defaultSelected.contains("home/Library/Developer/Pro Studio/Archives"))
        #expect(!defaultSelected.contains("home/Library/Group Containers/TEAM123456.com.acme.prostudio"))

        // Leftovers: ONLY true orphan `org.removed.legacy` remains!
        // `org.sparkle-project.Sparkle` (shared framework), `is.workflow.my.shortcut` (Shortcuts), and
        // `io.helper.deepagent` (embedded 2 levels deep inside ProStudio.app) are all excluded!
        let leftovers = try #require(
            await service.scanOrphanLeftovers(allInstalledBundleIDs: Set(apps.map(\.bundleIdentifier))))
        #expect(leftovers.map(\.expectedBundleID) == ["org.removed.legacy"])
    }

    @Test func uninstallerMovesAppCliSymlinkWhileRefusingProtectedSymlinksIntoUsrBin() async throws {
        let fx = try Fixture()
        let evilLink = fx.binDir.appendingPathComponent("evil-sys-link")
        try FileManager.default.createSymbolicLink(
            at: evilLink, withDestinationURL: URL(fileURLWithPath: "/usr/bin/true"))

        // The Trash records each URL it is handed and moves it into the fixture's own Trash folder: it never deletes.
        let trash = fx.folder.url.appendingPathComponent("Trash", isDirectory: true)
        try FileManager.default.createDirectory(at: trash, withIntermediateDirectories: true)
        let handed = HandedURLs()
        let recordingTrash = TrashMover { url in
            handed.append(url)
            try FileManager.default.moveItem(
                at: url, to: trash.appendingPathComponent("\(UUID().uuidString)-\(url.lastPathComponent)"))
        }
        let service = ApplicationsService(
            roots: fx.roots,
            fetch: { _ in throw URLError(.notConnectedToInternet) },
            selfBundleID: "com.lucasvu-labs.clarify",
            spotlight: { _ in [] },
            lastUsed: { _ in nil },
            installedApps: { [] },
            runningBundleIDs: { [] },
            trashMover: recordingTrash)

        let apps = await service.scanInstalledApplications(onProgress: nil)
        let proStudio = try #require(apps.first { $0.bundleIdentifier == "com.acme.prostudio" })
        #expect(!proStudio.serviceFiles.contains(evilLink))

        // Inject `evilLink` into a synthetic copy to prove RemovalGuard blocks a symlink targeting `/usr/bin/true`
        let injected = InstalledAppInfo(
            bundleURL: proStudio.bundleURL,
            bundleIdentifier: proStudio.bundleIdentifier,
            displayName: proStudio.displayName,
            version: proStudio.version,
            vendor: proStudio.vendor,
            totalSizeBytes: proStudio.totalSizeBytes,
            serviceFiles: proStudio.serviceFiles + [evilLink],
            fileSizes: proStudio.fileSizes,
            detailedServiceFiles: proStudio.detailedServiceFiles
                + [ServiceFile(url: evilLink, kind: .commandLineTool, size: 0, isSymbolicLink: true)])

        let outcomes = await service.removeApplicationsAndFiles(apps: [injected], leftoverGroups: [])
        let byPath = Dictionary(uniqueKeysWithValues: outcomes.map { (fx.relative($0.url), $0.status) })
        if case .moved = byPath["usr/local/bin/prostudio"] {
            // Expected: legitimate CLI link into ProStudio.app moved as a link.
        } else {
            Issue.record("Expected usr/local/bin/prostudio CLI link to move to Trash")
        }
        #expect(byPath["usr/local/bin/evil-sys-link"] == .refused(.protectedLocation))
        #expect(!handed.urls.contains { $0.standardizedFileURL.path == evilLink.standardizedFileURL.path })
        #expect(handed.urls.contains { fx.relative($0) == "usr/local/bin/prostudio" })
    }

    /// Synthesizes a universal (`arm64` + `x86_64`) Mach-O header and a 64-bit Mach-O executable with an embedded
    /// `__TEXT,__info_plist` section for testing `AppBundleInspector` without invoking external compilers.
    private static func makeUniversalMachOHeader() -> Data {
        var bytes = [UInt8]()
        func appendBig(_ word: UInt32) {
            bytes += [
                UInt8((word >> 24) & 0xFF), UInt8((word >> 16) & 0xFF),
                UInt8((word >> 8) & 0xFF), UInt8(word & 0xFF),
            ]
        }
        appendBig(0xCAFE_BABE)  // FAT_MAGIC
        appendBig(2)  // nfat_arch = 2
        // Slice 0: x86_64 (20 bytes)
        appendBig(0x0100_0007)
        appendBig(3)
        appendBig(4096)
        appendBig(4096)
        appendBig(12)
        // Slice 1: arm64 (20 bytes)
        appendBig(0x0100_000C)
        appendBig(0)
        appendBig(8192)
        appendBig(4096)
        appendBig(14)
        return Data(bytes)
    }

    private static func makeMachOWithEmbeddedInfoPlist(bundleID: String) throws -> Data {
        let plistData = try PropertyListSerialization.data(
            fromPropertyList: ["CFBundleIdentifier": bundleID], format: .xml, options: 0)
        var data = Data()
        func appendLittle32(_ v: UInt32) {
            var le = v.littleEndian
            withUnsafeBytes(of: &le) { data.append(contentsOf: $0) }
        }
        func appendLittle64(_ v: UInt64) {
            var le = v.littleEndian
            withUnsafeBytes(of: &le) { data.append(contentsOf: $0) }
        }
        func appendFixedName(_ s: String) {
            var raw = Array(s.utf8.prefix(16))
            if raw.count < 16 { raw += [UInt8](repeating: 0, count: 16 - raw.count) }
            data.append(contentsOf: raw)
        }
        let cmdSize: UInt32 = 72 + 80  // LC_SEGMENT_64 (72) + 1 section_64 (80) = 152
        let plistOffset: UInt64 = 32 + UInt64(cmdSize)
        // mach_header_64 (32 bytes)
        appendLittle32(0xFEED_FACF)  // MH_MAGIC_64
        appendLittle32(0x0100_000C)  // CPU_TYPE_ARM64
        appendLittle32(0)
        appendLittle32(2)  // MH_EXECUTE
        appendLittle32(1)  // ncmds = 1
        appendLittle32(cmdSize)  // sizeofcmds
        appendLittle32(0)
        appendLittle32(0)
        // segment_command_64 (72 bytes)
        appendLittle32(0x19)  // LC_SEGMENT_64
        appendLittle32(cmdSize)
        appendFixedName("__TEXT")
        appendLittle64(0)
        appendLittle64(4096)
        appendLittle64(0)
        appendLittle64(4096)
        appendLittle32(5)
        appendLittle32(5)
        appendLittle32(1)  // nsects = 1
        appendLittle32(0)
        // section_64 (80 bytes)
        appendFixedName("__info_plist")
        appendFixedName("__TEXT")
        appendLittle64(plistOffset)
        appendLittle64(UInt64(plistData.count))
        appendLittle32(UInt32(plistOffset))
        appendLittle32(0)
        appendLittle32(0)
        appendLittle32(0)
        appendLittle32(0)
        appendLittle32(0)
        appendLittle32(0)
        appendLittle32(0)
        data.append(plistData)
        return data
    }

    @Test func vendorIsolationHomeFoldersMachOArchitecturesEmbeddedCliAndSkippedUpdates() async throws {
        let fx = try Fixture()

        // 1. Write universal Mach-O header on ProStudio executable + embedded __TEXT,__info_plist CLI tool
        let proExec = fx.folder.url.appendingPathComponent("Applications/ProStudio.app/Contents/MacOS/prostudio")
        try Self.makeUniversalMachOHeader().write(to: proExec)
        let cliExec = try fx.folder.file("Applications/ProStudio.app/Contents/Helpers/prostudio-cli", bytes: 0)
        try Self.makeMachOWithEmbeddedInfoPlist(bundleID: "io.cli.embeddedworker").write(to: cliExec)
        _ = try fx.folder.file("home/Library/Caches/io.cli.embeddedworker/worker.cache", bytes: 4_096)

        // 2. Seed hidden home folder `.prostudio` (unchecked in detailedServiceFiles) and shared `.ssh` (excluded)
        _ = try fx.folder.file("home/.prostudio/config.toml", bytes: 4_096)
        _ = try fx.folder.file("home/.ssh/known_hosts", bytes: 1_024)

        // 3. Seed Visual Studio Code (`CFBundleName = "Code"`), Adobe Media Encoder, IntelliJ IDEA CE & Ultimate
        try Fixture.writePlist(
            fx.folder, "Applications/Visual Studio Code.app/Contents/Info.plist",
            [
                "CFBundleIdentifier": "com.microsoft.VSCode",
                "CFBundleName": "Code",
                "CFBundleDisplayName": "Visual Studio Code",
                "CFBundleShortVersionString": "1.95",
            ])
        try Fixture.writePlist(
            fx.folder, "Applications/Adobe Media Encoder 2025.app/Contents/Info.plist",
            [
                "CFBundleIdentifier": "com.adobe.ame.application.25",
                "CFBundleDisplayName": "Adobe Media Encoder 2025",
                "CFBundleShortVersionString": "25.0",
            ])
        try Fixture.writePlist(
            fx.folder, "Applications/IntelliJ IDEA CE.app/Contents/Info.plist",
            [
                "CFBundleIdentifier": "com.jetbrains.intellij.ce",
                "CFBundleDisplayName": "IntelliJ IDEA CE",
                "CFBundleShortVersionString": "2025.3",
            ])
        try Fixture.writePlist(
            fx.folder, "Applications/IntelliJ IDEA.app/Contents/Info.plist",
            [
                "CFBundleIdentifier": "com.jetbrains.intellij",
                "CFBundleDisplayName": "IntelliJ IDEA",
                "CFBundleShortVersionString": "2025.3",
            ])
        _ = try fx.folder.file("home/Library/Caches/Adobe/Adobe Media Encoder/media.cache", bytes: 8_192)
        _ = try fx.folder.file("home/Library/Caches/JetBrains/IntelliJIdea2025.3/index.cache", bytes: 8_192)
        _ = try fx.folder.file("home/Library/Caches/JetBrains/IntelliJ IDEA CE/ce.cache", bytes: 8_192)
        _ = try fx.folder.file("home/Library/Application Support/Google/Chrome/Default/Preferences", bytes: 4_096)

        // 4. Mark version 1.5 skipped in ProStudio's Sparkle preferences (`SUSkippedVersion`)
        try Fixture.writePlist(
            fx.folder, "home/Library/Preferences/com.acme.prostudio.plist",
            ["Theme": "Light", "SUSkippedVersion": "1.5"])

        let installedProStudio = fx.folder.url.appendingPathComponent("Applications/ProStudio.app")
        let service = ApplicationsService(
            roots: fx.roots,
            fetch: { request in
                let url = try #require(request.url)
                let xml = """
                    <rss xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle"><channel>
                    <item><enclosure url="https://updates.invalid/15.zip" sparkle:version="150" sparkle:shortVersionString="1.5" length="25000"/></item>
                    </channel></rss>
                    """
                let resp = try #require(HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil))
                return (Data(xml.utf8), resp)
            },
            selfBundleID: "com.lucasvu-labs.clarify",
            spotlight: { _ in [] },
            lastUsed: { _ in nil },
            installedApps: { [installedProStudio] },
            runningBundleIDs: { [] },
            trashMover: .refusing)

        let apps = await service.scanInstalledApplications(onProgress: nil)
        let proStudio = try #require(apps.first { $0.bundleIdentifier == "com.acme.prostudio" })
        let vscode = try #require(apps.first { $0.bundleIdentifier == "com.microsoft.VSCode" })
        let idea = try #require(apps.first { $0.bundleIdentifier == "com.jetbrains.intellij" })
        let ideaCE = try #require(apps.first { $0.bundleIdentifier == "com.jetbrains.intellij.ce" })

        // F5: Universal Mach-O architectures parsed accurately
        #expect(proStudio.architectures == [.arm64, .x86_64])

        // F2: the app's own SUSkippedVersion="1.5" no longer hides update 1.5 (build 150): Clarify lists every newer
        // release and keeps its own skips (lane B, UR5, UR23; SPEC-CLARIFY-2026-11-30-004 D8)
        #expect(proStudio.hasUpdateAvailable)
        #expect(proStudio.updateNewVersion == "1.5")
        #expect(proStudio.isUpdateSkipped(in: ["com.acme.prostudio": "1.5"]))

        // F3: `.homeFolder` (`home/.prostudio`) is discovered unchecked in detailedServiceFiles, absent from serviceFiles,
        // and shared `.ssh` is never listed
        let proDetailed = Dictionary(
            uniqueKeysWithValues: proStudio.detailedServiceFiles.map { (fx.relative($0.url), $0) })
        let homeDotFolder = try #require(proDetailed["home/.prostudio"])
        #expect(homeDotFolder.kind == .homeFolder)
        #expect(!homeDotFolder.selectedByDefault)
        #expect(!proStudio.serviceFiles.map(fx.relative).contains("home/.prostudio"))
        #expect(proDetailed["home/.ssh"] == nil)

        // F1 (`R3.b`): VS Code (`Code`) never claims `Caches/Adobe/Adobe Media Encoder` or `Google/Chrome`, and
        // IntelliJ IDEA CE never claims `Caches/JetBrains/IntelliJIdea2025.3`
        let vscodePaths = Set(vscode.detailedServiceFiles.map { fx.relative($0.url) })
        #expect(!vscodePaths.contains("home/Library/Caches/Adobe/Adobe Media Encoder"))
        #expect(!vscodePaths.contains("home/Library/Application Support/Google/Chrome"))

        let ideaPaths = Set(idea.detailedServiceFiles.map { fx.relative($0.url) })
        #expect(ideaPaths.contains("home/Library/Caches/JetBrains/IntelliJIdea2025.3"))
        #expect(!ideaPaths.contains("home/Library/Caches/JetBrains/IntelliJ IDEA CE"))

        let ideaCEPaths = Set(ideaCE.detailedServiceFiles.map { fx.relative($0.url) })
        #expect(ideaCEPaths.contains("home/Library/Caches/JetBrains/IntelliJ IDEA CE"))
        #expect(!ideaCEPaths.contains("home/Library/Caches/JetBrains/IntelliJIdea2025.3"))

        // F5 (`R4.b`): Embedded Mach-O `__TEXT,__info_plist` CLI tool `io.cli.embeddedworker` is NOT flagged as an orphan leftover
        let leftovers = try #require(
            await service.scanOrphanLeftovers(allInstalledBundleIDs: Set(apps.map(\.bundleIdentifier))))
        #expect(leftovers.map(\.expectedBundleID) == ["org.removed.legacy"])
    }
}

/// The URLs a test's Trash was handed, in order, behind a lock.
private final class HandedURLs: @unchecked Sendable {
    private let lock = NSLock()
    private var handed: [URL] = []

    func append(_ url: URL) {
        lock.withLock { handed.append(url) }
    }

    var urls: [URL] {
        lock.withLock { handed }
    }
}
