import Darwin
import Foundation
import Testing

@testable import ClarifyData

/// The administrator's script and its steps, run here by `/bin/sh` as the user on temporary folders, never as root and
/// never through osascript; and the thinner's own copy and check, run on a copy of a system program (spec 30-012, D4,
/// D6).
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

    /// The live thinner's copy of a program built for both processors keeps this Mac's code only, and its signature
    /// still holds; a file with no signature fails the check (spec 30-012, D4).
    @Test func aThinCopyOfASignedProgramKeepsItsSignature() async throws {
        let program = URL(fileURLWithPath: "/usr/bin/true")
        let processor = AppThinner.live.processor
        try #require(UniversalBinaries.otherProcessorBytes(in: program, keeping: processor) > 0)
        let folder = try TemporaryFolder()
        let app = folder.url.appendingPathComponent("Tool.app")
        let binary = "Contents/MacOS/true"
        try FileManager.default.createDirectory(
            at: app.appendingPathComponent(binary).deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: program, to: app.appendingPathComponent(binary))
        let unsigned = try folder.file("unsigned", bytes: 1_000)

        let copy = try #require(await AppThinner.live.makeCopy(app, processor))
        defer { AppThinner.live.discard(copy) }

        #expect(UniversalBinaries.otherProcessorBytes(in: app.appendingPathComponent(binary), keeping: processor) > 0)
        #expect(UniversalBinaries.measure(app: copy, keeping: processor)?.bytes == 0)
        #expect(AppThinner.live.isValidlySigned(copy.appendingPathComponent(binary)))
        #expect(!AppThinner.live.isValidlySigned(unsigned))
    }
}
