import ClarifyDomain
import Foundation
import Testing

@testable import ClarifyData

/// `RunningAppQuitter` reads the open apps and asks one to quit through AppKit, so these tests hand it a list of open
/// apps that a request to quit changes, and a pause that does not wait: they never ask a real app to quit.
@Suite("RunningAppQuitter")
struct RunningAppQuitterTests {
    /// The open apps, the processes asked to quit and the pauses taken; an app in `quitting` leaves when asked.
    private final class Apps: @unchecked Sendable {
        private let lock = NSLock()
        private var open: [RunningAppQuitter.OpenApp]
        private let quitting: Set<Int32>
        private var asked: [Int32] = []
        private var paused: [Duration] = []

        init(_ open: [RunningAppQuitter.OpenApp], quitting: Set<Int32>) {
            self.open = open
            self.quitting = quitting
        }

        var terminated: [Int32] { lock.withLock { asked } }
        var pauses: [Duration] { lock.withLock { paused } }

        /// Records a pause another quitter took.
        func record(_ duration: Duration) {
            lock.withLock { paused.append(duration) }
        }

        var quitter: RunningAppQuitter {
            RunningAppQuitter(
                openApps: { self.lock.withLock { self.open } },
                terminate: { pid in
                    self.lock.withLock {
                        self.asked.append(pid)
                        if self.quitting.contains(pid) { self.open.removeAll { $0.pid == pid } }
                    }
                },
                pause: { duration in self.lock.withLock { self.paused.append(duration) } })
        }
    }

    private static let chrome = RunningAppQuitter.OpenApp(
        pid: 11, bundleID: "com.google.Chrome", name: "Google Chrome", path: "/Applications/Google Chrome.app")
    private static let chromeHelper = RunningAppQuitter.OpenApp(
        pid: 12, bundleID: "com.google.Chrome", name: "Google Chrome", path: "/Applications/Google Chrome.app")
    private static let safari = RunningAppQuitter.OpenApp(
        pid: 21, bundleID: "com.apple.Safari", name: "Safari", path: "/Applications/Safari.app")
    private static let tool = RunningAppQuitter.OpenApp(pid: 31, bundleID: nil, name: "tool", path: nil)

    /// Of the open apps, only those asked about are listed, once each, in the order asked (spec 30-015, R1.c).
    @Test func onlyTheAppsAskedAboutAreListed() async {
        let apps = Apps([Self.tool, Self.safari, Self.chrome, Self.chromeHelper], quitting: [])

        let listed = await apps.quitter.runningApps(among: ["com.google.Chrome", "com.example.closed"])

        #expect(
            listed == [
                RunningApp(
                    bundleID: "com.google.Chrome", name: "Google Chrome", path: "/Applications/Google Chrome.app")
            ])
    }

    /// Quit asks every open process of the app to quit, once, and says the app is gone once none is open (spec 30-015,
    /// R1.a).
    @Test func quitAsksEachProcessOnceAndSaysTheAppIsGone() async {
        let apps = Apps([Self.safari, Self.chrome, Self.chromeHelper], quitting: [11, 12])

        let gone = await apps.quitter.quit("com.google.Chrome", timeout: .seconds(1))

        #expect(gone)
        #expect(apps.terminated == [11, 12])
        #expect(await apps.quitter.runningApps(among: ["com.apple.Safari"]).map(\.name) == ["Safari"])
    }

    /// An app that stays open past the timeout is reported open, after a bounded wait, and asked to quit only once
    /// (spec 30-015, R1.b).
    @Test func anAppThatStaysOpenIsReportedOpen() async {
        let apps = Apps([Self.chrome], quitting: [])

        let gone = await apps.quitter.quit("com.google.Chrome", timeout: .milliseconds(300))

        #expect(!gone)
        #expect(apps.terminated == [11])
        #expect(apps.pauses == [.milliseconds(100), .milliseconds(100), .milliseconds(100)])
    }

    /// A bundle id asked about twice is listed once, as the prompt shows one row for each app (spec 30-015, R1.c).
    @Test func eachAppIsListedOnce() async {
        let apps = Apps([Self.chrome, Self.safari], quitting: [])

        let listed = await apps.quitter.runningApps(
            among: ["com.google.Chrome", "com.apple.Safari", "com.google.Chrome"])

        #expect(listed.map(\.bundleID) == ["com.google.Chrome", "com.apple.Safari"])
    }

    /// A quit whose caller is cancelled stops waiting at its next look and reports the app open: it makes no more looks
    /// than one pause allows (spec 30-015, R1.b).
    @Test func aCancelledQuitStopsWaiting() async {
        let apps = Apps([Self.chrome], quitting: [])
        let quitter = RunningAppQuitter(
            openApps: { [Self.chrome] }, terminate: { _ in },
            pause: { duration in
                apps.record(duration)
                withUnsafeCurrentTask { $0?.cancel() }
            })

        let gone = await Task { await quitter.quit("com.google.Chrome", timeout: .seconds(1)) }.value

        #expect(!gone)
        #expect(apps.pauses == [.milliseconds(100)])
    }

    /// Clarify never lists itself as open and never asks itself to quit, whatever a step asks about (lane B, UR3).
    @Test func clarifyNeverListsOrQuitsItself() async {
        let me = ProcessInfo.processInfo.processIdentifier
        let clarify = RunningAppQuitter.OpenApp(
            pid: me, bundleID: "com.lucasvu-labs.clarify", name: "Clarify", path: "/Applications/Clarify.app")
        let apps = Apps([clarify], quitting: [me])
        let target = AppBundleTarget(
            bundleID: "com.lucasvu-labs.clarify", bundleURL: URL(fileURLWithPath: "/Applications/Clarify.app"),
            displayName: "Clarify")

        #expect(await apps.quitter.runningApps(matching: [target]).isEmpty)
        #expect(await apps.quitter.runningApps(among: ["com.lucasvu-labs.clarify"]).isEmpty)
        #expect(await apps.quitter.quit(target, timeout: .milliseconds(200)))
        #expect(await apps.quitter.quit("com.lucasvu-labs.clarify", timeout: .milliseconds(200)))
        #expect(apps.terminated.isEmpty)
    }

    /// A background helper inside the app does not keep the app open: it alone does not list the app, and Quit says
    /// the app is gone once the app's own process has quit, though the helper ignores the request (lane B, UR13).
    @Test func aBackgroundHelperAloneDoesNotKeepTheAppOpen() async {
        let main = RunningAppQuitter.OpenApp(
            pid: 41, bundleID: "com.vendor.Sync", name: "Sync", path: "/Applications/Sync.app",
            executablePath: "/Applications/Sync.app/Contents/MacOS/Sync")
        let helper = RunningAppQuitter.OpenApp(
            pid: 42, bundleID: "com.vendor.Sync.LoginHelper", name: "Sync Helper",
            path: "/Applications/Sync.app/Contents/Library/LoginItems/Sync Helper.app",
            executablePath:
                "/Applications/Sync.app/Contents/Library/LoginItems/Sync Helper.app/Contents/MacOS/Sync Helper",
            isRegularApp: false)
        let target = AppBundleTarget(
            bundleID: "com.vendor.Sync", bundleURL: URL(fileURLWithPath: "/Applications/Sync.app"), displayName: "Sync")
        let apps = Apps([main, helper], quitting: [41])

        let gone = await apps.quitter.quit(target, timeout: .seconds(1))

        #expect(gone)
        #expect(apps.terminated == [41, 42])
        #expect(apps.pauses.isEmpty)
        #expect(await apps.quitter.runningApps(matching: [target]).isEmpty)
    }

    /// Two ticked copies share a bundle id: the copy that is open is listed though the other comes first, and each open
    /// copy is listed on its own (lane B, review F1).
    @Test func eachOpenCopyIsListedThoughAnotherCopyComesFirst() async {
        let xcode = RunningAppQuitter.OpenApp(
            pid: 51, bundleID: "com.apple.dt.Xcode", name: "Xcode", path: "/Applications/Xcode.app",
            executablePath: "/Applications/Xcode.app/Contents/MacOS/Xcode")
        let beta = RunningAppQuitter.OpenApp(
            pid: 52, bundleID: "com.apple.dt.Xcode", name: "Xcode", path: "/Applications/Xcode-beta.app",
            executablePath: "/Applications/Xcode-beta.app/Contents/MacOS/Xcode")
        let targets = [
            AppBundleTarget(
                bundleID: "com.apple.dt.Xcode", bundleURL: URL(fileURLWithPath: "/Applications/Xcode-beta.app"),
                displayName: "Xcode-beta"),
            AppBundleTarget(
                bundleID: "com.apple.dt.Xcode", bundleURL: URL(fileURLWithPath: "/Applications/Xcode.app"),
                displayName: "Xcode"),
        ]

        let one = await Apps([xcode], quitting: []).quitter.runningApps(matching: targets)
        let both = await Apps([xcode, beta], quitting: []).quitter.runningApps(matching: targets)

        #expect(one.map(\.path) == ["/Applications/Xcode.app"])
        #expect(both.map(\.path) == ["/Applications/Xcode-beta.app", "/Applications/Xcode.app"])
    }

    /// An app that is not open is gone at once: nothing is asked to quit and nothing waits.
    @Test func anAppThatIsNotOpenIsGoneAtOnce() async {
        let apps = Apps([Self.safari], quitting: [])

        let gone = await apps.quitter.quit("com.google.Chrome", timeout: .seconds(1))

        #expect(gone)
        #expect(apps.terminated.isEmpty)
        #expect(apps.pauses.isEmpty)
    }
}
