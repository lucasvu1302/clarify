import AppKit
import ClarifyDomain
import Foundation

/// The open apps, and the request to quit one, through AppKit: Clarify asks an app to quit as Quit in the Dock does, and
/// never forces it (ADR-CLARIFY-2026-11-30-003). Clarify's own process is never listed nor asked to quit.
public struct RunningAppQuitter: Sendable {
    /// An open app's process: its id, bundle id, name, bundle path and executable path.
    struct OpenApp: Sendable {
        let pid: Int32
        let bundleID: String?
        let name: String
        let path: String?
        var executablePath: String? = nil
        /// Whether it is an app with a Dock icon and windows, rather than a background or menu helper.
        var isRegularApp = true
    }

    /// The open apps, read on the main actor, as AppKit updates them there.
    let openApps: @Sendable () async -> [OpenApp]
    /// Asks the app with this process id to quit.
    let terminate: @Sendable (Int32) async -> Void
    /// Waits between two looks at the open apps.
    let pause: @Sendable (Duration) async -> Void
    /// Whether a bundle is still on the disk, for an open app that carries a target's id from elsewhere.
    let bundleExists: @Sendable (URL) -> Bool

    public init() {
        self.init(
            openApps: {
                let listed = await MainActor.run {
                    NSWorkspace.shared.runningApplications.map {
                        (
                            pid: $0.processIdentifier, bundleID: $0.bundleIdentifier,
                            name: $0.localizedName ?? $0.bundleURL?.deletingPathExtension().lastPathComponent ?? "",
                            bundle: $0.bundleURL, executable: $0.executableURL,
                            isRegular: $0.activationPolicy == .regular
                        )
                    }
                }
                // An app that gives no bundle id is matched by the id its own Info.plist holds, read off the main
                // actor.
                return listed.map {
                    OpenApp(
                        pid: $0.pid,
                        bundleID: $0.bundleID ?? $0.bundle.flatMap(AppBundleInspector.bundleIdentifier(of:)),
                        name: $0.name, path: $0.bundle?.path, executablePath: $0.executable?.path,
                        isRegularApp: $0.isRegular)
                }
            },
            terminate: { pid in
                _ = await MainActor.run { NSRunningApplication(processIdentifier: pid)?.terminate() }
            },
            pause: { try? await Task.sleep(for: $0) },
            bundleExists: { FileManager.default.fileExists(atPath: $0.path) })
    }

    /// A quitter that reads `openApps`, asks through `terminate` and waits through `pause`, for the tests.
    init(
        openApps: @escaping @Sendable () async -> [OpenApp], terminate: @escaping @Sendable (Int32) async -> Void,
        pause: @escaping @Sendable (Duration) async -> Void,
        bundleExists: @escaping @Sendable (URL) -> Bool = { _ in true }
    ) {
        self.openApps = openApps
        self.terminate = terminate
        self.pause = pause
        self.bundleExists = bundleExists
    }

    /// The open apps but Clarify's own process.
    private func otherApps() async -> [OpenApp] {
        let me = ProcessInfo.processInfo.processIdentifier
        return await openApps().filter { $0.pid != me }
    }

    public func runningApps(among bundleIDs: [String]) async -> [RunningApp] {
        let open = await otherApps()
        var listed: Set<String> = []
        return bundleIDs.compactMap { bundleID in
            guard listed.insert(bundleID).inserted else { return nil }
            return open.first { $0.bundleID == bundleID }.map {
                RunningApp(bundleID: bundleID, name: $0.name, path: $0.path)
            }
        }
    }

    /// Asks each open process of the app to quit once, then looks again every 100 ms until none is open, `timeout` has
    /// gone by or the caller's task is cancelled.
    public func quit(_ bundleID: String, timeout: Duration) async -> Bool {
        for app in await otherApps() where app.bundleID == bundleID {
            await terminate(app.pid)
        }
        let step = Duration.milliseconds(100)
        var waited = Duration.zero
        while await otherApps().contains(where: { $0.bundleID == bundleID }) {
            guard waited < timeout, !Task.isCancelled else { return false }
            await pause(step)
            waited += step
        }
        return true
    }

    /// Whether `proc` is a process of `target`'s app (`AppProcessMatch`).
    private func belongs(_ proc: OpenApp, to target: AppBundleTarget) -> Bool {
        AppProcessMatch.belongs(
            processBundleID: proc.bundleID,
            processBundleURL: proc.path.map { URL(fileURLWithPath: $0) },
            executableURL: proc.executablePath.map { URL(fileURLWithPath: $0) },
            to: target,
            bundleExists: bundleExists)
    }

    /// Whether `proc` keeps `target` open: the app's own process or a copy of it, or an app with windows inside it. A
    /// background helper inside the app does not: it is asked to quit with the app, and one that ignores the request or
    /// that launchd starts again never holds the app's removal back.
    private func keepsOpen(_ proc: OpenApp, _ target: AppBundleTarget) -> Bool {
        guard belongs(proc, to: target) else { return false }
        guard !proc.isRegularApp else { return true }
        let ownURL = proc.path.map { URL(fileURLWithPath: $0) } ?? proc.executablePath.map { URL(fileURLWithPath: $0) }
        return ownURL.map { !AppProcessMatch.isInside($0, target) } ?? true
    }

    /// The open copies among `targets`, one entry for each copy: two ticked copies under one bundle id are two entries,
    /// so a closed copy listed first never hides the open one.
    public func runningApps(matching targets: [AppBundleTarget]) async -> [RunningApp] {
        let open = await otherApps()
        var seen: Set<String> = []
        return targets.compactMap { target in
            guard seen.insert(target.bundleURL.standardizedFileURL.path).inserted else { return nil }
            guard let matched = open.first(where: { keepsOpen($0, target) }) else { return nil }
            let name = target.displayName.isEmpty ? matched.name : target.displayName
            return RunningApp(
                bundleID: target.bundleID.isEmpty ? target.bundleURL.path : target.bundleID,
                name: name,
                path: target.bundleURL.path
            )
        }
    }

    public func quit(_ target: AppBundleTarget, timeout: Duration) async -> Bool {
        let matching = await otherApps().filter { belongs($0, to: target) }
        guard !matching.isEmpty else { return true }
        for proc in matching {
            await terminate(proc.pid)
        }
        let step = Duration.milliseconds(100)
        var waited = Duration.zero
        while await otherApps().contains(where: { keepsOpen($0, target) }) {
            guard waited < timeout, !Task.isCancelled else { return false }
            await pause(step)
            waited += step
        }
        return true
    }
}
