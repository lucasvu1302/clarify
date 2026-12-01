import Darwin
import Foundation
import Testing

@testable import ClarifyData

/// The administrator's script and its steps, run here by `/bin/sh` as the user on temporary folders, never as root and
/// never through osascript; and the thinner's own copy and check, run on a program made of a system program's slices
/// and on stand-ins for ditto (spec 30-012, D4, D6).
@Suite("AdministratorShell")
struct AdministratorShellTests {
    private static let me = AdministratorShell.Owner(user: getuid(), group: getgid())

    /// A shell that runs its scripts with `/bin/sh` as the user and returns what they printed.
    private static let userShell = AdministratorShell { script, _ in
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", script]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return nil }
        let output = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return String(decoding: output, as: UTF8.self)
    }

    private static func text(at url: URL) -> String? {
        try? String(contentsOf: url, encoding: .utf8)
    }

    /// Each step runs in a subshell of its own, with `n` set to its number, and is done only when the script says so: a
    /// failing step or one that exits stops none after it, a step's `say` lines are its own, and a script that never
    /// ran ran no step.
    @Test func eachStepSaysWhatHappenedToIt() async {
        let steps = ["true", "false", "exit 3", "echo \"say $n hello\"; echo \"say $n world\""]

        let ran = await Self.userShell.run(steps, prompt: "")
        let declined = await AdministratorShell.unavailable.run(steps, prompt: "")

        #expect(ran.map(\.result) == [.done, .failed, .failed, .done])
        #expect(ran.map(\.said) == [[], [], [], ["hello", "world"]])
        #expect(declined.map(\.result) == [.notRun, .notRun, .notRun, .notRun])
        #expect(await Self.userShell.run([], prompt: "") == [])
    }

    /// A quoted path reaches the command as it was written, its spaces, quotes and dollar signs included.
    @Test func aQuotedPathReachesTheCommandAsWritten() async throws {
        let folder = try TemporaryFolder()
        let name = "it's a \"test\" $HOME `id`"
        let path = folder.url.appendingPathComponent(name).path

        let results = await Self.userShell.run(["/usr/bin/touch \(AdministratorShell.quoted(path))"], prompt: "")

        #expect(results.map(\.result) == [.done])
        #expect(FileManager.default.fileExists(atPath: path))
    }

    /// The symbol cache's step moves every entry of the cache, hidden ones too, into a named folder inside a new folder
    /// `mktemp` makes in the staging folder, says where, and runs the restart; with no staging folder, nothing moves.
    @Test func theSymbolCacheStepMovesEveryEntryIntoAFolderOfItsOwn() async throws {
        let folder = try TemporaryFolder()
        let cache = folder.url.appendingPathComponent("cache")
        try folder.file("cache/a", bytes: 10)
        try folder.file("cache/.b", bytes: 10)
        try folder.file("cache/c/d", bytes: 10)
        let restarted = folder.url.appendingPathComponent("restarted")
        let staging = folder.url.appendingPathComponent("staging")
        try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
        let restart = "/usr/bin/touch \(AdministratorShell.quoted(restarted.path))"
        func step(_ staging: URL) -> String {
            AdministratorShell.symbolCacheStep(
                cache: cache, staging: staging, name: "com.apple.coresymbolicationd 1", owner: Self.me, restart: restart
            )
        }

        let failed = await Self.userShell.run([step(folder.url.appendingPathComponent("missing"))], prompt: "")
        let keptEntries = try FileManager.default.contentsOfDirectory(atPath: cache.path).sorted()
        let done = try #require(await Self.userShell.run([step(staging)], prompt: "").first)
        let moved = URL(fileURLWithPath: try #require(done.said.first))

        #expect(failed.map(\.result) == [.failed])
        #expect(failed.map(\.said) == [[]])
        #expect(keptEntries == [".b", "a", "c"])
        #expect(done.result == .done)
        #expect(moved.lastPathComponent == "com.apple.coresymbolicationd 1")
        #expect(moved.deletingLastPathComponent().lastPathComponent.hasPrefix("clarify-symbols."))
        #expect(
            moved.deletingLastPathComponent().deletingLastPathComponent().path == staging.resolvingSymlinksInPath().path
                || moved.deletingLastPathComponent().deletingLastPathComponent().path == staging.path)
        #expect(try FileManager.default.contentsOfDirectory(atPath: cache.path).isEmpty)
        #expect(try FileManager.default.contentsOfDirectory(atPath: moved.path).sorted() == [".b", "a", "c"])
        #expect(FileManager.default.fileExists(atPath: moved.appendingPathComponent("c/d").path))
        #expect(FileManager.default.fileExists(atPath: restarted.path))
    }

    /// The live swap puts the copy in the app's place and the app in the Trash; when the copy cannot take its place,
    /// the app goes back and the error is thrown; when the app cannot go back either, it says the app is in the Trash;
    /// and when the Trash refuses the app, nothing changes.
    @Test func theSwapPutsTheAppBackWhenTheCopyCannotTakeItsPlace() throws {
        let folder = try TemporaryFolder()
        let app = folder.url.appendingPathComponent("Applications/Tool.app")
        let copy = folder.url.appendingPathComponent("copies/Tool.app")
        let trashFolder = folder.url.appendingPathComponent("Trash")
        try FileManager.default.createDirectory(at: trashFolder, withIntermediateDirectories: true)
        func write(_ text: String, _ url: URL) throws {
            try Data(text.utf8).write(
                to: try folder.file(String(url.path.dropFirst(folder.url.path.count + 1)), bytes: 0))
        }
        func text(_ url: URL) -> String? { try? String(contentsOf: url, encoding: .utf8) }
        var trashed: [URL] = []
        let trash: (URL) throws -> URL? = { url in
            let place = trashFolder.appendingPathComponent("\(trashed.count) " + url.lastPathComponent)
            try FileManager.default.moveItem(at: url, to: place)
            trashed.append(place)
            return place
        }

        try write("old", app.appendingPathComponent("x"))
        #expect(throws: CocoaError.self) { try AppThinner.swap(app, with: copy, trash: trash) }
        let keptAfterNoCopy = text(app.appendingPathComponent("x"))

        try write("new", copy.appendingPathComponent("x"))
        try AppThinner.swap(app, with: copy, trash: trash)
        let swapped = text(app.appendingPathComponent("x"))
        let inTrash = trashed.last.flatMap { text($0.appendingPathComponent("x")) }

        #expect(throws: CocoaError.self) {
            try AppThinner.swap(app, with: copy, trash: { _ in throw CocoaError(.fileWriteNoPermission) })
        }
        let keptAfterRefusal = text(app.appendingPathComponent("x"))

        #expect(throws: AppThinner.SwapError.leftInTrash) {
            try AppThinner.swap(
                app, with: copy,
                trash: { url in
                    let place = try trash(url)
                    try Data("blocker".utf8).write(to: url)
                    return place
                })
        }

        #expect(keptAfterNoCopy == "old")
        #expect(swapped == "new")
        #expect(inTrash == "old")
        #expect(!FileManager.default.fileExists(atPath: copy.deletingLastPathComponent().path))
        #expect(keptAfterRefusal == "new")
    }

    /// A slice of a universal program: the processor and subtype its header names, the alignment it asks for, and its
    /// bytes.
    private struct Slice {
        let cpu: Int32
        let subtype: Int32
        let align: UInt32
        let bytes: Data
    }

    /// The slices of the universal program at `url`, as its 32-bit header lists them; none when it is not universal.
    private static func slices(of url: URL) throws -> [Slice] {
        let data = try Data(contentsOf: url)
        func word(_ offset: Int) -> UInt32 {
            data.dropFirst(offset).prefix(4).reduce(0) { $0 << 8 | UInt32($1) }
        }
        guard data.count >= 8, word(0) == 0xCAFE_BABE else { return [] }
        return (0..<Int(word(4))).map { index in
            let entry = 8 + index * 20
            let start = Int(word(entry + 8))
            return Slice(
                cpu: Int32(bitPattern: word(entry)), subtype: Int32(bitPattern: word(entry + 4)),
                align: word(entry + 16), bytes: data.subdata(in: start..<start + Int(word(entry + 12))))
        }
    }

    /// A universal program of `slices`, in their order, each where its alignment asks after a 32-bit header.
    private static func universal(_ slices: [Slice]) -> Data {
        func word(_ value: UInt32) -> Data { withUnsafeBytes(of: value.bigEndian) { Data($0) } }
        var header = word(0xCAFE_BABE) + word(UInt32(slices.count))
        var body = Data()
        var end = 8 + 20 * slices.count
        for slice in slices {
            let alignment = 1 << Int(slice.align)
            let start = (end + alignment - 1) / alignment * alignment
            header += word(UInt32(bitPattern: slice.cpu)) + word(UInt32(bitPattern: slice.subtype))
            header += word(UInt32(start)) + word(UInt32(slice.bytes.count)) + word(slice.align)
            body += Data(count: start - end) + slice.bytes
            end = start + slice.bytes.count
        }
        return header + body
    }

    /// How the program at `url` is built, for a failure's message: each slice's processor, subtype and size.
    private static func describe(_ url: URL) -> String {
        let found = (try? slices(of: url)) ?? []
        let parts = found.map { "cpu \($0.cpu) subtype \($0.subtype & 0x00FF_FFFF): \($0.bytes.count) bytes" }
        return parts.isEmpty ? "not universal" : parts.joined(separator: ", ")
    }

    /// The live thinner's copy of a program built for both processors keeps this Mac's code only, and its signature
    /// still holds; a file with no signature fails the check (spec 30-012, D4). The program joins `/usr/bin/true`'s
    /// slice for the other processor and its slice for this Mac, as a vendor builds an app. `/usr/bin/true` itself also
    /// carries an arm64e.x1 slice on macOS 27.2.1, and the ditto of GitHub's macOS 27.0.1 runner kept its x86_64 slice
    /// (SPEC-CLARIFY-2026-12-01-006, R7).
    @Test func aThinCopyOfASignedProgramKeepsItsSignature() async throws {
        let processor = AppThinner.live.processor
        let other = processor == UniversalBinaries.arm64 ? UniversalBinaries.x86_64 : UniversalBinaries.arm64
        // The subtypes every ditto knows: arm64's all, v8 and arm64e, and x86_64's all and Haswell.
        let known: [UniversalBinaries.Processor: Set<Int32>] = [
            UniversalBinaries.arm64: [0, 1, 2], UniversalBinaries.x86_64: [3, 8],
        ]
        let system = try Self.slices(of: URL(fileURLWithPath: "/usr/bin/true"))
        let two = try [other, processor].map { cpu in
            try #require(system.first { $0.cpu == cpu && known[cpu]?.contains($0.subtype & 0x00FF_FFFF) == true })
        }
        let folder = try TemporaryFolder()
        let app = folder.url.appendingPathComponent("Tool.app")
        let program = app.appendingPathComponent("Contents/MacOS/true")
        try FileManager.default.createDirectory(
            at: program.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Self.universal(two).write(to: program)
        let unsigned = try folder.file("unsigned", bytes: 1_000)
        try #require(UniversalBinaries.otherProcessorBytes(in: program, keeping: processor) > 0)
        try #require(AppThinner.live.isValidlySigned(program), "\(Self.describe(program))")

        let made = await AppThinner.live.makeCopy(app, processor)
        let copy = try #require(made, "no copy of \(Self.describe(program))")
        defer { AppThinner.live.discard(copy) }

        let kept = copy.appendingPathComponent("Contents/MacOS/true")
        #expect(UniversalBinaries.otherProcessorBytes(in: program, keeping: processor) > 0)
        #expect(UniversalBinaries.measure(app: copy, keeping: processor)?.bytes == 0, "\(Self.describe(kept))")
        #expect(AppThinner.live.isValidlySigned(kept))
        #expect(!AppThinner.live.isValidlySigned(unsigned))
    }

    /// An app whose one program is built for both processors, as a vendor builds it.
    private static func universalApp(in folder: TemporaryFolder) throws -> URL {
        let slices = [(cpu: UniversalBinaries.arm64, bytes: 10_000), (cpu: UniversalBinaries.x86_64, bytes: 50_000)]
        try JunkScannerTests.app(
            folder, "Tool.app", id: "com.example.tool", files: ["MacOS/Tool": JunkScannerTests.universal(slices)])
        return folder.url.appendingPathComponent("Tool.app")
    }

    /// A copier that leaves the other processor's code in its copy, as the ditto of GitHub's macOS 27.0.1 runner did
    /// with `/usr/bin/true`, gives no copy, and the folder made for it goes: that copy would free nothing
    /// (SPEC-CLARIFY-2026-12-01-006, R6).
    @Test func aCopyThatKeepsTheOtherProcessorsCodeIsNotKept() async throws {
        let folder = try TemporaryFolder()
        let app = try Self.universalApp(in: folder)
        var made: URL?

        let kept = await AppThinner.thinnedCopy(of: app, keeping: UniversalBinaries.arm64) { app, copy, _ in
            made = copy
            try? FileManager.default.copyItem(at: app, to: copy)
            return true
        }

        #expect(kept == nil)
        let copy = try #require(made)
        #expect(!FileManager.default.fileExists(atPath: copy.deletingLastPathComponent().path))
        #expect(UniversalBinaries.measure(app: app, keeping: UniversalBinaries.arm64)?.bytes == 50_000)
    }

    /// A copy measured in a clean that was stopped is not kept: the measure stops at the stop, so finding nothing
    /// proves nothing.
    @Test func aCopyMeasuredAfterAStopIsNotKept() async throws {
        let folder = try TemporaryFolder()
        let app = try Self.universalApp(in: folder)

        let kept = await Task {
            await AppThinner.thinnedCopy(of: app, keeping: UniversalBinaries.arm64) { app, copy, _ in
                try? FileManager.default.copyItem(at: app, to: copy)
                // The clean is stopped as its copy is made.
                _ = withUnsafeCurrentTask { $0?.cancel() }
                return true
            }
        }.value

        #expect(kept == nil)
        #expect(UniversalBinaries.measure(app: app, keeping: UniversalBinaries.arm64)?.bytes == 50_000)
    }

    /// A copy that keeps this Mac's code alone is kept.
    @Test func aCopyWithThisMacsCodeAloneIsKept() async throws {
        let folder = try TemporaryFolder()
        let app = try Self.universalApp(in: folder)

        let kept = await AppThinner.thinnedCopy(of: app, keeping: UniversalBinaries.arm64) { app, copy, _ in
            try? FileManager.default.copyItem(at: app, to: copy)
            try? Data(count: 10_000).write(to: copy.appendingPathComponent("Contents/MacOS/Tool"))
            return true
        }
        let copy = try #require(kept)
        defer { AppThinner.live.discard(copy) }

        #expect(FileManager.default.fileExists(atPath: copy.appendingPathComponent("Contents/MacOS/Tool").path))
        #expect(UniversalBinaries.measure(app: copy, keeping: UniversalBinaries.arm64)?.bytes == 0)
    }

    /// A copy holding a file with its setuid bit, which a copy made as the user cannot keep as it is, is not kept.
    @Test func aCopyWithASetuidFileIsNotKept() async throws {
        let folder = try TemporaryFolder()
        try JunkScannerTests.app(folder, "Tool.app", id: "com.example.tool", files: ["MacOS/Tool": Data(count: 1_000)])
        let app = folder.url.appendingPathComponent("Tool.app")

        let kept = await AppThinner.thinnedCopy(of: app, keeping: UniversalBinaries.arm64) { app, copy, _ in
            try? FileManager.default.copyItem(at: app, to: copy)
            try? FileManager.default.setAttributes(
                [.posixPermissions: 0o4755], ofItemAtPath: copy.appendingPathComponent("Contents/MacOS/Tool").path)
            return true
        }

        #expect(kept == nil)
    }
}
