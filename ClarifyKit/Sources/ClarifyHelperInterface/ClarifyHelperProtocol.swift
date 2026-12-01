import ClarifyDomain
import Darwin
import Foundation
import Security

/// The XPC contract between Clarify and its on-demand root helper (`com.lucasvu-labs.clarify.helper`).
/// Every argument uses Foundation primitives for `NSXPCInterface`, and every removal stages items into `/private/var/tmp`
/// owned by the caller's kernel-verified UID/GID so the app moves them into the user's Trash (`ADR-CLARIFY-2026-10-29-001`).
/// The helper serves only an administrator's Clarify running with the Hardened Runtime and nothing that lets another
/// process drive it (`HelperConnectionPolicy`).
@objc(ClarifyHelperProtocol)
public protocol ClarifyHelperProtocol {
    /// Replies with the identity of the running helper, the hash of its code directory, which the app compares with the
    /// helper it embeds before it sends anything else, so a helper left running from before an update is never used.
    func helperVersion(withReply reply: @escaping @Sendable (String) -> Void)

    /// Stages one `PrivilegedPathPolicy`-allowed item into `/private/var/tmp` and gives ownership to the caller. With
    /// `unloadingDaemon`, the item is a third-party daemon's plist in `/Library/LaunchDaemons`: the helper unloads its job
    /// first, and loads it again when the plist stays where it was.
    /// Replies `(stagedPath, nil)` once staged, `(nil, reason)` while the item is where it was, and
    /// `(stagedPath, reason)` when it could neither be given to the caller nor put back and waits at `stagedPath`.
    func stageItemForTrash(
        atPath path: String,
        allowSymlink: Bool,
        unloadingDaemon: Bool,
        withReply reply: @escaping @Sendable (String?, String?) -> Void
    )

    /// Stages the entries of `coresymbolicationd`'s cache into `/private/var/tmp`, gives them to the caller and restarts the daemon.
    /// When only some entries moved before an error, replies with `(stagedPath, reason)` so moved entries still reach the Trash.
    func stageSymbolCache(withReply reply: @escaping @Sendable (String?, String?) -> Void)

    /// Enables or disables the job of a third-party daemon by its plist in `/Library/LaunchDaemons`, whose label the
    /// helper reads itself; enabling also loads the job and disabling unloads it.
    func setDaemonEnabled(plistPath: String, enabled: Bool, withReply reply: @escaping @Sendable (String?) -> Void)

    /// Runs a fixed maintenance task (`ClarifyHelperTaskKey`) as root; replies with `nil` on success or a failure reason.
    func runMaintenanceTask(_ taskKey: String, withReply reply: @escaping @Sendable (String?) -> Void)
}

/// Fixed task keys accepted by `ClarifyHelperProtocol.runMaintenanceTask(_:withReply:)`.
public enum ClarifyHelperTaskKey {
    public static let flushDNS = "flushDNS"
    public static let rebuildSpotlight = "rebuildSpotlight"
}

public enum ClarifyHelperService {
    /// launchd label, Mach service name, executable name and code-signing identifier of the root helper.
    public static let machServiceName = "com.lucasvu-labs.clarify.helper"
    /// The launchd plist inside `Clarify.app/Contents/Library/LaunchDaemons` registered by `SMAppService.daemon`.
    public static let plistName = "com.lucasvu-labs.clarify.helper.plist"
    /// The only client bundle identifier allowed to talk to the helper.
    public static let appBundleIdentifier = "com.lucasvu-labs.clarify"

    /// Pins Developer ID OIDs whenever the running binary itself carries a Developer ID Application certificate, and
    /// otherwise pins by Apple CA, bundle identifier and Team ID (`subject.OU`) so Apple Development builds work in
    /// both Debug and Release on the owner's Mac while unsigned/ad-hoc builds still fail closed (ADR-CLARIFY-2026-11-30-001).
    public static var requiresDeveloperID: Bool {
        SigningIdentity.currentHasDeveloperID()
    }

    public static func makeInterface() -> NSXPCInterface {
        NSXPCInterface(with: ClarifyHelperProtocol.self)
    }

    /// The identity of the running process's code: the hash of its code directory, in hexadecimal; nil when unsigned.
    public static func runningIdentity() -> String? {
        var code: SecCode?
        guard SecCodeCopySelf([], &code) == errSecSuccess, let code else { return nil }
        var staticCode: SecStaticCode?
        guard SecCodeCopyStaticCode(code, [], &staticCode) == errSecSuccess, let staticCode else { return nil }
        return identity(of: staticCode)
    }

    /// The identity of the code at `executable`, as `runningIdentity()` gives it for a process started from it.
    public static func identity(ofExecutableAt executable: URL) -> String? {
        var staticCode: SecStaticCode?
        guard SecStaticCodeCreateWithPath(executable as CFURL, [], &staticCode) == errSecSuccess, let staticCode else {
            return nil
        }
        return identity(of: staticCode)
    }

    private static func identity(of staticCode: SecStaticCode) -> String? {
        var information: CFDictionary?
        guard
            SecCodeCopySigningInformation(staticCode, SecCSFlags(rawValue: kSecCSSigningInformation), &information)
                == errSecSuccess,
            let values = information as? [String: Any],
            let unique = values[kSecCodeInfoUnique as String] as? Data, !unique.isEmpty
        else { return nil }
        return unique.map { String(format: "%02x", $0) }.joined()
    }

    /// What the helper demands of every XPC caller: `Clarify.app` signed by the same Apple team.
    public static func appRequirement(teamIdentifier: String, developerIDOnly: Bool = requiresDeveloperID) -> String {
        requirement(identifier: appBundleIdentifier, teamIdentifier: teamIdentifier, developerIDOnly: developerIDOnly)
    }

    /// What `Clarify.app` demands of the helper before trusting its XPC replies.
    public static func helperRequirement(teamIdentifier: String, developerIDOnly: Bool = requiresDeveloperID) -> String
    {
        requirement(identifier: machServiceName, teamIdentifier: teamIdentifier, developerIDOnly: developerIDOnly)
    }

    private static func requirement(identifier: String, teamIdentifier: String, developerIDOnly: Bool) -> String {
        let sanitizedTeam = teamIdentifier.filter { $0.isLetter || $0.isNumber }
        var text = "anchor apple generic and identifier \"\(identifier)\""
        text += " and certificate leaf[subject.OU] = \"\(sanitizedTeam)\""
        if developerIDOnly {
            text += " and certificate 1[field.1.2.840.113635.100.6.2.6] exists"
            text += " and certificate leaf[field.1.2.840.113635.100.6.1.13] exists"
        }
        return text
    }
}

public enum SigningIdentity {
    private static let developerIDCertificateRequirement =
        "anchor apple generic"
        + " and certificate 1[field.1.2.840.113635.100.6.2.6] exists"
        + " and certificate leaf[field.1.2.840.113635.100.6.1.13] exists"

    /// Returns the Apple Team Identifier of the running process's code signature, or `nil` for unsigned / ad-hoc builds.
    public static func currentTeamIdentifier() -> String? {
        var code: SecCode?
        guard SecCodeCopySelf([], &code) == errSecSuccess, let code else { return nil }
        var staticCode: SecStaticCode?
        guard SecCodeCopyStaticCode(code, [], &staticCode) == errSecSuccess, let staticCode else { return nil }
        return teamIdentifier(of: staticCode)
    }

    /// Returns the Apple Team Identifier recorded in `staticCode`, or `nil` when unsigned, ad-hoc or self-signed.
    public static func teamIdentifier(of staticCode: SecStaticCode) -> String? {
        var information: CFDictionary?
        let flags = SecCSFlags(rawValue: kSecCSSigningInformation)
        guard SecCodeCopySigningInformation(staticCode, flags, &information) == errSecSuccess,
            let values = information as? [String: Any],
            let team = values[kSecCodeInfoTeamIdentifier as String] as? String,
            !team.isEmpty
        else { return nil }
        return team
    }

    /// Returns `true` when `staticCode` is validly signed with an Apple Developer ID Application certificate chain.
    public static func hasDeveloperIDCertificate(_ staticCode: SecStaticCode) -> Bool {
        var requirement: SecRequirement?
        guard
            SecRequirementCreateWithString(
                developerIDCertificateRequirement as CFString, [], &requirement) == errSecSuccess,
            let requirement
        else {
            return false
        }
        let flags = SecCSFlags(rawValue: kSecCSDoNotValidateResources)
        return SecStaticCodeCheckValidity(staticCode, flags, requirement) == errSecSuccess
    }

    /// Returns `true` when the running process itself is signed with an Apple Developer ID Application certificate.
    public static func currentHasDeveloperID() -> Bool {
        var code: SecCode?
        guard SecCodeCopySelf([], &code) == errSecSuccess, let code else { return false }
        var staticCode: SecStaticCode?
        guard SecCodeCopyStaticCode(code, [], &staticCode) == errSecSuccess, let staticCode else { return false }
        return hasDeveloperIDCertificate(staticCode)
    }
}
