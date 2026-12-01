import ClarifyDomain
import Foundation
import Testing

@testable import ClarifyData

/// Compact Mail Index and the login item query through recording commands, on Mail folders made up in a temporary folder:
/// no test runs sqlite3 or osascript, or reads Mail's real data.
@Suite("MaintenanceService")
struct MaintenanceServiceTests {
    /// Records each command and answers with the status set for its first argument, 0 for the others; with
    /// `holding`, a command waits until `finish()`.
    private final class Commands: @unchecked Sendable {
        private let lock = NSLock()
        private var started: [String] = []
        private var waiting: CheckedContinuation<Void, Never>?
        private let statuses: [String: Int32]
        private let holding: Bool

        init(statuses: [String: Int32] = [:], holding: Bool = false) {
            self.statuses = statuses
            self.holding = holding
        }

        var commands: [String] { lock.withLock { started } }
        var isHolding: Bool { lock.withLock { waiting != nil } }

        func run(_ executable: URL, _ arguments: [String]) async -> Int32? {
            lock.withLock { started.append(([executable.path] + arguments).joined(separator: " ")) }
            if holding {
                await withCheckedContinuation { continuation in
                    lock.withLock { waiting = continuation }
                }
            }
            return statuses[arguments.first ?? ""] ?? 0
        }

        func finish() {
            let next = lock.withLock {
                defer { waiting = nil }
                return waiting
            }
            next?.resume()
        }
    }

    /// Makes `V10` and `V9` Mail folders, each with its Envelope Index, and a folder Compact Mail Index leaves alone; the
    /// paths come back as the folder listing names them, through `/private/var` rather than `/var`.
    private static func mail(in folder: TemporaryFolder) throws -> (v10: String, v9: String) {
        let v10 = try folder.file("Mail/V10/MailData/Envelope Index", bytes: 10)
        let v9 = try folder.file("Mail/V9/MailData/Envelope Index", bytes: 10)
        try folder.file("Mail/Bundles/MailData/Envelope Index", bytes: 10)
        return (try #require(RemovalGuard.realPath(of: v10.path)), try #require(RemovalGuard.realPath(of: v9.path)))
    }

    private static func service(_ folder: TemporaryFolder, commands: Commands) -> MaintenanceService {
        MaintenanceService(
            trashMover: .refusing, mailRoot: folder.url.appendingPathComponent("Mail"),
            run: { await commands.run($0, $1) }, output: { _, _ in nil })
    }

    /// Compact Mail Index vacuums each Mail database, then reports the one whose vacuum failed.
    @Test func compactMailIndexVacuumsEveryDatabaseThenReportsAFailure() async throws {
        let folder = try TemporaryFolder()
        let (v10, v9) = try Self.mail(in: folder)
        let commands = Commands(statuses: [v10: 1])

        await #expect(throws: MaintenanceCommandFailure(command: "/usr/bin/sqlite3", status: 1)) {
            try await Self.service(folder, commands: commands).vacuumMailEnvelope()
        }
        #expect(commands.commands == ["/usr/bin/sqlite3 \(v10) VACUUM;", "/usr/bin/sqlite3 \(v9) VACUUM;"])
    }

    /// While a vacuum runs, the service answers its other calls: the command holds no thread of the actor.
    @Test func aVacuumDoesNotHoldTheService() async throws {
        let folder = try TemporaryFolder()
        _ = try Self.mail(in: folder)
        let commands = Commands(holding: true)
        let service = Self.service(folder, commands: commands)

        let vacuum = Task {
            try await service.vacuumMailEnvelope()
        }
        for _ in 0..<200 where !commands.isHolding {
            try await Task.sleep(for: .milliseconds(5))
        }
        let removed = await service.removeStartupItems([])
        commands.finish()
        for _ in 0..<200 where !commands.isHolding {
            try await Task.sleep(for: .milliseconds(5))
        }
        commands.finish()
        try await vacuum.value

        #expect(removed.isEmpty)
        #expect(commands.commands.count == 2)
    }

    /// Compact Mail Index with `mailRoot` and `mailIsOpen`, recording its commands in `commands`.
    private static func service(mailRoot: URL, commands: Commands, mailIsOpen: Bool = false) -> MaintenanceService {
        MaintenanceService(
            trashMover: .refusing, mailRoot: mailRoot, run: { await commands.run($0, $1) }, output: { _, _ in nil },
            mailIsOpen: { mailIsOpen })
    }

    /// Runs Compact Mail Index on `service` and returns what it threw, or nil when it finished.
    private static func compactMailIndex(_ service: MaintenanceService) async -> (any Error)? {
        do {
            try await service.vacuumMailEnvelope()
            return nil
        } catch {
            return error
        }
    }

    /// A Run says why Compact Mail Index did not finish: Mail open, as the vacuum said, and a vacuum that failed as a
    /// failed command (spec 30-014, R2).
    @Test func aRunSaysWhyCompactMailIndexDidNotFinish() async throws {
        let folder = try TemporaryFolder()
        let (v10, _) = try Self.mail(in: folder)
        let mail = folder.url.appendingPathComponent("Mail")
        let helper = PrivilegedCommandRunner(administrator: .unavailable)

        let open = await Self.service(mailRoot: mail, commands: Commands(), mailIsOpen: true)
            .executeTasks([.vacuumMailDatabase], helperClient: helper)
        let failed = await Self.service(mailRoot: mail, commands: Commands(statuses: [v10: 1]))
            .executeTasks([.vacuumMailDatabase], helperClient: helper)

        #expect(open == [.vacuumMailDatabase: .mailOpen])
        #expect(failed == [.vacuumMailDatabase: .commandFailed])
    }

    /// While Mail runs, Compact Mail Index leaves Mail's index alone: no sqlite3 starts, and the task did not finish
    /// because Mail was open (spec 30-014, R2.a).
    @Test func compactMailIndexLeavesTheIndexAloneWhileMailRuns() async throws {
        let folder = try TemporaryFolder()
        _ = try Self.mail(in: folder)
        let commands = Commands()

        let thrown = await Self.compactMailIndex(
            Self.service(mailRoot: folder.url.appendingPathComponent("Mail"), commands: commands, mailIsOpen: true))

        #expect(thrown as? MaintenanceTaskFailure == .mailOpen, "\(String(describing: thrown))")
        #expect(commands.commands.isEmpty, "\(commands.commands)")
    }

    /// With no Mail folder, or a Mail folder with no message index, nothing is compacted and the task did not finish
    /// (spec 30-014, R2.b, R2.d).
    @Test func compactMailIndexWithNoIndexDoesNotFinish() async throws {
        let folder = try TemporaryFolder()
        try folder.file("Mail/V10/MailData/Envelope Index-wal", bytes: 10)
        try folder.file("Mail/Bundles/MailData/Envelope Index", bytes: 10)
        let commands = Commands()

        let noFolder = await Self.compactMailIndex(
            Self.service(mailRoot: folder.url.appendingPathComponent("NoMail"), commands: commands))
        let noIndex = await Self.compactMailIndex(
            Self.service(mailRoot: folder.url.appendingPathComponent("Mail"), commands: commands))

        #expect(noFolder as? MaintenanceTaskFailure == .noMailIndex, "\(String(describing: noFolder))")
        #expect(noIndex as? MaintenanceTaskFailure == .noMailIndex, "\(String(describing: noIndex))")
        #expect(commands.commands.isEmpty, "\(commands.commands)")
    }

    /// A Mail folder Clarify may not read, as without Full Disk Access, leaves the task not finished, and says so
    /// (spec 30-014, R2.c).
    @Test func compactMailIndexInAFolderClarifyCannotReadDoesNotFinish() async throws {
        let folder = try TemporaryFolder()
        _ = try Self.mail(in: folder)
        let mail = folder.url.appendingPathComponent("Mail")
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: mail.path)
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: mail.path)
            withExtendedLifetime(folder) {}
        }
        let commands = Commands()

        let thrown = await Self.compactMailIndex(Self.service(mailRoot: mail, commands: commands))

        #expect(thrown as? MaintenanceTaskFailure == .mailUnreadable, "\(String(describing: thrown))")
        #expect(commands.commands.isEmpty, "\(commands.commands)")
    }

    /// A Mail data folder Clarify may not search reads as unreadable, never as a folder with no index: its index may be
    /// there (spec 30-014, R2.c; review note 2).
    @Test func compactMailIndexInADataFolderClarifyCannotSearchDoesNotFinish() async throws {
        let folder = try TemporaryFolder()
        _ = try Self.mail(in: folder)
        let mailData = folder.url.appendingPathComponent("Mail/V10/MailData")
        try FileManager.default.removeItem(at: folder.url.appendingPathComponent("Mail/V9"))
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: mailData.path)
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: mailData.path)
            withExtendedLifetime(folder) {}
        }
        let commands = Commands()

        let thrown = await Self.compactMailIndex(
            Self.service(mailRoot: folder.url.appendingPathComponent("Mail"), commands: commands))

        #expect(thrown as? MaintenanceTaskFailure == .mailUnreadable, "\(String(describing: thrown))")
        #expect(commands.commands.isEmpty, "\(commands.commands)")
    }

    /// The tasks alone, which Checkup asks for, start no command: no osascript asks System Events for the login
    /// items, which could raise the Automation prompt (spec 30-007, R3.b).
    @Test func theTasksAloneAskForNoLoginItem() async throws {
        let folder = try TemporaryFolder()
        let asked = Commands()
        let service = MaintenanceService(
            trashMover: .refusing, mailRoot: folder.url, run: { await asked.run($0, $1) },
            output: { executable, arguments in
                _ = await asked.run(executable, arguments)
                return nil
            })

        let summary = await service.evaluateMaintenanceTasks { _ in }

        #expect(summary.availableTasks == MaintenanceTaskType.allCases)
        #expect(summary.tasks.map(\.kind) == MaintenanceTaskType.allCases)
        #expect(summary.startupItems.isEmpty)
        #expect(asked.commands.isEmpty, "\(asked.commands)")
    }

    /// The login items are osascript's output, read whole, the paths that do not exist left out; the command is the
    /// one Performance always ran.
    @Test func loginItemsAreReadFromOsascriptsOutput() async throws {
        let folder = try TemporaryFolder()
        let first = try folder.file("A.app/Contents/Info.plist", bytes: 10).deletingLastPathComponent()
            .deletingLastPathComponent()
        let second = try folder.file("B.app/Contents/Info.plist", bytes: 10).deletingLastPathComponent()
            .deletingLastPathComponent()
        let asked = Commands()
        let output = "\(first.path), \(second.path), /nonexistent-clarify/C.app\n"
        let service = MaintenanceService(
            trashMover: .refusing, mailRoot: folder.url, run: { _, _ in nil },
            output: { executable, arguments in
                _ = await asked.run(executable, arguments)
                return (0, Data(output.utf8))
            })

        let paths = await service.loginItemPaths()

        #expect(paths == [first.path, second.path])
        #expect(
            asked.commands == [
                "/usr/bin/osascript -e tell application \"System Events\" to get the path of every login item"
            ])
    }
}
