import Darwin
import Darwin.membership
import Foundation
import Security

/// What the helper learns about a caller before it serves it: who runs it, and whether another process could drive it.
public struct CallerFacts: Equatable, Sendable {
    /// The caller's effective user, as the kernel reports it.
    public var user: uid_t
    /// Whether that user belongs to the `admin` group.
    public var isAdministrator: Bool
    /// Whether the caller runs with the Hardened Runtime, which keeps other processes' code out of it.
    public var hasHardenedRuntime: Bool
    /// Whether a debugger may attach to it, or has: `get-task-allow`, in its entitlements or its status.
    public var isDebuggable: Bool
    /// Whether an entitlement lets other code into it all the same: `cs.disable-library-validation` or
    /// `cs.allow-dyld-environment-variables`.
    public var weakensRuntime: Bool

    public init(
        user: uid_t, isAdministrator: Bool, hasHardenedRuntime: Bool, isDebuggable: Bool, weakensRuntime: Bool
    ) {
        self.user = user
        self.isAdministrator = isAdministrator
        self.hasHardenedRuntime = hasHardenedRuntime
        self.isDebuggable = isDebuggable
        self.weakensRuntime = weakensRuntime
    }
}

/// Reads a caller's `CallerFacts` from its running code signature (spec 30-006, D1).
public enum CallerInspector {
    /// The entitlements that make a caller untrusted: each lets another process run code inside it.
    public static let refusedEntitlements = [
        "com.apple.security.get-task-allow",
        "com.apple.security.cs.disable-library-validation",
        "com.apple.security.cs.allow-dyld-environment-variables",
    ]

    /// The code directory flag of the Hardened Runtime (`kSecCodeSignatureRuntime`).
    private static let signatureRuntime: UInt32 = 0x0001_0000
    /// The kernel status bits (`cs_blobs.h`): the Hardened Runtime, `get-task-allow`, and a debugger that attached.
    private static let statusRuntime: UInt32 = 0x0001_0000
    private static let statusGetTaskAllow: UInt32 = 0x0000_0004
    private static let statusDebugged: UInt32 = 0x1000_0000

    /// The facts of the process at the other end of `connection`, read from its running code by process identifier
    /// while it is connected; nil when its code cannot be found or is not validly signed. `NSXPCConnection` offers no
    /// public audit token, and a live process keeps its identifier.
    public static func facts(of connection: NSXPCConnection) -> CallerFacts? {
        let attributes =
            [kSecGuestAttributePid as String: NSNumber(value: connection.processIdentifier)] as CFDictionary
        var code: SecCode?
        guard SecCodeCopyGuestWithAttributes(nil, attributes, [], &code) == errSecSuccess, let code else { return nil }
        return facts(ofCode: code, user: connection.effectiveUserIdentifier)
    }

    /// The facts of this process, as the helper would read them.
    public static func currentProcess() -> CallerFacts? {
        var code: SecCode?
        guard SecCodeCopySelf([], &code) == errSecSuccess, let code else { return nil }
        return facts(ofCode: code, user: geteuid())
    }

    private static func facts(ofCode code: SecCode, user: uid_t) -> CallerFacts? {
        guard SecCodeCheckValidity(code, [], nil) == errSecSuccess else { return nil }
        var information: CFDictionary?
        let flags = SecCSFlags(
            rawValue: kSecCSSigningInformation | kSecCSDynamicInformation | kSecCSRequirementInformation)
        guard
            SecCodeCopySigningInformation(unsafeBitCast(code, to: SecStaticCode.self), flags, &information)
                == errSecSuccess,
            let values = information as? [String: Any]
        else { return nil }
        return facts(fromSigningInformation: values, user: user, isAdministrator: isAdministrator(user))
    }

    /// The facts that the signing information `values` of a running code (`SecCodeCopySigningInformation` with
    /// signing, dynamic and requirement information) give for `user`.
    public static func facts(fromSigningInformation values: [String: Any], user: uid_t, isAdministrator: Bool)
        -> CallerFacts
    {
        let signatureFlags = (values[kSecCodeInfoFlags as String] as? NSNumber)?.uint32Value ?? 0
        let status = (values[kSecCodeInfoStatus as String] as? NSNumber)?.uint32Value ?? 0
        let entitlements = values[kSecCodeInfoEntitlementsDict as String] as? [String: Any] ?? [:]
        let granted = { (key: String) in (entitlements[key] as? Bool) == true }
        return CallerFacts(
            user: user,
            isAdministrator: isAdministrator,
            hasHardenedRuntime: signatureFlags & signatureRuntime != 0 || status & statusRuntime != 0,
            isDebuggable: granted(refusedEntitlements[0]) || status & (statusGetTaskAllow | statusDebugged) != 0,
            weakensRuntime: refusedEntitlements.dropFirst().contains(where: granted))
    }

    /// Whether `user` belongs to the `admin` group, nested groups included, as Directory Services answers.
    public static func isAdministrator(_ user: uid_t) -> Bool {
        var userUUID: uuid_t = (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0)
        var groupUUID: uuid_t = (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0)
        let adminGroup = getgrnam("admin").map { $0.pointee.gr_gid } ?? 80
        guard mbr_uid_to_uuid(user, &userUUID) == 0, mbr_gid_to_uuid(adminGroup, &groupUUID) == 0 else {
            return false
        }
        var member: Int32 = 0
        return mbr_check_membership(&userUUID, &groupUUID, &member) == 0 && member == 1
    }
}

/// Evaluates incoming XPC connections on the helper listener. It serves only `Clarify.app` signed by the helper's own
/// team, run by an administrator, with the Hardened Runtime and none of `CallerInspector.refusedEntitlements`; it
/// fails closed whenever the helper lacks a team signature or the caller's code cannot be read
/// (ADR-CLARIFY-2026-11-30-001, spec 30-001 R1).
public struct HelperConnectionPolicy: Sendable {
    private let appRequirement: String?
    private let pinsRequirement: Bool
    private let inspect: @Sendable (NSXPCConnection) -> CallerFacts?

    public init(
        teamIdentifier: String?, developerIDOnly: Bool = ClarifyHelperService.requiresDeveloperID,
        inspect: @escaping @Sendable (NSXPCConnection) -> CallerFacts? = { CallerInspector.facts(of: $0) }
    ) {
        if let teamIdentifier, !teamIdentifier.isEmpty,
            teamIdentifier.allSatisfy({ $0.isLetter || $0.isNumber })
        {
            appRequirement = ClarifyHelperService.appRequirement(
                teamIdentifier: teamIdentifier, developerIDOnly: developerIDOnly)
        } else {
            appRequirement = nil
        }
        self.pinsRequirement = true
        self.inspect = inspect
    }

    /// A policy that judges callers by `inspect` alone, pinning no signature: the tests' callers are the test runner.
    init(unpinnedForTesting inspect: @escaping @Sendable (NSXPCConnection) -> CallerFacts?) {
        appRequirement = ""
        pinsRequirement = false
        self.inspect = inspect
    }

    /// Whether the helper serves a caller with these facts: an administrator other than root, whose code runs with
    /// the Hardened Runtime and lets no other process in.
    public static func admits(_ facts: CallerFacts) -> Bool {
        facts.user > 0 && facts.isAdministrator && facts.hasHardenedRuntime && !facts.isDebuggable
            && !facts.weakensRuntime
    }

    /// Pins `connection` to `Clarify.app` of the helper's team, after `admits` passed for its caller, and binds the
    /// exported service to the kernel-reported caller UID/GID. `onAccept` runs before the connection resumes.
    public func accept(
        _ connection: NSXPCConnection,
        onAccept: (NSXPCConnection) -> Void = { _ in },
        makeService: (uid_t, gid_t) -> any ClarifyHelperProtocol
    ) -> Bool {
        guard let appRequirement, let facts = inspect(connection), Self.admits(facts) else { return false }
        if pinsRequirement {
            connection.setCodeSigningRequirement(appRequirement)
        }
        connection.exportedInterface = ClarifyHelperService.makeInterface()
        connection.exportedObject = makeService(facts.user, connection.effectiveGroupIdentifier)
        onAccept(connection)
        connection.resume()
        return true
    }
}
