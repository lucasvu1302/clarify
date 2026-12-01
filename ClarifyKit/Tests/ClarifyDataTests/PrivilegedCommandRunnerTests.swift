import ClarifyDomain
import Foundation
import Testing

@testable import ClarifyData

/// The commands of Upkeep's tasks that only an administrator may run, in the administrator's script: recorded, or
/// run by `/bin/sh` as the user with harmless commands in their place, never as root and never through osascript. No
/// test runs dscacheutil, killall, mdutil, sqlite3 or osascript (spec 30-014, R1).
@Suite("PrivilegedCommandRunner")
struct PrivilegedCommandRunnerTests {
    /// Records each script and prompt the administrator's shell is handed, and answers with `output`, or with nil, as
    /// when the password was not given.
    private final class RecordingShell: @unchecked Sendable {
        private let lock = NSLock()
        private var handed: [(script: String, prompt: String)] = []
        private let output: String?

        init(output: String?) {
            self.output = output
        }

        var scripts: [String] { lock.withLock { handed.map(\.script) } }
        var prompts: [String] { lock.withLock { handed.map(\.prompt) } }

        var shell: AdministratorShell {
            AdministratorShell { script, prompt in
                self.lock.withLock { self.handed.append((script, prompt)) }
                return self.output
            }
        }
    }

    /// Records each command it is asked to run and answers 0.
    private final class StatusRunner: @unchecked Sendable {
        private let lock = NSLock()
        private var started: [String] = []

        var commands: [String] { lock.withLock { started } }

        func run(_ executable: URL, _ arguments: [String]) -> Int32? {
            lock.withLock { started.append(([executable.path] + arguments).joined(separator: " ")) }
            return 0
        }
    }

    /// Records which tasks were handed to the administrator, and runs none.
    private final class RecordingHelper: PrivilegedCommandRunning, @unchecked Sendable {
        private let lock = NSLock()
        private var asked: [[MaintenanceTaskType]] = []

        var calls: [[MaintenanceTaskType]] { lock.withLock { asked } }

        func runAsAdministrator(_ tasks: [MaintenanceTaskType]) async -> [MaintenanceTaskType: MaintenanceTaskFailure] {
            lock.withLock { asked.append(tasks) }
            return [:]
        }
    }

    /// Runs `script` with `/bin/sh` as the user and returns its exit status and what it printed.
    private static func sh(_ script: String) throws -> (status: Int32, output: String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", script]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        try process.run()
        let output = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (process.terminationStatus, String(decoding: output, as: UTF8.self))
    }

    /// A service whose Mail folder, made up in `folder`, holds one index, and whose sqlite3 goes to `runner`.
    private static func service(_ folder: TemporaryFolder, runner: StatusRunner) throws -> MaintenanceService {
        try folder.file("Mail/V10/MailData/Envelope Index", bytes: 10)
        return MaintenanceService(
            trashMover: TrashMover { _ in }, mailRoot: folder.url.appendingPathComponent("Mail"),
            run: { runner.run($0, $1) }, output: { _, _ in nil })
    }

    /// Flush DNS Cache and Reindex Spotlight run as the administrator in one script, after one prompt: Flush DNS Cache
    /// runs dscacheutil, then killall's HUP to mDNSResponder, and Reindex Spotlight erases, with mdutil, the index of the
    /// startup disk's Data volume, where macOS keeps it, never `/`'s, which leaves that index untouched. Nothing runs mdimport (R1.a;
    /// spec 31-001, R1).
    @Test func bothTasksRunAsTheAdministratorInOneScript() async {
        let recorder = RecordingShell(output: "ok 0\nok 1\n")
        let runner = PrivilegedCommandRunner(administrator: recorder.shell)

        let failures = await runner.runAsAdministrator([.flushDNS, .rebuildSpotlight])
        let script = recorder.scripts.joined()

        #expect(failures.isEmpty, "\(failures)")
        #expect(recorder.scripts.count == 1)
        #expect(recorder.prompts == ["Clarify needs an administrator's password to run these maintenance tasks."])
        #expect(script.contains("'/usr/bin/dscacheutil' '-flushcache' >/dev/null 2>&1 || s=1"), "\(script)")
        #expect(script.contains("'/usr/bin/killall' '-HUP' 'mDNSResponder' >/dev/null 2>&1 || s=1"), "\(script)")
        #expect(script.contains("'/usr/bin/mdutil' '-E' '/System/Volumes/Data' >/dev/null 2>&1 || s=1"), "\(script)")
        #expect(!script.contains("'/usr/bin/mdutil' '-E' '/' "), "\(script)")
        #expect(!script.contains("mdimport"))
    }

    /// Reindex Spotlight's step reads the Data volume's index status before and after it erases the index, and Flush
    /// DNS Cache's reads none (spec 31-001, R2, R2.e).
    @Test func reindexSpotlightReadsTheDataVolumesIndexAroundItsErase() {
        let reindex = PrivilegedCommandRunner.step(for: .rebuildSpotlight)
        let flush = PrivilegedCommandRunner.step(for: .flushDNS)
        let read =
            "$('/usr/bin/mdutil' '-s' '-v' '/System/Volumes/Data' 2>/dev/null | /usr/bin/grep 'Scan base time'"
            + " | /usr/bin/cut -d '(' -f 1)"

        #expect(reindex.contains("b=\(read)\n'/usr/bin/mdutil' '-E' '/System/Volumes/Data'"), "\(reindex)")
        #expect(reindex.contains("|| s=1\na=\(read)\n"), "\(reindex)")
        #expect(!flush.contains("Scan base time"), "\(flush)")
        #expect(
            reindex.contains(
                "while [ $s -eq 0 ] && [ -n \"$b\" ] && [ \"$a\" = \"$b\" ] && [ $i -lt 5 ]; do /bin/sleep '1'; a=\(read);"
            ),
            "\(reindex)")
        #expect(["/usr/bin/grep", "/usr/bin/cut"].allSatisfy { FileManager.default.isExecutableFile(atPath: $0) })
    }

    /// An erase counts as done only when the index lost the scan base time it had: an erase that left it, as
    /// `mdutil -E /` did on macOS 26, fails its step. With no base time before there is nothing to compare, and the
    /// step passes when the erase did. The status and the erase are stand-ins on a file in a temporary folder (spec
    /// 31-001, R2.a–d).
    @Test func anEraseCountsOnlyWhenTheIndexChanged() throws {
        let folder = try TemporaryFolder()
        let index = folder.url.appendingPathComponent("index").path
        let status = ["/bin/sh", "-c", "cat \"$0\""]
        let base = "\tScan base time: 2026-10-30 05:15:35 +0000 (91758 seconds ago), reasoning: '(null)'\n"
        let erases = ["/bin/sh", "-c", "printf '' > \"$0\"", index]
        func exitStatus(before: String, erase: [String]) throws -> Int32 {
            try before.write(toFile: index, atomically: true, encoding: .utf8)
            let step = PrivilegedCommandRunner.step(
                running: [erase], changingIndexOf: index, status: status, rereads: 3, pause: "0.2")
            return try Self.sh(step).status
        }

        func writes(_ line: String) -> [String] { ["/bin/sh", "-c", "printf '%s\\n' \"$1\" > \"$0\"", index, line] }
        let later = "\tScan base time: 2026-10-30 05:15:35 +0000 (91760 seconds ago), reasoning: '(null)'"
        let rebuilt = "\tScan base time: 2026-10-31 07:00:00 +0000 (2 seconds ago), reasoning: '(null)'"

        #expect(try exitStatus(before: base, erase: erases) == 0)
        #expect(try exitStatus(before: base, erase: writes(rebuilt)) == 0)
        #expect(try exitStatus(before: base, erase: ["/usr/bin/true"]) != 0)
        #expect(try exitStatus(before: base, erase: writes(later)) != 0, "the same time, read seconds later")
        #expect(try exitStatus(before: "", erase: ["/usr/bin/true"]) == 0)
        #expect(try exitStatus(before: base, erase: ["/usr/bin/false"]) != 0)
        #expect(try exitStatus(before: "", erase: ["/usr/bin/false"]) != 0, "a failed erase with nothing to compare")
        #expect(
            try exitStatus(before: base, erase: ["/bin/sh", "-c", "printf '' > \"$0\"; exit 1", index]) != 0,
            "an erase that changed the index but failed")
    }

    /// An index the erase empties a moment after mdutil returns still counts as changed: the step reads the time again,
    /// a few times, before it calls the index unchanged (spec 31-001, R2.g).
    @Test func anIndexErasedAMomentLaterCountsAsChanged() throws {
        let folder = try TemporaryFolder()
        let index = folder.url.appendingPathComponent("index").path
        let base = "\tScan base time: 2026-10-30 05:15:35 +0000 (91758 seconds ago), reasoning: '(null)'\n"
        try base.write(toFile: index, atomically: true, encoding: .utf8)
        let erasesLater = ["/bin/sh", "-c", "(/bin/sleep 0.3; printf '' > \"$0\") &", index]
        let step = PrivilegedCommandRunner.step(
            running: [erasesLater], changingIndexOf: index, status: ["/bin/sh", "-c", "cat \"$0\""], rereads: 10,
            pause: "0.2")

        #expect(try Self.sh(step).status == 0)
    }

    /// Without the administrator's password, neither task runs, and each says why (R1.b).
    @Test func withoutThePasswordNeitherTaskRuns() async {
        let recorder = RecordingShell(output: nil)
        let runner = PrivilegedCommandRunner(administrator: recorder.shell)

        let failures = await runner.runAsAdministrator([.flushDNS, .rebuildSpotlight])

        #expect(failures == [.flushDNS: .passwordNotGiven, .rebuildSpotlight: .passwordNotGiven])
        #expect(recorder.scripts.count == 1)
    }

    /// A step that failed fails its own task and no other (R1.c).
    @Test func aFailedStepFailsOnlyItsTask() async {
        let recorder = RecordingShell(output: "fail 0\nok 1\n")
        let runner = PrivilegedCommandRunner(administrator: recorder.shell)

        let failures = await runner.runAsAdministrator([.flushDNS, .rebuildSpotlight])

        #expect(failures == [.flushDNS: .commandFailed])
    }

    /// A task handed to the administrator that has no command of its own never counts as finished, whatever the
    /// others' script says (INV1; review note 3).
    @Test func aTaskWithNoCommandIsNotFinished() async {
        let recorder = RecordingShell(output: "ok 0\n")
        let runner = PrivilegedCommandRunner(administrator: recorder.shell)

        let failures = await runner.runAsAdministrator([.vacuumMailDatabase, .flushDNS])

        #expect(failures == [.vacuumMailDatabase: .commandFailed])
        #expect(recorder.scripts.count == 1)
    }

    /// A task's step runs every command in turn, each whatever became of the one before, and fails when one failed or
    /// could not start. What the commands print never reaches the script's answer, so it cannot pass for `ok`.
    @Test func aStepRunsEveryCommandInTurnThenFailsWhenOneDid() throws {
        let folder = try TemporaryFolder()
        let log = folder.url.appendingPathComponent("log").path
        let failing = PrivilegedCommandRunner.step(running: [
            ["/bin/sh", "-c", "echo first >> \"$0\"; exit 1", log],
            ["/bin/sh", "-c", "echo ok 0; echo second >> \"$0\"", log],
            ["/nonexistent-clarify/tool"],
        ])
        let passing = PrivilegedCommandRunner.step(running: [["/usr/bin/true"], ["/usr/bin/true"]])

        let failed = try Self.sh(failing)
        let passed = try Self.sh(passing)

        #expect(failed.status != 0)
        #expect(failed.output.isEmpty, "\(failed.output)")
        #expect(try String(contentsOfFile: log, encoding: .utf8) == "first\nsecond\n")
        #expect(passed.status == 0)
    }

    /// Every command a task starts is on this Mac: a task whose command is missing can only fail, as Repair Disk
    /// Permissions' `periodic` did on macOS 26 (spec 30-005, R2.c). The administrator's commands are those in its
    /// script, and Compact Mail Index's sqlite3 is recorded, not run, on a Mail folder made up in a temporary folder.
    @Test func everyCommandATaskStartsIsOnThisMac() async throws {
        let folder = try TemporaryFolder()
        let sqlite = StatusRunner()
        let recorder = RecordingShell(output: "ok 0\nok 1\n")
        let service = try Self.service(folder, runner: sqlite)

        let failures = await service.executeTasks(
            MaintenanceTaskType.allCases, helperClient: PrivilegedCommandRunner(administrator: recorder.shell))
        let script = recorder.scripts.joined()
        let administrators = MaintenanceTaskType.allCases.flatMap(PrivilegedCommandRunner.commands(for:))
        let executables = Set(
            administrators.map { $0[0] } + sqlite.commands.map { $0.components(separatedBy: " ")[0] })
        let missing = executables.filter { !FileManager.default.isExecutableFile(atPath: $0) }

        #expect(failures.isEmpty, "\(failures)")
        #expect(administrators.allSatisfy { script.contains($0.map(AdministratorShell.quoted).joined(separator: " ")) })
        #expect(executables.count >= 4)
        #expect(missing.isEmpty, "\(missing.sorted())")
    }

    /// The tasks only an administrator may run reach it together, once per Run, so one prompt covers them, and Compact
    /// Mail Index alone asks no administrator (R1.d).
    @Test func theAdministratorsTasksReachItTogether() async throws {
        let folder = try TemporaryFolder()
        let helper = RecordingHelper()
        let service = try Self.service(folder, runner: StatusRunner())

        let all = await service.executeTasks([.flushDNS, .rebuildSpotlight, .vacuumMailDatabase], helperClient: helper)
        let mailAlone = await service.executeTasks([.vacuumMailDatabase], helperClient: helper)

        #expect(helper.calls == [[.flushDNS, .rebuildSpotlight]])
        #expect(all.isEmpty, "\(all)")
        #expect(mailAlone.isEmpty, "\(mailAlone)")
    }
}
