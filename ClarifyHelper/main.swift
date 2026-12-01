import ClarifyHelperInterface
import Foundation

// Clarify's on-demand root helper. launchd starts it only when Clarify connects to its Mach service after the user
// enables it in System Settings > General > Login Items & Extensions. Every connection is pinned to Clarify's own
// Apple Team ID (requiring Developer ID OIDs when signed with Developer ID Application, or Apple Development of the
// same team on local builds), and served only for an administrator's Clarify that runs with the Hardened Runtime and
// lets no debugger or other code in; unsigned / ad-hoc builds fail closed (ADR-CLARIFY-2026-11-30-001). It exits
// after a minute with nothing to do, so launchd starts the helper of the installed Clarify on the next request.

@Sendable
func executeProcess(_ executable: String, _ arguments: [String]) -> (status: Int32, output: String) {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: executable)
    process.arguments = arguments
    let pipe = Pipe()
    process.standardOutput = pipe
    process.standardError = pipe
    do {
        try process.run()
    } catch {
        return (-1, error.localizedDescription)
    }
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    return (process.terminationStatus, String(decoding: data, as: UTF8.self))
}

let identity = ClarifyHelperService.runningIdentity() ?? "unknown"
let activity = HelperActivity()
let delegate = HelperListenerDelegate(
    policy: HelperConnectionPolicy(teamIdentifier: SigningIdentity.currentTeamIdentifier()),
    activity: activity,
    identity: { identity },
    makeOperations: { caller in PrivilegedOperations(caller: caller, runProcess: executeProcess) }
)
let listener = NSXPCListener(machServiceName: ClarifyHelperService.machServiceName)
listener.delegate = delegate
listener.resume()
activity.start()
dispatchMain()
