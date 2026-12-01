import AppKit
import ClarifyDomain
import Darwin
import Foundation
import os

/// Enforces `ADR-WS-2026-10-23-001` so only the earliest live Clarify copy stays running.
public enum SingleCopyLaunch {
    private static let logger = Logger(subsystem: "com.lucasvu-labs.clarify", category: "launch")

    @MainActor
    public static func handOverIfAnotherCopyRuns(bundle: Bundle = .main) {
        if isTestingOrSecondCopyAllowed() { return }
        guard let identifier = bundle.bundleIdentifier,
            identifier == "com.lucasvu-labs.clarify"
        else { return }

        let me = ProcessInfo.processInfo.processIdentifier
        guard let current = runningCopy(processID: me) else { return }

        let listed = NSRunningApplication.runningApplications(withBundleIdentifier: identifier)
            .filter { $0.processIdentifier > 0 && $0.processIdentifier != me }
        let others = listed.compactMap { runningCopy(processID: $0.processIdentifier) }
        guard case .handOver(let targetPID) = SingleCopy.decision(for: current, running: others),
            let running = listed.first(where: { $0.processIdentifier == targetPID })
        else { return }

        logger.notice("Clarify already runs as PID \(targetPID, privacy: .public); handing over activation.")
        NSApplication.shared.yieldActivation(to: running)
        // The link or app this copy was launched to open comes with the application's launch, after this point: the
        // copy keeps it (`handOverOpenedURLs`) and hands it over once launched, instead of ending before reading it.
        pending = HandOver(
            targetPID: targetPID, targetBundleURL: running.bundleURL,
            forward: { urls, app, done in
                let configuration = NSWorkspace.OpenConfiguration()
                configuration.activates = true
                NSWorkspace.shared.open(urls, withApplicationAt: app, configuration: configuration) { _, _ in
                    Task { @MainActor in done() }
                }
                // Ends anyway should LaunchServices never answer.
                DispatchQueue.main.asyncAfter(deadline: .now() + 3) { MainActor.assumeIsolated { done() } }
            },
            reopen: { pid in
                running.activate(from: .current, options: [])
                DistributedNotificationCenter.default().postNotificationName(
                    handOverNotificationName(identifier), object: String(pid), userInfo: nil, deliverImmediately: true)
            },
            end: { exit(0) })
        NotificationCenter.default.addObserver(
            forName: NSApplication.willFinishLaunchingNotification, object: nil, queue: .main
        ) { _ in
            MainActor.assumeIsolated { _ = NSApp.setActivationPolicy(.prohibited) }
        }
        NotificationCenter.default.addObserver(
            forName: NSApplication.didFinishLaunchingNotification, object: nil, queue: .main
        ) { _ in
            // Open events sent with the launch get a moment to arrive, then this copy hands over and ends.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                MainActor.assumeIsolated { pending?.finish() }
            }
        }
    }

    /// A copy that hands over to an earlier one: what it was asked to open goes to that copy, or that copy reopens its
    /// window when there was nothing, then this copy ends.
    @MainActor
    final class HandOver {
        let targetPID: Int32
        let targetBundleURL: URL?
        private(set) var urls: [URL] = []
        private let forward: @MainActor ([URL], URL, @escaping @MainActor () -> Void) -> Void
        private let reopen: @MainActor (Int32) -> Void
        private let end: @MainActor () -> Void
        private var finished = false

        init(
            targetPID: Int32, targetBundleURL: URL?,
            forward: @escaping @MainActor ([URL], URL, @escaping @MainActor () -> Void) -> Void,
            reopen: @escaping @MainActor (Int32) -> Void, end: @escaping @MainActor () -> Void
        ) {
            self.targetPID = targetPID
            self.targetBundleURL = targetBundleURL
            self.forward = forward
            self.reopen = reopen
            self.end = end
        }

        func take(_ opened: [URL]) {
            urls += opened
        }

        func finish() {
            guard !finished else { return }
            finished = true
            guard !urls.isEmpty, let targetBundleURL else {
                reopen(targetPID)
                end()
                return
            }
            forward(urls, targetBundleURL) { [end] in end() }
        }
    }

    /// The hand-over this copy makes, from its launch until it ends.
    @MainActor static var pending: HandOver?

    /// Whether this copy hands over to an earlier one; it then sets up no window of its own.
    @MainActor public static var isHandingOver: Bool { pending != nil }

    /// Keeps `urls`, which this copy was asked to open, for the earlier copy it hands over to, and returns true; returns
    /// false when this copy runs on its own and opens them itself.
    @MainActor
    public static func handOverOpenedURLs(_ urls: [URL]) -> Bool {
        guard let pending else { return false }
        pending.take(urls)
        return true
    }

    public static func observeHandOvers(bundle: Bundle = .main) -> NSObjectProtocol? {
        guard !isTestingOrSecondCopyAllowed(),
            let identifier = bundle.bundleIdentifier,
            identifier == "com.lucasvu-labs.clarify"
        else { return nil }

        return DistributedNotificationCenter.default().addObserver(
            forName: handOverNotificationName(identifier),
            object: String(ProcessInfo.processInfo.processIdentifier),
            queue: .main
        ) { _ in
            sendSelfReopenEvent()
        }
    }

    static func isTestingOrSecondCopyAllowed(
        environment: [String: String] = ProcessInfo.processInfo.environment,
        defaults: UserDefaults = .standard
    ) -> Bool {
        if defaults.bool(forKey: "ClarifySecondCopy") { return true }
        if environment["XCTestConfigurationFilePath"] != nil { return true }
        if environment["XCTestBundlePath"] != nil { return true }
        if NSClassFromString("XCTestCase") != nil { return true }
        return false
    }

    static func runningCopy(processID: Int32) -> RunningCopy? {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var mib = [CTL_KERN, KERN_PROC, KERN_PROC_PID, processID]
        guard sysctl(&mib, u_int(mib.count), &info, &size, nil, 0) == 0,
            size > 0,
            info.kp_proc.p_stat != SZOMB
        else { return nil }
        let start = info.kp_proc.p_starttime
        let timestamp = TimeInterval(start.tv_sec) + TimeInterval(start.tv_usec) / 1_000_000
        return RunningCopy(processID: processID, started: Date(timeIntervalSince1970: timestamp))
    }

    private static func handOverNotificationName(_ identifier: String) -> Notification.Name {
        Notification.Name("\(identifier).reopen")
    }

    private static func sendSelfReopenEvent() {
        let event = NSAppleEventDescriptor(
            eventClass: AEEventClass(kCoreEventClass),
            eventID: AEEventID(kAEReopenApplication),
            targetDescriptor: .currentProcess(),
            returnID: AEReturnID(kAutoGenerateReturnID),
            transactionID: AETransactionID(kAnyTransactionID)
        )
        _ = try? event.sendEvent(options: .noReply, timeout: 5)
    }
}
