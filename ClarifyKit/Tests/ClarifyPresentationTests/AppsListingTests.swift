import AppKit
import ClarifyDomain
import Foundation
import Testing

@testable import ClarifyPresentation

/// The Applications screen works its lists, counts, totals and labels out through `AppsListing`, once per
/// drawing. These compare it with copies of the code it replaced, as `AppsScreen` had it on 2026-10-28, but
/// for what spec 024 changed: Unused by the last-use date, no Suspicious, and an Updater that selects nothing
/// (`AppsMeasuredTests` checks those).
@Suite("Applications listing")
@MainActor
struct AppsListingTests {
    private typealias Tab = AppsScreen.SubModuleTab
    private typealias VendorFilter = AppsScreen.VendorFilter

    // MARK: - The code these replace, as AppsScreen had it on 2026-10-28

    private static func oldFilteredApps(
        apps: [InstalledAppInfo], vendorFilter: VendorFilter, selectedAppIDs: Set<UUID>, searchText: String,
        sortOrder: String
    ) -> [InstalledAppInfo] {
        var list = apps
        switch vendorFilter {
        case .all:
            break
        case .selected:
            list = list.filter { selectedAppIDs.contains($0.id) }
        case .unused:
            list = Array(list.suffix(min(2, list.count)))
        case .appStore:
            list = list.filter(\.isAppStore)
        case .otherStore:
            list = list.filter { !$0.isAppStore }
        case .apple:
            list = list.filter { $0.vendor == "Apple" }
        case .google:
            list = list.filter { $0.vendor == "Google" }
        case .other:
            list = list.filter { $0.vendor != "Apple" && $0.vendor != "Google" }
        }
        if !searchText.isEmpty {
            list = list.filter {
                $0.displayName.localizedCaseInsensitiveContains(searchText)
                    || $0.bundleIdentifier.localizedCaseInsensitiveContains(searchText)
            }
        }
        if sortOrder == "Name" {
            return list.sorted { $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending }
        } else {
            return list.sorted { $0.totalSizeBytes > $1.totalSizeBytes }
        }
    }

    /// `sortedLeftovers`, and `sortedInstallers`, which was the same code over the installers.
    private static func oldSortedGroups(_ groups: [LeftoverGroup], searchText: String, sortOrder: String)
        -> [LeftoverGroup]
    {
        var list = groups
        if !searchText.isEmpty {
            list = list.filter {
                $0.displayName.localizedCaseInsensitiveContains(searchText)
                    || $0.expectedBundleID.localizedCaseInsensitiveContains(searchText)
            }
        }
        if sortOrder == "Name" {
            return list.sorted {
                $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending
            }
        } else {
            return list.sorted {
                if $0.totalSizeBytes != $1.totalSizeBytes {
                    return $0.totalSizeBytes > $1.totalSizeBytes
                }
                return $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending
            }
        }
    }

    private struct Selection {
        var apps: Set<UUID> = []
        var leftovers: Set<UUID> = []
        var deselectedSubcategories: Set<UUID> = []
        var installers: Set<UUID> = []
    }

    private static func oldSelectedTotalBytes(
        activeTab: Tab, apps: [InstalledAppInfo], leftovers: [LeftoverGroup], installers: [LeftoverGroup],
        selection: Selection
    ) -> Int64 {
        switch activeTab {
        case .uninstaller:
            return apps.filter { selection.apps.contains($0.id) }.reduce(Int64(0)) { $0 + $1.totalSizeBytes }
        case .updater, .defaultApps:
            // The Updater selects nothing now, and no test compares it with the old code.
            return 0
        case .leftovers:
            return leftovers.filter { selection.leftovers.contains($0.id) }.reduce(Int64(0)) { group, next in
                let deselectedBytes = next.subcategories
                    .filter { selection.deselectedSubcategories.contains($0.id) }
                    .reduce(Int64(0)) { $0 + $1.sizeBytes }
                return group + max(next.totalSizeBytes - deselectedBytes, 0)
            }
        case .installers:
            return installers.filter { selection.installers.contains($0.id) }.reduce(Int64(0)) {
                $0 + $1.totalSizeBytes
            }
        }
    }

    private static func oldCountForVendorFilter(
        _ filter: VendorFilter, apps: [InstalledAppInfo], selectedAppIDs: Set<UUID>
    ) -> Int {
        switch filter {
        case .all: return apps.count
        case .selected: return selectedAppIDs.count
        case .unused: return min(2, apps.count)
        case .appStore: return apps.filter(\.isAppStore).count
        case .otherStore: return apps.filter { !$0.isAppStore }.count
        case .apple: return apps.filter { $0.vendor == "Apple" }.count
        case .google: return apps.filter { $0.vendor == "Google" }.count
        case .other: return apps.filter { $0.vendor != "Apple" && $0.vendor != "Google" }.count
        }
    }

    private static func oldCountText(tab: Tab, leftovers: [LeftoverGroup], selection: Selection) -> String {
        switch tab {
        case .leftovers:
            let fileCount = leftovers.filter { selection.leftovers.contains($0.id) }
                .reduce(0) { $0 + max($1.serviceFiles.count, 1) }
            let totalCount = fileCount > 0 ? fileCount : selection.leftovers.count
            return "\(totalCount) \(String(localized: "Items Selected"))"
        case .installers:
            return "\(selection.installers.count) \(String(localized: "Items Selected"))"
        case .uninstaller:
            return "\(selection.apps.count) \(String(localized: "Applications Selected"))"
        case .updater, .defaultApps:
            return "\(selection.apps.count) \(String(localized: "Updates Selected"))"
        }
    }

    /// The menu's label, its keys before `translated`.
    private static func oldSelectLabel(
        tab: Tab, apps: [InstalledAppInfo], leftovers: [LeftoverGroup], installers: [LeftoverGroup],
        selection: Selection, selectedTotalBytes: Int64
    ) -> String {
        let filteredApps = oldFilteredApps(
            apps: apps, vendorFilter: .all, selectedAppIDs: selection.apps, searchText: "", sortOrder: "Name")
        let isAll: Bool = {
            switch tab {
            case .leftovers: return !leftovers.isEmpty && selection.leftovers.count == leftovers.count
            case .installers:
                return !installers.isEmpty && selection.installers.count == installers.count
            case .updater, .defaultApps: return false  // The Updater selects nothing now.
            case .uninstaller:
                return !filteredApps.isEmpty && selection.apps.count == filteredApps.count
            }
        }()
        return isAll ? "All" : (selectedTotalBytes == 0 ? "None" : "All")
    }

    private static func oldRemovalRequest(
        activeTab: Tab, apps: [InstalledAppInfo], leftovers: [LeftoverGroup], installers: [LeftoverGroup],
        selection: Selection
    ) -> (apps: [InstalledAppInfo], groups: [LeftoverGroup]) {
        let appsToRemove = activeTab == .uninstaller ? apps.filter { selection.apps.contains($0.id) } : []
        let leftoversToRemove = activeTab == .leftovers ? leftovers.filter { selection.leftovers.contains($0.id) } : []
        let installersToRemove =
            activeTab == .installers ? installers.filter { selection.installers.contains($0.id) } : []
        let groupsToRemove = leftoversToRemove + installersToRemove
        return (appsToRemove, groupsToRemove)
    }

    // MARK: - Fixtures

    private static let apps = AppsFixtures.apps
    private static let leftovers = AppsFixtures.leftovers
    private static let installers = AppsFixtures.installers
    private static let updateIDs = Set(apps.filter(\.hasUpdateAvailable).map(\.id))

    private static var selections: [Selection] {
        [
            Selection(),
            Selection(
                apps: [apps[7].id, apps[9].id], leftovers: [leftovers[0].id], installers: [installers[1].id]),
            Selection(
                apps: updateIDs, leftovers: Set(leftovers.map(\.id)),
                deselectedSubcategories: Set(leftovers[0].subcategories.prefix(1).map(\.id)),
                installers: Set(installers.map(\.id))),
            Selection(apps: Set(apps.map(\.id)), leftovers: [UUID()], installers: [UUID()]),
        ]
    }

    // MARK: - Lists

    /// The Updater says how many apps it could not check, an app found twice counted once, and nothing when every app
    /// was checked (ADR-CLARIFY-2026-10-29-004).
    @Test func theUpdaterSaysHowManyAppsItCouldNotCheck() {
        func app(_ id: String, failed: Bool, folder: String = "Applications") -> InstalledAppInfo {
            InstalledAppInfo(
                bundleURL: URL(fileURLWithPath: "/\(folder)/\(id).app"), bundleIdentifier: id, displayName: id,
                version: "1.0", vendor: "Other", totalSizeBytes: 1, serviceFiles: [], updateCheckFailed: failed)
        }

        #expect(AppsListing.uncheckedNote([app("a", failed: false)]) == nil)
        #expect(
            AppsListing.uncheckedNote([app("a", failed: true), app("b", failed: false)])
                == "1 app could not be checked for updates.")
        #expect(
            AppsListing.uncheckedNote([
                app("a", failed: true), app("b", failed: true), app("a", failed: true, folder: "Users/me/Applications"),
            ]) == "2 apps could not be checked for updates.")
    }

    /// The Updater lists its apps by name, one per bundle id, the copy in /Applications when there are two; no app
    /// comes first for its name (spec 30-002, R4.a).
    @Test func theUpdatableAppsAreListedByName() {
        let updatable = AppsListing.updatable(Self.apps)
        #expect(updatable.map(\.displayName) == ["App Cleaner & Uninstaller", "Ice", "Keka", "Tunnelblick", "Zed"])
        #expect(updatable[3].bundleURL.path == "/Applications/Tunnelblick.app")
        // Without a copy in /Applications, the first one listed stays.
        let elsewhere = Self.apps.filter { $0.id != Self.apps[3].id }
        #expect(AppsListing.updatable(elsewhere)[3].id == Self.apps[2].id)
        #expect(AppsListing.updatable([]).isEmpty)
    }

    /// The Updates card shows the first three apps with an update, by name (spec 30-002, R4.a).
    @Test func theUpdatesCardShowsTheFirstThree() {
        #expect(
            AppsListing.showcase(AppsListing.updatable(Self.apps)).map(\.displayName)
                == ["App Cleaner & Uninstaller", "Ice", "Keka"])
        #expect(
            AppsListing.showcase(AppsListing.updatable([Self.apps[4]])).map(\.displayName) == ["Keka"])
        #expect(AppsListing.showcase([]).isEmpty)
    }

    @Test func theUninstallerListsAsBefore() {
        for selection in [Set<UUID>(), [Self.apps[7].id, Self.apps[9].id]] {
            for filter in VendorFilter.allCases where filter != .unused {
                for search in ["", "chrome", "COM.APPLE", "Tunnel", "nothing"] {
                    for order in AppsScreen.AppSortOrder.allCases {
                        let listed = AppsListing.filtered(
                            Self.apps, vendorFilter: filter, selectedAppIDs: selection, searchText: search,
                            sortOrder: order)
                        let old = Self.oldFilteredApps(
                            apps: Self.apps, vendorFilter: filter, selectedAppIDs: selection, searchText: search,
                            sortOrder: order.rawValue)
                        #expect(listed.map(\.id) == old.map(\.id), "\(filter) \(search) \(order)")
                    }
                }
            }
        }
    }

    @Test func theGroupsSortAsBefore() {
        for groups in [Self.leftovers, Self.installers] {
            for search in ["", "tool", "DMG", "com.vendor"] {
                for order in AppsScreen.AppSortOrder.allCases {
                    let sorted = AppsListing.sortedGroups(groups, searchText: search, sortOrder: order)
                    let old = Self.oldSortedGroups(groups, searchText: search, sortOrder: order.rawValue)
                    #expect(sorted.map(\.id) == old.map(\.id), "\(search) \(order)")
                }
            }
        }
        // Equal sizes go by name.
        #expect(
            AppsListing.sortedGroups(Self.leftovers, searchText: "", sortOrder: .size).map(\.displayName)
                == ["Big", "Gone", "Tool"])
        #expect(
            AppsListing.sortedGroups(Self.installers, searchText: "", sortOrder: .size).map(\.displayName)
                == ["Driver.pkg", "Setup.dmg", "Tiny.dmg"])
    }

    // MARK: - Counts, totals and labels

    @Test func theVendorCountsAreTheOldCounts() {
        for apps in [Self.apps, [], [Self.apps[6]], Array(Self.apps.prefix(2))] {
            for selection in [Set<UUID>(), [Self.apps[7].id, Self.apps[9].id], Set(Self.apps.map(\.id))] {
                let counts = AppsListing.vendorCounts(apps, selectedCount: selection.count)
                for filter in VendorFilter.allCases where filter != .unused {
                    #expect(
                        counts[filter] == Self.oldCountForVendorFilter(filter, apps: apps, selectedAppIDs: selection),
                        "\(filter)")
                }
            }
        }
        #expect(
            AppsListing.vendorCounts(
                Self.apps, selectedCount: 2, now: Date(timeIntervalSince1970: 1_790_000_000)) == [
                    .all: 11, .unused: 2, .selected: 2, .appStore: 3, .otherStore: 8, .apple: 2, .google: 1,
                    .other: 8,
                ])
    }

    @Test func theSelectedBytesAreTheOldSums() {
        for tab in Tab.allCases where tab != .updater && tab != .defaultApps {
            for selection in Self.selections {
                let bytes = AppsListing.selectedBytes(
                    tab: tab, apps: Self.apps, leftovers: Self.leftovers, installers: Self.installers,
                    selectedAppIDs: selection.apps, selectedLeftoverIDs: selection.leftovers,
                    deselectedSubcategoryIDs: selection.deselectedSubcategories,
                    selectedInstallerIDs: selection.installers)
                let old = Self.oldSelectedTotalBytes(
                    activeTab: tab, apps: Self.apps, leftovers: Self.leftovers, installers: Self.installers,
                    selection: selection)
                #expect(bytes == old, "\(tab)")
            }
        }
        // Xcode and Notion; nothing on the Updater, which selects nothing; every leftover whole.
        func bytes(_ tab: Tab, apps: Set<UUID> = [], leftovers: Set<UUID> = []) -> Int64 {
            AppsListing.selectedBytes(
                tab: tab, apps: Self.apps, leftovers: Self.leftovers, installers: Self.installers,
                selectedAppIDs: apps, selectedLeftoverIDs: leftovers, deselectedSubcategoryIDs: [],
                selectedInstallerIDs: [])
        }
        #expect(bytes(.uninstaller, apps: [Self.apps[7].id, Self.apps[9].id]) == 9_400_000_000)
        #expect(bytes(.updater, apps: Self.updateIDs) == 0)
        #expect(bytes(.leftovers, leftovers: Set(Self.leftovers.map(\.id))) == 90_000_000)
    }

    @Test func theFooterAndSelectLabelReadAsBefore() {
        let filtered = AppsListing.filtered(
            Self.apps, vendorFilter: .all, selectedAppIDs: [], searchText: "", sortOrder: .name)
        for tab in Tab.allCases where tab != .updater && tab != .defaultApps {
            for selection in Self.selections {
                #expect(
                    AppsListing.footerText(
                        tab: tab, leftovers: Self.leftovers, selectedLeftoverIDs: selection.leftovers,
                        deselectedSubcategoryIDs: [], selectedInstallerCount: selection.installers.count,
                        selectedAppCount: selection.apps.count)
                        == Self.oldCountText(tab: tab, leftovers: Self.leftovers, selection: selection))
                for selectedBytes in [Int64(0), 1] {
                    #expect(
                        AppsListing.selectLabel(
                            tab: tab, leftovers: Self.leftovers, installers: Self.installers, filtered: filtered,
                            selectedLeftoverIDs: selection.leftovers, selectedInstallerIDs: selection.installers,
                            selectedAppIDs: selection.apps, selectedBytes: selectedBytes)
                            == Self.oldSelectLabel(
                                tab: tab, apps: Self.apps, leftovers: Self.leftovers, installers: Self.installers,
                                selection: selection, selectedTotalBytes: selectedBytes), "\(tab)")
                }
            }
        }
        // Each leftover counts its files, at least one; the Updater has no footer.
        #expect(
            AppsListing.footerText(
                tab: .leftovers, leftovers: Self.leftovers, selectedLeftoverIDs: Set(Self.leftovers.map(\.id)),
                deselectedSubcategoryIDs: [], selectedInstallerCount: 0, selectedAppCount: 0) == "4 Items Selected")
        #expect(
            AppsListing.footerText(
                tab: .updater, leftovers: [], selectedLeftoverIDs: [], deselectedSubcategoryIDs: [],
                selectedInstallerCount: 0, selectedAppCount: Self.updateIDs.count) == "")
        // A group without files still counts one.
        let empty = AppsFixtures.group("com.example.Empty", bytes: 10, files: [])
        let two = AppsFixtures.group("com.example.Two", bytes: 20, files: ["a", "b"])
        #expect(
            AppsListing.footerText(
                tab: .leftovers, leftovers: [empty, two], selectedLeftoverIDs: [empty.id, two.id],
                deselectedSubcategoryIDs: [], selectedInstallerCount: 0, selectedAppCount: 0) == "3 Items Selected")
        // Anything selected reads "All", as the prototype had it.
        #expect(
            AppsListing.selectLabel(
                tab: .uninstaller, leftovers: [], installers: [], filtered: filtered, selectedLeftoverIDs: [],
                selectedInstallerIDs: [], selectedAppIDs: [Self.apps[7].id], selectedBytes: 1)
                == "All")
    }

    @Test func aRemovalAsksForWhatTheTabSelected() {
        for tab in Tab.allCases {
            for selection in Self.selections {
                let request = AppsListing.removalRequest(
                    tab: tab, apps: Self.apps, leftovers: Self.leftovers, installers: Self.installers,
                    selectedAppIDs: selection.apps, selectedLeftoverIDs: selection.leftovers,
                    deselectedSubcategoryIDs: [], selectedInstallerIDs: selection.installers)
                let old = Self.oldRemovalRequest(
                    activeTab: tab, apps: Self.apps, leftovers: Self.leftovers, installers: Self.installers,
                    selection: selection)
                #expect(request.apps.map(\.id) == old.apps.map(\.id), "\(tab)")
                #expect(request.groups.map(\.id) == old.groups.map(\.id), "\(tab)")
            }
        }
        let selection = Self.selections[1]
        func request(_ tab: Tab) -> (apps: [UUID], groups: [UUID]) {
            let request = AppsListing.removalRequest(
                tab: tab, apps: Self.apps, leftovers: Self.leftovers, installers: Self.installers,
                selectedAppIDs: selection.apps, selectedLeftoverIDs: selection.leftovers,
                deselectedSubcategoryIDs: [], selectedInstallerIDs: selection.installers)
            return (request.apps.map(\.id), request.groups.map(\.id))
        }
        #expect(request(.uninstaller) == ([Self.apps[7].id, Self.apps[9].id], []))
        #expect(request(.leftovers) == ([], [Self.leftovers[0].id]))
        #expect(request(.installers) == ([], [Self.installers[1].id]))
        #expect(request(.updater) == ([], []))
    }

    /// A leftover removal asks only for the files of the ticked subcategories of the ticked groups: a group whose
    /// every subcategory is unticked is left out, and a group with none unticked goes whole, as before.
    @Test func aLeftoverRemovalTakesOnlyTheTickedSubcategories() throws {
        let gone = Self.leftovers[0]
        let caches = try #require(gone.subcategories.first { $0.title == "Caches" })
        let logs = try #require(gone.subcategories.first { $0.title == "Logs" })
        func request(_ deselected: Set<UUID>) -> [String] {
            AppsListing.removalRequest(
                tab: .leftovers, apps: Self.apps, leftovers: Self.leftovers, installers: Self.installers,
                selectedAppIDs: [], selectedLeftoverIDs: [gone.id, Self.leftovers[1].id],
                deselectedSubcategoryIDs: deselected, selectedInstallerIDs: []
            ).groups.map { group in
                "\(group.id == gone.id ? "Gone" : group.displayName):"
                    + group.serviceFiles.map(\.lastPathComponent).joined(separator: ",")
            }
        }

        #expect(request([]) == ["Gone:com.example.Gone,Gone", "Tool:org.sample.Tool.plist"])
        #expect(request([logs.id]) == ["Gone:com.example.Gone", "Tool:org.sample.Tool.plist"])
        #expect(request([caches.id, logs.id]) == ["Tool:org.sample.Tool.plist"])
    }

    /// After a removal a group goes only when none of its files is left: one with a file left stays with only its
    /// files left, smaller by what moved, and with why when the removal could not move one; one the removal did not
    /// touch stays as it was (spec 010, R3).
    @Test func aGroupStaysWhileAFileOfItIsLeft() throws {
        let gone = Self.leftovers[0]
        let (cache, log) = (gone.serviceFiles[0], gone.serviceFiles[1])
        let caches = try #require(gone.subcategories.first { $0.title == "Caches" })
        let other = Self.leftovers[1]
        let big = Self.leftovers[2]
        func describe(_ groups: [LeftoverGroup]) -> [String] {
            groups.map { group in
                "\(group.displayName) \(group.totalSizeBytes) "
                    + group.subcategories.map { "\($0.title)=\($0.sizeBytes):\($0.files.map(\.lastPathComponent))" }
                    .joined(separator: " ")
            }
        }

        // Gone's Caches moved and its log was not asked for, as when its Logs are unticked; Big moved.
        let unticked = AppsListing.groupsLeft(
            Self.leftovers,
            outcomes: [
                RemovalOutcome(url: cache, status: .moved(bytes: 2_000_000)),
                RemovalOutcome(url: big.serviceFiles[0], status: .moved(bytes: 80_000_000)),
            ])
        // Gone's Caches moved and its log could not be.
        let failed = AppsListing.groupsLeft(
            Self.leftovers,
            outcomes: [
                RemovalOutcome(url: cache, status: .moved(bytes: 2_000_000)),
                RemovalOutcome(url: log, status: .failed(.noPermission)),
            ])

        #expect(
            describe(unticked.groups) == [
                "Gone 3000000 Logs=2500000:[\"Gone\"]", describe([other])[0],
            ])
        #expect(unticked.groups.map(\.id) == [gone.id, other.id])
        #expect(unticked.groups[0].serviceFiles == [log])
        #expect(unticked.notes.isEmpty, "nothing failed")
        #expect(!unticked.groups[0].subcategories.contains { $0.id == caches.id })
        #expect(describe(failed.groups) == ["Gone 3000000 Logs=2500000:[\"Gone\"]"] + describe([other, big]))
        #expect(failed.notes == [gone.id: "macOS did not let Clarify move it. Move it to the Trash in Finder."])
        #expect(failed.keptBytes == 3_000_000)
    }

    /// The search filters the rows only while a manager shows it: the overview's cards, the intro and the completion act
    /// on every tick, even after a search was left typed in a manager (T11 review F1).
    @Test func theSearchFiltersOnlyInAManager() throws {
        #expect(AppsScreen.effectiveSearch("Gone", showing: true, stage: .fullManager(.leftovers)) == "Gone")
        #expect(AppsScreen.effectiveSearch("Gone", showing: true, stage: .focusedReview(.leftovers)) == "Gone")
        #expect(AppsScreen.effectiveSearch("Gone", showing: true, stage: .bentoSummary) == "")
        #expect(AppsScreen.effectiveSearch("Gone", showing: true, stage: .completed) == "")
        #expect(AppsScreen.effectiveSearch("Gone", showing: false, stage: .fullManager(.leftovers)) == "")
        let screen = try String(
            contentsOf: URL(fileURLWithPath: #filePath)
                .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
                .appendingPathComponent("Sources/ClarifyPresentation/Features/Apps/AppsScreen.swift"),
            encoding: .utf8)
        #expect(screen.contains("Self.effectiveSearch(searchText, showing: showingSearch, stage: stage)"))
    }

    /// A file a removal left in a staging folder keeps its group, with the note that names where it waits, and gives
    /// the group's row that place for its Show in Finder (SPEC-CLARIFY-2026-11-30-001, R2.c).
    @Test func aGroupWithAStagedFileKeepsWhereItWaits() {
        let gone = Self.leftovers[0]
        let place = URL(fileURLWithPath: "/private/var/tmp/clarify-stage.ABCD/Gone")

        let left = AppsListing.groupsLeft(
            Self.leftovers,
            outcomes: [RemovalOutcome(url: gone.serviceFiles[1], status: .failed(.leftInStaging(place)))])

        #expect(left.groups.map(\.id).contains(gone.id))
        #expect(left.locations == [gone.id: place])
        #expect(left.notes[gone.id]?.contains(place.path) == true)
    }

    /// The leftovers card counts what the scan found, or says the leftovers were not checked when Clarify could not list
    /// the apps on the Mac, and then the Leftovers list says why and its column shows no size (spec 2026-10-30-013,
    /// R8.b).
    @Test func theLeftoversCardSaysWhenTheyWereNotChecked() {
        let found = [AppsFixtures.group("org.x.y", bytes: 10_400_000, files: ["Library/Caches/org.x.y"])]

        #expect(AppsListing.leftoversTitle(found, checked: true) == "10.4 MB of App Leftovers Found")
        #expect(AppsListing.leftoversTitle([], checked: false) == "App Leftovers Not Checked")
        #expect(
            AppsListing.leftoversDescription(checked: true)
                == "Find the files that apps you already removed left behind.")
        #expect(
            AppsListing.leftoversDescription(checked: false)
                == "Spotlight could not list the apps on this Mac, so Clarify did not look for their leftovers.")
        #expect(AppsListing.leftoversNote(checked: true) == nil)
        #expect(
            AppsListing.columnTotal(tab: .leftovers, leftovers: found, installers: [], leftoversChecked: true)
                == "10.4 MB")
        #expect(
            AppsListing.columnTotal(tab: .leftovers, leftovers: [], installers: [], leftoversChecked: false)
                == "Not Checked")
        #expect(
            AppsListing.columnTotal(tab: .installers, leftovers: [], installers: found, leftoversChecked: false)
                == "10.4 MB")
        #expect(
            AppsListing.leftoversNote(checked: false)
                == "Spotlight could not list the apps on this Mac, so Clarify did not look for their leftovers.")
    }

    /// The Leftovers footer counts the files the removal would take: an unticked subcategory's files do not count, and
    /// a group with every subcategory unticked counts nothing.
    @Test func theLeftoversFooterCountsOnlyTheTickedFiles() throws {
        let gone = Self.leftovers[0]
        let caches = try #require(gone.subcategories.first { $0.title == "Caches" })
        let logs = try #require(gone.subcategories.first { $0.title == "Logs" })
        func footer(_ deselected: Set<UUID>) -> String {
            AppsListing.footerText(
                tab: .leftovers, leftovers: Self.leftovers, selectedLeftoverIDs: [gone.id],
                deselectedSubcategoryIDs: deselected, selectedInstallerCount: 0, selectedAppCount: 0)
        }

        #expect(footer([]) == "2 Items Selected")
        #expect(footer([logs.id]) == "1 Items Selected")
        #expect(footer([caches.id, logs.id]) == "0 Items Selected")
    }

    /// A focus that starts on the overview or a completion checks the search the Uninstaller applies once it opens,
    /// so a typed search that would hide the linked app is cleared (T11 review).
    @Test func aFocusChecksTheSearchTheUninstallerApplies() throws {
        let apps = AppsFixtures.apps
        let raycast = try #require(apps.first { $0.displayName == "Raycast" })
        func hides(_ search: String, showing: Bool) -> Bool {
            AppsScreen.hidesInUninstaller(
                raycast, apps: apps, vendorFilter: .all, selectedAppIDs: [], searchText: search, showingSearch: showing,
                sortOrder: .name)
        }
        let screen = try String(
            contentsOf: URL(fileURLWithPath: #filePath)
                .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
                .appendingPathComponent("Sources/ClarifyPresentation/Features/Apps/AppsScreen.swift"),
            encoding: .utf8)

        #expect(hides("Notion", showing: true))
        #expect(!hides("Notion", showing: false))
        #expect(!hides("Ray", showing: true))
        #expect(screen.contains("if Self.hidesInUninstaller("))
    }

    /// Select All on Leftovers ticks the groups the search shows with every subcategory of theirs, and leaves the
    /// unticked subcategories of a group the search hides as they were (T11 review).
    @Test func selectAllKeepsTheSubcategoryUnticksOfHiddenGroups() throws {
        let groups = AppsFixtures.leftovers
        let shownSub = try #require(groups[0].subcategories.first).id
        let hiddenSub = try #require(groups[1].subcategories.first).id
        var selected: Set<UUID> = []
        var deselected: Set<UUID> = [shownSub, hiddenSub]

        AppsListing.selectAll([groups[0]], selected: &selected, deselectedSubcategories: &deselected)

        #expect(selected == [groups[0].id])
        #expect(deselected == [hiddenSub])
    }

    /// The manager's action has nothing to act on when the only ticked subcategory of a leftover group has no file,
    /// as an Installers subcategory with none: Container unticked leaves nothing to remove, though Installers has bytes.
    /// A ticked file is enough on Leftovers, whatever its bytes; other tabs need bytes (spec 019, R7).
    @Test func theManagerActsOnlyWhenALeftoverFileIsTicked() throws {
        let containerURL = URL(fileURLWithPath: "/tmp/clarify-tests-apps/Containers/com.autoclicker")
        let clicker = LeftoverGroup(
            expectedBundleID: "com.autoclicker", serviceFiles: [containerURL], totalSizeBytes: 40_000,
            subcategories: [
                LeftoverSubcategory(title: "Container", files: [containerURL], sizeBytes: 24_576),
                LeftoverSubcategory(title: "Installers", files: [], sizeBytes: 15_424),
            ])
        let container = try #require(clicker.subcategories.first { $0.title == "Container" })
        func canAct(_ deselected: Set<UUID>, tab: Tab = .leftovers, bytes: Int64 = 15_424) -> Bool {
            AppsListing.canAct(
                tab: tab, selectedBytes: bytes, leftovers: [clicker], selectedLeftoverIDs: [clicker.id],
                deselectedSubcategoryIDs: deselected)
        }

        #expect(canAct([]))
        #expect(!canAct([container.id]))
        #expect(canAct([], bytes: 0))
        #expect(!canAct([], tab: .installers, bytes: 0))
        #expect(canAct([container.id], tab: .installers))
    }

    /// An empty leftover, a preference of 0 bytes, can be removed: the manager's action has its file to act on (spec
    /// 019, R7.a).
    @Test func anEmptyLeftoverCanBeRemoved() {
        let file = URL(fileURLWithPath: "/tmp/clarify-tests-apps/Preferences/org.empty.thing.plist")
        let empty = LeftoverGroup(
            expectedBundleID: "org.empty.thing.plist", serviceFiles: [file], totalSizeBytes: 0,
            subcategories: LeftoverGroup.subcategories(of: [file], sizes: [0]))

        #expect(
            AppsListing.canAct(
                tab: .leftovers, selectedBytes: 0, leftovers: [empty], selectedLeftoverIDs: [empty.id],
                deselectedSubcategoryIDs: []))
    }

    /// A scan ticks every leftover group, and no app on the Uninstaller; the Updater ticks nothing.
    @Test func aScanTicksTheLeftoversButNoAppToUninstall() {
        let after = AppsListing.selectionAfterScan(leftovers: Self.leftovers)

        #expect(after.apps.isEmpty)
        #expect(after.leftovers == Set(Self.leftovers.map(\.id)))
    }
}

@Suite("File icons")
@MainActor
struct FileIconCacheTests {
    @Test func anIconIsFetchedOnceUntilTheNextScan() {
        var fetched: [String] = []
        let icons = FileIconCache(fetch: { path in
            fetched.append(path)
            return NSImage(size: NSSize(width: 16, height: 16))
        })
        let first = icons.icon(forFile: "/Applications/Sample.app")
        #expect(icons.icon(forFile: "/Applications/Sample.app") === first)
        _ = icons.icon(forFile: "/Applications/Other.app")
        #expect(fetched == ["/Applications/Sample.app", "/Applications/Other.app"])

        icons.removeAll()
        _ = icons.icon(forFile: "/Applications/Sample.app")
        #expect(fetched == ["/Applications/Sample.app", "/Applications/Other.app", "/Applications/Sample.app"])
    }

    @Test func aRemovedIconIsFetchedAgainAndTheOthersAreKept() {
        var fetched: [String] = []
        let icons = FileIconCache(fetch: { path in
            fetched.append(path)
            return NSImage(size: NSSize(width: 16, height: 16))
        })
        _ = icons.icon(forFile: "/Applications/Sample.app")
        _ = icons.icon(forFile: "/Applications/Other.app")

        icons.removeIcon(forFile: "/Applications/Sample.app")
        _ = icons.icon(forFile: "/Applications/Other.app")
        _ = icons.icon(forFile: "/Applications/Sample.app")
        #expect(fetched == ["/Applications/Sample.app", "/Applications/Other.app", "/Applications/Sample.app"])
    }
}
