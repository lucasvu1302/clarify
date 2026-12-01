import Foundation

/// Tells which apps are open and asks one to quit, for the steps that clean files an app keeps open: the user is asked
/// first, and those files stay while the app is open (ADR-CLARIFY-2026-11-30-003).
public protocol AppQuitting: Sendable {
    /// The open apps among `bundleIDs`, one for each distinct bundle id, in the order of `bundleIDs`.
    func runningApps(among bundleIDs: [String]) async -> [RunningApp]
    /// Asks every open app with `bundleID` to quit, as Quit in the Dock does, then waits up to `timeout` for them to end,
    /// and returns whether none is open afterwards; it stops waiting, and returns false, when the caller's task is
    /// cancelled. An app can refuse, or ask its user first.
    func quit(_ bundleID: String, timeout: Duration) async -> Bool
    /// The open apps matching `targets` by bundle identifier, nested helper path or AppTranslocation path.
    func runningApps(matching targets: [AppBundleTarget]) async -> [RunningApp]
    /// Politely asks every open process matching `target` to quit via `terminate()`, never `forceTerminate()`.
    func quit(_ target: AppBundleTarget, timeout: Duration) async -> Bool
}

extension AppQuitting {
    public func runningApps(matching targets: [AppBundleTarget]) async -> [RunningApp] {
        await runningApps(among: targets.map(\.bundleID))
    }

    public func quit(_ target: AppBundleTarget, timeout: Duration) async -> Bool {
        await quit(target.bundleID, timeout: timeout)
    }
}
