import ClarifyDomain
import Foundation
import Testing

@Suite("SingleCopy, TrashEventDebouncer & DeepLink")
struct SystemIntegrationsMergeTests {
    @Test func singleCopyKeepsEarliestProcessAndBreaksTiesByPID() {
        let t0 = Date(timeIntervalSince1970: 1_000)
        let t1 = Date(timeIntervalSince1970: 1_005)
        let earlier = RunningCopy(processID: 400, started: t0)
        let later = RunningCopy(processID: 405, started: t1)

        #expect(SingleCopy.decision(for: later, running: [earlier, later]) == .handOver(to: 400))
        #expect(SingleCopy.decision(for: earlier, running: [earlier, later]) == .run)

        // Tie at exact start time: lower PID wins so both copies never quit simultaneously
        let tieLow = RunningCopy(processID: 300, started: t0)
        let tieHigh = RunningCopy(processID: 301, started: t0)
        #expect(SingleCopy.decision(for: tieHigh, running: [tieLow, tieHigh]) == .handOver(to: 300))
        #expect(SingleCopy.decision(for: tieLow, running: [tieLow, tieHigh]) == .run)
    }

    @Test func trashEventDebouncerCoalescesBurstsRespectsMaxWaitAndRemembersRecentApps() {
        var debouncer = TrashEventDebouncer(quietPeriod: 1.2, maximumWait: 3.5, memory: 300)
        let t0 = Date(timeIntervalSince1970: 10_000)
        let appA = URL(fileURLWithPath: "/Users/test/.Trash/Alpha.app")
        let appB = URL(fileURLWithPath: "/Users/test/.Trash/Beta.app")
        let appC = URL(fileURLWithPath: "/Users/test/.Trash/Gamma.app")

        #expect(debouncer.receive(appA, at: t0) == .flush(at: t0.addingTimeInterval(1.2)))
        // Duplicate within 5-minute memory window is ignored
        #expect(debouncer.receive(appA, at: t0.addingTimeInterval(0.4)) == .ignore)
        // Second distinct app extends quiet window
        #expect(debouncer.receive(appB, at: t0.addingTimeInterval(1.0)) == .flush(at: t0.addingTimeInterval(2.2)))
        // Third app arriving at >= maximumWait forces immediate flush
        #expect(debouncer.receive(appC, at: t0.addingTimeInterval(3.6)) == .flushNow)
        #expect(debouncer.flush() == [appA, appB, appC])
        #expect(!debouncer.hasPending)

        // Forget allows reporting again when user chose Keep
        debouncer.forget(appA)
        #expect(debouncer.receive(appA, at: t0.addingTimeInterval(10)) == .flush(at: t0.addingTimeInterval(11.2)))
    }

    @Test func trashAppPathFindsOutermostAppBundleAndDetectsTrashComponents() {
        let nested = "/Users/test/.Trash/Studio.app/Contents/Plugins/Helper.app/Contents/Info.plist"
        #expect(TrashAppPath.appBundle(containing: nested)?.path == "/Users/test/.Trash/Studio.app")
        #expect(TrashAppPath.isInTrash(URL(fileURLWithPath: "/Users/test/.Trash/Studio.app")))
        #expect(TrashAppPath.isInTrash(URL(fileURLWithPath: "/Volumes/Work/.Trashes/501/Studio.app")))
        #expect(!TrashAppPath.isInTrash(URL(fileURLWithPath: "/Applications/Studio.app")))
    }

    @Test func clarifyDeepLinkParsesSchemeRoutesActionsAndFileAppBundles() throws {
        #expect(
            DeepLink.parse(try #require(URL(string: "clarify://scan")))
                == .section(.checkup, startScan: true))
        #expect(
            DeepLink.parse(try #require(URL(string: "clarify://extensions")))
                == .upkeepExtensions)
        #expect(
            DeepLink.parse(try #require(URL(string: "clarify://default-apps")))
                == .appsTab(.defaultApps))
        #expect(
            DeepLink.parse(try #require(URL(string: "clarify://reset?bundleId=com.example.Studio")))
                == .applicationAction(bundleID: "com.example.Studio", reset: true))
        #expect(
            DeepLink.parse(try #require(URL(string: "clarify://uninstall?bundleId=com.example.Studio")))
                == .applicationAction(bundleID: "com.example.Studio", reset: false))

        let appFile = URL(fileURLWithPath: "/Applications/Studio.app")
        #expect(DeepLink.parse(appFile) == .inspectApplicationBundle(appFile))

        // Negative: non-.app file or unknown host returns nil
        #expect(DeepLink.parse(URL(fileURLWithPath: "/tmp/notes.txt")) == nil)
        #expect(DeepLink.parse(try #require(URL(string: "clarify://unknown-route"))) == nil)
    }

    /// Each module opens by its own name (SPEC-CLARIFY-2026-12-01-001 R4); ProductNameTests checks that the
    /// routes the modules had before open nothing.
    @Test func theDeepLinkRoutesNameEachModuleByItsOwnName() throws {
        let routes: [(String, DeepLink.Section)] = [
            ("checkup", .checkup), ("junk-sweep", .junkSweep), ("junk", .junkSweep), ("security", .security),
            ("upkeep", .upkeep), ("file-review", .fileReview), ("storage-map", .storageMap),
            ("cloud-files", .cloudFiles), ("cloud", .cloudFiles), ("quick-tools", .quickTools), ("tools", .quickTools),
            ("live-monitor", .liveMonitor), ("monitor", .liveMonitor),
        ]
        for (route, section) in routes {
            #expect(
                DeepLink.parse(try #require(URL(string: "clarify://\(route)"))) == .section(section, startScan: false),
                "\(route)")
        }
        #expect(DeepLink.parse(try #require(URL(string: "clarify://apps"))) == .appsTab(.uninstaller))
    }
}
