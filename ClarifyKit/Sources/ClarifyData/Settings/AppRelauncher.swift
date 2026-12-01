import AppKit
import ClarifyDomain
import Foundation

/// Opens Clarify again once it has quit: a shell waits for this process to end, then opens the app bundle as a new
/// copy. Opening it before quitting would run two copies for a moment (ADR-CLARIFY-2026-10-26-004).
public struct AppRelauncher: AppRelaunching {
    private let command: [String]
    private let processID: Int32

    /// `open -n`: for a moment after the process ends, Launch Services still counts the app as running, and a plain
    /// `open` would only bring that ended copy to the front.
    public init(bundle: URL = Bundle.main.bundleURL) {
        self.init(
            command: ["/usr/bin/open", "-n", bundle.path(percentEncoded: false)],
            processID: ProcessInfo.processInfo.processIdentifier)
    }

    /// Tests wait for another process and run another command than `open`.
    init(command: [String], processID: Int32) {
        self.command = command
        self.processID = processID
    }

    @MainActor public func relaunch() throws {
        try openAfterExit()
        NSApp.terminate(nil)
    }

    /// Starts the shell. Foundation gives it a process group of its own, and launchd abandons an app's process
    /// group when the app ends, so the shell outlives the app.
    func openAfterExit() throws {
        let shell = Process()
        shell.executableURL = URL(filePath: "/bin/sh")
        // The process ID and the command are arguments, never part of the script, so no path can change what runs.
        shell.arguments = ["-c", Self.script, "relaunch", String(processID)] + command
        shell.standardInput = FileHandle.nullDevice
        shell.standardOutput = FileHandle.nullDevice
        shell.standardError = FileHandle.nullDevice
        try shell.run()
    }

    /// Waits while process $1 runs, checking every 0.2 seconds for 30 seconds at most, then runs the remaining
    /// arguments as a command.
    static let script = """
        pid=$1
        shift
        checks=0
        while kill -0 "$pid" 2>/dev/null; do
            checks=$((checks + 1))
            if [ "$checks" -gt 150 ]; then exit 1; fi
            sleep 0.2
        done
        exec "$@"
        """
}
