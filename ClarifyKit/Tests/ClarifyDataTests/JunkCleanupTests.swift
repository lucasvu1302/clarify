import ClarifyDomain
import Darwin
import Foundation
import Testing

@testable import ClarifyData

/// What `JunkScanner.cleanItems` does with the rows only it changes in place: an app's code for other processors,
/// which it cuts out of a checked copy of an app of the user, and coresymbolicationd's cache, which only root may move.
/// Each step runs through a fake that records it: no test copies an app, asks for a password, runs a command as root or
/// reaches the owner's Trash (spec 30-012, R5, R7).
@Suite("Junk cleanup in place")
struct JunkCleanupTests {
    /// A thinner whose answers the test sets and whose calls it records.
    private final class FakeThinner: @unchecked Sendable {
        private let lock = NSLock()
        private var recorded: [String] = []
        /// What each check for open apps answers, in turn; none open once these run out.
        var opens: [Set<String>] = []
        var copies = true
        var validCopy = true
        var owners: [String: AdministratorShell.Owner] = [:]
        var swapError: Error?

        var calls: [String] { lock.withLock { recorded } }

        private func record(_ call: String) {
            lock.withLock { recorded.append(call) }
        }

        private func nextOpen() -> Set<String> {
            lock.withLock { opens.isEmpty ? [] : opens.removeFirst() }
        }

        /// The thinner, making its copies in `folder`.
        func thinner(copiesIn folder: URL) -> AppThinner {
            AppThinner(
                processor: 0x0100_000C,
                openApps: { self.nextOpen() },
                makeCopy: { app, _ in
                    self.record("copy \(app.lastPathComponent)")
                    return self.copies ? folder.appendingPathComponent("copies/\(app.lastPathComponent)") : nil
                },
                canCut: { _ in true },
                isValidlySigned: { copy in
                    self.record("check \(copy.lastPathComponent)")
                    return self.validCopy
                },
                owner: { app in self.owners[app.lastPathComponent] ?? JunkCleanupTests.me },
                swap: { app, _ in
                    self.record("swap \(app.lastPathComponent)")
                    if let error = self.swapError { throw error }
                },
                discard: { copy in self.record("discard \(copy.lastPathComponent)") })
        }
    }

    /// An administrator's shell that records each script and answers with `output`: what the script printed, or nil
    /// when the password was not given.
    private final class FakeAdministrator: @unchecked Sendable {
        private let lock = NSLock()
        private var recorded: [String] = []
        var output: String?

        var scripts: [String] { lock.withLock { recorded } }

        var shell: AdministratorShell {
            AdministratorShell { script, _ in
                self.lock.withLock { self.recorded.append(script) }
                return self.output
            }
        }
    }

    /// A Trash that records what it is given and moves nothing.
    private final class TrashRecord: @unchecked Sendable {
        private let lock = NSLock()
        private var recorded: [String] = []

        var paths: [String] { lock.withLock { recorded } }

        var mover: TrashMover {
            TrashMover { url in self.lock.withLock { self.recorded.append(url.path) } }
        }
    }

    static let me = AdministratorShell.Owner(user: getuid(), group: getgid())

    private static func row(_ url: URL, bytes: Int64, _ category: JunkItem.Category = .universalBinaries) -> JunkItem {
        JunkItem(url: url, sizeBytes: bytes, category: category, isSafeToAutoSelect: category != .universalBinaries)
    }

    /// A scanner over `folder` that thins through `thinner`, runs root's steps through `administrator` and trashes
    /// through `trash`, with the app `Tool.app` in its Applications folder.
    private static func scanner(
        _ folder: TemporaryFolder, _ thinner: FakeThinner, _ administrator: FakeAdministrator,
        trash: TrashRecord = TrashRecord()
    ) throws -> (JunkScanner, URL) {
        let locations = try JunkScannerTests.locations(in: folder)
        try JunkScannerTests.app(folder, "Applications/Tool.app", id: "com.example.tool")
        let scanner = JunkScanner(
            locations: locations, trashMover: trash.mover, thinner: thinner.thinner(copiesIn: folder.url),
            administrator: administrator.shell)
        return (scanner, folder.url.appendingPathComponent("Applications/Tool.app"))
    }

    /// An app of the user is cut in place: its copy is made and checked, then swapped in, the app going to the Trash,
    /// and the row reports the bytes measured; no password is asked (R5.a).
    @Test func anAppOfThisUserIsSwappedForItsCheckedCopy() async throws {
        let folder = try TemporaryFolder()
        let thinner = FakeThinner()
        let administrator = FakeAdministrator()
        let (scanner, tool) = try Self.scanner(folder, thinner, administrator)

        let statuses = await scanner.cleanItems([Self.row(tool, bytes: 300_000)]).map(\.status)

        #expect(statuses == [.moved(bytes: 300_000)])
        #expect(thinner.calls == ["copy Tool.app", "check Tool.app", "swap Tool.app"])
        #expect(administrator.scripts.isEmpty)
    }

    /// A copy whose signature does not hold is thrown away and the app stays as it was (R5.b). A copy that cannot be
    /// made, a swap macOS does not allow, a swap that fails and one that leaves the app in the Trash each say so, with
    /// the copy thrown away (R5.e, R5.g).
    @Test func anAppStaysWithItsReasonWhenItsCutFails() async throws {
        let folder = try TemporaryFolder()
        let thinner = FakeThinner()
        let administrator = FakeAdministrator()
        let (scanner, tool) = try Self.scanner(folder, thinner, administrator)
        let row = Self.row(tool, bytes: 300_000)
        var statuses: [RemovalOutcome.Status] = []

        thinner.validCopy = false
        statuses += await scanner.cleanItems([row]).map(\.status)
        thinner.validCopy = true
        thinner.copies = false
        statuses += await scanner.cleanItems([row]).map(\.status)
        thinner.copies = true
        for error: Error in [
            CocoaError(.fileWriteNoPermission), CocoaError(.fileWriteUnknown), AppThinner.SwapError.leftInTrash,
        ] {
            thinner.swapError = error
            statuses += await scanner.cleanItems([row]).map(\.status)
        }

        #expect(
            statuses == [
                .refused(.signatureWouldBreak), .failed(.cutFailed), .failed(.cutNotAllowed), .failed(.cutFailed),
                .failed(.leftInTrash),
            ])
        #expect(thinner.calls.filter { $0.hasPrefix("discard") }.count == 4)
        #expect(thinner.calls.filter { $0.hasPrefix("swap") }.count == 3)
        #expect(administrator.scripts.isEmpty)
    }

    /// An app that is open, or holds an open app such as a helper, is not copied; one opened while its copy was made is
    /// not swapped, and its copy is thrown away (R5.c, R5.g).
    @Test func anOpenAppStays() async throws {
        let folder = try TemporaryFolder()
        let thinner = FakeThinner()
        let (scanner, tool) = try Self.scanner(folder, thinner, FakeAdministrator())
        let path = tool.resolvingSymlinksInPath().path
        let row = Self.row(tool, bytes: 300_000)
        var statuses: [RemovalOutcome.Status] = []

        thinner.opens = [[path]]
        statuses += await scanner.cleanItems([row]).map(\.status)
        thinner.opens = [[path + "/Contents/Helpers/Tool Helper.app"]]
        statuses += await scanner.cleanItems([row]).map(\.status)
        let notCopied = thinner.calls
        thinner.opens = [[], [path]]
        statuses += await scanner.cleanItems([row]).map(\.status)

        #expect(statuses == [.refused(.appRunning), .refused(.appRunning), .refused(.appRunning)])
        #expect(notCopied.isEmpty)
        #expect(thinner.calls == ["copy Tool.app", "check Tool.app", "discard Tool.app"])
    }

    /// An app that belongs to another user or to the system is never cut: nothing is copied and no password is asked
    /// (R5.d).
    @Test func anAppInstalledForAllUsersIsNeverCut() async throws {
        let folder = try TemporaryFolder()
        let thinner = FakeThinner()
        let administrator = FakeAdministrator()
        let (scanner, tool) = try Self.scanner(folder, thinner, administrator)
        thinner.owners["Tool.app"] = AdministratorShell.Owner(user: 0, group: 0)

        let statuses = await scanner.cleanItems([Self.row(tool, bytes: 300_000)]).map(\.status)

        #expect(statuses == [.refused(.installedForAllUsers)])
        #expect(thinner.calls.isEmpty)
        #expect(administrator.scripts.isEmpty)
    }

    /// A Universal Binaries row is cut only for an app right inside a folder of apps, and every other row under
    /// `/Applications/` is still refused (R5.f).
    @Test func onlyAnAppInAFolderOfAppsIsCut() async throws {
        let folder = try TemporaryFolder()
        let thinner = FakeThinner()
        let (scanner, _) = try Self.scanner(folder, thinner, FakeAdministrator())
        try JunkScannerTests.app(folder, "Applications/Suite/Deep.app", id: "com.example.deep")
        try JunkScannerTests.app(folder, "Elsewhere/Tool.app", id: "com.example.elsewhere")

        let statuses = await scanner.cleanItems([
            Self.row(folder.url.appendingPathComponent("Applications/Suite/Deep.app"), bytes: 1_000),
            Self.row(folder.url.appendingPathComponent("Elsewhere/Tool.app"), bytes: 1_000),
            Self.row(
                URL(fileURLWithPath: "/Applications/Nonexistent-\(UUID().uuidString).app"), bytes: 1_000, .userCache),
        ])
        .map(\.status)

        #expect(statuses == [.refused(.protectedLocation), .refused(.protectedLocation), .refused(.inApplications)])
        #expect(thinner.calls.isEmpty)
    }

    /// The symbol cache goes through one administrator's script: root moves the cache into a folder `mktemp` makes in
    /// the staging folder, gives it to the user and restarts the daemon, and says where it put it; this process then
    /// puts that folder in the Trash. Without the password nothing moves; a step that failed part way still trashes
    /// what it moved; a folder outside the staging folder is never trashed (R7.a, R7.b, R7.d).
    @Test func theSymbolCacheGoesToTheTrashThroughAFolderRootMade() async throws {
        let folder = try TemporaryFolder()
        let administrator = FakeAdministrator()
        let trash = TrashRecord()
        let (scanner, _) = try Self.scanner(folder, FakeThinner(), administrator, trash: trash)
        let cache = folder.url.appendingPathComponent("symbols")
        let staged = folder.url.appendingPathComponent("staging/clarify-symbols.AbC123/com.apple.coresymbolicationd 1")
        let row = Self.row(cache, bytes: 9_037_185_024, .systemCache)
        var statuses: [RemovalOutcome.Status] = []

        for output in [
            "say 0 \(staged.path)\rok 0\r", nil, "say 0 \(staged.path)\nfail 0\n", "say 0 /private/etc/x\nok 0\n",
        ] {
            administrator.output = output
            statuses += await scanner.cleanItems([row]).map(\.status)
        }

        #expect(
            statuses == [
                .moved(bytes: 9_037_185_024), .refused(.administratorDeclined), .failed(.other), .failed(.other),
            ]
        )
        #expect(trash.paths == [staged.path, staged.path])
        let script = try #require(administrator.scripts.first)
        #expect(administrator.scripts.count == 4)
        #expect(script.contains("c=\(AdministratorShell.quoted(cache.path))"))
        #expect(
            script.contains(
                "/usr/bin/mktemp -d \(AdministratorShell.quoted(cache.deletingLastPathComponent().appendingPathComponent("staging/clarify-symbols.XXXXXX").path))"
            ))
        #expect(script.contains("/usr/sbin/chown -R \(Self.me.user):\(Self.me.group) \"$s\""))
        #expect(script.contains("/usr/bin/killall coresymbolicationd"))
        #expect(!script.contains(".Trash"))
    }

    /// A Clean with the symbol cache and an app of the user runs one administrator's script, for the cache alone, and
    /// cuts the app as the user (R7.d).
    @Test func oneCleanAsksForThePasswordOnce() async throws {
        let folder = try TemporaryFolder()
        let thinner = FakeThinner()
        let administrator = FakeAdministrator()
        let (scanner, tool) = try Self.scanner(folder, thinner, administrator)
        let staged = folder.url.appendingPathComponent("staging/clarify-symbols.AbC123/com.apple.coresymbolicationd 1")
        administrator.output = "say 0 \(staged.path)\nok 0\n"

        let statuses = await scanner.cleanItems([
            Self.row(folder.url.appendingPathComponent("symbols"), bytes: 9_037_185_024, .systemCache),
            Self.row(tool, bytes: 300_000),
        ])
        .map(\.status)

        #expect(statuses == [.moved(bytes: 9_037_185_024), .moved(bytes: 300_000)])
        #expect(administrator.scripts.count == 1)
        #expect(administrator.scripts.first?.components(separatedBy: "; then echo \"ok ").count == 2)
        #expect(thinner.calls == ["copy Tool.app", "check Tool.app", "swap Tool.app"])
    }
}
