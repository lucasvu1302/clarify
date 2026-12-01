import ClarifyDomain
import Foundation
import Testing
import os

@testable import ClarifyData

/// Which maintenance tasks reach the password prompt once the helper took some: every task it could not take, in one
/// prompt, and never one it took without a reply (spec 30-006, PC18, R4).
extension PrivilegedCommandRunnerTests {
    @Test func everyTaskTheHelperCouldNotTakeGoesToOnePrompt() async {
        let helper = StagingHelperObject(
            stagingRoot: URL(fileURLWithPath: "/nonexistent"), allowedPrefix: "/nonexistent")
        let listener = HelperTestListener(helper)
        let connections = OSAllocatedUnfairLock(initialState: 0)
        let client = PrivilegedHelperClient(timeout: 2, operationTimeout: 2) {
            let count = connections.withLock { count -> Int in
                count += 1
                return count
            }
            return count == 1 ? listener.connect() : nil
        }
        let scripts = OSAllocatedUnfairLock(initialState: [String]())
        let shell = AdministratorShell { script, _ in
            scripts.withLock { $0.append(script) }
            return "ok 0\n"
        }

        let failures = await PrivilegedCommandRunner(helperClient: client, administrator: shell)
            .runAsAdministrator([.flushDNS, .rebuildSpotlight])

        #expect(failures.isEmpty)
        #expect(helper.requests == ["task flushDNS"])
        #expect(scripts.withLock { $0.count } == 1)
        #expect(scripts.withLock { $0.first?.contains("mdutil") } == true)
        #expect(scripts.withLock { $0.first?.contains("dscacheutil") } == false)
    }

    @Test func aTaskSentWithoutAReplyFailsAndIsNeverRunAgain() async {
        let helper = StagingHelperObject(
            stagingRoot: URL(fileURLWithPath: "/nonexistent"), allowedPrefix: "/nonexistent", maintenance: ["drop"])
        let listener = HelperTestListener(helper)
        let client = PrivilegedHelperClient(timeout: 2, operationTimeout: 2, makeConnection: listener.connect)
        let prompts = OSAllocatedUnfairLock(initialState: 0)
        let shell = AdministratorShell { _, _ in
            prompts.withLock { $0 += 1 }
            return "ok 0\n"
        }

        let failures = await PrivilegedCommandRunner(helperClient: client, administrator: shell)
            .runAsAdministrator([.flushDNS])

        #expect(failures == [.flushDNS: .commandFailed])
        #expect(prompts.withLock { $0 } == 0)
    }
}
