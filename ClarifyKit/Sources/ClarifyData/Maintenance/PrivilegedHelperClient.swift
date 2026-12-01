import ClarifyDomain
import ClarifyHelperInterface
import Foundation
import os

/// Why a call to `ClarifyHelper` could not complete.
public enum PrivilegedHelperError: Error, Equatable, Sendable {
    /// Nothing reached the helper: it is off, this build or user cannot use it, it refused the connection, did not
    /// answer the handshake in time, or is not the helper this Clarify embeds. Running the step another way is safe.
    case unavailable
    /// The request reached the helper, but no reply came: the connection dropped or the time ran out. What the helper
    /// did is unknown, so the request is never sent again nor run another way.
    case outcomeUnknown
    /// The helper refused or failed with a reason; the item is where it was.
    case failed(String)
    /// The helper moved the item out of its folder, and it could neither be given to the caller nor put back: it
    /// waits at this path.
    case leftInStaging(URL)
}

/// Short-lived XPC client for `com.lucasvu-labs.clarify.helper`.
/// Validates every path locally against `PrivilegedPathPolicy` before sending, pins the daemon's code signature to
/// Clarify's own Apple Team ID, and before each request checks, in a short handshake on the same connection, that the
/// helper answers and is the one this Clarify embeds. Whatever fails before the request is sent is `.unavailable`, so
/// callers fall back to `AdministratorShell`; whatever fails after is `.outcomeUnknown`, never run again. After a
/// request runs out of time, the client treats the helper as unavailable for a while instead of waiting again for
/// each item (spec 30-006, D2).
public struct PrivilegedHelperClient: Sendable {
    public struct SymbolCacheStageResult: Sendable, Equatable {
        public let stagedURL: URL
        public let partialError: String?
    }

    public static let unavailable = PrivilegedHelperClient(timeout: 0.1, operationTimeout: 0.1) { nil }

    private static let logger = Logger(subsystem: ClarifyHelperService.appBundleIdentifier, category: "helper-client")

    private let handshakeTimeout: TimeInterval
    private let operationTimeout: TimeInterval
    private let additionalAllowedPrefixes: [String]
    private let acceptsHelper: @Sendable (_ identity: String) -> Bool
    private let health: HelperHealth
    private let makeConnection: @Sendable () -> NSXPCConnection?

    public init(timeout: TimeInterval = 2, operationTimeout: TimeInterval = 600) {
        self.init(
            timeout: timeout, operationTimeout: operationTimeout,
            acceptsHelper: { identity in LiveHelper.embeddedIdentity.map { $0 == identity } ?? false }
        ) {
            guard LaunchDaemonHelperManager().status() == .enabled, let requirement = LiveHelper.requirement else {
                return nil
            }
            let connection = NSXPCConnection(
                machServiceName: ClarifyHelperService.machServiceName,
                options: .privileged
            )
            connection.setCodeSigningRequirement(requirement)
            return connection
        }
    }

    /// A client of the helper `makeConnection` connects to, which accepts the helper whose handshake identity
    /// `acceptsHelper` accepts and treats it as unavailable for `unresponsivePause` after a request ran out of time.
    init(
        timeout: TimeInterval = 2,
        operationTimeout: TimeInterval = 5,
        additionalAllowedPrefixes: [String] = [],
        acceptsHelper: @escaping @Sendable (_ identity: String) -> Bool = { _ in true },
        unresponsivePause: Duration = .seconds(600),
        makeConnection: @escaping @Sendable () -> NSXPCConnection?
    ) {
        self.handshakeTimeout = timeout
        self.operationTimeout = operationTimeout
        self.additionalAllowedPrefixes = additionalAllowedPrefixes
        self.acceptsHelper = acceptsHelper
        self.health = HelperHealth(pause: unresponsivePause)
        self.makeConnection = makeConnection
    }

    /// The identity the helper answers the handshake with; nil when no helper this client accepts answers.
    @concurrent public func helperVersion() async -> String? {
        guard let rawConnection = connectIfResponsive(), let session = await handshake(on: rawConnection) else {
            return nil
        }
        session.close()
        return session.identity
    }

    /// Stages `url` for the Trash through the helper; with `unloadingDaemon`, `url` is a third-party daemon's plist,
    /// whose job the helper unloads first.
    @concurrent public func stageItemForTrash(at url: URL, allowSymlink: Bool = false, unloadingDaemon: Bool = false)
        async throws -> URL
    {
        guard let rawConnection = connectIfResponsive() else { throw PrivilegedHelperError.unavailable }
        guard let target = PrivilegedPathPolicy.target(of: url),
            allowsTarget(target, allowSymlink: allowSymlink),
            !unloadingDaemon || allowsDaemonPlist(target)
        else {
            rawConnection.invalidate()
            throw PrivilegedHelperError.failed("Refused: the item is outside what ClarifyHelper may stage.")
        }
        guard let session = await handshake(on: rawConnection) else { throw PrivilegedHelperError.unavailable }
        defer { session.close() }
        let answer: Answer<StageReply> = await session.send(timeout: operationTimeout) { helper, reply in
            helper.stageItemForTrash(
                atPath: target.path, allowSymlink: allowSymlink, unloadingDaemon: unloadingDaemon
            ) { stagedPath, error in
                reply(StageReply(stagedPath: stagedPath, error: error))
            }
        }
        switch answer {
        case .reply(let payload):
            switch (payload.stagedPath.flatMap { $0.isEmpty ? nil : $0 }, payload.error) {
            case (let stagedPath?, nil):
                return URL(fileURLWithPath: stagedPath)
            case (let stagedPath?, let reason?):
                Self.logger.error("ClarifyHelper left an item in staging: \(reason, privacy: .private)")
                throw PrivilegedHelperError.leftInStaging(URL(fileURLWithPath: stagedPath))
            case (nil, let reason?):
                Self.logger.error("ClarifyHelper stage failed: \(reason, privacy: .private)")
                throw PrivilegedHelperError.failed(reason)
            case (nil, nil):
                throw PrivilegedHelperError.failed("ClarifyHelper returned no staged path.")
            }
        default:
            throw error(for: answer)
        }
    }

    @concurrent public func stageSymbolCache() async throws -> SymbolCacheStageResult {
        guard let rawConnection = connectIfResponsive(), let session = await handshake(on: rawConnection) else {
            throw PrivilegedHelperError.unavailable
        }
        defer { session.close() }
        let answer: Answer<StageReply> = await session.send(timeout: operationTimeout) { helper, reply in
            helper.stageSymbolCache { stagedPath, error in
                reply(StageReply(stagedPath: stagedPath, error: error))
            }
        }
        switch answer {
        case .reply(let payload):
            if let stagedPath = payload.stagedPath, !stagedPath.isEmpty {
                if let reason = payload.error {
                    Self.logger.error("ClarifyHelper partial symbol cache stage: \(reason, privacy: .private)")
                }
                return SymbolCacheStageResult(stagedURL: URL(fileURLWithPath: stagedPath), partialError: payload.error)
            }
            let reason = payload.error ?? "ClarifyHelper returned no staged path."
            Self.logger.error("ClarifyHelper symbol cache stage failed: \(reason, privacy: .private)")
            throw PrivilegedHelperError.failed(reason)
        default:
            throw error(for: answer)
        }
    }

    /// Enables or disables the job of the third-party daemon whose plist is `url`; the helper reads its label.
    @concurrent public func setDaemon(plistAt url: URL, enabled: Bool) async throws {
        guard let rawConnection = connectIfResponsive() else { throw PrivilegedHelperError.unavailable }
        guard let target = PrivilegedPathPolicy.target(of: url), allowsDaemonPlist(target) else {
            rawConnection.invalidate()
            throw PrivilegedHelperError.failed("Refused: the item is not a daemon ClarifyHelper may change.")
        }
        try await invokeVoidOperation(on: rawConnection) { helper, reply in
            helper.setDaemonEnabled(plistPath: target.path, enabled: enabled, withReply: reply)
        }
    }

    @concurrent public func runMaintenanceTask(_ task: MaintenanceTaskType) async throws {
        let key: String
        switch task {
        case .flushDNS:
            key = ClarifyHelperTaskKey.flushDNS
        case .rebuildSpotlight:
            key = ClarifyHelperTaskKey.rebuildSpotlight
        case .vacuumMailDatabase:
            throw PrivilegedHelperError.failed("Compact Mail Index runs as the user, not as root.")
        }
        guard let rawConnection = connectIfResponsive() else { throw PrivilegedHelperError.unavailable }
        try await invokeVoidOperation(on: rawConnection) { helper, reply in
            helper.runMaintenanceTask(key, withReply: reply)
        }
    }

    private func allowsTarget(_ target: PrivilegedPathPolicy.Target, allowSymlink: Bool) -> Bool {
        let isLink = StageMover.isSymbolicLink(target.path)
        let restricted = StageMover.isSystemRestricted(target.path)
        if PrivilegedPathPolicy.allowsStaging(
            ofResolvedPath: target.path,
            allowSymlink: allowSymlink,
            isSymbolicLink: isLink,
            isRestrictedApp: restricted)
        {
            return true
        }
        guard !restricted,
            !SafetyExclusionPolicy.isProtected(url: URL(fileURLWithPath: target.path))
        else {
            return false
        }
        return additionalAllowedPrefixes.contains { target.path.hasPrefix($0) }
    }

    private func allowsDaemonPlist(_ target: PrivilegedPathPolicy.Target) -> Bool {
        guard !StageMover.isSymbolicLink(target.path) else { return false }
        if PrivilegedPathPolicy.allowsBootout(ofResolvedPath: target.path) {
            return true
        }
        guard target.name.lowercased().hasSuffix(".plist"),
            !SafetyExclusionPolicy.isProtected(url: URL(fileURLWithPath: target.path))
        else {
            return false
        }
        return additionalAllowedPrefixes.contains { target.path.hasPrefix($0) }
    }

    private func invokeVoidOperation(
        on rawConnection: NSXPCConnection,
        _ body: @escaping @Sendable (ClarifyHelperProtocol, @escaping @Sendable (String?) -> Void) -> Void
    ) async throws {
        guard let session = await handshake(on: rawConnection) else { throw PrivilegedHelperError.unavailable }
        defer { session.close() }
        let answer: Answer<String?> = await session.send(timeout: operationTimeout, body)
        switch answer {
        case .reply(nil):
            return
        case .reply(let reason?):
            Self.logger.error("ClarifyHelper operation failed: \(reason, privacy: .private)")
            throw PrivilegedHelperError.failed(reason)
        default:
            throw error(for: answer)
        }
    }

    /// The error a request that got no reply ends with; a request that ran out of time also makes the client treat
    /// the helper as unavailable for a while.
    private func error<Reply>(for answer: Answer<Reply>) -> PrivilegedHelperError {
        switch answer {
        case .reply, .notSent:
            return .unavailable
        case .lost:
            return .outcomeUnknown
        case .timedOut:
            health.markUnresponsive()
            return .outcomeUnknown
        }
    }

    /// A new connection to the helper; nil while it is off, unusable or lately unresponsive.
    private func connectIfResponsive() -> NSXPCConnection? {
        health.isUnresponsive ? nil : makeConnection()
    }

    /// `rawConnection` once the helper answered the handshake on it in time with an identity this client accepts;
    /// nil, with nothing sent but the handshake, otherwise.
    private func handshake(on rawConnection: NSXPCConnection) async -> HelperSession? {
        let session = HelperSession(rawConnection)
        let answer: Answer<String> = await session.send(timeout: handshakeTimeout) { helper, reply in
            helper.helperVersion(withReply: reply)
        }
        guard case .reply(let identity) = answer, acceptsHelper(identity) else {
            if case .timedOut = answer {
                health.markUnresponsive()
            }
            session.close()
            return nil
        }
        session.identity = identity
        return session
    }

    private struct StageReply: Sendable {
        let stagedPath: String?
        let error: String?
    }
}

/// What came of a message to the helper.
private enum Answer<Reply: Sendable>: Sendable {
    /// The helper replied.
    case reply(Reply)
    /// The message never left: the connection could not give a proxy.
    case notSent
    /// The connection dropped after the message left.
    case lost
    /// No reply came in time.
    case timedOut
}

/// One connection to the helper, kept for the handshake and the request that follows it.
private final class HelperSession: @unchecked Sendable {
    private let connection: NSXPCConnection
    private let lock = NSLock()
    private var answeredIdentity: String?

    init(_ connection: NSXPCConnection) {
        self.connection = connection
        connection.remoteObjectInterface = ClarifyHelperService.makeInterface()
        connection.resume()
    }

    var identity: String? {
        get { lock.withLock { answeredIdentity } }
        set { lock.withLock { answeredIdentity = newValue } }
    }

    func close() {
        connection.invalidate()
    }

    /// Sends one message and waits for its reply until `timeout` passes on a clock that stops while the Mac sleeps.
    func send<Reply: Sendable>(
        timeout: TimeInterval,
        _ invoke: @escaping @Sendable (ClarifyHelperProtocol, @escaping @Sendable (Reply) -> Void) -> Void
    ) async -> Answer<Reply> {
        let state = OSAllocatedUnfairLock(initialState: (done: false, sent: false, timer: Task<Void, Never>?.none))
        return await withCheckedContinuation { continuation in
            let finish: @Sendable (Answer<Reply>) -> Void = { answer in
                let outcome = state.withLock { current -> (first: Bool, timer: Task<Void, Never>?) in
                    guard !current.done else { return (false, nil) }
                    current.done = true
                    let timer = current.timer
                    current.timer = nil
                    return (true, timer)
                }
                guard outcome.first else { return }
                outcome.timer?.cancel()
                continuation.resume(returning: answer)
            }
            let timeoutTask = Task.detached {
                try? await Task.sleep(for: .seconds(timeout), clock: .suspending)
                guard !Task.isCancelled else { return }
                finish(.timedOut)
            }
            let alreadyFinished = state.withLock { current -> Bool in
                if current.done { return true }
                current.timer = timeoutTask
                return false
            }
            if alreadyFinished {
                timeoutTask.cancel()
            }
            let proxy = connection.remoteObjectProxyWithErrorHandler { _ in
                finish(state.withLock { $0.sent } ? .lost : .notSent)
            }
            guard let helper = proxy as? ClarifyHelperProtocol else {
                finish(.notSent)
                return
            }
            state.withLock { $0.sent = true }
            invoke(helper) { reply in finish(.reply(reply)) }
        }
    }
}

/// Whether the helper ran out of time lately, which every copy of a client shares.
private final class HelperHealth: @unchecked Sendable {
    private let lock = NSLock()
    private let pause: Duration
    private var unresponsiveUntil: ContinuousClock.Instant?

    init(pause: Duration) {
        self.pause = pause
    }

    var isUnresponsive: Bool {
        lock.withLock {
            guard let until = unresponsiveUntil else { return false }
            return ContinuousClock.now < until
        }
    }

    func markUnresponsive() {
        lock.withLock { unresponsiveUntil = ContinuousClock.now.advanced(by: pause) }
    }
}

/// The live helper's requirement and the identity of the helper this Clarify embeds, worked out once per process.
private enum LiveHelper {
    static let requirement: String? = SigningIdentity.currentTeamIdentifier().map {
        ClarifyHelperService.helperRequirement(teamIdentifier: $0)
    }

    static let embeddedIdentity: String? = ClarifyHelperService.identity(
        ofExecutableAt: Bundle.main.bundleURL.appendingPathComponent(
            "Contents/MacOS/\(ClarifyHelperService.machServiceName)"))
}
