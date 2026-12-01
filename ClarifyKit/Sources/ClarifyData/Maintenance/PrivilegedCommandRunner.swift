import ClarifyDomain
import Foundation

/// Runs the commands of Upkeep's tasks that only an administrator may run, as root, through the shared
/// `AdministratorShell`: one script for all of them, after one password prompt (ADR-CLARIFY-2026-10-30-007, spec
/// 30-014, R1). Each task is one step that runs all its commands in turn and fails when one did; the commands write no
/// file, and nothing the user can change reaches the script.
public final class PrivilegedCommandRunner: Sendable {
    /// Runs the tasks' commands as the administrator, in one script behind one password prompt.
    private let helperClient: PrivilegedHelperClient
    private let administrator: AdministratorShell

    public convenience init() {
        self.init(helperClient: PrivilegedHelperClient(), administrator: .live)
    }

    /// A runner whose administrator's script goes to `administrator`, for the tests.
    init(helperClient: PrivilegedHelperClient = .unavailable, administrator: AdministratorShell) {
        self.helperClient = helperClient
        self.administrator = administrator
    }

    /// The words of the administrator's password prompt.
    static var administratorPrompt: String {
        String(localized: "Clarify needs an administrator's password to run these maintenance tasks.")
    }

    /// The commands `task` runs as the administrator, in order, each an executable and its arguments; none for a task
    /// the user's own process runs.
    static func commands(for task: MaintenanceTaskType) -> [[String]] {
        switch task {
        case .flushDNS: [["/usr/bin/dscacheutil", "-flushcache"], ["/usr/bin/killall", "-HUP", "mDNSResponder"]]
        case .rebuildSpotlight: [["/usr/bin/mdutil", "-E", indexedVolume]]
        case .vacuumMailDatabase: []
        }
    }

    /// The volume whose Spotlight index Reindex Spotlight erases: the startup disk's Data volume, where macOS keeps the
    /// index of the user's files. Erasing `/`'s index, the sealed system volume's, left that index untouched and still
    /// succeeded (spec 31-001, R1).
    static let indexedVolume = "/System/Volumes/Data"

    /// The command that prints a volume's index status, given the volume: its line "Scan base time" says when the index
    /// was built, and is missing while the volume has none (spec 31-001, R2).
    static let indexStatus = ["/usr/bin/mdutil", "-s", "-v"]

    /// The step `task` runs in the administrator's script; Reindex Spotlight's also checks that the Data volume's index
    /// changed.
    static func step(for task: MaintenanceTaskType) -> String {
        task == .rebuildSpotlight
            ? step(running: commands(for: task), changingIndexOf: indexedVolume, status: indexStatus)
            : step(running: commands(for: task))
    }

    /// One step of the administrator's script that runs `commands` in turn, each whatever became of the one before,
    /// their words quoted and their output dropped, so nothing they print can pass for the script's own lines; it fails
    /// when one of them failed or could not start.
    static func step(running commands: [[String]]) -> String {
        (["s=0"] + lines(running: commands) + ["exit $s"]).joined(separator: "\n")
    }

    /// One step that runs `commands` as `step(running:)` does, and also fails when `volume`'s index kept the scan base
    /// time it had before them, as `status` prints it, so an erase that reached no index never counts as done. Only the
    /// time is compared, not the "(n seconds ago)" after it, which grows between the reads. An index macOS empties a
    /// moment after the erase returns still counts: while the time is unchanged and the commands succeeded, the step
    /// reads it again, `rereads` times, `pause` seconds apart. With no scan base time before there is nothing to
    /// compare, and the step passes when its commands did (spec 31-001, R2).
    static func step(
        running commands: [[String]], changingIndexOf volume: String, status: [String], rereads: Int = 5,
        pause: String = "1"
    ) -> String {
        let words = (status + [volume]).map(AdministratorShell.quoted).joined(separator: " ")
        let read = "$(\(words) 2>/dev/null | /usr/bin/grep 'Scan base time' | /usr/bin/cut -d '(' -f 1)"
        let unchanged = "[ -n \"$b\" ] && [ \"$a\" = \"$b\" ]"
        let reread =
            "i=0; while [ $s -eq 0 ] && \(unchanged) && [ $i -lt \(rereads) ]; "
            + "do /bin/sleep \(AdministratorShell.quoted(pause)); a=\(read); i=$((i + 1)); done"
        return
            (["s=0", "b=\(read)"] + lines(running: commands) + ["a=\(read)", reread, "\(unchanged) && s=1", "exit $s"])
            .joined(separator: "\n")
    }

    /// The lines that run `commands` in turn, their words quoted and their output dropped, each setting `s` when its
    /// command failed or could not start.
    private static func lines(running commands: [[String]]) -> [String] {
        commands.map { words in
            words.map(AdministratorShell.quoted).joined(separator: " ") + " >/dev/null 2>&1 || s=1"
        }
    }

    /// Runs `tasks` as root: each through `ClarifyHelper` when it serves this Clarify, and every task the helper could
    /// not take (`.unavailable`, so nothing was sent) through one `AdministratorShell` prompt. A task sent without a
    /// reply is never run again (`.outcomeUnknown`), and counts as failed; a task with no command of its own never
    /// counts as finished (spec 30-006, PC18).
    @concurrent public func runAsAdministrator(
        _ tasks: [MaintenanceTaskType]
    ) async -> [MaintenanceTaskType: MaintenanceTaskFailure] {
        let toRun = tasks.filter { !Self.commands(for: $0).isEmpty }
        var failures: [MaintenanceTaskType: MaintenanceTaskFailure] = [:]
        for task in tasks where Self.commands(for: task).isEmpty {
            failures[task] = .commandFailed
        }

        var pending: [MaintenanceTaskType] = []
        for task in toRun {
            do {
                try await helperClient.runMaintenanceTask(task)
            } catch PrivilegedHelperError.unavailable {
                pending.append(task)
            } catch {
                failures[task] = .commandFailed
            }
        }
        guard !pending.isEmpty else { return failures }

        let results = await administrator.run(
            pending.map { Self.step(for: $0) }, prompt: Self.administratorPrompt)
        for (task, result) in zip(pending, results) {
            switch result.result {
            case .done: break
            case .failed, .notStarted: failures[task] = .commandFailed
            case .notRun: failures[task] = .passwordNotGiven
            }
        }
        return failures
    }
}
