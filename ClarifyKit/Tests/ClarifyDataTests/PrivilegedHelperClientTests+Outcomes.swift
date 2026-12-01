import ClarifyDomain
import ClarifyHelperInterface
import Foundation
import Testing
import os

@testable import ClarifyData

/// What the client makes of a helper that is stale, slow, drops the connection or leaves an item in staging: nothing
/// is sent before the handshake passes, and nothing sent is ever sent again (spec 30-006, R4, D2).
extension PrivilegedHelperClientTests {
    @Test func aHelperThatIsNotTheEmbeddedOneIsNeverSentARequest() async throws {
        let helper = ScriptedHelper(identity: "stale")
        let listener = ScriptedListener(helper)
        let client = PrivilegedHelperClient(
            timeout: 2, operationTimeout: 2, additionalAllowedPrefixes: [try Self.resolvedTemporaryRoot()],
            acceptsHelper: { $0 == "embedded" }, makeConnection: listener.connect)
        let item = try Self.libraryItem()

        await #expect(throws: PrivilegedHelperError.unavailable) {
            _ = try await client.stageItemForTrash(at: item.url)
        }
        #expect(helper.requests == ["version"])
    }

    @Test func aHelperThatDoesNotAnswerTheHandshakeInTimeIsUnavailable() async throws {
        let helper = ScriptedHelper(identity: "embedded", answersVersion: false)
        let client = PrivilegedHelperClient(
            timeout: 0.3, operationTimeout: 600, additionalAllowedPrefixes: [try Self.resolvedTemporaryRoot()],
            makeConnection: ScriptedListener(helper).connect)
        let item = try Self.libraryItem()
        let started = ContinuousClock.now

        await #expect(throws: PrivilegedHelperError.unavailable) {
            _ = try await client.stageItemForTrash(at: item.url)
        }
        #expect(ContinuousClock.now - started < .seconds(10))
        #expect(helper.requests == ["version"])
    }

    @Test func aConnectionThatDropsAfterTheRequestLeftIsAnUnknownOutcome() async throws {
        let helper = ScriptedHelper(identity: "embedded", stage: .dropConnection)
        let client = PrivilegedHelperClient(
            timeout: 2, operationTimeout: 5, additionalAllowedPrefixes: [try Self.resolvedTemporaryRoot()],
            makeConnection: ScriptedListener(helper).connect)
        let item = try Self.libraryItem()

        await #expect(throws: PrivilegedHelperError.outcomeUnknown) {
            _ = try await client.stageItemForTrash(at: item.url)
        }
        #expect(helper.requests == ["version", "stage"])
    }

    @Test func aRequestThatRunsOutOfTimeMakesTheHelperUnavailableForAWhile() async throws {
        let helper = ScriptedHelper(identity: "embedded", stage: .neverReply)
        let listener = ScriptedListener(helper)
        let client = PrivilegedHelperClient(
            timeout: 2, operationTimeout: 0.3, additionalAllowedPrefixes: [try Self.resolvedTemporaryRoot()],
            makeConnection: listener.connect)
        let item = try Self.libraryItem()

        await #expect(throws: PrivilegedHelperError.outcomeUnknown) {
            _ = try await client.stageItemForTrash(at: item.url)
        }
        let connectionsAfterTimeout = listener.connections
        await #expect(throws: PrivilegedHelperError.unavailable) {
            _ = try await client.stageItemForTrash(at: item.url)
        }

        #expect(listener.connections == connectionsAfterTimeout)
        #expect(helper.requests == ["version", "stage"])
    }

    /// The helper's answer that a hand-over failed part way becomes leftAsRoot: the item waits in a folder only an
    /// administrator can open (T11 review F8, helper-staging#4).
    @Test func aHandOverThatFailedPartWayIsLeftAsRoot() async throws {
        let helper = ScriptedHelper(
            identity: "embedded", stage: .leaveInStaging("/private/var/tmp/clarify-stage.ab12/X"))
        let client = PrivilegedHelperClient(
            timeout: 2, operationTimeout: 2, additionalAllowedPrefixes: [try Self.resolvedTemporaryRoot()],
            makeConnection: ScriptedListener(helper).connect)
        let item = try Self.libraryItem()

        let status = await PrivilegedStaging.stageThroughHelper(
            item.url, name: item.url.lastPathComponent, allowSymlink: false, unloadingDaemon: false, bytes: 1,
            helperClient: client, staging: URL(fileURLWithPath: "/private/var/tmp"), trashMover: TrashMover { _ in })

        #expect(status == .failed(.leftAsRoot(URL(fileURLWithPath: "/private/var/tmp/clarify-stage.ab12/X"))))
    }

    @Test func aStageThatLeftTheItemInStagingSaysWhere() async throws {
        let helper = ScriptedHelper(
            identity: "embedded", stage: .leaveInStaging("/private/var/tmp/clarify-stage.ab12/X"))
        let client = PrivilegedHelperClient(
            timeout: 2, operationTimeout: 2, additionalAllowedPrefixes: [try Self.resolvedTemporaryRoot()],
            makeConnection: ScriptedListener(helper).connect)
        let item = try Self.libraryItem()

        await #expect(
            throws: PrivilegedHelperError.leftInStaging(URL(fileURLWithPath: "/private/var/tmp/clarify-stage.ab12/X"))
        ) {
            _ = try await client.stageItemForTrash(at: item.url)
        }
    }

    @MainActor
    @Test func theClientNeverWorksOnTheCallersActor() async {
        let threads = OSAllocatedUnfairLock(initialState: [Bool]())
        let client = PrivilegedHelperClient(timeout: 0.1, operationTimeout: 0.1) {
            threads.withLock { $0.append(Thread.isMainThread) }
            return nil
        }

        _ = await client.helperVersion()
        await #expect(throws: PrivilegedHelperError.unavailable) {
            try await client.runMaintenanceTask(.flushDNS)
        }

        #expect(threads.withLock { $0 } == [false, false])
    }

    /// A folder inside the temporary folder whose path a client may stage through `additionalAllowedPrefixes`.
    private static func libraryItem() throws -> (url: URL, folder: TemporaryFolder) {
        let folder = try TemporaryFolder()
        let url = try folder.file("Library/Application Support/Vendor/data", bytes: 4).deletingLastPathComponent()
        return (url, folder)
    }

    private static func resolvedTemporaryRoot() throws -> String {
        try #require(RemovalGuard.realPath(of: FileManager.default.temporaryDirectory.path)) + "/"
    }
}

/// A helper whose answers the test scripts, recording each request it gets.
private final class ScriptedHelper: NSObject, ClarifyHelperProtocol, @unchecked Sendable {
    enum StageBehavior {
        case dropConnection
        case neverReply
        case leaveInStaging(String)
    }

    private let identity: String
    private let answersVersion: Bool
    private let stage: StageBehavior
    private let log = OSAllocatedUnfairLock(initialState: [String]())

    init(identity: String, answersVersion: Bool = true, stage: StageBehavior = .neverReply) {
        self.identity = identity
        self.answersVersion = answersVersion
        self.stage = stage
    }

    var requests: [String] { log.withLock { $0 } }

    func helperVersion(withReply reply: @escaping @Sendable (String) -> Void) {
        log.withLock { $0.append("version") }
        if answersVersion {
            reply(identity)
        }
    }

    func stageItemForTrash(
        atPath path: String, allowSymlink: Bool, unloadingDaemon: Bool,
        withReply reply: @escaping @Sendable (String?, String?) -> Void
    ) {
        log.withLock { $0.append("stage") }
        switch stage {
        case .dropConnection: NSXPCConnection.current()?.invalidate()
        case .neverReply: break
        case .leaveInStaging(let path): reply(path, "could not be put back")
        }
    }

    func stageSymbolCache(withReply reply: @escaping @Sendable (String?, String?) -> Void) {
        log.withLock { $0.append("symbols") }
    }

    func setDaemonEnabled(plistPath: String, enabled: Bool, withReply reply: @escaping @Sendable (String?) -> Void) {
        log.withLock { $0.append("daemon") }
    }

    func runMaintenanceTask(_ taskKey: String, withReply reply: @escaping @Sendable (String?) -> Void) {
        log.withLock { $0.append("task") }
    }
}

/// An anonymous listener that exports one helper to every connection and counts the connections.
private final class ScriptedListener: NSObject, NSXPCListenerDelegate, @unchecked Sendable {
    private let listener = NSXPCListener.anonymous()
    private let exported: ScriptedHelper
    private let count = OSAllocatedUnfairLock(initialState: 0)

    init(_ exported: ScriptedHelper) {
        self.exported = exported
        super.init()
        listener.delegate = self
        listener.resume()
    }

    deinit {
        listener.invalidate()
    }

    var connections: Int { count.withLock { $0 } }

    @Sendable func connect() -> NSXPCConnection? {
        NSXPCConnection(listenerEndpoint: listener.endpoint)
    }

    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
        count.withLock { $0 += 1 }
        connection.exportedInterface = ClarifyHelperService.makeInterface()
        connection.exportedObject = exported
        connection.resume()
        return true
    }
}
