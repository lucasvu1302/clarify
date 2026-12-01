import Darwin
import Foundation
import os

/// The object `ClarifyHelper` exports to each accepted connection: it runs `PrivilegedOperations` for the caller the
/// connection was bound to, counts as activity while a request runs, and logs only which operation ran and whether it
/// succeeded, never a path, a label or a reason in the clear (spec 30-006, D9).
public final class HelperService: NSObject, ClarifyHelperProtocol, @unchecked Sendable {
    private static let logger = Logger(subsystem: ClarifyHelperService.machServiceName, category: "helper")

    private let operations: PrivilegedOperations
    private let identity: @Sendable () -> String
    private let activity: HelperActivity?

    public init(operations: PrivilegedOperations, identity: @escaping @Sendable () -> String, activity: HelperActivity?)
    {
        self.operations = operations
        self.identity = identity
        self.activity = activity
    }

    public func helperVersion(withReply reply: @escaping @Sendable (String) -> Void) {
        activity?.begin()
        defer { activity?.end() }
        reply(identity())
    }

    public func stageItemForTrash(
        atPath path: String,
        allowSymlink: Bool,
        unloadingDaemon: Bool,
        withReply reply: @escaping @Sendable (String?, String?) -> Void
    ) {
        activity?.begin()
        defer { activity?.end() }
        let outcome = operations.stageItemForTrash(
            atPath: path, allowSymlink: allowSymlink, unloadingDaemon: unloadingDaemon)
        if let reason = outcome.error {
            Self.logger.notice("stage: refused or failed")
            Self.logger.debug("stage reason: \(reason, privacy: .private)")
        } else {
            Self.logger.notice("stage: done")
        }
        reply(outcome.stagedPath, outcome.error)
    }

    public func stageSymbolCache(withReply reply: @escaping @Sendable (String?, String?) -> Void) {
        activity?.begin()
        defer { activity?.end() }
        let outcome = operations.stageSymbolCache()
        if outcome.error == nil {
            Self.logger.notice("symbol cache: done")
        } else {
            Self.logger.notice("symbol cache: refused or failed")
        }
        reply(outcome.stagedPath, outcome.error)
    }

    public func setDaemonEnabled(
        plistPath: String, enabled: Bool, withReply reply: @escaping @Sendable (String?) -> Void
    ) {
        activity?.begin()
        defer { activity?.end() }
        let failure = operations.setDaemonEnabled(plistPath: plistPath, enabled: enabled)
        switch (enabled, failure == nil) {
        case (true, true): Self.logger.notice("enable daemon: done")
        case (true, false): Self.logger.notice("enable daemon: refused or failed")
        case (false, true): Self.logger.notice("disable daemon: done")
        case (false, false): Self.logger.notice("disable daemon: refused or failed")
        }
        reply(failure)
    }

    public func runMaintenanceTask(_ taskKey: String, withReply reply: @escaping @Sendable (String?) -> Void) {
        activity?.begin()
        defer { activity?.end() }
        let failure = operations.runMaintenanceTask(taskKey)
        if failure == nil {
            Self.logger.notice("maintenance: done")
        } else {
            Self.logger.notice("maintenance: refused or failed")
        }
        reply(failure)
    }
}

/// Accepts connections that `HelperConnectionPolicy` admits, each with a `HelperService` for its caller, and counts
/// each open connection as activity until it is invalidated.
public final class HelperListenerDelegate: NSObject, NSXPCListenerDelegate, @unchecked Sendable {
    private static let logger = Logger(subsystem: ClarifyHelperService.machServiceName, category: "helper")

    private let policy: HelperConnectionPolicy
    private let activity: HelperActivity?
    private let identity: @Sendable () -> String
    private let makeOperations: @Sendable (StageMover.Owner) -> PrivilegedOperations

    public init(
        policy: HelperConnectionPolicy,
        activity: HelperActivity?,
        identity: @escaping @Sendable () -> String,
        makeOperations: @escaping @Sendable (StageMover.Owner) -> PrivilegedOperations
    ) {
        self.policy = policy
        self.activity = activity
        self.identity = identity
        self.makeOperations = makeOperations
    }

    public func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
        let activity = activity
        let accepted = policy.accept(
            connection,
            onAccept: { connection in
                activity?.begin()
                connection.invalidationHandler = { activity?.end() }
            }
        ) { uid, gid in
            HelperService(
                operations: makeOperations(StageMover.Owner(user: uid, group: gid)), identity: identity,
                activity: activity)
        }
        if !accepted {
            Self.logger.notice("connection refused")
        }
        return accepted
    }
}

/// Tells when `ClarifyHelper` has been idle long enough to exit: no open connection and no request running for
/// `idleSeconds`. launchd starts it again on the next request, so an updated Clarify never keeps talking to the
/// helper of the version before (spec 30-006, D9).
public final class HelperActivity: @unchecked Sendable {
    private let lock = NSLock()
    private var active = 0
    private var generation = 0
    private let idleSeconds: TimeInterval
    private let schedule: @Sendable (TimeInterval, @escaping @Sendable () -> Void) -> Void
    private let exit: @Sendable () -> Void

    public init(
        idleSeconds: TimeInterval = 60,
        schedule: @escaping @Sendable (TimeInterval, @escaping @Sendable () -> Void) -> Void = { delay, work in
            DispatchQueue.global().asyncAfter(deadline: .now() + delay, execute: work)
        },
        exit: @escaping @Sendable () -> Void = { Darwin.exit(0) }
    ) {
        self.idleSeconds = idleSeconds
        self.schedule = schedule
        self.exit = exit
    }

    /// Starts the idle count at launch, in case no connection ever comes.
    public func start() {
        let token = lock.withLock { () -> Int in
            generation += 1
            return generation
        }
        armIfIdle(token: token)
    }

    /// A connection opened or a request started.
    public func begin() {
        lock.withLock {
            active += 1
            generation += 1
        }
    }

    /// A connection closed or a request ended.
    public func end() {
        let token = lock.withLock { () -> Int in
            active = max(active - 1, 0)
            generation += 1
            return generation
        }
        armIfIdle(token: token)
    }

    private func armIfIdle(token: Int) {
        guard lock.withLock({ active == 0 }) else { return }
        schedule(idleSeconds) { [weak self] in
            guard let self else { return }
            // Exits while holding the lock, so a connection arriving now waits in `begin()` and is never accepted
            // by a helper that is already on its way out.
            self.lock.withLock {
                if self.active == 0 && self.generation == token {
                    self.exit()
                }
            }
        }
    }
}
