import Foundation

/// Where Clarify's privileged background helper stands with launchd and System Settings.
public enum HelperStatus: Sendable, Equatable {
    case notRegistered
    case enabled
    /// Registered via SMAppService, waiting for the user to allow Clarify in Login Items & Extensions.
    case requiresApproval
    /// This build or its user cannot use the helper: its plist is absent from the bundle, the build has no team
    /// signature or Hardened Runtime or lets a debugger attach, or the user is not an administrator.
    case notFound
}
