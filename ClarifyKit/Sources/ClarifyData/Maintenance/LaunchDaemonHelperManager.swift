import ClarifyDomain
import ClarifyHelperInterface
import Foundation
import ServiceManagement

/// Manages Clarify's on-demand `SMAppService` launchd daemon (`com.lucasvu-labs.clarify.helper.plist`).
/// Passively reports `.notFound` on unsigned or ad-hoc builds so local tests and snapshots never touch launchd.
public struct LaunchDaemonHelperManager: Sendable {
    private let currentTeam: @Sendable () -> String?
    private let canUseHelper: @Sendable () -> Bool
    private let readStatus: @Sendable () -> SMAppService.Status
    private let performRegister: @Sendable () throws -> Void
    private let performUnregister: @Sendable () async throws -> Void
    private let openLoginItems: @Sendable () -> Void

    public init() {
        self.init(
            currentTeam: SigningIdentity.currentTeamIdentifier,
            canUseHelper: { HelperEligibility.currentProcess },
            readStatus: { SMAppService.daemon(plistName: ClarifyHelperService.plistName).status },
            performRegister: { try SMAppService.daemon(plistName: ClarifyHelperService.plistName).register() },
            performUnregister: {
                try await SMAppService.daemon(plistName: ClarifyHelperService.plistName).unregister()
            },
            openLoginItems: { SMAppService.openSystemSettingsLoginItems() }
        )
    }

    init(
        currentTeam: @escaping @Sendable () -> String?,
        canUseHelper: @escaping @Sendable () -> Bool = { true },
        readStatus: @escaping @Sendable () -> SMAppService.Status,
        performRegister: @escaping @Sendable () throws -> Void,
        performUnregister: @escaping @Sendable () async throws -> Void = {},
        openLoginItems: @escaping @Sendable () -> Void = {}
    ) {
        self.currentTeam = currentTeam
        self.canUseHelper = canUseHelper
        self.readStatus = readStatus
        self.performRegister = performRegister
        self.performUnregister = performUnregister
        self.openLoginItems = openLoginItems
    }

    /// Where the helper stands; `.notFound` also when this build or its user cannot use it: no team signature, no
    /// Hardened Runtime, a debuggable build, or a user who is not an administrator, whom the helper would refuse
    /// (spec 30-006, D8).
    public func status() -> HelperStatus {
        guard currentTeam() != nil, canUseHelper() else { return .notFound }
        switch readStatus() {
        case .enabled: return .enabled
        case .requiresApproval: return .requiresApproval
        case .notFound: return .notFound
        case .notRegistered: return .notRegistered
        @unknown default: return .notRegistered
        }
    }

    public func register() throws {
        guard currentTeam() != nil, canUseHelper() else {
            throw PrivilegedHelperError.unavailable
        }
        try performRegister()
    }

    public func unregister() async throws {
        try await performUnregister()
    }

    public func openApprovalSettings() {
        openLoginItems()
    }
}

/// Whether this process may use the helper: the helper serves only an administrator's Clarify running with the
/// Hardened Runtime and nothing that lets other code in (`HelperConnectionPolicy.admits`). Worked out once per process.
enum HelperEligibility {
    static let currentProcess: Bool = CallerInspector.currentProcess().map(HelperConnectionPolicy.admits) ?? false
}
