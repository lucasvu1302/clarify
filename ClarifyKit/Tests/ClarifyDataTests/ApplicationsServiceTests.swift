import ClarifyDomain
import Foundation
import Testing

@testable import ClarifyData

/// `ApplicationsService` reads the home, `/Applications`, `/System/Applications` and `/Library`, asks Spotlight and
/// fetches update feeds, so these tests hand it temporary folders, a fake Spotlight and a fake fetch: they never read
/// the owner's folders or reach the network. Sizes are what APFS allocates, in blocks of 4 KiB.
@Suite("ApplicationsService")
struct ApplicationsServiceTests {
    /// Answers the service's requests from a table of bodies by URL, each after its delay, and records each request
    /// and how many waited at once.
    private final class FakeFetch: @unchecked Sendable {
        private let lock = NSLock()
        private var recorded: [URLRequest] = []
        private var waiting = 0
        private var mostWaiting = 0
        private let bodies: [String: String]
        private let delays: [String: Duration]

        init(_ bodies: [String: String] = [:], delays: [String: Duration] = [:]) {
            self.bodies = bodies
            self.delays = delays
        }

        var requests: [URLRequest] { lock.withLock { recorded } }

        /// The most requests that waited for their answers at once.
        var mostAtOnce: Int { lock.withLock { mostWaiting } }

        func fetch(_ request: URLRequest) async throws -> (Data, URLResponse) {
            let url = try #require(request.url)
            lock.withLock {
                recorded.append(request)
                waiting += 1
                mostWaiting = max(mostWaiting, waiting)
            }
            defer { lock.withLock { waiting -= 1 } }
            if let delay = delays[url.absoluteString] {
                try await Task.sleep(for: delay)
            }
            guard let body = bodies[url.absoluteString] else { throw URLError(.notConnectedToInternet) }
            let response = try #require(HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil))
            return (Data(body.utf8), response)
        }
    }

    /// The folders Spotlight was asked about.
    private final class SpotlightLog: @unchecked Sendable {
        private let lock = NSLock()
        private var recorded: [URL] = []

        var roots: [URL] { lock.withLock { recorded } }

        func ask(_ root: URL, answer: [URL]) -> [URL] {
            lock.withLock { recorded.append(root) }
            return answer
        }
    }

    /// The home, the applications folder, the system's applications folder and the library, under `folder`.
    private static func roots(in folder: TemporaryFolder) throws -> ApplicationsService.Roots {
        for name in ["home", "Applications", "System/Applications", "Library"] {
            try FileManager.default.createDirectory(
                at: folder.url.appendingPathComponent(name), withIntermediateDirectories: true)
        }
        return ApplicationsService.Roots(
            home: folder.url.appendingPathComponent("home"),
            applications: folder.url.appendingPathComponent("Applications"),
            systemApplications: folder.url.appendingPathComponent("System/Applications"),
            library: folder.url.appendingPathComponent("Library"))
    }

    private static func service(
        _ roots: ApplicationsService.Roots, fetch: FakeFetch = FakeFetch(), selfBundleID: String? = nil,
        spotlight: @escaping @Sendable (URL) -> [URL] = { _ in [] },
        lastUsed: @escaping @Sendable (URL) -> Date? = { _ in nil },
        installedApps: @escaping @Sendable () -> [URL]? = { [] },
        runningBundleIDs: @escaping @Sendable () -> [String] = { [] }
    ) -> ApplicationsService {
        ApplicationsService(
            roots: roots, fetch: { try await fetch.fetch($0) }, selfBundleID: selfBundleID, spotlight: spotlight,
            lastUsed: lastUsed, installedApps: installedApps, runningBundleIDs: runningBundleIDs,
            trashMover: .refusing)
    }

    /// Writes a property list at `path`.
    private static func plist(_ folder: TemporaryFolder, _ path: String, _ values: [String: Any]) throws {
        let url = try folder.file(path, bytes: 0)
        try PropertyListSerialization.data(fromPropertyList: values, format: .xml, options: 0).write(to: url)
    }

    /// Writes an app bundle at `path` whose Info.plist holds `info`, with files of the given sizes in `Contents`.
    private static func app(
        _ folder: TemporaryFolder, _ path: String, _ info: [String: String], files: [String: Int] = [:]
    ) throws {
        try plist(folder, path + "/Contents/Info.plist", info)
        for (name, bytes) in files {
            try folder.file(path + "/Contents/" + name, bytes: bytes)
        }
    }

    /// `url`'s path inside `folder`, whether the walk went through `/var` or through `/private/var`, which it links to.
    private static func relative(_ url: URL, in folder: TemporaryFolder) -> String {
        let bases = [folder.url.path, "/private" + folder.url.path]
        let base = bases.first { url.path.hasPrefix($0 + "/") }
        return base.map { String(url.path.dropFirst($0.count + 1)) } ?? url.path
    }

    // MARK: - Installed apps

    /// Each app as one line: where it is, its id, name, version, vendor, size and service files, and its update.
    private static func describe(_ app: InstalledAppInfo, in folder: TemporaryFolder) -> String {
        let releaseDate = app.updateReleaseDate.map { date in
            abs(date.timeIntervalSinceNow) < 600 ? "now" : String(Int(date.timeIntervalSince1970))
        }
        return [
            relative(app.bundleURL, in: folder), app.bundleIdentifier, app.displayName, app.version, app.vendor,
            String(app.totalSizeBytes), app.serviceFiles.map { relative($0, in: folder) }.joined(separator: ","),
            String(app.hasUpdateAvailable), String(app.isAppStore), app.updateNewVersion ?? "-", releaseDate ?? "-",
            app.updateSizeBytes.map(String.init) ?? "-", app.updateReleaseNotes ?? "-",
        ].joined(separator: "|")
    }

    /// The apps come from the applications folder, the home's and the library's Application Support. Their updates
    /// come from the App Store lookup and the Sparkle feed named in the home's preferences, through the fetch, and never
    /// from another app's update cache in the home, which says D has version 9 (spec 024, R1.a); a Sparkle update has no release
    /// date, as the feed's is not read (R1.c). Apple's apps and Clarify itself are never looked up. Each update stays
    /// with its app though the slow feed answers last, and apps of one size keep the order they were found in.
    @Test func installedAppsComeFromTheRootsAndTheirUpdatesFromTheFetch() async throws {
        let folder = try TemporaryFolder()
        let roots = try Self.roots(in: folder)
        try Self.app(
            folder, "Applications/A.app",
            ["CFBundleIdentifier": "com.test.a", "CFBundleShortVersionString": "1.0", "CFBundleName": "Alpha"],
            files: ["MacOS/A": 40_000])
        try Self.plist(
            folder, "home/Library/Preferences/com.test.a.plist", ["SUFeedURL": "https://feeds.invalid/a.xml"])
        try folder.file("home/Library/Caches/com.test.a/cache.db", bytes: 10_000)
        try Self.app(
            folder, "home/Applications/B.app",
            ["CFBundleIdentifier": "com.test.b", "CFBundleShortVersionString": "1.0", "CFBundleName": "Beta"],
            files: ["_MASReceipt/receipt": 100])
        try Self.app(
            folder, "Library/Application Support/Vendor/C.app",
            [
                "CFBundleIdentifier": "com.apple.c", "CFBundleShortVersionString": "1.0",
                "SUFeedURL": "https://feeds.invalid/c.xml",
            ])
        try Self.app(
            folder, "Applications/D.app",
            [
                "CFBundleIdentifier": "com.test.d", "CFBundleShortVersionString": "1.0",
                "SUFeedURL": "https://feeds.invalid/d.xml",
            ],
            files: ["MacOS/D": 8_000])
        let cacheFolder = "home/Library/Caches/com.macpaw.CleanMyMac5/fsCachedData"
        let cache = try folder.file("\(cacheFolder)/0", bytes: 0)
        try Data(
            (#"{"data":[{"bundle_id":"COM.TEST.D","latest_short_version":"9","release_date":1700000000,"size":777,"#
                + #""description":"Cached notes"}]}"#).utf8
        ).write(to: cache)
        try folder.file("\(cacheFolder)/short", bytes: 3)
        try folder.file("\(cacheFolder)/folder/inner", bytes: 100)
        let unreadable = try folder.file("\(cacheFolder)/unreadable", bytes: 0)
        try Data(#"{"data":[{"bundle_id":"com.test.b","latest_short_version":"7"}]}"#.utf8).write(to: unreadable)
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: unreadable.path)
        try Self.app(
            folder, "Applications/E.app",
            [
                "CFBundleIdentifier": "Com.Test.Self", "CFBundleShortVersionString": "1.0",
                "SUFeedURL": "https://feeds.invalid/e.xml",
            ])
        try Self.app(
            folder, "home/Applications/F.app",
            ["CFBundleIdentifier": "com.test.f", "CFBundleShortVersionString": "1.0"],
            files: ["MacOS/F": 57_000])
        let fetch = FakeFetch(
            [
                "https://feeds.invalid/a.xml":
                    #"<rss><channel><item><title>Alpha 2.0</title><enclosure url="https://feeds.invalid/a.zip" "#
                    + #"sparkle:version="200" sparkle:shortVersionString="2.0" length="12345"/></item></channel></rss>"#,
                "https://itunes.apple.com/lookup?bundleId=com.test.b":
                    #"{"resultCount":1,"results":[{"version":"3.0","currentVersionReleaseDate":"2026-01-02T03:04:05Z","#
                    + #""fileSizeBytes":"999","releaseNotes":"Fixes"}]}"#,
            ], delays: ["https://feeds.invalid/a.xml": .milliseconds(300)])

        let apps = await Self.service(roots, fetch: fetch, selfBundleID: "COM.test.SELF")
            .scanInstalledApplications(onProgress: nil)

        #expect(
            apps.map { Self.describe($0, in: folder) } == [
                "Applications/A.app|com.test.a|Alpha|1.0|Test|61440|home/Library/Caches/com.test.a,"
                    + "home/Library/Preferences/com.test.a.plist|true|false|2.0|-|12345|-",
                "home/Applications/F.app|com.test.f|F|1.0|Test|61440||false|false|-|-|-|-",
                "Applications/D.app|com.test.d|D|1.0|Test|12288||false|false|-|-|-|-",
                "home/Applications/B.app|com.test.b|Beta|1.0|Test|8192||true|true|3.0|1767323045|999|Fixes",
                "Applications/E.app|Com.Test.Self|E|1.0|Test|4096||false|false|-|-|-|-",
                "Library/Application Support/Vendor/C.app|com.apple.c|C|1.0|Apple|4096||false|false|-|-|-|-",
            ])
        let requests = fetch.requests
        #expect(
            requests.compactMap { $0.url?.absoluteString }.sorted() == [
                "https://feeds.invalid/a.xml", "https://feeds.invalid/d.xml",
                "https://itunes.apple.com/lookup?bundleId=com.test.b",
            ])
        let feed = try #require(requests.first { $0.url?.host == "feeds.invalid" })
        #expect(feed.cachePolicy == .reloadIgnoringLocalCacheData)
        #expect(feed.timeoutInterval == 10)
        #expect(feed.value(forHTTPHeaderField: "User-Agent") == "Sparkle/2.0")
        let lookup = try #require(requests.first { $0.url?.host == "itunes.apple.com" })
        #expect(lookup.cachePolicy == .useProtocolCachePolicy)
        #expect(lookup.timeoutInterval == 10)
        #expect(lookup.value(forHTTPHeaderField: "User-Agent") == nil)
    }

    /// Up to six update checks wait on the network at once, and each answer stays with its app: forty apps whose
    /// feeds answer after 50 ms each get their own version.
    @Test func upToSixUpdateChecksWaitAtOnce() async throws {
        let folder = try TemporaryFolder()
        let roots = try Self.roots(in: folder)
        var bodies: [String: String] = [:]
        var delays: [String: Duration] = [:]
        for index in 0..<40 {
            let feed = "https://feeds.invalid/\(index).xml"
            try Self.app(
                folder, "Applications/App\(index).app",
                [
                    "CFBundleIdentifier": "com.test.app\(index)", "CFBundleShortVersionString": "1.0",
                    "SUFeedURL": feed,
                ])
            bodies[feed] = #"<enclosure sparkle:shortVersionString="2."# + String(index) + #"" length="1"/>"#
            delays[feed] = .milliseconds(50)
        }
        let fetch = FakeFetch(bodies, delays: delays)
        let clock = ContinuousClock()
        let start = clock.now

        let apps = await Self.service(roots, fetch: fetch).scanInstalledApplications(onProgress: nil)

        print("40 update checks answering after 50 ms: \(clock.now - start), at most \(fetch.mostAtOnce) at once")
        #expect(fetch.mostAtOnce == 6)
        #expect(
            Dictionary(uniqueKeysWithValues: apps.map { ($0.bundleIdentifier, $0.updateNewVersion ?? "-") })
                == Dictionary(uniqueKeysWithValues: (0..<40).map { ("com.test.app\($0)", "2.\($0)") }))
    }

    /// An update check waits up to 10 seconds for its server. Feeds on the owner's Mac took up to 1.9 s on their own, so
    /// the 2 s of before timed some out with six checks at once and a network filter in the way (-1001, 2026-10-30).
    @Test func anUpdateCheckWaitsTenSecondsForItsServer() async throws {
        let folder = try TemporaryFolder()
        let roots = try Self.roots(in: folder)
        let feed = "https://feeds.invalid/slow.xml"
        try Self.app(
            folder, "Applications/Slow.app",
            ["CFBundleIdentifier": "com.test.slow", "CFBundleShortVersionString": "1.0", "SUFeedURL": feed])
        let fetch = FakeFetch([feed: #"<enclosure sparkle:shortVersionString="1.0" length="1"/>"#])

        _ = await Self.service(roots, fetch: fetch).scanInstalledApplications(onProgress: nil)

        #expect(fetch.requests.count == 1)
        #expect(fetch.requests.first?.timeoutInterval == 10)
    }

    /// A check whose request fails leaves its app not checked, never up to date, while an app whose feed answers with
    /// no newer version is checked and has no update (ADR-CLARIFY-2026-10-29-004).
    @Test func anAppWhoseCheckFailsIsNotChecked() async throws {
        let folder = try TemporaryFolder()
        let roots = try Self.roots(in: folder)
        let answered = "https://feeds.invalid/answered.xml"
        try Self.app(
            folder, "Applications/Answered.app",
            ["CFBundleIdentifier": "com.test.answered", "CFBundleShortVersionString": "1.0", "SUFeedURL": answered])
        try Self.app(
            folder, "Applications/Silent.app",
            [
                "CFBundleIdentifier": "com.test.silent", "CFBundleShortVersionString": "1.0",
                "SUFeedURL": "https://feeds.invalid/silent.xml",
            ])
        let fetch = FakeFetch([answered: #"<enclosure sparkle:shortVersionString="0.9" length="1"/>"#])

        let apps = await Self.service(roots, fetch: fetch).scanInstalledApplications(onProgress: nil)
        let byID = Dictionary(uniqueKeysWithValues: apps.map { ($0.bundleIdentifier, $0) })

        let silent = try #require(byID["com.test.silent"])
        let checked = try #require(byID["com.test.answered"])
        #expect(silent.updateCheckFailed)
        #expect(!silent.hasUpdateAvailable)
        #expect(!checked.updateCheckFailed)
        #expect(!checked.hasUpdateAvailable)
    }

    /// The same holds for an app from the App Store: when its lookup does not answer, the app is not checked, and when
    /// it answers with no newer version, the app is checked and has no update.
    @Test func anAppStoreAppWhoseLookupFailsIsNotChecked() async throws {
        let folder = try TemporaryFolder()
        let roots = try Self.roots(in: folder)
        for id in ["silent", "answered"] {
            try Self.app(
                folder, "Applications/\(id).app",
                ["CFBundleIdentifier": "com.test.\(id)", "CFBundleShortVersionString": "1.0"],
                files: ["_MASReceipt/receipt": 100])
        }
        let fetch = FakeFetch([
            "https://itunes.apple.com/lookup?bundleId=com.test.answered": #"{"results":[{"version":"1.0"}]}"#
        ])

        let apps = await Self.service(roots, fetch: fetch).scanInstalledApplications(onProgress: nil)
        let byID = Dictionary(uniqueKeysWithValues: apps.map { ($0.bundleIdentifier, $0) })

        let silent = try #require(byID["com.test.silent"])
        let checked = try #require(byID["com.test.answered"])
        #expect(silent.isAppStore)
        #expect(silent.updateCheckFailed)
        #expect(!checked.updateCheckFailed)
        #expect(!checked.hasUpdateAvailable)
    }

    /// The version an app's own updater skipped does not hide a newer one from Clarify, which keeps skips in its own
    /// store: an app at 6 (build 600) whose preferences skip build 700 is offered 8 (build 800) (lane B, UR5, UR23).
    @Test func anAppsOwnSkippedVersionDoesNotHideANewerUpdate() async throws {
        let folder = try TemporaryFolder()
        let roots = try Self.roots(in: folder)
        let feed = "https://feeds.invalid/skipped.xml"
        try Self.app(
            folder, "Applications/Skipper.app",
            [
                "CFBundleIdentifier": "com.test.skipper", "CFBundleShortVersionString": "6", "CFBundleVersion": "600",
                "SUFeedURL": feed,
            ])
        try Self.plist(folder, "home/Library/Preferences/com.test.skipper.plist", ["SUSkippedVersion": "700"])
        let fetch = FakeFetch([
            feed:
                #"<rss><channel><item><enclosure sparkle:version="800" sparkle:shortVersionString="8" length="9"/></item></channel></rss>"#
        ])

        let apps = await Self.service(roots, fetch: fetch).scanInstalledApplications(onProgress: nil)

        let app = try #require(apps.first)
        #expect(app.hasUpdateAvailable)
        #expect(app.updateNewVersion == "8")
    }

    /// An app on the Updater's Ignore List, under the key Settings saves it with, is not checked and has no update
    /// (lane B, UL8).
    @Test func anAppOnTheUpdatersIgnoreListIsNotChecked() async throws {
        let folder = try TemporaryFolder()
        let roots = try Self.roots(in: folder)
        let feed = "https://feeds.invalid/ignored.xml"
        try Self.app(
            folder, "Applications/Ignored.app",
            ["CFBundleIdentifier": "com.test.ignored", "CFBundleShortVersionString": "1.0", "SUFeedURL": feed])
        let fetch = FakeFetch([feed: #"<enclosure sparkle:shortVersionString="2.0" length="1"/>"#])
        // The path as the scan lists it, through /private where the temporary folder's /var leads.
        let listed = try FileManager.default.contentsOfDirectory(
            at: roots.applications, includingPropertiesForKeys: nil)
        let ignored = try #require(listed.first { $0.lastPathComponent == "Ignored.app" }).standardized.path
        let service = ApplicationsService(
            roots: roots, fetch: { try await fetch.fetch($0) }, selfBundleID: nil, spotlight: { _ in [] },
            lastUsed: { _ in nil }, installedApps: { [] }, runningBundleIDs: { [] },
            ignoreList: { IgnoreList([IgnoreList.updaterCategory: [ignored]]) }, trashMover: .refusing)

        let apps = await service.scanInstalledApplications(onProgress: nil)

        #expect(fetch.requests.isEmpty)
        #expect(apps.first?.hasUpdateAvailable == false)
    }

    /// A feed that is not https with a host is never fetched, and its app is not checked rather than up to date
    /// (lane B, UR14; ADR-CLARIFY-2026-10-29-004).
    @Test(arguments: ["http://feeds.invalid/plain.xml", "file:///private/var/tmp/feed.xml"])
    func aFeedThatIsNotHTTPSIsNeverFetched(_ feed: String) async throws {
        let folder = try TemporaryFolder()
        let roots = try Self.roots(in: folder)
        try Self.app(
            folder, "Applications/Plain.app",
            ["CFBundleIdentifier": "com.test.plain", "CFBundleShortVersionString": "1.0", "SUFeedURL": feed])
        let fetch = FakeFetch([feed: #"<enclosure sparkle:shortVersionString="2.0" length="1"/>"#])

        let apps = await Self.service(roots, fetch: fetch).scanInstalledApplications(onProgress: nil)

        #expect(fetch.requests.isEmpty)
        #expect(apps.first?.updateCheckFailed == true)
        #expect(apps.first?.hasUpdateAvailable == false)
    }

    /// A scan that checks no update fetches nothing, and lists every app with no update and not failed, for a caller
    /// that only counts the apps (lane B, for CountInstalledAppsIntent).
    @Test func aScanWithoutUpdateChecksFetchesNothing() async throws {
        let folder = try TemporaryFolder()
        let roots = try Self.roots(in: folder)
        let feed = "https://feeds.invalid/quiet.xml"
        try Self.app(
            folder, "Applications/Quiet.app",
            ["CFBundleIdentifier": "com.test.quiet", "CFBundleShortVersionString": "1.0", "SUFeedURL": feed])
        try Self.app(
            folder, "Applications/Store.app",
            ["CFBundleIdentifier": "com.test.store", "CFBundleShortVersionString": "1.0"],
            files: ["_MASReceipt/receipt": 100])
        let fetch = FakeFetch([feed: #"<enclosure sparkle:shortVersionString="2.0" length="1"/>"#])

        let apps = await Self.service(roots, fetch: fetch).scanInstalledApplications(
            onProgress: nil, checkingUpdates: false)

        #expect(fetch.requests.isEmpty)
        #expect(Set(apps.map(\.bundleIdentifier)) == ["com.test.quiet", "com.test.store"])
        #expect(apps.allSatisfy { !$0.hasUpdateAvailable && !$0.updateCheckFailed })
    }

    /// A feed's or lookup's body is read up to 5 MB and no further: a longer one stops the read with an error, a
    /// shorter one comes whole (lane B, UR14).
    @Test func aBodyIsReadUpToItsLimit() async throws {
        func stream(_ count: Int) -> AsyncStream<UInt8> {
            AsyncStream { continuation in
                for _ in 0..<count { continuation.yield(0x41) }
                continuation.finish()
            }
        }
        #expect(ApplicationsService.maximumFeedBytes == 5 * 1024 * 1024)
        let whole = try await ApplicationsService.collect(stream(10), limit: 10)
        #expect(whole.count == 10)
        await #expect(throws: URLError.self) {
            _ = try await ApplicationsService.collect(stream(11), limit: 10)
        }
    }

    /// Measuring a folder for Expert Mode does not hold the service: another of its calls, as a removal is, answers
    /// while the measure still runs (lane B, UA17; SPEC-CLARIFY-2026-11-30-004 R9.b).
    @Test func aFolderMeasureDoesNotHoldTheService() async throws {
        final class Measure: @unchecked Sendable {
            let lock = NSLock()
            var started = false
            let release = DispatchSemaphore(value: 0)
        }
        let folder = try TemporaryFolder()
        let roots = try Self.roots(in: folder)
        let measure = Measure()
        let service = ApplicationsService(
            roots: roots, fetch: { _ in throw URLError(.notConnectedToInternet) }, selfBundleID: nil,
            spotlight: { _ in [] }, lastUsed: { _ in nil }, installedApps: { [] }, runningBundleIDs: { [] },
            trashMover: .refusing,
            folderItems: { _ in
                measure.lock.withLock { measure.started = true }
                measure.release.wait()
                return []
            })

        let folderURL = folder.url
        let missing = folder.url.appendingPathComponent("None.app")
        let load = Task { await service.loadFolderItems(in: folderURL) }
        for _ in 0..<100 where !measure.lock.withLock({ measure.started }) {
            try await Task.sleep(for: .milliseconds(20))
        }
        let answeredFirst = await withTaskGroup(of: Bool.self) { group in
            group.addTask {
                _ = await service.inspectApplication(at: missing)
                return true
            }
            group.addTask {
                try? await Task.sleep(for: .seconds(2))
                measure.release.signal()
                return false
            }
            let first = await group.next() ?? false
            measure.release.signal()
            group.cancelAll()
            return first
        }
        _ = await load.value

        #expect(answeredFirst)
    }

    /// No app has a feed written into the service: Navicat Premium, which names no feed, is not looked up (spec 024,
    /// R1.b).
    @Test func noAppHasAFeedWrittenIntoTheService() async throws {
        let folder = try TemporaryFolder()
        let roots = try Self.roots(in: folder)
        try Self.app(
            folder, "Applications/Navicat Premium.app",
            ["CFBundleIdentifier": "com.navicat.NavicatPremium", "CFBundleShortVersionString": "17.0"])
        let fetch = FakeFetch()

        let apps = await Self.service(roots, fetch: fetch).scanInstalledApplications(onProgress: nil)

        #expect(apps.map(\.bundleIdentifier) == ["com.navicat.NavicatPremium"])
        #expect(fetch.requests.isEmpty)
    }

    /// An app's last-use date is the one Spotlight gives for its bundle, and nil when Spotlight has none, never the
    /// bundle's modification date (spec 024, R2.a).
    @Test func anAppWasLastUsedWhenSpotlightSays() async throws {
        let folder = try TemporaryFolder()
        let roots = try Self.roots(in: folder)
        try Self.app(folder, "Applications/A.app", ["CFBundleIdentifier": "com.test.a"], files: ["MacOS/A": 8_000])
        try Self.app(folder, "Applications/B.app", ["CFBundleIdentifier": "com.test.b"])
        let opened = Date(timeIntervalSince1970: 1_735_689_600)

        let apps = await Self.service(
            roots, lastUsed: { $0.lastPathComponent == "A.app" ? opened : nil }
        ).scanInstalledApplications(onProgress: nil)

        #expect(apps.map(\.bundleIdentifier) == ["com.test.a", "com.test.b"])
        #expect(apps.map(\.lastUsedDate) == [opened, nil])
    }

    /// The scan keeps the measured size of an app's bundle and of each of its own files, the sizes its total adds up
    /// (spec 024, R3.c).
    @Test func anAppKeepsTheSizeOfEachOfItsFiles() async throws {
        let folder = try TemporaryFolder()
        let roots = try Self.roots(in: folder)
        try Self.app(folder, "Applications/A.app", ["CFBundleIdentifier": "com.test.a"], files: ["MacOS/A": 40_000])
        try folder.file("home/Library/Caches/com.test.a/cache.db", bytes: 10_000)
        try folder.file("home/Library/Preferences/com.test.a.plist", bytes: 100)

        let apps = await Self.service(roots).scanInstalledApplications(onProgress: nil)

        let app = try #require(apps.first)
        let sizes = Dictionary(
            uniqueKeysWithValues: app.fileSizes.map { (Self.relative($0.key, in: folder), $0.value) })
        #expect(
            sizes == [
                "Applications/A.app": 45_056, "home/Library/Caches/com.test.a": 12_288,
                "home/Library/Preferences/com.test.a.plist": 4_096,
            ])
        #expect(app.totalSizeBytes == 61_440)
    }

    // MARK: - Leftovers

    /// Each leftover as one line: its id, size and name, and its files inside `folder`.
    private static func describe(_ groups: [LeftoverGroup], in folder: TemporaryFolder) -> [String] {
        groups.map { group in
            [
                group.expectedBundleID, String(group.totalSizeBytes), group.displayName,
                group.serviceFiles.map { relative($0, in: folder) }.joined(separator: ","),
            ].joined(separator: "|")
        }
    }

    /// Every path under `folder`, to show that a scan wrote nothing.
    private static func paths(in folder: TemporaryFolder) -> [String] {
        let walk = FileManager.default.enumerator(at: folder.url, includingPropertiesForKeys: nil)
        return (walk?.allObjects as? [URL] ?? []).map { relative($0, in: folder) }.sorted()
    }

    /// A container or preference is left over when no installed app owns it: the ids passed in and those of the apps
    /// in the five application folders, by the matcher, case aside. Apple's, groups' and preferences whose names are
    /// not bundle ids are never listed, and a name holding one of the five words of before is matched like any other.
    /// Each app's files make one group, counting what they measure, an empty preference 0 bytes; largest first, then
    /// by id from Z to A (spec 019, R2; spec 2026-10-30-013, R4 and R6).
    @Test func leftoversAreWhatNoInstalledAppOwns() async throws {
        let folder = try TemporaryFolder()
        let roots = try Self.roots(in: folder)
        try Self.app(folder, "System/Applications/Tool.app", ["CFBundleIdentifier": "org.system.tool"])
        try Self.app(folder, "Applications/Thing.app", ["CFBundleIdentifier": "net.thing.app"])
        try Self.app(folder, "home/Applications/Mine.app", ["CFBundleIdentifier": "me.mine.app"])
        try Self.app(folder, "Library/Application Support/Agent.app", ["CFBundleIdentifier": "dev.agent.core"])
        try Self.app(folder, "home/Library/Application Support/Helper.app", ["CFBundleIdentifier": "io.helper.agent"])
        for container in [
            "org.system.tool", "NET.Thing.App.Helper", "me.mine.app", "io.helper.agent.xpc", "com.installed.app.share",
            "com.apple.x", "group.org.orphan",
        ] {
            try folder.file("home/Library/Containers/\(container)/Data/file", bytes: 1_000)
        }
        try folder.file("home/Library/Containers/org.orphan.tool/Data/file", bytes: 10_000)
        try FileManager.default.createDirectory(
            at: folder.url.appendingPathComponent("home/Library/Containers/org.empty.tool"),
            withIntermediateDirectories: true)
        for preference in [
            "org.orphan.tool.plist", "org.orphan.other.plist", "Dev.Agent.Core.plist", "net.thing.app.plist",
            "com.installed.other.plist", "com.termius.x.plist", "com.apple.finder.plist", "group.com.apple.y.plist",
            "nodot.plist", "org.orphan.tool.txt",
        ] {
            try folder.file("home/Library/Preferences/\(preference)", bytes: 100)
        }
        try folder.file("home/Library/Preferences/org.empty.thing.plist", bytes: 0)

        let groups = try #require(
            await Self.service(roots).scanOrphanLeftovers(allInstalledBundleIDs: ["com.installed.app"]))

        #expect(
            Self.describe(groups, in: folder) == [
                "org.orphan.tool|16384|tool|home/Library/Containers/org.orphan.tool/Data,"
                    + "home/Library/Preferences/org.orphan.tool.plist",
                "org.orphan.other|4096|other|home/Library/Preferences/org.orphan.other.plist",
                "com.termius.x|4096|termius|home/Library/Preferences/com.termius.x.plist",
                "org.empty.thing|0|thing|home/Library/Preferences/org.empty.thing.plist",
            ])
        #expect(
            groups.first?.subcategories.map { "\($0.title)|\($0.sizeBytes)" } == [
                "Container|12288", "Preferences|4096",
            ])
    }

    /// An app's files are looked for in the eleven places of the user's Library that keep them under its bundle id,
    /// each place a subcategory of the measured size of its files, and nowhere else: not in Group Containers, the
    /// LaunchAgents or the Library of the system. The scan writes nothing (spec 2026-10-30-013, R1.a, R1.b, INV1).
    @Test func leftoversComeFromEveryPlaceAnAppKeepsFilesUnderItsID() async throws {
        let folder = try TemporaryFolder()
        let roots = try Self.roots(in: folder)
        let places: [(path: String, bytes: Int)] = [
            ("Containers/org.orphan.tool/Data/file", 4_000),
            ("Application Support/org.orphan.tool/state", 8_000),
            ("Caches/org.orphan.tool/cache.db", 12_000),
            ("Preferences/org.orphan.tool.plist", 100),
            ("Preferences/ByHost/org.orphan.tool.0A1B2C3D-4E5F-6A7B-8C9D-0E1F2A3B4C5D.plist", 100),
            ("Saved Application State/org.orphan.tool.savedState/window.data", 16_000),
            ("HTTPStorages/org.orphan.tool/httpstorages.sqlite", 20_000),
            ("WebKit/org.orphan.tool/WebsiteData/store", 24_000),
            ("Cookies/org.orphan.tool.binarycookies", 28_000),
            ("Logs/org.orphan.tool/app.log", 32_000),
            ("Application Scripts/org.orphan.tool/script.scpt", 36_000),
        ]
        for place in places {
            try folder.file("home/Library/" + place.path, bytes: place.bytes)
        }
        for elsewhere in [
            "home/Library/Group Containers/org.orphan.tool/file", "home/Library/LaunchAgents/org.orphan.tool.plist",
            "Library/Application Support/org.orphan.tool/file", "Library/Preferences/org.orphan.tool.plist",
            "Library/Caches/org.orphan.tool/file",
        ] {
            try folder.file(elsewhere, bytes: 1_000)
        }
        let before = Self.paths(in: folder)

        let groups = try #require(await Self.service(roots).scanOrphanLeftovers(allInstalledBundleIDs: []))

        #expect(
            Self.describe(groups, in: folder) == [
                "org.orphan.tool|192512|tool|"
                    + [
                        "Containers/org.orphan.tool/Data", "Application Support/org.orphan.tool",
                        "Caches/org.orphan.tool", "Preferences/org.orphan.tool.plist",
                        "Preferences/ByHost/org.orphan.tool.0A1B2C3D-4E5F-6A7B-8C9D-0E1F2A3B4C5D.plist",
                        "Saved Application State/org.orphan.tool.savedState", "HTTPStorages/org.orphan.tool",
                        "WebKit/org.orphan.tool", "Cookies/org.orphan.tool.binarycookies", "Logs/org.orphan.tool",
                        "Application Scripts/org.orphan.tool",
                    ].map { "home/Library/" + $0 }.joined(separator: ",")
            ])
        #expect(
            groups.first?.subcategories.map { "\($0.title)|\($0.sizeBytes)" } == [
                "Application Scripts|36864", "Application Support|8192", "Caches|12288", "Container|4096",
                "Cookies|28672", "Logs|32768", "Preferences|8192", "Saved State|16384", "Web Data|45056",
            ])
        #expect(Self.paths(in: folder) == before)
    }

    /// Only names shaped like a bundle id count, whose first label is a country's two letters or a common top-level
    /// domain: an app's name, a domain written forwards, a log file, an app group, a team's folder, Apple's, a hidden
    /// name, a link and what the safety policy protects, Clarify's own files, are never listed (spec 2026-10-30-013,
    /// R2.a).
    @Test func onlyNamesShapedLikeABundleIDAreListed() async throws {
        let folder = try TemporaryFolder()
        let roots = try Self.roots(in: folder)
        for path in [
            "Containers/zoom.us/Data/file", "Containers/com.apple.x/Data/file", "Containers/group.org.x/Data/file",
            "Preferences/zoom.us.plist", "Preferences/nodot.plist", "Preferences/com.apple.y.plist",
            "Preferences/.org.hidden.plist", "Application Support/Slack/state",
            "Application Support/UBF8T346G9.Office/x",
            "Logs/fsck_hfs.log", "Caches/.org.hidden/cache", "Caches/systemgroup.com.apple.x/cache",
            "Caches/com.lucasvu-labs.clarify/cache",
        ] {
            try folder.file("home/Library/" + path, bytes: 1_000)
        }
        let target = try folder.file("elsewhere/org.link.tool/file", bytes: 1_000)
        try FileManager.default.createSymbolicLink(
            at: folder.url.appendingPathComponent("home/Library/Application Support/org.link.tool"),
            withDestinationURL: target.deletingLastPathComponent())

        let groups = try #require(await Self.service(roots).scanOrphanLeftovers(allInstalledBundleIDs: []))

        #expect(Self.describe(groups, in: folder) == [])
    }

    /// The apps installed are found wherever they are: an app Spotlight alone knows, the bundles inside an installed
    /// app (an extension, a login item, an XPC service, a helper), an app that runs and Clarify itself keep their
    /// files out; an app Spotlight finds in the Trash does not (spec 2026-10-30-013, R3).
    @Test func appsInstalledAnywhereKeepTheirFilesOut() async throws {
        let folder = try TemporaryFolder()
        let roots = try Self.roots(in: folder)
        try Self.app(folder, "Volumes/X/Apps/Far.app", ["CFBundleIdentifier": "net.far.app"])
        try Self.app(folder, "home/.Trash/Gone.app", ["CFBundleIdentifier": "com.gone.app"])
        try Self.app(folder, "Applications/Alpha.app", ["CFBundleIdentifier": "com.alpha.app"])
        for (path, id) in [
            ("Applications/Alpha.app/Contents/PlugIns/Share.appex", "io.beta.share"),
            ("Applications/Alpha.app/Contents/Library/LoginItems/Login.app", "net.gamma.login"),
            ("Applications/Alpha.app/Contents/XPCServices/Service.xpc", "me.delta.service"),
            ("Applications/Alpha.app/Contents/Frameworks/Alpha Helper.app", "co.epsilon.helper"),
            ("Volumes/X/Apps/Far.app/Contents/PlugIns/Far.appex", "de.far.extension"),
        ] {
            try Self.plist(folder, path + "/Contents/Info.plist", ["CFBundleIdentifier": id])
        }
        for path in [
            "Containers/net.far.app/Data/file", "Preferences/net.far.app.plist", "Containers/io.beta.share/Data/file",
            "Caches/net.gamma.login/cache", "Caches/me.delta.service/cache", "Logs/co.epsilon.helper/log",
            "Containers/de.far.extension/Data/file", "Caches/dev.run.app/cache", "Preferences/dev.run.app.plist",
            "Preferences/dev.clarify.test.plist", "Caches/dev.clarify.test/cache", "Containers/com.gone.app/Data/file",
        ] {
            try folder.file("home/Library/" + path, bytes: 1_000)
        }
        let apps = [
            folder.url.appendingPathComponent("Volumes/X/Apps/Far.app"),
            folder.url.appendingPathComponent("home/.Trash/Gone.app"),
        ]

        let groups = try #require(
            await Self.service(
                roots, selfBundleID: "dev.clarify.test", installedApps: { apps }, runningBundleIDs: { ["dev.run.app"] }
            ).scanOrphanLeftovers(allInstalledBundleIDs: []))

        #expect(
            Self.describe(groups, in: folder) == ["com.gone.app|4096|app|home/Library/Containers/com.gone.app/Data"])
    }

    /// When Spotlight cannot list the apps on this Mac, the scan cannot tell a leftover from a live app's files, so it
    /// lists nothing and says so, whatever the folders hold (spec 2026-10-30-013, R8.a).
    @Test func aLeftoverScanThatCannotListTheAppsListsNothing() async throws {
        let folder = try TemporaryFolder()
        let roots = try Self.roots(in: folder)
        try folder.file("home/Library/Caches/org.orphan.tool/cache", bytes: 10_000)

        let listed = await Self.service(roots).scanOrphanLeftovers(allInstalledBundleIDs: [])
        let unlisted = await Self.service(roots, installedApps: { nil }).scanOrphanLeftovers(allInstalledBundleIDs: [])

        #expect(listed?.map(\.expectedBundleID) == ["org.orphan.tool"])
        #expect(unlisted == nil)
    }

    /// Spotlight lists no app when mdfind could not start, ended with an error or printed no path, and otherwise
    /// each path it printed (spec 2026-10-30-013, R8.a).
    @Test func spotlightListsNoAppWhenItFailsOrFindsNone() {
        let paths = Data("/Applications/A.app\n/Volumes/X/B.app\n".utf8)

        #expect(ApplicationsService.listedApps(from: nil) == nil)
        #expect(ApplicationsService.listedApps(from: (status: 1, output: paths)) == nil)
        #expect(ApplicationsService.listedApps(from: (status: 0, output: Data())) == nil)
        #expect(
            ApplicationsService.listedApps(from: (status: 0, output: paths))?.map(\.path) == [
                "/Applications/A.app", "/Volumes/X/B.app",
            ])
    }

    /// An app in a folder of an applications folder, as Setapp's and vendors' are, counts as installed though
    /// Spotlight did not list it (spec 2026-10-30-013, R3.f).
    @Test func appsInFoldersOfTheApplicationsFoldersAreInstalled() async throws {
        let folder = try TemporaryFolder()
        let roots = try Self.roots(in: folder)
        try Self.app(folder, "Applications/Setapp/Thing.app", ["CFBundleIdentifier": "io.thing.app"])
        try Self.app(folder, "home/Applications/Vendor/Suite/Tool.app", ["CFBundleIdentifier": "de.vendor.tool"])
        for path in [
            "Application Support/io.thing.app/state", "Caches/de.vendor.tool/cache", "Logs/org.orphan.tool/log",
        ] {
            try folder.file("home/Library/" + path, bytes: 1_000)
        }

        let groups = try #require(await Self.service(roots).scanOrphanLeftovers(allInstalledBundleIDs: []))

        #expect(Self.describe(groups, in: folder) == ["org.orphan.tool|4096|tool|home/Library/Logs/org.orphan.tool"])
    }

    /// A name is no longer taken for an installed app's because it holds, or is held in, an installed id, nor for
    /// holding one of the five words of before; the vendor of an installed app still keeps its other files out
    /// (spec 2026-10-30-013, R4).
    @Test func noWordAndNoPartOfAnIDKeepsAFileOut() async throws {
        let folder = try TemporaryFolder()
        let roots = try Self.roots(in: folder)
        for path in [
            "Preferences/com.termius.mac.plist", "Containers/ch.protonvpn.mac/Data/file", "Caches/com.adguard.x/cache",
            "Logs/pl.maketheweb.cleanshotx/log", "Preferences/com.hyperconnect.app.plist", "Preferences/com.foo.plist",
            "Preferences/net.my.com.foobar.app.plist", "Caches/com.foobar.other/cache",
        ] {
            try folder.file("home/Library/" + path, bytes: 1_000)
        }

        let groups = try #require(
            await Self.service(roots).scanOrphanLeftovers(allInstalledBundleIDs: ["com.foobar.app"]))

        #expect(
            Self.describe(groups, in: folder).sorted() == [
                "ch.protonvpn.mac|4096|protonvpn|home/Library/Containers/ch.protonvpn.mac/Data",
                "com.adguard.x|4096|adguard|home/Library/Caches/com.adguard.x",
                "com.foo|4096|foo|home/Library/Preferences/com.foo.plist",
                "com.hyperconnect.app|4096|app|home/Library/Preferences/com.hyperconnect.app.plist",
                "com.termius.mac|4096|termius|home/Library/Preferences/com.termius.mac.plist",
                "net.my.com.foobar.app|4096|app|home/Library/Preferences/net.my.com.foobar.app.plist",
                "pl.maketheweb.cleanshotx|4096|cleanshotx|home/Library/Logs/pl.maketheweb.cleanshotx",
            ])
    }

    /// A leftover is listed at what it measures, however large, and at 0 bytes when its files take nothing; a
    /// container with nothing in it, or whose entries cannot be read, is not listed (spec 2026-10-30-013, R5).
    @Test func aLeftoverIsListedWhateverItsSize() async throws {
        let folder = try TemporaryFolder()
        let roots = try Self.roots(in: folder)
        try folder.file("home/Library/Containers/org.big.tool/Data/blob", bytes: 52_428_800)
        try FileManager.default.createDirectory(
            at: folder.url.appendingPathComponent("home/Library/Containers/org.zero.tool/Data"),
            withIntermediateDirectories: true)
        try FileManager.default.createDirectory(
            at: folder.url.appendingPathComponent("home/Library/Containers/org.empty.tool"),
            withIntermediateDirectories: true)
        let locked = try folder.file("home/Library/Containers/org.locked.tool/Data/file", bytes: 1_000)
            .deletingLastPathComponent().deletingLastPathComponent()
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: locked.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: locked.path) }

        let groups = try #require(await Self.service(roots).scanOrphanLeftovers(allInstalledBundleIDs: []))

        #expect(
            Self.describe(groups, in: folder) == [
                "org.big.tool|52428800|tool|home/Library/Containers/org.big.tool/Data",
                "org.zero.tool|0|tool|home/Library/Containers/org.zero.tool/Data",
            ])
    }

    /// The files of one app make one leftover: an id that starts with another listed id and a dot joins it, while an
    /// id that only starts with the same letters is a leftover of its own. A preference kept for one Mac is named
    /// after its id, without the Mac's (spec 2026-10-30-013, R6.a).
    @Test func eachAppsFilesMakeOneLeftover() async throws {
        let folder = try TemporaryFolder()
        let roots = try Self.roots(in: folder)
        try folder.file("home/Library/Containers/org.orphan.tool/Data/file", bytes: 1_000)
        try folder.file("home/Library/Caches/org.orphan.tool.helper/cache", bytes: 5_000)
        try folder.file("home/Library/Logs/org.orphan.toolkit/log", bytes: 9_000)
        try folder.file(
            "home/Library/Preferences/ByHost/org.lone.tool.0A1B2C3D-4E5F-6A7B-8C9D-0E1F2A3B4C5D.plist", bytes: 13_000)

        let groups = try #require(await Self.service(roots).scanOrphanLeftovers(allInstalledBundleIDs: []))

        #expect(
            Self.describe(groups, in: folder) == [
                "org.lone.tool|16384|tool|"
                    + "home/Library/Preferences/ByHost/org.lone.tool.0A1B2C3D-4E5F-6A7B-8C9D-0E1F2A3B4C5D.plist",
                "org.orphan.toolkit|12288|toolkit|home/Library/Logs/org.orphan.toolkit",
                "org.orphan.tool|12288|tool|home/Library/Containers/org.orphan.tool/Data,"
                    + "home/Library/Caches/org.orphan.tool.helper",
            ])
    }

    // MARK: - Installer files

    /// Spotlight's disk images and packages are listed once each, largest first, but those in the home's Library, the
    /// applications folder or the library, links, empty files and other kinds; Spotlight is asked about the home.
    @Test func installersComeFromSpotlightWhenItFindsAny() async throws {
        let folder = try TemporaryFolder()
        let roots = try Self.roots(in: folder)
        let image = try folder.file("home/Downloads/a.dmg", bytes: 20_000)
        let package = try folder.file("home/Downloads/b.pkg", bytes: 8_000)
        let link = folder.url.appendingPathComponent("home/Downloads/link.dmg")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: image)
        let inLibrary = try folder.file("home/Library/c.dmg", bytes: 30_000)
        let inApplications = try folder.file("Applications/d.iso", bytes: 30_000)
        let inSystemLibrary = try folder.file("Library/e.dmg", bytes: 30_000)
        let text = try folder.file("home/Downloads/readme.txt", bytes: 30_000)
        let empty = try folder.file("home/Downloads/empty.iso", bytes: 0)
        let found = [image, package, image, link, inLibrary, inApplications, inSystemLibrary, text, empty]
        let spotlight = SpotlightLog()

        let groups = await Self.service(roots, spotlight: { spotlight.ask($0, answer: found) }).scanInstallationFiles()

        #expect(spotlight.roots == [roots.home])
        #expect(groups.map(\.expectedBundleID) == ["a.dmg", "b.pkg"])
        #expect(groups.map(\.totalSizeBytes) == [20_480, 8_192])
        #expect(
            groups.map { $0.serviceFiles.map { Self.relative($0, in: folder) } } == [
                ["home/Downloads/a.dmg"], ["home/Downloads/b.pkg"],
            ])
    }

    /// With nothing from Spotlight, the home's folders but Library, Applications, Public and System are walked for disk
    /// images and packages, past hidden files, the insides of packages, links, empty files and the build folders; a
    /// build folder at the top of the home is walked all the same, and files at the top of the home are not.
    @Test func installersComeFromAWalkOfTheHomeWhenSpotlightFindsNone() async throws {
        let folder = try TemporaryFolder()
        let roots = try Self.roots(in: folder)
        let image = try folder.file("home/Downloads/a.dmg", bytes: 20_000)
        try folder.file("home/vendor/f.iso", bytes: 12_000)
        for skipped in [
            "home/top.dmg", "home/Library/g.dmg", "home/Public/h.dmg", "home/Applications/i.dmg", "home/System/j.dmg",
            "home/Projects/node_modules/k.dmg", "home/Projects/DerivedData/k.dmg", "home/Projects/Pods/k.dmg",
            "home/Projects/vendor/k.dmg", "home/Projects/SourcePackages/k.dmg", "home/Projects/.git/l.dmg",
            "home/.Trash/m.dmg", "home/Documents/Tool.app/Contents/n.dmg", "home/Documents/notes.txt",
        ] {
            try folder.file(skipped, bytes: 30_000)
        }
        try folder.file("home/Downloads/empty.pkg", bytes: 0)
        try FileManager.default.createSymbolicLink(
            at: folder.url.appendingPathComponent("home/Downloads/link.pkg"), withDestinationURL: image)

        let groups = await Self.service(roots).scanInstallationFiles()

        #expect(groups.map(\.expectedBundleID) == ["a.dmg", "f.iso"])
        #expect(groups.map(\.totalSizeBytes) == [20_480, 12_288])
        #expect(
            groups.map { $0.serviceFiles.map { Self.relative($0, in: folder) } } == [
                ["home/Downloads/a.dmg"], ["home/vendor/f.iso"],
            ])
    }

    // MARK: - The matcher

    /// Each of the matcher's clauses, with com.foo.bar and net.x installed: the same id, the id and a dot or a dash,
    /// the vendor and the vendor and a dot. A name ending in an installed id, holding one or held in one, and the five
    /// words of before match nothing (spec 2026-10-30-013, R3 and R4).
    @Test(arguments: [
        ("com.foo.bar", true), ("com.foo.bar.helper", true), ("com.foo.bar-beta", true), ("com.foo.other", true),
        ("com.foo", true), ("net.x.y", true), ("net.x", true), ("net.x-beta", true), ("group.com.foo.bar", false),
        ("xcom.foo.barx", false),
        ("foo", false), ("io.protonvpn.mac", false), ("com.termius.mac", false), ("net.adguard.x", false),
        ("pl.maketheweb.cleanshotx", false), ("hyperconnect.y", false), ("net.xy", false), ("net.yx", false),
        ("com.foobar", false), ("org.unrelated.app", false), ("zz", false),
    ])
    func theMatcherTakesAnIDItsPrefixesAndItsVendor(_ name: String, _ expected: Bool) {
        let installed: Set = ["com.foo.bar", "net.x"]
        let vendorPrefixes: Set = ["com.foo", "net.x"]
        #expect(
            ApplicationsService.matchesInstalled(name, installed: installed, vendorPrefixes: vendorPrefixes) == expected
        )
    }

    /// An app whose id is empty matches no name, nor does an empty vendor.
    @Test(arguments: ["org.x", "org.x.", ".x", "-x", "x"])
    func anEmptyIDMatchesNothing(_ name: String) {
        #expect(!ApplicationsService.matchesInstalled(name, installed: [""], vendorPrefixes: [""]))
    }

    // MARK: - Defaults

    /// The app's service reads this Mac's folders as it did, the home and /Applications, /System/Applications and
    /// /Library, the URLs built from them are those it wrote out, and it knows Clarify by the main bundle's id.
    @Test func theServiceReadsTodaysFolders() async {
        let service = ApplicationsService()
        let roots = await service.roots
        #expect(roots.home == FileManager.default.homeDirectoryForCurrentUser)
        #expect(roots.applications == URL(fileURLWithPath: "/Applications"))
        #expect(roots.systemApplications == URL(fileURLWithPath: "/System/Applications"))
        #expect(roots.library == URL(fileURLWithPath: "/Library"))
        #expect(
            roots.applications.appendingPathComponent("Safari.app") == URL(fileURLWithPath: "/Applications/Safari.app"))
        #expect(
            roots.library.appendingPathComponent("Application Support")
                == URL(fileURLWithPath: "/Library/Application Support"))
        #expect([roots.applications.path + "/", roots.library.path + "/"] == ["/Applications/", "/Library/"])
        #expect(await service.selfBundleID == Bundle.main.bundleIdentifier)
    }

    // MARK: - A cancelled scan

    /// An app scan cancelled at its first report measures no app and asks for no update, where the same folder gives
    /// the app and asks for its feed (spec 014, R1.f).
    @Test func anAppScanCancelledAtItsFirstReportFindsNoApp() async throws {
        let folder = try TemporaryFolder()
        let roots = try Self.roots(in: folder)
        try Self.app(
            folder, "Applications/D.app",
            [
                "CFBundleIdentifier": "com.test.d", "CFBundleShortVersionString": "1.0",
                "SUFeedURL": "https://feeds.invalid/d.xml",
            ],
            files: ["MacOS/D": 8_000])
        let fetch = FakeFetch()
        let service = Self.service(roots, fetch: fetch)

        let found = await service.scanInstalledApplications { _ in }
        let asked = fetch.requests.count
        let cancelled = await Task {
            await service.scanInstalledApplications { _ in withUnsafeCurrentTask { $0?.cancel() } }
        }.value

        #expect(found.map(\.bundleIdentifier) == ["com.test.d"])
        #expect(asked == 1)
        #expect(cancelled.isEmpty)
        #expect(fetch.requests.count == asked)
    }

    /// An installer scan cancelled while Spotlight answers walks no folder: it lists nothing, where the same folders
    /// give the disk image (spec 014, R1.g).
    @Test func anInstallerScanCancelledDuringTheSpotlightQueryWalksNoFolder() async throws {
        let folder = try TemporaryFolder()
        let roots = try Self.roots(in: folder)
        try folder.file("home/Downloads/a.dmg", bytes: 20_000)

        let found = await Self.service(roots).scanInstallationFiles()
        let cancelled = await Task {
            await Self.service(
                roots,
                spotlight: { _ in
                    withUnsafeCurrentTask { $0?.cancel() }
                    return []
                }
            ).scanInstallationFiles()
        }.value

        #expect(found.map(\.expectedBundleID) == ["a.dmg"])
        #expect(cancelled.isEmpty)
    }

    /// A leftover scan in a cancelled task looks at no folder: it gives no group, where the same folders give the
    /// orphan's (spec 014, R1.h).
    @Test func aLeftoverScanInACancelledTaskFindsNothing() async throws {
        let folder = try TemporaryFolder()
        let roots = try Self.roots(in: folder)
        try folder.file("home/Library/Containers/org.orphan.tool/Data/file", bytes: 10_000)
        let service = Self.service(roots)

        let found = await service.scanOrphanLeftovers(allInstalledBundleIDs: [])
        let cancelled = await Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return await service.scanOrphanLeftovers(allInstalledBundleIDs: [])
        }.value

        #expect(found?.map(\.expectedBundleID) == ["org.orphan.tool"])
        #expect(cancelled?.isEmpty == true)
    }

    /// A leftover scan cancelled while Spotlight lists the apps on this Mac gives no group, where the same folders
    /// give the orphan's (spec 2026-10-30-013, U3).
    @Test func aLeftoverScanCancelledWhileSpotlightListsTheAppsFindsNothing() async throws {
        let folder = try TemporaryFolder()
        let roots = try Self.roots(in: folder)
        try folder.file("home/Library/Caches/org.orphan.tool/cache", bytes: 10_000)

        let found = await Self.service(roots).scanOrphanLeftovers(allInstalledBundleIDs: [])
        let cancelled = await Task {
            await Self.service(
                roots,
                installedApps: {
                    withUnsafeCurrentTask { $0?.cancel() }
                    return []
                }
            ).scanOrphanLeftovers(allInstalledBundleIDs: [])
        }.value

        #expect(found?.map(\.expectedBundleID) == ["org.orphan.tool"])
        #expect(cancelled?.isEmpty == true)
    }

    // MARK: - Measuring an app (spec 019)

    /// The files beside a link inside an app still count: the walk skips the link alone (R1.a).
    @Test func anAppMeasuresPastTheLinksInIt() async throws {
        let folder = try TemporaryFolder()
        let roots = try Self.roots(in: folder)
        try Self.app(folder, "Applications/Linked.app", ["CFBundleIdentifier": "com.test.linked"])
        let resources = folder.url.appendingPathComponent("Applications/Linked.app/Contents/Resources")
        try FileManager.default.createDirectory(at: resources, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(
            at: resources.appendingPathComponent("link"), withDestinationURL: URL(fileURLWithPath: "/usr/bin"))
        for index in 0..<30 {
            try Data(count: 4_096).write(to: resources.appendingPathComponent(String(format: "f%02d", index)))
        }

        let apps = await Self.service(roots).scanInstalledApplications { _ in }

        #expect(apps.map(\.totalSizeBytes) == [126_976], "Info.plist and 30 files of 4 KiB")
    }

    /// An app with more than 25,000 files counts every one (R1.b).
    @Test func anAppMeasuresEveryFileWhateverTheirNumber() async throws {
        let folder = try TemporaryFolder()
        let roots = try Self.roots(in: folder)
        try Self.app(folder, "Applications/Large.app", ["CFBundleIdentifier": "com.test.large"])
        let contents = folder.url.appendingPathComponent("Applications/Large.app/Contents")
        let empty = contents.appendingPathComponent("Many")
        let full = contents.appendingPathComponent("Data")
        for directory in [empty, full] {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        }
        for index in 0..<25_000 {
            FileManager.default.createFile(atPath: empty.appendingPathComponent("e\(index)").path, contents: nil)
        }
        for index in 0..<50 {
            try Data(count: 4_096).write(to: full.appendingPathComponent("d\(index)"))
        }

        let apps = await Self.service(roots).scanInstalledApplications { _ in }

        #expect(apps.map(\.totalSizeBytes) == [208_896], "Info.plist and 50 files of 4 KiB")
    }
}
