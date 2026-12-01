import Foundation

/// Quits Clarify and opens it again, so a new language reaches all of it, its menus and permission prompts too.
public protocol AppRelaunching: Sendable {
    /// Arranges for Clarify to open again once it has quit, then quits. When that cannot be arranged it throws, and
    /// Clarify keeps running.
    @MainActor func relaunch() throws
}
