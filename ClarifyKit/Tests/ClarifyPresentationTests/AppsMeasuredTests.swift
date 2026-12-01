import ClarifyDomain
import Foundation
import Testing

@testable import ClarifyPresentation

/// The Applications screen shows only what Clarify measured and did (ADR-CLARIFY-2026-10-29-004, spec 024): Unused by
/// when Spotlight says an app was last opened, sub-rows by measured sizes, the Updater by what is known of an update,
/// and the completion by what a removal moved.
@Suite("Applications measured")
@MainActor
struct AppsMeasuredTests {
    private static let apps = AppsFixtures.apps
    /// The fixtures' "now": their apps were last opened `days` before it.
    private static let now = Date(timeIntervalSince1970: 1_790_000_000)

    // MARK: - Unused (R2)

    /// Unused lists the apps last opened more than 183 days ago, by name: Notion (900 days) and Zed (400 days), not the
    /// last two apps of the list (R2.b).
    @Test func unusedListsTheAppsNotOpenedForSixMonths() {
        let unused = AppsListing.filtered(
            Self.apps, vendorFilter: .unused, selectedAppIDs: [], searchText: "", sortOrder: .name, now: Self.now)

        #expect(unused.map(\.displayName) == ["Notion", "Zed"])
    }

    /// An app Spotlight has no last-use date for is never Unused, and one opened 183 days ago is not yet (R2.c).
    @Test func anAppWithNoLastUseDateIsNotUnused() {
        let never = AppsFixtures.app("Never", bundleID: "com.example.never", bytes: 1)
        let unknown = InstalledAppInfo(
            bundleURL: never.bundleURL, bundleIdentifier: never.bundleIdentifier, displayName: "Unknown",
            version: "1.0", vendor: "Other", totalSizeBytes: 1, serviceFiles: [], lastUsedDate: nil)
        let edge = AppsFixtures.app("Edge", bundleID: "com.example.edge", bytes: 1, days: 183)

        let unused = AppsListing.filtered(
            [unknown, edge], vendorFilter: .unused, selectedAppIDs: [], searchText: "", sortOrder: .name, now: Self.now)

        #expect(unused.isEmpty)
    }

    /// The Uninstaller has no Suspicious filter, and Unused counts the apps it lists (R2.d).
    @Test func thereIsNoSuspiciousFilter() {
        #expect(!AppsScreen.VendorFilter.allCases.map(\.rawValue).contains("Suspicious"))
        #expect(AppsListing.vendorCounts(Self.apps, selectedCount: 0, now: Self.now)[.unused] == 2)
    }

    // MARK: - Sub-rows (R3)

    /// An expanded app shows its measured sizes: the bundle, the preference file, and its other own files added up
    /// (R3.a).
    @Test func anAppsSubrowsShowItsMeasuredSizes() {
        let root = AppsFixtures.root
        let bundle = root.appendingPathComponent("Applications/Tool.app")
        let preference = root.appendingPathComponent("Library/Preferences/com.example.tool.plist")
        let support = root.appendingPathComponent("Library/Application Support/com.example.tool")
        let cache = root.appendingPathComponent("Library/Caches/com.example.tool")
        let app = InstalledAppInfo(
            bundleURL: bundle, bundleIdentifier: "com.example.tool", displayName: "Tool", version: "1.0",
            vendor: "Example", totalSizeBytes: 1_024_576, serviceFiles: [support, cache, preference],
            fileSizes: [bundle: 1_000_000, preference: 4_096, support: 8_192, cache: 12_288])

        let rows = AppsListing.subrows(of: app)

        #expect(
            rows == [
                .init(title: "Binaries", file: bundle, size: 1_000_000),
                .init(title: "Preferences", file: preference, size: 4_096),
                .init(title: "Supporting Files", file: support, size: 20_480),
            ])
    }

    /// An app whose files were not measured one by one shows its sub-rows without sizes, and one with only a
    /// preference file has no Supporting Files row (R3.b).
    @Test func anAppWithoutMeasuredFilesShowsNoSizes() {
        let ice = Self.apps[0]

        let rows = AppsListing.subrows(of: ice)

        #expect(rows.map(\.title) == ["Binaries", "Preferences"])
        #expect(rows.allSatisfy { $0.size == nil })
    }

    // MARK: - The Updater (R4)

    /// Each app's detail says where to update it, as Clarify does not (R4.b).
    @Test func eachUpdateSaysWhereToUpdateTheApp() {
        let appStore = Self.apps[1]
        let other = Self.apps[0]

        #expect(AppsListing.updateNote(for: appStore) == "Update it in the App Store.")
        #expect(AppsListing.updateNote(for: other) == "Update it from the app itself.")
    }

    /// An update shows only what is known of it: with no new version, release date or size, its source and the version
    /// installed; with all three, each of them (R4.c).
    @Test func anUpdateShowsOnlyWhatIsKnown() {
        let bare = InstalledAppInfo(
            bundleURL: URL(fileURLWithPath: "/Applications/Bare.app"), bundleIdentifier: "com.example.bare",
            displayName: "Bare", version: "1.2", vendor: "Example", totalSizeBytes: 50_000_000, serviceFiles: [],
            hasUpdateAvailable: true, lastUsedDate: Self.now)
        let known = InstalledAppInfo(
            bundleURL: URL(fileURLWithPath: "/Applications/Known.app"), bundleIdentifier: "com.example.known",
            displayName: "Known", version: "1.2", vendor: "Example", totalSizeBytes: 50_000_000, serviceFiles: [],
            hasUpdateAvailable: true, isAppStore: true, updateNewVersion: "2.0", updateReleaseDate: Self.now,
            updateSizeBytes: 9_000_000)

        let utc = TimeZone(identifier: "UTC") ?? .current
        let english = Locale(identifier: "en_US")

        let bareDetails = AppsListing.updateDetails(of: bare, locale: english, timeZone: utc)
        let knownDetails = AppsListing.updateDetails(of: known, locale: english, timeZone: utc)

        #expect(bareDetails.map { "\($0.label)|\($0.value)" } == ["Source:|Other", "Version:|1.2"])
        #expect(
            knownDetails.map { "\($0.label)|\($0.value)" } == [
                "Source:|App Store", "Version:|1.2 > 2.0", "Release Date:|Sep 21, 2026", "Update Size:|9 MB",
            ])
    }

    /// A folder whose name holds "Preferences", such as the caches of an app whose id does, is one of the app's
    /// supporting files, not its preference file: only a file in a Preferences folder is (review note P3-5).
    @Test func onlyAFileInAPreferencesFolderIsThePreferenceFile() {
        let root = AppsFixtures.root
        let bundle = root.appendingPathComponent("Applications/Prefs.app")
        let caches = root.appendingPathComponent("Library/Caches/com.example.Preferences")
        let preference = root.appendingPathComponent("Library/Preferences/com.example.Preferences.plist")
        let app = InstalledAppInfo(
            bundleURL: bundle, bundleIdentifier: "com.example.Preferences", displayName: "Prefs", version: "1.0",
            vendor: "Example", totalSizeBytes: 3, serviceFiles: [caches, preference],
            fileSizes: [bundle: 1, caches: 2, preference: 3])

        let rows = AppsListing.subrows(of: app)

        #expect(
            rows == [
                .init(title: "Binaries", file: bundle, size: 1), .init(title: "Preferences", file: preference, size: 3),
                .init(title: "Supporting Files", file: caches, size: 2),
            ])
    }

    // MARK: - The completion (R5)

    /// An own file of an app that went, left in a staging folder, gives the completion its place for Show in Finder
    /// once: it is not also named among the files that stayed where they were (SPEC-CLARIFY-2026-11-30-001, R2.c; T11
    /// review, applications#3, F6).
    @Test func anOwnFileLeftInStagingGivesItsPlace() {
        let ice = Self.apps[0]
        let preference = ice.serviceFiles[0]
        let place = URL(fileURLWithPath: "/private/var/tmp/clarify-stage.ab12/com.jordanbaird.Ice.plist")
        let outcomes = [
            RemovalOutcome(url: ice.bundleURL, status: .moved(bytes: 40_000_000)),
            RemovalOutcome(url: preference, status: .failed(.leftInStaging(place))),
        ]

        let tally = AppsListing.removalTally(apps: [ice], groups: [], outcomes: outcomes)

        #expect(tally.waiting == [.failed(.leftInStaging(place))])
        #expect(tally.filesLeft.isEmpty)
        #expect(tally.left == 1)
    }

    /// A bundle, an own file or a group's file left where only an administrator can reach it is listed too, with its
    /// outcome, so the completion says where it waits (T11 review F5).
    @Test func everyItemLeftOutsideTheTrashIsListedWithItsOutcome() {
        let ice = Self.apps[0]
        let other = Self.apps[1]
        let group = AppsFixtures.leftovers[1]
        let bundlePlace = URL(fileURLWithPath: "/private/var/tmp/clarify-stage.ab12")
        let filePlace = URL(fileURLWithPath: "/private/var/tmp/clarify-stage.cd34")
        let groupPlace = URL(fileURLWithPath: "/private/var/tmp/clarify-stage.ef56/org.sample.Tool.plist")
        let outcomes = [
            RemovalOutcome(url: ice.bundleURL, status: .moved(bytes: 40_000_000)),
            RemovalOutcome(url: ice.serviceFiles[0], status: .failed(.leftAsRoot(filePlace))),
            RemovalOutcome(url: other.bundleURL, status: .failed(.leftAsRoot(bundlePlace))),
            RemovalOutcome(url: group.serviceFiles[0], status: .failed(.leftInStaging(groupPlace))),
        ]

        let tally = AppsListing.removalTally(apps: [ice, other], groups: [group], outcomes: outcomes)

        #expect(
            tally.waiting == [
                .failed(.leftAsRoot(filePlace)), .failed(.leftAsRoot(bundlePlace)),
                .failed(.leftInStaging(groupPlace)),
            ])
        #expect(tally.filesLeft.isEmpty)
    }

    /// A Reset that left a file outside the Trash lists it with its outcome, once (T11 review).
    @Test func aResetListsTheFilesLeftOutsideTheTrash() {
        let preference = URL(fileURLWithPath: "/Library/Preferences/com.example.app.plist")
        let cache = URL(fileURLWithPath: "/tmp/clarify-tests-applications/Library/Caches/com.example.app")
        let place = URL(fileURLWithPath: "/private/var/tmp/clarify-stage.ab12")
        let outcomes = [
            RemovalOutcome(url: preference, status: .failed(.leftAsRoot(place))),
            RemovalOutcome(url: cache, status: .moved(bytes: 1)),
        ]

        let tally = AppsListing.resetTally(files: [preference, cache], outcomes: outcomes)

        #expect(tally.waiting == [.failed(.leftAsRoot(place))])
        #expect(tally.filesLeft.isEmpty)
        #expect(tally.moved == 1)
        #expect(tally.left == 1)
    }

    /// An app whose bundle stayed out of the Trash still counts the root files that reached it and lists the ones that
    /// wait, so its completion never says nothing was removed while some of it moved; its own files that stayed with
    /// the bundle add nothing (T11 review; spec 30-006 PC9).
    @Test func aBundleThatStayedStillCountsItsRootFilesThatMoved() {
        let suite = AppsFixtures.app(
            "Suite", bundleID: "com.example.suite", bytes: 1_000,
            services: [
                "Library/LaunchDaemons/com.example.suite.plist", "Library/Preferences/com.example.suite.plist",
                "Library/PrivilegedHelperTools/com.example.suite.helper",
            ])
        let bundlePlace = URL(fileURLWithPath: "/private/var/tmp/clarify-stage.ab12/Suite.app")
        let helperPlace = URL(fileURLWithPath: "/private/var/tmp/clarify-stage.cd34")
        let outcomes = [
            RemovalOutcome(url: suite.bundleURL, status: .failed(.leftInStaging(bundlePlace))),
            RemovalOutcome(url: suite.serviceFiles[0], status: .moved(bytes: 4_096)),
            RemovalOutcome(url: suite.serviceFiles[1], status: .failed(.other)),
            RemovalOutcome(url: suite.serviceFiles[2], status: .failed(.leftAsRoot(helperPlace))),
        ]

        let tally = AppsListing.removalTally(apps: [suite], groups: [], outcomes: outcomes)

        #expect(tally.moved == 1)
        #expect(tally.left == 2)
        #expect(tally.waiting == [.failed(.leftInStaging(bundlePlace)), .failed(.leftAsRoot(helperPlace))])
        #expect(AppsListing.completion(tally).title == "Applications partly cleaned")
    }

    /// An app whose bundle went is gone, and its own file that stayed is named with why: the removal is part done
    /// (R5.a).
    @Test func anOwnFileThatStayedIsNamedWithWhy() {
        let ice = Self.apps[0]
        let preference = ice.serviceFiles[0]
        let outcomes = [
            RemovalOutcome(url: ice.bundleURL, status: .moved(bytes: 40_000_000)),
            RemovalOutcome(url: preference, status: .failed(.noPermission)),
        ]

        let tally = AppsListing.removalTally(apps: [ice], groups: [], outcomes: outcomes)
        let completion = AppsListing.completion(tally)

        #expect(tally.moved == 1)
        #expect(tally.left == 1)
        #expect(
            tally.filesLeft == [
                .init(
                    note: "macOS did not let Clarify move it. Move it to the Trash in Finder.",
                    names: ["com.jordanbaird.Ice.plist"])
            ])
        #expect(completion.title == "Applications partly cleaned")
        #expect(completion.subtitle == "moved to the Trash")
    }

    /// A removal that moved nothing never says it cleaned anything (R5.b), and one that moved everything says so as
    /// before (R5.c); a file the outcomes say nothing about stayed.
    @Test func theCompletionSaysWhetherAllPartOrNothingWasRemoved() {
        let group = AppsFixtures.leftovers[0]
        let refused = [RemovalOutcome(url: group.serviceFiles[0], status: .refused(.protectedLocation))]
        let moved = group.serviceFiles.map { RemovalOutcome(url: $0, status: .moved(bytes: 10)) }

        let nothing = AppsListing.removalTally(apps: [], groups: [group], outcomes: refused)
        let everything = AppsListing.removalTally(apps: [], groups: [group], outcomes: moved)

        #expect(nothing == .init(moved: 0, left: 2))
        #expect(AppsListing.completion(nothing).title == "Nothing was removed")
        #expect(AppsListing.completion(nothing).subtitle == "moved to the Trash")
        #expect(everything == .init(moved: 2, left: 0))
        #expect(AppsListing.completion(everything).title == "Applications cleaned!")
        #expect(AppsListing.completion(everything).subtitle == "processed cleanly")
    }

    // MARK: - Dates and texts (R7)

    /// A date reads in the region it is shown in: in Vietnamese, not as "Oct 29, 2026" (R7.a).
    @Test func aDateReadsInTheUsersRegion() throws {
        let date = try #require(ISO8601DateFormatter().date(from: "2026-10-29T12:00:00Z"))
        let utc = try #require(TimeZone(identifier: "UTC"))

        let english = AppsScreen.rowDateText(date, locale: Locale(identifier: "en_US"), timeZone: utc)
        let vietnamese = AppsScreen.rowDateText(date, locale: Locale(identifier: "vi_VN"), timeZone: utc)

        #expect(english == "Oct 29, 2026")
        #expect(vietnamese != english)
        #expect(vietnamese.contains("2026"))
    }

    /// The Updater's labels and the texts this change adds have their Vietnamese in the catalog (R7.b).
    @Test func theUpdatersTextsAreTranslated() throws {
        let catalog = try Self.vietnamese()
        let texts = [
            "Source:", "Version:", "Release Date:", "Update Size:", "Update it in the App Store.",
            "Update it from the app itself.", "Applications partly cleaned", "Nothing was removed",
            "moved to the Trash",
        ]

        let missing = texts.filter { (catalog[$0] ?? "").isEmpty }

        #expect(missing.isEmpty, "\(missing)")
    }

    /// Each key of the interface catalog and its Vietnamese.
    private static func vietnamese() throws -> [String: String] {
        let catalog = URL(filePath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appending(path: "Clarify/Localizable.xcstrings")
        let json = try JSONSerialization.jsonObject(with: Data(contentsOf: catalog)) as? [String: Any]
        let strings = json?["strings"] as? [String: [String: Any]] ?? [:]
        return strings.compactMapValues { entry in
            let localizations = entry["localizations"] as? [String: [String: Any]]
            let unit = localizations?["vi"]?["stringUnit"] as? [String: Any]
            return unit?["value"] as? String
        }
    }
}
