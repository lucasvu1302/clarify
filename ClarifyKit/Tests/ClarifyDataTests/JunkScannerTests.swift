import ClarifyDomain
import Darwin
import Foundation
import Testing

@testable import ClarifyData

/// `JunkScanner` reads the home, `/Library`, `/private/var/log`, `/private/tmp`, `/Volumes` and the folders of
/// apps, so these tests hand it temporary folders: they never read the owner's folders, and ask no daemon. Its cleanup is pinned only where it trashes nothing.
/// Sizes are what APFS allocates, in blocks of 4 KiB, but for incomplete downloads, which count the files' own sizes.
@Suite("JunkScanner")
struct JunkScannerTests {
    /// The progress values a scan reported.
    private final class ProgressLog: @unchecked Sendable {
        private let lock = NSLock()
        private var recorded: [Double] = []

        var values: [Double] { lock.withLock { recorded } }

        func add(_ value: Double) {
            lock.withLock { recorded.append(value) }
        }
    }

    /// A count the scan's steps raise from their closures.
    private final class Counter: @unchecked Sendable {
        private let lock = NSLock()
        private var value = 0

        var count: Int { lock.withLock { value } }

        /// Adds one and returns the new count.
        func next() -> Int {
            lock.withLock {
                value += 1
                return value
            }
        }
    }

    /// The home, the library, the system logs, the temporary files, the volumes, the two folders of apps, the symbol
    /// cache and the administrator's staging folder, under `folder`.
    static func locations(in folder: TemporaryFolder) throws -> JunkScanner.Locations {
        for name in [
            "home", "Library", "var/log", "tmp", "Volumes", "Applications", "home/Applications", "symbols", "staging",
        ] {
            try FileManager.default.createDirectory(
                at: folder.url.appendingPathComponent(name), withIntermediateDirectories: true)
        }
        return JunkScanner.Locations(
            home: folder.url.appendingPathComponent("home"), library: folder.url.appendingPathComponent("Library"),
            varLog: folder.url.appendingPathComponent("var/log"), temporary: folder.url.appendingPathComponent("tmp"),
            volumes: folder.url.appendingPathComponent("Volumes"),
            applications: [
                folder.url.appendingPathComponent("Applications"),
                folder.url.appendingPathComponent("home/Applications"),
            ],
            symbolCache: folder.url.appendingPathComponent("symbols"),
            staging: folder.url.appendingPathComponent("staging"))
    }

    /// `url`'s path inside `folder`, whether the walk went through `/var` or through `/private/var`, which it links to.
    private static func relative(_ url: URL, in folder: TemporaryFolder) -> String {
        let bases = [folder.url.path, "/private" + folder.url.path]
        let base = bases.first { url.path.hasPrefix($0 + "/") }
        return base.map { String(url.path.dropFirst($0.count + 1)) } ?? url.path
    }

    /// Each item as one line: its category, path, size, count, title and whether it is ticked at first.
    private static func describe(_ item: JunkItem, in folder: TemporaryFolder) -> String {
        [
            "\(item.category)", relative(item.url, in: folder), String(item.sizeBytes), String(item.itemCount),
            item.customTitle ?? "-", String(item.isSafeToAutoSelect),
        ].joined(separator: "|")
    }

    /// Writes `text` at `path`.
    private static func text(_ folder: TemporaryFolder, _ path: String, _ text: String) throws {
        try Data(text.utf8).write(to: try folder.file(path, bytes: 0))
    }

    /// A Mach-O universal file whose slices are `slices`, each that many bytes, one after the other after a 4 KiB header,
    /// in the header's 32-bit form or, when `wide`, its 64-bit form.
    static func universal(_ slices: [(cpu: Int32, bytes: Int)], wide: Bool = false) -> Data {
        var data = Data()
        func append32(_ value: UInt32) { withUnsafeBytes(of: value.bigEndian) { data.append(contentsOf: $0) } }
        func append64(_ value: UInt64) { withUnsafeBytes(of: value.bigEndian) { data.append(contentsOf: $0) } }
        append32(wide ? 0xCAFE_BABF : 0xCAFE_BABE)
        append32(UInt32(slices.count))
        var offset = 4_096
        for slice in slices {
            append32(UInt32(bitPattern: slice.cpu))
            append32(0)
            if wide {
                append64(UInt64(offset))
                append64(UInt64(slice.bytes))
                append32(12)
                append32(0)
            } else {
                append32(UInt32(offset))
                append32(UInt32(slice.bytes))
                append32(12)
            }
            offset += slice.bytes
        }
        data.append(Data(count: 4_096 - data.count))
        for slice in slices {
            data.append(Data(count: slice.bytes))
        }
        return data
    }

    /// An app at `path` whose Info.plist names `id`, with `files` in its Contents folder.
    static func app(_ folder: TemporaryFolder, _ path: String, id: String, files: [String: Data] = [:]) throws {
        try plist(folder, path + "/Contents/Info.plist", ["CFBundleIdentifier": id, "CFBundlePackageType": "APPL"])
        for (name, data) in files {
            try data.write(to: try folder.file(path + "/Contents/" + name, bytes: 0))
        }
    }

    /// Writes a property list at `path`.
    private static func plist(_ folder: TemporaryFolder, _ path: String, _ values: [String: Any]) throws {
        let url = try folder.file(path, bytes: 0)
        try PropertyListSerialization.data(fromPropertyList: values, format: .xml, options: 0).write(to: url)
    }

    /// With every folder empty, a scan finds nothing and reports its progress as it starts and after each of its eight
    /// steps, Universal Binaries after the AI tools (spec 30-012, R4.d).
    @Test func emptyFoldersGiveNothing() async throws {
        let folder = try TemporaryFolder()
        let progress = ProgressLog()

        let result = await JunkScanner(
            locations: try Self.locations(in: folder), trashMover: .refusing
        )
        .scanAllJunk { progress.add($0) }

        #expect(result.items.isEmpty)
        #expect(progress.values == [0.06, 0.22, 0.34, 0.48, 0.64, 0.72, 0.80, 0.88, 1.0])
    }

    /// Every step's finds, largest first; items of one size keep the order the steps found them in. Excluded caches
    /// and logs are left to the AI step, Claude's container keeps its logs but not its caches, a container's caches
    /// under 256 KiB and its logs under 16 KiB are left out, an AI tool's folder of exactly 4 KiB is kept, and the
    /// build folders, temporary files, launch items, preferences and Trashes give what their rules allow.
    @Test func aScanFindsWhatEachStepAllows() async throws {
        let folder = try TemporaryFolder()
        let locations = try Self.locations(in: folder)
        for (path, bytes) in [
            ("home/Library/Caches/A/data", 200_000), ("home/Library/Caches/B/data", 100_000),
            ("home/Library/Caches/small/data", 1_000), ("home/Library/Caches/com.apple.dt.Xcode/data", 70_000),
            ("home/Library/Caches/com.anthropic.claudefordesktop/data", 50_000),
            ("home/Library/Containers/com.x/Data/Library/Caches/c", 300_000),
            ("home/Library/Containers/com.x/Data/Library/Logs/l", 20_000),
            ("home/Library/Containers/com.small/Data/Library/Caches/c", 100_000),
            ("home/Library/Containers/com.small/Data/Library/Logs/l", 8_000),
            ("home/Library/Containers/com.anthropic.claudefordesktop/Data/Library/Caches/c", 300_000),
            ("home/Library/Containers/com.anthropic.claudefordesktop/Data/Library/Logs/l", 30_000),
            ("home/Library/Logs/Claude/x", 10_000), ("home/Library/Logs/App/x", 100_000),
            ("home/.claude/debug/x", 10_000), ("home/.ollama/models/m", 30_000), ("home/.codex/log/x", 100),
            ("home/Library/Developer/Xcode/DerivedData/Proj/x", 200_000), ("home/.Trash/old.zip", 50_000),
            ("Library/Caches/SysCache/d", 80_000), ("Library/Logs/SysLog/x", 20_000),
            ("var/log/install.log", 20_000), ("var/log/netbird/x", 20_000), ("tmp/claude-501/x", 20_000),
            ("tmp/codex-abc/x", 40_000), ("tmp/other/x", 20_000), ("Volumes/Disk/.Trashes/\(getuid())/f", 20_000),
        ] {
            try folder.file(path, bytes: bytes)
        }
        try Self.plist(folder, "home/Library/LaunchAgents/broken.plist", ["Program": "/nonexistent/clarify-test-tool"])
        try Self.plist(folder, "Library/LaunchAgents/ok.plist", ["Program": "/bin/ls"])
        try Self.text(folder, "Library/LaunchDaemons/garbage.plist", "{ broken")
        try Self.text(folder, "home/Library/Preferences/corrupt.plist", "{ broken")
        try Self.plist(folder, "home/Library/Preferences/fine.plist", ["key": "value"])

        let result = await JunkScanner(locations: locations, trashMover: .refusing)
            .scanAllJunk { _ in }

        #expect(
            result.items.map { Self.describe($0, in: folder) } == [
                "userCache|home/Library/Containers/com.x/Data/Library/Caches|303104|1|com.x|true",
                "userCache|home/Library/Caches/A|200704|1|-|true",
                "xcodeDerivedData|home/Library/Developer/Xcode/DerivedData/Proj|200704|1|-|false",
                "userCache|home/Library/Caches/B|102400|1|-|true",
                "userLogs|home/Library/Logs/App|102400|1|-|true",
                "systemCache|Library/Caches/SysCache|81920|1|-|true",
                "xcodeDerivedData|home/Library/Caches/com.apple.dt.Xcode|73728|1|Xcode Caches|false",
                "aiFiles|home/Library/Caches/com.anthropic.claudefordesktop|53248|1|Claude Desktop Cache|false",
                "trashFolders|home/.Trash/old.zip|53248|1|-|false",
                "aiFiles|tmp/codex-abc|40960|1|Codex Temporary Files (codex-abc)|false",
                "userLogs|home/Library/Containers/com.anthropic.claudefordesktop/Data/Library/Logs|32768|1|"
                    + "com.anthropic.claudefordesktop|true",
                "aiFiles|home/.ollama/models|32768|1|Ollama Local Models|false",
                "userLogs|home/Library/Containers/com.x/Data/Library/Logs|20480|1|com.x|true",
                "systemLogs|Library/Logs/SysLog|20480|1|-|true",
                "systemLogs|var/log/install.log|20480|1|-|true",
                "aiFiles|tmp/claude-501|20480|1|Claude Code Temporary Files (claude-501)|false",
                "trashFolders|Volumes/Disk/.Trashes/\(getuid())/f|20480|1|-|false",
                "aiFiles|home/.claude/debug|12288|1|Claude Code Debug Logs|false",
                "aiFiles|home/Library/Logs/Claude|12288|1|Claude Desktop Logs|false",
                "aiFiles|home/.codex/log|4096|1|Codex Logs|false",
                "brokenPreferences|home/Library/LaunchAgents/broken.plist|4096|1|-|true",
                "brokenPreferences|Library/LaunchDaemons/garbage.plist|4096|1|-|true",
                "brokenPreferences|home/Library/Preferences/corrupt.plist|4096|1|-|true",
            ])
    }

    /// A folder is measured over all its files, with no cap: a container's logs holding 20,001 files, one more than the
    /// old cap, count every one, and the one file with bytes counts wherever the walk meets it (spec 30-012, R1.a).
    @Test func aFolderIsMeasuredOverAllItsFiles() async throws {
        let folder = try TemporaryFolder()
        let locations = try Self.locations(in: folder)
        let logs = try folder.file("home/Library/Containers/com.x/Data/Library/Logs/big.log", bytes: 20_000)
            .deletingLastPathComponent()
        for index in 0..<20_000 {
            FileManager.default.createFile(atPath: logs.appendingPathComponent("\(index).log").path, contents: nil)
        }

        let result = await JunkScanner(locations: locations, trashMover: .refusing).scanAllJunk { _ in }

        #expect(
            result.items.map { Self.describe($0, in: folder) } == [
                "userLogs|home/Library/Containers/com.x/Data/Library/Logs|20480|20001|com.x|true"
            ])
    }

    /// No measurement of the junk scan has a file cap: no call in `JunkScanner.swift` gives `maxFiles` a number,
    /// so the AI tools' temporary folders, the caches and the logs are walked to their last file (spec 30-012, R1.b).
    @Test func noMeasurementHasAFileCap() throws {
        let scanner = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/ClarifyData/Scanners/JunkScanner.swift")
        let code = try String(contentsOf: scanner, encoding: .utf8)

        #expect(code.contains("public actor JunkScanner"))
        #expect(try code.firstMatch(of: Regex("maxFiles: [0-9]")) == nil)
    }

    /// The scan measures the code apps in `/Applications` and `~/Applications` carry for other processors than this Mac's:
    /// an app's universal files count the bytes of their other slices, in either header form, while a thin file, a
    /// universal file with no slice for this Mac and a Java class file, which starts like one, count nothing. Apple's
    /// apps, Clarify, a link to an app, an app with none of that code, one with less than 64 KiB of it and one holding a
    /// setuid file, which a copy would lose, give no row, and no row is ticked (spec 30-012, R4.a–c).
    @Test func aScanMeasuresTheCodeAppsCarryForOtherProcessors() async throws {
        let folder = try TemporaryFolder()
        let locations = try Self.locations(in: folder)
        let arm64: Int32 = 0x0100_000C
        let x86_64: Int32 = 0x0100_0007
        let i386: Int32 = 7
        try Self.app(
            folder, "Applications/Tool.app", id: "com.example.tool",
            files: [
                "MacOS/Tool": Self.universal([(arm64, 100_000), (x86_64, 300_000)]),
                "Frameworks/Lib.dylib": Self.universal([(x86_64, 20_000), (arm64, 10_000)], wide: true),
                "Frameworks/Thin.dylib": Data([0xCF, 0xFA, 0xED, 0xFE]) + Data(count: 50_000),
                "Resources/Old.bundle": Self.universal([(x86_64, 50_000), (i386, 50_000)]),
                "Resources/Klass.class": Data([0xCA, 0xFE, 0xBA, 0xBE, 0x00, 0x00, 0x00, 0x34]) + Data(count: 70_000),
            ])
        try Self.app(
            folder, "home/Applications/Home.app", id: "com.example.home",
            files: ["MacOS/Home": Self.universal([(arm64, 10_000), (x86_64, 70_000)])])
        let universal = Self.universal([(arm64, 10_000), (x86_64, 200_000)])
        try Self.app(folder, "Applications/Pages.app", id: "com.apple.iWork.Pages", files: ["MacOS/Pages": universal])
        try Self.app(folder, "Applications/Clarify.app", id: "com.lucasvu-labs.clarify", files: ["MacOS/C": universal])
        try Self.app(folder, "Applications/Plain.app", id: "com.example.plain", files: ["MacOS/P": Data(count: 90_000)])
        try Self.app(
            folder, "Applications/Small.app", id: "com.example.small",
            files: ["MacOS/Small": Self.universal([(arm64, 1_000), (x86_64, 60_000)])])
        try FileManager.default.createSymbolicLink(
            at: folder.url.appendingPathComponent("Applications/Link.app"),
            withDestinationURL: folder.url.appendingPathComponent("Applications/Tool.app"))
        try Self.app(
            folder, "Applications/Setuid.app", id: "com.example.setuid",
            files: ["MacOS/Setuid": universal, "MacOS/helper": Data(count: 1_000)])
        try FileManager.default.setAttributes(
            [.posixPermissions: 0o4755],
            ofItemAtPath: folder.url.appendingPathComponent("Applications/Setuid.app/Contents/MacOS/helper").path)

        let result = await JunkScanner(locations: locations, trashMover: .refusing).scanAllJunk { _ in }

        #expect(
            result.items.map { Self.describe($0, in: folder) } == [
                "universalBinaries|Applications/Tool.app|320000|2|Tool.app|false",
                "universalBinaries|home/Applications/Home.app|70000|1|Home.app|false",
            ])
    }

    /// An app installed for all users, which Clarify never cuts, is not listed; and a folder of apps that links to
    /// another one lists each app once (spec 30-012, R4.c).
    @Test func aScanListsOnlyTheUsersAppsAndEachOnce() async throws {
        let folder = try TemporaryFolder()
        let base = try Self.locations(in: folder)
        let universal = Self.universal([(0x0100_000C, 10_000), (0x0100_0007, 100_000)])
        try Self.app(folder, "Applications/Tool.app", id: "com.example.tool", files: ["MacOS/Tool": universal])
        try Self.app(folder, "Applications/Shared.app", id: "com.example.shared", files: ["MacOS/Shared": universal])
        let linked = folder.url.appendingPathComponent("linked")
        try FileManager.default.createSymbolicLink(
            at: linked, withDestinationURL: folder.url.appendingPathComponent("Applications"))
        let locations = JunkScanner.Locations(
            home: base.home, library: base.library, varLog: base.varLog, temporary: base.temporary,
            volumes: base.volumes, applications: [base.applications[0], linked], symbolCache: base.symbolCache,
            staging: base.staging)
        let me = AdministratorShell.Owner(user: getuid(), group: getgid())
        let thinner = AppThinner(
            processor: 0x0100_000C, openApps: { [] }, makeCopy: { _, _ in nil }, canCut: { _ in true },
            isValidlySigned: { _ in false },
            owner: { $0.lastPathComponent == "Shared.app" ? AdministratorShell.Owner(user: 0, group: 0) : me },
            swap: { _, _ in }, discard: { _ in })

        let result = await JunkScanner(locations: locations, trashMover: .refusing, thinner: thinner)
            .scanAllJunk { _ in }

        #expect(
            result.items.map { Self.describe($0, in: folder) } == [
                "universalBinaries|Applications/Tool.app|100000|1|Tool.app|false"
            ])
    }

    /// A thinner that cuts no app, reads an app's owner through `owner`, this Mac's by default, and answers through
    /// `probe` whether this Mac's copy step cuts.
    private static func thinner(
        owner: @escaping @Sendable (URL) -> AdministratorShell.Owner? = { AppThinner.ownerOf($0) },
        probe: @escaping @Sendable (UniversalBinaries.Processor) async -> Bool?
    ) -> AppThinner {
        AppThinner(
            processor: UniversalBinaries.arm64, openApps: { [] }, makeCopy: { _, _ in nil }, canCut: probe,
            isValidlySigned: { _ in false }, owner: owner, swap: { _, _ in }, discard: { _ in })
    }

    /// The scan lists the apps' code for other processors only where this Mac's copy step cuts: a probe that answers no
    /// lists no Universal Binaries row and still lists the rest, one that answers yes lists the app, and one that could
    /// not ask lists it as before (SPEC-CLARIFY-2026-12-01-008, R1.a, R1.b, R3.a).
    @Test func extraBinariesAreListedOnlyWhereThisMacsCopyStepCuts() async throws {
        let folder = try TemporaryFolder()
        let locations = try Self.locations(in: folder)
        try Self.app(
            folder, "Applications/Tool.app", id: "com.example.tool",
            files: ["MacOS/Tool": Self.universal([(0x0100_000C, 10_000), (0x0100_0007, 100_000)])])
        try folder.file("home/Library/Caches/B/data", bytes: 100_000)
        var found: [[String]] = []

        for answer: Bool? in [false, true, nil] {
            let scanner = JunkScanner(
                locations: locations, trashMover: .refusing, thinner: Self.thinner(probe: { _ in answer }))
            found.append(await scanner.scanAllJunk { _ in }.items.map { Self.describe($0, in: folder) })
        }

        let cache = "userCache|home/Library/Caches/B|102400|1|-|true"
        let tool = "universalBinaries|Applications/Tool.app|100000|1|Tool.app|false"
        #expect(found == [[cache], [cache, tool], [cache, tool]])
    }

    /// The scan asks the probe once, after it read the apps, for two apps to list, and not at all when no app carries
    /// enough code for another processor (SPEC-CLARIFY-2026-12-01-008, R2.a, R2.b).
    @Test func theScanAsksTheProbeOnceAndOnlyForAnAppToList() async throws {
        let folder = try TemporaryFolder()
        let locations = try Self.locations(in: folder)
        try Self.app(folder, "Applications/Plain.app", id: "com.example.plain", files: ["MacOS/P": Data(count: 90_000)])
        try Self.app(
            folder, "Applications/Small.app", id: "com.example.small",
            files: ["MacOS/Small": Self.universal([(0x0100_000C, 1_000), (0x0100_0007, 60_000)])])
        let askedWithNone = Counter()
        let withNone = await JunkScanner(
            locations: locations, trashMover: .refusing,
            thinner: Self.thinner(probe: { _ in
                _ = askedWithNone.next()
                return true
            })
        ).scanAllJunk { _ in }
        try Self.app(
            folder, "Applications/Tool.app", id: "com.example.tool",
            files: ["MacOS/Tool": Self.universal([(0x0100_000C, 10_000), (0x0100_0007, 100_000)])])
        try Self.app(
            folder, "home/Applications/Home.app", id: "com.example.home",
            files: ["MacOS/Home": Self.universal([(0x0100_000C, 10_000), (0x0100_0007, 70_000)])])
        let askedWithTwo = Counter()

        let withTwo = await JunkScanner(
            locations: locations, trashMover: .refusing,
            thinner: Self.thinner(probe: { _ in
                _ = askedWithTwo.next()
                return true
            })
        ).scanAllJunk { _ in }

        #expect(askedWithNone.count == 0)
        #expect(withNone.items.isEmpty)
        #expect(askedWithTwo.count == 1)
        #expect(
            withTwo.items.map { Self.describe($0, in: folder) } == [
                "universalBinaries|Applications/Tool.app|100000|1|Tool.app|false",
                "universalBinaries|home/Applications/Home.app|70000|1|Home.app|false",
            ])
    }

    /// A scan stopped after it measured one app, while it reads the next, asks no probe and lists no Universal Binaries
    /// row, though it measured one (SPEC-CLARIFY-2026-12-01-008, R2.c).
    @Test func aScanStoppedWhileItReadsTheAppsAsksNoProbe() async throws {
        let folder = try TemporaryFolder()
        let locations = try Self.locations(in: folder)
        let universal = Self.universal([(0x0100_000C, 10_000), (0x0100_0007, 100_000)])
        try Self.app(folder, "Applications/A.app", id: "com.example.a", files: ["MacOS/A": universal])
        try Self.app(folder, "Applications/B.app", id: "com.example.b", files: ["MacOS/B": universal])
        let owners = Counter()
        let asked = Counter()
        let thinner = Self.thinner(
            owner: { app in
                // The scan is stopped as it reads the second app.
                if owners.next() == 2 { _ = withUnsafeCurrentTask { $0?.cancel() } }
                return AppThinner.ownerOf(app)
            },
            probe: { _ in
                _ = asked.next()
                return true
            })

        let result = await Task {
            await JunkScanner(locations: locations, trashMover: .refusing, thinner: thinner).scanAllJunk { _ in }
        }.value

        #expect(owners.count == 2)
        #expect(asked.count == 0)
        #expect(result.items.isEmpty)
    }

    /// The scan lists coresymbolicationd's cache with the system caches, ticked, at the bytes and entries the daemon
    /// gives; no answer, or one under 64 KiB, lists nothing (spec 30-012, R6.a–b).
    @Test func aScanListsTheSymbolCacheAsItsDaemonCountsIt() async throws {
        let folder = try TemporaryFolder()
        let locations = try Self.locations(in: folder)
        let answers: [SymbolCacheProbe.Size?] = [
            SymbolCacheProbe.Size(bytes: 9_037_185_024, count: 6_611), nil,
            SymbolCacheProbe.Size(bytes: 60_000, count: 3),
        ]
        var found: [[String]] = []

        for answer in answers {
            let scanner = JunkScanner(locations: locations, trashMover: .refusing, symbolCache: { answer })
            found.append(await scanner.scanAllJunk { _ in }.items.map { Self.describe($0, in: folder) })
        }

        #expect(
            found == [
                ["systemCache|symbols|9037185024|6611|com.apple.coresymbolicationd|true"],
                [], [],
            ])
    }

    /// Incomplete downloads are the Downloads folder's own entries ending in .crdownload, .download or .part, hidden
    /// ones too, untouched for more than a day, at their own size: a folder, as Safari's .download is, counts the
    /// bytes of its files (spec 018, R2.a). Links and files in subfolders are left out.
    @Test func incompleteDownloadsFollowTheirRules() async throws {
        let folder = try TemporaryFolder()
        let locations = try Self.locations(in: folder)
        let old = try folder.file("home/Downloads/x.crdownload", bytes: 30_000)
        try folder.file("home/Downloads/page.download/part", bytes: 10_000)
        try folder.file("home/Downloads/y.part", bytes: 30_000)
        let hidden = try folder.file("home/Downloads/.z.part", bytes: 20_000)
        try FileManager.default.createSymbolicLink(
            at: folder.url.appendingPathComponent("home/Downloads/link.part"), withDestinationURL: old)
        try folder.file("home/Downloads/nested/w.part", bytes: 30_000)
        let twoDaysAgo = Date().addingTimeInterval(-2 * 86_400)
        for path in ["x.crdownload", "page.download", ".z.part", "nested/w.part", "nested"] {
            try FileManager.default.setAttributes(
                [.modificationDate: twoDaysAgo],
                ofItemAtPath: folder.url.appendingPathComponent("home/Downloads/" + path).path)
        }
        #expect(FileManager.default.fileExists(atPath: hidden.path))

        let result = await JunkScanner(locations: locations, trashMover: .refusing)
            .scanAllJunk { _ in }

        #expect(
            result.items.map { Self.describe($0, in: folder) } == [
                "brokenDownloads|home/Downloads/x.crdownload|30000|1|-|true",
                "brokenDownloads|home/Downloads/.z.part|20000|1|-|true",
                "brokenDownloads|home/Downloads/page.download|10000|1|-|true",
            ])
    }

    /// Why a cleanup leaves what it cannot move: an item already in the Trash, which Clarify never empties, an item in
    /// /Applications, a system path, a link and a missing file are each refused with their reason, none counts, and
    /// the link stays.
    @Test func cleanupSaysWhyItLeavesWhatItCannotMove() async throws {
        let folder = try TemporaryFolder()
        let scanner = JunkScanner(
            locations: try Self.locations(in: folder), trashMover: .refusing)
        let home = FileManager.default.homeDirectoryForCurrentUser
        let target = try folder.file("target.bin", bytes: 1_000)
        let link = folder.url.appendingPathComponent("link.bin")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target)
        let inTrash = JunkItem(
            url: home.appendingPathComponent(".Trash/clarify-nonexistent-\(UUID().uuidString)"), sizeBytes: 5_000,
            category: .trashFolders, isSafeToAutoSelect: true)
        let others = [
            URL(fileURLWithPath: "/Applications/Nonexistent-\(UUID().uuidString).app"),
            URL(fileURLWithPath: "/System/Library/x"), link,
            folder.url.appendingPathComponent("missing-\(UUID().uuidString)"),
        ].map { JunkItem(url: $0, sizeBytes: 7_000, category: .userCache, isSafeToAutoSelect: true) }

        #expect(await scanner.cleanItems([inTrash]).map(\.status) == [.refused(.inTrash)])
        #expect(
            await scanner.cleanItems(others).map(\.status) == [
                .refused(.inApplications), .refused(.protectedLocation), .refused(.link), .refused(.gone),
            ])
        #expect(FileManager.default.fileExists(atPath: target.path))
        #expect((try? FileManager.default.destinationOfSymbolicLink(atPath: link.path)) == target.path)
    }

    /// The app's scanner reads this Mac's folders as it did, and the URLs built from them are those it wrote out.
    @Test func theScannerReadsTodaysFolders() async {
        let scanner = JunkScanner()
        let locations = await scanner.locations
        #expect(locations.home == FileManager.default.homeDirectoryForCurrentUser)
        #expect(locations.library == URL(fileURLWithPath: "/Library"))
        #expect(locations.varLog == URL(fileURLWithPath: "/private/var/log"))
        #expect(locations.temporary == URL(fileURLWithPath: "/private/tmp"))
        #expect(locations.volumes == URL(fileURLWithPath: "/Volumes"))
        #expect(
            locations.applications == [
                URL(fileURLWithPath: "/Applications"), locations.home.appendingPathComponent("Applications"),
            ])
        #expect(locations.symbolCache == URL(fileURLWithPath: "/System/Library/Caches/com.apple.coresymbolicationd"))
        #expect(locations.staging == URL(fileURLWithPath: "/private/var/tmp"))
        for name in ["Caches", "Logs", "LaunchAgents", "LaunchDaemons"] {
            #expect(locations.library.appendingPathComponent(name) == URL(fileURLWithPath: "/Library/" + name))
        }
    }

    /// A scan cancelled at its first progress report walks no further: it finds nothing and reports nothing more, where
    /// the same folders give a cache, a log and the Trash (spec 014, R1.a).
    @Test func aScanCancelledAtItsFirstReportFindsNothing() async throws {
        let folder = try TemporaryFolder()
        let locations = try Self.locations(in: folder)
        for (path, bytes) in [
            ("home/Library/Caches/A/data", 200_000), ("home/Library/Logs/App/x", 100_000),
            ("home/.Trash/old.zip", 50_000),
        ] {
            try folder.file(path, bytes: bytes)
        }
        let scanner = JunkScanner(locations: locations, trashMover: .refusing)
        let progress = ProgressLog()

        let found = await scanner.scanAllJunk { _ in }
        let cancelled = await Task {
            await scanner.scanAllJunk { value in
                progress.add(value)
                withUnsafeCurrentTask { $0?.cancel() }
            }
        }.value

        #expect(found.items.count == 3)
        #expect(cancelled.items.isEmpty)
        #expect(progress.values == [0.06])
    }

    /// Only the symbol cache's probe sends an XPC message, and only to coresymbolicationd: no other code of ClarifyData
    /// asks a system daemon (spec 30-012, R6.c; spec 018, R1.a).
    @Test func onlyTheSymbolCacheProbeSendsXPC() throws {
        let sources = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/ClarifyData")
        let files = FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil)
        var read = 0
        var senders: [String] = []
        while let url = files?.nextObject() as? URL {
            guard url.pathExtension == "swift" else { continue }
            read += 1
            if try String(contentsOf: url, encoding: .utf8).contains("xpc_connection_send_message") {
                senders.append(url.lastPathComponent)
            }
        }

        let probe = try String(
            contentsOf: sources.appendingPathComponent("Scanners/SymbolCacheProbe.swift"), encoding: .utf8)
        let services = probe.components(separatedBy: "xpc_connection_create_mach_service(").dropFirst()
            .map { String($0.prefix { $0 != "," }) }

        #expect(read > 20)
        #expect(senders == ["SymbolCacheProbe.swift"])
        #expect(services == ["\"com.apple.coresymbolicationd\""])
    }

    /// Only `PrivilegedHelperClient` makes an `NSXPCConnection`, and only to Clarify's own helper by its mach service
    /// name: no other code of the package, the app or the helper opens an XPC connection (GV22).
    @Test func onlyTheHelperClientMakesAnXPCConnection() throws {
        let kit = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let app = kit.deletingLastPathComponent()
        var read = 0
        var makers: [String] = []
        for root in [
            kit.appendingPathComponent("Sources"), app.appendingPathComponent("Clarify"),
            app.appendingPathComponent("ClarifyHelper"),
        ] {
            let files = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil)
            while let url = files?.nextObject() as? URL {
                guard url.pathExtension == "swift" else { continue }
                read += 1
                if try String(contentsOf: url, encoding: .utf8).contains("NSXPCConnection(") {
                    makers.append(url.lastPathComponent)
                }
            }
        }

        let client = try String(
            contentsOf: kit.appendingPathComponent("Sources/ClarifyData/Maintenance/PrivilegedHelperClient.swift"),
            encoding: .utf8)
        let services = client.components(separatedBy: "NSXPCConnection(").dropFirst()
            .map { $0.drop { $0.isWhitespace }.prefix { $0 != "," && $0 != ")" } }
        let protocolFile = try String(
            contentsOf: kit.appendingPathComponent("Sources/ClarifyHelperInterface/ClarifyHelperProtocol.swift"),
            encoding: .utf8)

        #expect(read > 50)
        #expect(makers == ["PrivilegedHelperClient.swift"])
        #expect(!services.isEmpty)
        #expect(services.allSatisfy { $0 == "machServiceName: ClarifyHelperService.machServiceName" })
        #expect(protocolFile.contains("public static let machServiceName = \"com.lucasvu-labs.clarify.helper\""))
    }

    /// ClarifyData runs no other app's code and takes nothing from another app's private data: no file loads a library
    /// or looks up a symbol, swaps a method, names another vendor's keychain group or reads another app's update
    /// cache, but
    /// `RecentItemsLists.swift`, which looks up the Recent Items functions in Apple's CoreServices and loads nothing
    /// outside `/System/Library/Frameworks/` (ADR-CLARIFY-2026-10-29-005, spec 020, R2).
    @Test func clarifyDataRunsNoOtherAppsCode() throws {
        let lookups = ["dlopen(", "dlsym("]
        let banned =
            lookups + [
                "method_exchangeImplementations", "class_replaceMethod", "method_setImplementation",
                "imp_implementationWithBlock", "loadAndReturnError", "CFBundleLoadExecutable", "S8EX82NJP6",
                "fsCachedData",
            ]
        let sources = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/ClarifyData")
        let files = FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil)
        var read = 0
        var offenders: [String] = []
        while let url = files?.nextObject() as? URL {
            guard url.pathExtension == "swift" else { continue }
            read += 1
            let name = url.lastPathComponent
            let text = try String(contentsOf: url, encoding: .utf8)
            var found = banned.filter { text.contains($0) }
            if name == "RecentItemsLists.swift" {
                found.removeAll { lookups.contains($0) }
                let loads = text.components(separatedBy: "dlopen(").dropFirst()
                let outside = loads.contains { load in
                    !load.hasPrefix("\"/System/Library/Frameworks/") || load.prefix { $0 != ")" }.contains("..")
                }
                if outside {
                    found.append("dlopen outside /System/Library/Frameworks/")
                }
            }
            if !found.isEmpty {
                offenders.append("\(name): \(found.joined(separator: ", "))")
            }
        }

        #expect(read > 20)
        #expect(offenders.isEmpty, "\(offenders.sorted())")
    }

    /// No reason Clarify gives claims a notarization: Clarify checks code signatures only (`SecStaticCodeCheckValidity`),
    /// never whether Apple notarized a program (ADR-CLARIFY-2026-10-29-004).
    @Test func noReasonClaimsANotarization() throws {
        let sources = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/ClarifyData")
        let files = FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil)
        var read = 0
        var offenders: [String] = []
        while let url = files?.nextObject() as? URL {
            guard url.pathExtension == "swift" else { continue }
            read += 1
            if try String(contentsOf: url, encoding: .utf8).localizedCaseInsensitiveContains("notarized") {
                offenders.append(url.lastPathComponent)
            }
        }

        #expect(read > 20)
        #expect(offenders.isEmpty, "\(offenders.sorted())")
    }

    /// Every junk category is one the junk scan fills, named where `JunkScanner` makes an item of it
    /// (`category: .<case>`): none waits for a scan Clarify does not have, as Mail Attachments did. A mention anywhere
    /// else, a comment or a switch, does not count (spec 30-008, R2.a; review note P3-1).
    @Test func everyJunkCategoryIsOneAScanFills() throws {
        let scanner = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/ClarifyData/Scanners/JunkScanner.swift")
        let code = try String(contentsOf: scanner, encoding: .utf8)

        var unfilled: [String] = []
        for category in JunkItem.Category.allCases {
            let name = String(describing: category)
            if try code.firstMatch(of: Regex("category: \\.\(name)\\b")) == nil {
                unfilled.append(name)
            }
        }

        #expect(code.contains("public actor JunkScanner"))
        #expect(unfilled.isEmpty, "\(unfilled)")
    }
}
