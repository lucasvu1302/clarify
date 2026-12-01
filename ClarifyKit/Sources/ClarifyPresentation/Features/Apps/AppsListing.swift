import ClarifyDomain
import Foundation

/// The lists, counts, totals and labels the Applications screen shows, worked out from its apps, groups and choices.
/// Each rule is the screen's own, moved here unchanged, so that a drawing works each one out once and the tests can
/// check them.
enum AppsListing {
    typealias Tab = AppsScreen.SubModuleTab
    typealias VendorFilter = AppsScreen.VendorFilter
    typealias SortOrder = AppsScreen.AppSortOrder

    /// How long after an app was last opened it counts as unused: 183 days, about six months.
    static let unusedAfter: TimeInterval = 183 * 86_400

    /// Whether `app` is unused at `now`: Spotlight says it was last opened more than `unusedAfter` before. An app
    /// Spotlight has no date for is not, as Clarify cannot tell (ADR-CLARIFY-2026-10-29-004).
    static func isUnused(_ app: InstalledAppInfo, now: Date) -> Bool {
        app.lastUsedDate.map { now.timeIntervalSince($0) > unusedAfter } ?? false
    }

    /// The apps the Uninstaller lists for `vendorFilter` and `searchText`, in `sortOrder`; Unused as of `now`.
    static func filtered(
        _ apps: [InstalledAppInfo], vendorFilter: VendorFilter, selectedAppIDs: Set<UUID>, searchText: String,
        sortOrder: SortOrder, now: Date = Date()
    ) -> [InstalledAppInfo] {
        var list = apps
        switch vendorFilter {
        case .all:
            break
        case .selected:
            list = list.filter { selectedAppIDs.contains($0.id) }
        case .unused:
            list = list.filter { isUnused($0, now: now) }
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
        if sortOrder == .name {
            return list.sorted { $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending }
        } else {
            return list.sorted { $0.totalSizeBytes > $1.totalSizeBytes }
        }
    }

    /// The leftover or installer groups whose name or bundle identifier contains `searchText`: by name, or the largest
    /// first and then by name.
    static func sortedGroups(_ groups: [LeftoverGroup], searchText: String, sortOrder: SortOrder) -> [LeftoverGroup] {
        var list = groups
        if !searchText.isEmpty {
            list = list.filter {
                $0.displayName.localizedCaseInsensitiveContains(searchText)
                    || $0.expectedBundleID.localizedCaseInsensitiveContains(searchText)
            }
        }
        if sortOrder == .name {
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

    /// The apps with an update, one per bundle identifier (the copy in /Applications/ when there are two), by name and
    /// apps of one name by bundle identifier: no app comes first for its name. Versions skipped in `skippedVersions`
    /// stay hidden unless `includeSkipped` is true.
    static func updatable(
        _ apps: [InstalledAppInfo],
        skippedVersions: [String: String] = [:],
        includeSkipped: Bool = false
    ) -> [InstalledAppInfo] {
        let realUpdatable = apps.filter { app in
            guard app.hasUpdateAvailable else { return false }
            if !includeSkipped && isUpdateSkipped(app, skippedVersions: skippedVersions) {
                return false
            }
            return true
        }
        var uniqueByBundleID: [String: InstalledAppInfo] = [:]
        for app in realUpdatable {
            let bid = app.bundleIdentifier.lowercased()
            if let existing = uniqueByBundleID[bid] {
                if app.bundleURL.path.hasPrefix("/Applications/")
                    && !existing.bundleURL.path.hasPrefix("/Applications/")
                {
                    uniqueByBundleID[bid] = app
                }
            } else {
                uniqueByBundleID[bid] = app
            }
        }
        return uniqueByBundleID.values.sorted {
            let order = $0.displayName.localizedCaseInsensitiveCompare($1.displayName)
            if order != .orderedSame { return order == .orderedAscending }
            return $0.bundleIdentifier.lowercased() < $1.bundleIdentifier.lowercased()
        }
    }

    static func isUpdateSkipped(_ app: InstalledAppInfo, skippedVersions: [String: String]) -> Bool {
        app.isUpdateSkipped(in: skippedVersions)
    }

    /// Whether a skip in `skippedVersions` hides an update of `apps`, so that Show Skipped would show more.
    static func hidesSkippedUpdates(_ apps: [InstalledAppInfo], skippedVersions: [String: String]) -> Bool {
        apps.contains { $0.hasUpdateAvailable && isUpdateSkipped($0, skippedVersions: skippedVersions) }
    }

    /// Whether Show Skipped stays on after the skips changed to `skippedVersions`: only while a skip still hides an
    /// update, so the next Skip This Version hides its app again.
    static func keepsShowingSkipped(
        _ showing: Bool, apps: [InstalledAppInfo], skippedVersions: [String: String]
    ) -> Bool {
        showing && hidesSkippedUpdates(apps, skippedVersions: skippedVersions)
    }

    /// The apps of `apps` a quit prompt may ask to quit, as targets: never Clarify, an app the system restricts, one
    /// Clarify protects or one on an Ignore List, which the removal refuses anyway (`SafetyExclusionPolicy`).
    static func quitTargets(of apps: [InstalledAppInfo], ignoreList: IgnoreList) -> [AppBundleTarget] {
        apps.filter { app in
            !SafetyExclusionPolicy.isAppProtected(
                bundleURL: app.bundleURL, bundleIdentifier: app.bundleIdentifier,
                isSystemRestricted: app.isSystemRestricted, ignoreList: ignoreList)
        }
        .map { AppBundleTarget(bundleID: $0.bundleIdentifier, bundleURL: $0.bundleURL, displayName: $0.displayName) }
    }

    /// The apps of `apps` that `open`, the apps a quit prompt found open, still lists: by the bundle's path when the
    /// listing gives one, so that of two copies under one bundle id only the open one is, and by bundle id, in any
    /// case, when it gives none.
    static func stillOpenApps(_ apps: [InstalledAppInfo], open: [RunningApp]) -> [InstalledAppInfo] {
        apps.filter { app in
            open.contains { running in
                guard let path = running.path else {
                    return running.bundleID.caseInsensitiveCompare(app.bundleIdentifier) == .orderedSame
                }
                return samePath(path, app.bundleURL)
            }
        }
    }

    /// The target of `targets` that a request to quit `running`, an app the quit prompt listed, goes to: the copy at the
    /// path the prompt listed, or, when it listed none, the first with its bundle id.
    static func quitTarget(for running: RunningApp, among targets: [AppBundleTarget]) -> AppBundleTarget? {
        guard let path = running.path else {
            return targets.first { $0.bundleID.caseInsensitiveCompare(running.bundleID) == .orderedSame }
        }
        return targets.first { samePath(path, $0.bundleURL) }
    }

    private static func samePath(_ path: String, _ bundle: URL) -> Bool {
        URL(fileURLWithPath: path).standardizedFileURL.path == bundle.standardizedFileURL.path
    }

    static func expertServiceFiles(of app: InstalledAppInfo) -> [ServiceFile] {
        if !app.detailedServiceFiles.isEmpty {
            return app.detailedServiceFiles.filter { $0.kind != .bundle }
        }
        return app.serviceFiles.map { url in
            let parent = url.standardizedFileURL.deletingLastPathComponent().lastPathComponent
            let kind: ServiceFileKind =
                (parent == "Preferences" || parent == "ByHost") ? .preferences : .applicationSupport
            return ServiceFile(url: url, kind: kind, size: app.fileSizes[url] ?? 0)
        }
    }

    /// The Expert Mode selection of `app`, holding the listing of each of its folders `loaded` has items for: a folder
    /// opened under another app that lists it too is the same listing here, so a tick inside it is never lost.
    static func expertSelection(
        for app: InstalledAppInfo, selections: [UUID: NestedSelection], loaded: [URL: [FolderItem]]
    ) -> NestedSelection {
        var selection = selections[app.id] ?? defaultExpertSelection(for: app)
        guard !loaded.isEmpty else { return selection }
        for file in expertServiceFiles(of: app) where file.opensInExpertMode {
            if let items = loaded[file.url] {
                selection.record(items.map(\.url), in: file.url)
            }
        }
        return selection
    }

    /// The selection `updated`, the app a Reset left, keeps after the Reset: the one it had, so the unticks of the
    /// files that stayed hold.
    static func selectionAfterReset(previous: NestedSelection?, of updated: InstalledAppInfo) -> NestedSelection {
        previous ?? defaultExpertSelection(for: updated)
    }

    /// How a simple-mode row of a ticked `app` shows its tick, from `resolved`, the app as a removal would take it: on,
    /// off, or mixed when Expert Mode left part of the row's files out.
    static func subrowState(_ row: Subrow, app: InstalledAppInfo, resolved: InstalledAppInfo) -> NestedSelection.State {
        guard row.file != app.bundleURL else { return .on }
        func isPreference(_ file: URL) -> Bool { file.deletingLastPathComponent().lastPathComponent == "Preferences" }
        let files = isPreference(row.file) ? [row.file] : app.serviceFiles.filter { !isPreference($0) }
        let chosen = resolved.serviceFiles
        let whole = files.filter { chosen.contains($0) }.count
        if whole == files.count { return .on }
        let partly = files.contains { file in chosen.contains { NestedSelection.contains($0, in: file) } }
        return whole == 0 && !partly ? .off : .mixed
    }

    static func defaultExpertSelection(for app: InstalledAppInfo) -> NestedSelection {
        let urls = expertServiceFiles(of: app)
            .filter { $0.selectedByDefault && !$0.isShared }
            .map(\.url)
        return NestedSelection(checked: Set(urls))
    }

    private static func normalizedFilePath(_ url: URL) -> String {
        var path = url.standardizedFileURL.path(percentEncoded: false)
        while path.count > 1 && path.hasSuffix("/") {
            path.removeLast()
        }
        return path
    }

    /// The size of each of `app`'s files and of each loaded folder's items, by normalized path, built once so each
    /// file chosen is looked up at once: a folder of thousands of items costs no more than its items.
    private static func sizeIndex(of app: InstalledAppInfo, loadedFolderItems: [URL: [FolderItem]]) -> [String: Int64] {
        var index: [String: Int64] = [:]
        func add(_ url: URL, _ size: Int64) {
            let key = normalizedFilePath(url)
            if index[key] == nil { index[key] = size }
        }
        for (url, size) in app.fileSizes { add(url, size) }
        for file in app.detailedServiceFiles { add(file.url, max(file.size, file.fileSize)) }
        for items in loadedFolderItems.values {
            for item in items { add(item.url, item.size) }
        }
        return index
    }

    /// The app as Uninstall takes it: with the files its Expert Mode selection keeps. Expert Mode only changes the
    /// view, so a selection that differs from the scan's holds with the mode off; one left as scanned takes the app as
    /// scanned.
    static func resolvedUninstallApp(
        _ app: InstalledAppInfo,
        expertMode: Bool,
        expertSelections: [UUID: NestedSelection],
        loadedFolderItems: [URL: [FolderItem]] = [:]
    ) -> InstalledAppInfo {
        let files = expertServiceFiles(of: app).map(\.url)
        let chosen = expertSelection(for: app, selections: expertSelections, loaded: loadedFolderItems).targets(files)
        if !expertMode, chosen == defaultExpertSelection(for: app).targets(files) {
            return app
        }
        let hasSizeMetadata = !app.fileSizes.isEmpty || !app.detailedServiceFiles.isEmpty
        let sizes = sizeIndex(of: app, loadedFolderItems: loadedFolderItems)
        func size(_ url: URL) -> Int64 { sizes[normalizedFilePath(url)] ?? 0 }
        let computedTotal = chosen.reduce(size(app.bundleURL)) { $0 + size($1) }
        return InstalledAppInfo(
            id: app.id,
            bundleURL: app.bundleURL,
            bundleIdentifier: app.bundleIdentifier,
            displayName: app.displayName,
            version: app.version,
            vendor: app.vendor,
            totalSizeBytes: hasSizeMetadata ? computedTotal : app.totalSizeBytes,
            serviceFiles: chosen,
            hasUpdateAvailable: app.hasUpdateAvailable,
            updateCheckFailed: app.updateCheckFailed,
            isAppStore: app.isAppStore,
            lastUsedDate: app.lastUsedDate,
            updateNewVersion: app.updateNewVersion,
            updateReleaseDate: app.updateReleaseDate,
            updateSizeBytes: app.updateSizeBytes,
            updateReleaseNotes: app.updateReleaseNotes,
            fileSizes: app.fileSizes,
            bundleName: app.bundleName,
            architectures: app.architectures,
            isSystemRestricted: app.isSystemRestricted,
            detailedServiceFiles: app.detailedServiceFiles
        )
    }

    static func applyingReset(to app: InstalledAppInfo, outcomes: [RemovalOutcome]) -> InstalledAppInfo {
        var movedURLs = Set<URL>()
        var movedBytes: Int64 = 0
        for outcome in outcomes {
            if case .moved(let bytes) = outcome.status {
                movedURLs.insert(outcome.url)
                movedURLs.insert(outcome.url.standardizedFileURL)
                let known =
                    app.fileSizes[outcome.url]
                    ?? app.detailedServiceFiles.first(where: { $0.url == outcome.url }).map {
                        max($0.size, $0.fileSize)
                    }
                    ?? bytes
                movedBytes += max(known, bytes)
            }
        }
        guard !movedURLs.isEmpty else { return app }
        let isKept: (URL) -> Bool = { !movedURLs.contains($0) && !movedURLs.contains($0.standardizedFileURL) }
        let keptServiceFiles = app.serviceFiles.filter(isKept)
        let keptDetailed = app.detailedServiceFiles.filter { $0.kind == .bundle || isKept($0.url) }
        let keptSizes = app.fileSizes.filter { $0.key == app.bundleURL || isKept($0.key) }
        let bundleFloor =
            keptSizes[app.bundleURL]
            ?? keptDetailed.first(where: { $0.kind == .bundle }).map { max($0.size, $0.fileSize) }
            ?? 0
        return InstalledAppInfo(
            id: app.id,
            bundleURL: app.bundleURL,
            bundleIdentifier: app.bundleIdentifier,
            displayName: app.displayName,
            version: app.version,
            vendor: app.vendor,
            totalSizeBytes: max(bundleFloor, app.totalSizeBytes - movedBytes),
            serviceFiles: keptServiceFiles,
            hasUpdateAvailable: app.hasUpdateAvailable,
            updateCheckFailed: app.updateCheckFailed,
            isAppStore: app.isAppStore,
            lastUsedDate: app.lastUsedDate,
            updateNewVersion: app.updateNewVersion,
            updateReleaseDate: app.updateReleaseDate,
            updateSizeBytes: app.updateSizeBytes,
            updateReleaseNotes: app.updateReleaseNotes,
            fileSizes: keptSizes,
            bundleName: app.bundleName,
            architectures: app.architectures,
            isSystemRestricted: app.isSystemRestricted,
            detailedServiceFiles: keptDetailed
        )
    }

    /// The files a Reset of `app` takes: those its Expert Mode selection keeps that the reset policy allows, whatever
    /// the mode shows, the way Uninstall takes them.
    static func resetURLs(
        for app: InstalledAppInfo, selections: [UUID: NestedSelection], loaded: [URL: [FolderItem]],
        keepPreferences: Bool
    ) -> [URL] {
        let chosen = expertSelection(for: app, selections: selections, loaded: loaded)
            .targets(expertServiceFiles(of: app).map(\.url))
        return AppResetPolicy.resetURLs(for: app, chosen: chosen, keepPreferences: keepPreferences)
    }

    /// The bytes each of `urls` takes, as the scan or a folder load measured it.
    static func sizes(
        of urls: [URL], app: InstalledAppInfo, loaded: [URL: [FolderItem]]
    ) -> [Int64] {
        let index = sizeIndex(of: app, loadedFolderItems: loaded)
        return urls.map { index[normalizedFilePath($0)] ?? 0 }
    }

    /// Changes the default app of `binding`'s role to `url` through `engine`, then reads every binding again whatever
    /// happened, as part of a change may have taken; `failed` says the change did not take. Choosing the app that
    /// already is the default sends nothing and reads nothing (nil bindings).
    static func changingDefaultApp(
        _ url: URL, binding: DefaultAppBinding, engine: any ApplicationsManaging
    ) async -> (bindings: [DefaultAppBinding]?, failed: Bool) {
        guard url.standardizedFileURL != binding.currentHandler?.bundleURL.standardizedFileURL else {
            return (nil, false)
        }
        let changed = await engine.setDefaultApplication(url, for: binding.role)
        return (await engine.loadDefaultAppBindings(), !changed)
    }

    /// Whether `app` offers Reset App…: never for an app the system restricts, one Clarify protects or one on an Ignore
    /// List, which the reset refuses anyway.
    static func canReset(_ app: InstalledAppInfo, ignoreList: IgnoreList) -> Bool {
        !SafetyExclusionPolicy.isAppProtected(
            bundleURL: app.bundleURL, bundleIdentifier: app.bundleIdentifier,
            isSystemRestricted: app.isSystemRestricted, ignoreList: ignoreList)
    }

    /// What a Reset of the files `files` did, from its `outcomes`; a file the outcomes say nothing about stays for the
    /// reason given for `bundle`, when there is one.
    static func resetTally(files: [URL], outcomes: [RemovalOutcome], bundle: URL? = nil) -> RemovalTally {
        let statuses = Dictionary(outcomes.map { ($0.url, $0.status) }, uniquingKeysWith: { first, _ in first })
        let fallback = bundle.flatMap { statuses[$0] } ?? .failed(.other)
        var tally = RemovalTally()
        var namesByNote: [(note: String, names: [String])] = []
        for file in files {
            let st = statuses[file] ?? fallback
            if case .moved = st {
                tally.moved += 1
            } else {
                tally.left += 1
                if RemovalNotes.waits(st) {
                    tally.waiting.append(st)
                    continue
                }
                let note = RemovalNotes.note(for: st) ?? ""
                if let idx = namesByNote.firstIndex(where: { $0.note == note }) {
                    namesByNote[idx].names.append(file.lastPathComponent)
                } else {
                    namesByNote.append((note, [file.lastPathComponent]))
                }
            }
        }
        tally.filesLeft = namesByNote.map { RemovalTally.FilesLeft(note: $0.note, names: $0.names) }
        return tally
    }

    /// Select All on Leftovers: ticks the groups the search shows, with every subcategory of theirs; a group the search
    /// hides keeps its ticks and its unticked subcategories (SPEC-CLARIFY-2026-11-30-001, R5; T11 review).
    static func selectAll(
        _ shown: [LeftoverGroup], selected: inout Set<UUID>, deselectedSubcategories: inout Set<UUID>
    ) {
        selected.formUnion(shown.map(\.id))
        deselectedSubcategories.subtract(shown.flatMap(\.subcategories).map(\.id))
    }

    /// The three apps the Updates card shows: the first three of `updatable`.
    static func showcase(_ updatable: [InstalledAppInfo]) -> [InstalledAppInfo] {
        Array(updatable.prefix(3))
    }

    /// The bytes the selection on `tab` would remove; nothing on the Updater, which selects nothing. A leftover group
    /// counts without its deselected subcategories.
    static func selectedBytes(
        tab: Tab, apps: [InstalledAppInfo], leftovers: [LeftoverGroup], installers: [LeftoverGroup],
        selectedAppIDs: Set<UUID>, selectedLeftoverIDs: Set<UUID>, deselectedSubcategoryIDs: Set<UUID>,
        selectedInstallerIDs: Set<UUID>, expertMode: Bool = false,
        expertSelections: [UUID: NestedSelection] = [:], loadedFolderItems: [URL: [FolderItem]] = [:]
    ) -> Int64 {
        switch tab {
        case .uninstaller:
            return apps.filter { selectedAppIDs.contains($0.id) }.reduce(Int64(0)) { total, app in
                let resolved = resolvedUninstallApp(
                    app, expertMode: expertMode, expertSelections: expertSelections,
                    loadedFolderItems: loadedFolderItems)
                return total + resolved.totalSizeBytes
            }
        case .updater, .defaultApps:
            return 0
        case .leftovers:
            return leftovers.filter { selectedLeftoverIDs.contains($0.id) }.reduce(Int64(0)) { group, next in
                let deselectedBytes = next.subcategories
                    .filter { deselectedSubcategoryIDs.contains($0.id) }
                    .reduce(Int64(0)) { $0 + $1.sizeBytes }
                return group + max(next.totalSizeBytes - deselectedBytes, 0)
            }
        case .installers:
            return installers.filter { selectedInstallerIDs.contains($0.id) }.reduce(Int64(0)) {
                $0 + $1.totalSizeBytes
            }
        }
    }

    /// How many apps each vendor filter lists, the stores, vendors and unused apps counted in one pass. Selected counts
    /// every selected id; Unused counts as of `now`.
    static func vendorCounts(_ apps: [InstalledAppInfo], selectedCount: Int, now: Date = Date()) -> [VendorFilter: Int]
    {
        var unused = 0
        var appStore = 0
        var apple = 0
        var google = 0
        for app in apps {
            if isUnused(app, now: now) { unused += 1 }
            if app.isAppStore { appStore += 1 }
            if app.vendor == "Apple" {
                apple += 1
            } else if app.vendor == "Google" {
                google += 1
            }
        }
        return [
            .all: apps.count, .selected: selectedCount, .unused: unused, .appStore: appStore,
            .otherStore: apps.count - appStore, .apple: apple, .google: google, .other: apps.count - apple - google,
        ]
    }

    /// The footer's count, such as "3 Applications Selected". On Leftovers each group a removal would take counts
    /// the files it would take, at least one; ids that match no group count themselves.
    static func footerText(
        tab: Tab, leftovers: [LeftoverGroup], selectedLeftoverIDs: Set<UUID>, deselectedSubcategoryIDs: Set<UUID>,
        selectedInstallerCount: Int, selectedAppCount: Int
    ) -> String {
        switch tab {
        case .leftovers:
            let fileCount = tickedLeftoverGroups(
                leftovers, selectedLeftoverIDs: selectedLeftoverIDs, deselectedSubcategoryIDs: deselectedSubcategoryIDs
            ).reduce(0) { $0 + max($1.serviceFiles.count, 1) }
            let matchesNoGroup = !leftovers.contains { selectedLeftoverIDs.contains($0.id) }
            let totalCount = matchesNoGroup ? selectedLeftoverIDs.count : fileCount
            return "\(totalCount) \(String(localized: "Items Selected"))"
        case .installers:
            return "\(selectedInstallerCount) \(String(localized: "Items Selected"))"
        case .uninstaller:
            return "\(selectedAppCount) \(String(localized: "Applications Selected"))"
        case .updater, .defaultApps:
            // The Updater and Default Apps have no selection footer.
            return ""
        }
    }

    /// The key of what the Select menu shows: "All" when everything listed is selected, and also whenever anything is,
    /// as the prototype showed it; "None" when nothing is.
    static func selectLabel(
        tab: Tab, leftovers: [LeftoverGroup], installers: [LeftoverGroup], filtered: [InstalledAppInfo],
        selectedLeftoverIDs: Set<UUID>, selectedInstallerIDs: Set<UUID>, selectedAppIDs: Set<UUID>,
        selectedBytes: Int64
    ) -> String {
        let isAll: Bool = {
            switch tab {
            case .leftovers: return !leftovers.isEmpty && selectedLeftoverIDs.count == leftovers.count
            case .installers:
                return !installers.isEmpty && selectedInstallerIDs.count == installers.count
            case .updater, .defaultApps: return false
            case .uninstaller:
                return !filtered.isEmpty && selectedAppIDs.count == filtered.count
            }
        }()
        return isAll ? "All" : (selectedBytes == 0 ? "None" : "All")
    }

    /// A row an expanded app shows under it: its title, the file its arrow reveals, and its size, nil when unknown.
    struct Subrow: Equatable {
        let title: String
        let file: URL
        let size: Int64?
    }

    /// The rows an expanded app shows, each with the size the scan measured, or none when it measured none: its bundle,
    /// its preference file when it has one, and its other own files added up when it has any, whose arrow reveals the
    /// first.
    static func subrows(of app: InstalledAppInfo) -> [Subrow] {
        func measured(_ files: [URL]) -> Int64? {
            let sizes = files.compactMap { app.fileSizes[$0] }
            return sizes.count == files.count ? sizes.reduce(0, +) : nil
        }
        var rows = [Subrow(title: "Binaries", file: app.bundleURL, size: measured([app.bundleURL]))]
        // A preference file is one in a Preferences folder, whatever the app's id holds.
        func isPreference(_ file: URL) -> Bool { file.deletingLastPathComponent().lastPathComponent == "Preferences" }
        let preferences = app.serviceFiles.filter(isPreference)
        if let first = preferences.first {
            rows.append(Subrow(title: "Preferences", file: first, size: measured([first])))
        }
        let supporting = app.serviceFiles.filter { !isPreference($0) }
        if let first = supporting.first {
            rows.append(Subrow(title: "Supporting Files", file: first, size: measured(supporting)))
        }
        return rows
    }

    /// The facts the Updater shows about an app's update, each a label and its value: where the app came from, the
    /// version installed and the new one when known, and the update's release date, in `locale` and `timeZone`, and
    /// size when known (ADR-CLARIFY-2026-10-29-004).
    static func updateDetails(
        of app: InstalledAppInfo, locale: Locale = .current, timeZone: TimeZone = .current
    ) -> [(label: String, value: String)] {
        var details = [
            ("Source:", app.isAppStore ? "App Store" : "Other".translated),
            ("Version:", app.updateNewVersion.map { "\(app.version) > \($0)" } ?? app.version),
        ]
        if let date = app.updateReleaseDate {
            details.append(("Release Date:", AppsScreen.rowDateText(date, locale: locale, timeZone: timeZone)))
        }
        if let bytes = app.updateSizeBytes {
            details.append(("Update Size:", ThemeStyle.formatBytes(bytes)))
        }
        return details
    }

    /// What the Updater says about the apps whose update check failed, one app counted once by its bundle id; nil when
    /// every app was checked.
    static func uncheckedNote(_ apps: [InstalledAppInfo]) -> String? {
        let count = Set(apps.filter(\.updateCheckFailed).map { $0.bundleIdentifier.lowercased() }).count
        switch count {
        case 0: return nil
        case 1: return String(localized: "1 app could not be checked for updates.")
        default: return String(localized: "\(count) apps could not be checked for updates.")
        }
    }

    /// The title of the bento's leftovers card: the bytes of `leftovers` found, or that the leftovers were not checked
    /// when the scan could not list the apps on the Mac (ADR-CLARIFY-2026-10-30-008).
    static func leftoversTitle(_ leftovers: [LeftoverGroup], checked: Bool) -> String {
        guard checked else { return String(localized: "App Leftovers Not Checked") }
        let bytes = leftovers.reduce(Int64(0)) { $0 + $1.totalSizeBytes }
        return String(localized: "\(ThemeStyle.formatBytes(bytes)) of App Leftovers Found")
    }

    /// The total the Leftovers or Installation Files column shows under its name: the bytes its groups take, or, for
    /// leftovers the scan could not check, no size at all (ADR-CLARIFY-2026-10-29-004).
    static func columnTotal(
        tab: Tab, leftovers: [LeftoverGroup], installers: [LeftoverGroup], leftoversChecked: Bool
    ) -> String {
        if tab == .leftovers && !leftoversChecked {
            return String(localized: "Not Checked")
        }
        let groups = tab == .installers ? installers : leftovers
        return ThemeStyle.formatBytes(groups.reduce(Int64(0)) { $0 + $1.totalSizeBytes })
    }

    /// What the bento's leftovers card says under its title: what Remove does, or why the leftovers were not checked.
    static func leftoversDescription(checked: Bool) -> String {
        leftoversNote(checked: checked)
            ?? String(
                localized: "Find the files that apps you already removed left behind.")
    }

    /// Why the Leftovers list lists nothing when the scan could not list the apps on the Mac; nil when it could.
    static func leftoversNote(checked: Bool) -> String? {
        checked
            ? nil
            : String(
                localized: "Spotlight could not list the apps on this Mac, so Clarify did not look for their leftovers."
            )
    }

    /// Where the user can update `app`, which Clarify does not do itself: in the App Store for an app from it, from the
    /// app otherwise.
    static func updateNote(for app: InstalledAppInfo) -> String {
        app.isAppStore
            ? String(localized: "Update it in the App Store.") : String(localized: "Update it from the app itself.")
    }

    /// What a removal did to the items it was asked for: how many moved, how many stayed, the own files of the apps
    /// that went that stayed where they were, by why, each with its name, and the outcome of each item it left outside
    /// the Trash.
    struct RemovalTally: Equatable {
        var moved = 0
        var left = 0
        var filesLeft: [FilesLeft] = []
        /// The outcome of each bundle, own file or group file the removal left outside the Trash, for the completion's
        /// list of where they wait; those files are not in `filesLeft`, so the completion names each once (T11 review
        /// F5, F6).
        var waiting: [RemovalOutcome.Status] = []

        /// The files left for one reason: the reason's note and the files' names.
        struct FilesLeft: Equatable {
            let note: String
            let names: [String]
        }
    }

    /// What removing `apps` and `groups` did, from the removal's `outcomes` matched by URL: each bundle, each own file
    /// of an app whose bundle moved, and each group's file is an item, and one the outcomes say nothing about stayed.
    static func removalTally(
        apps: [InstalledAppInfo], groups: [LeftoverGroup], outcomes: [RemovalOutcome]
    ) -> RemovalTally {
        let statuses = Dictionary(outcomes.map { ($0.url, $0.status) }, uniquingKeysWith: { first, _ in first })
        func status(_ url: URL) -> RemovalOutcome.Status { statuses[url] ?? .failed(.other) }
        func moved(_ url: URL) -> Bool { if case .moved = status(url) { true } else { false } }
        var tally = RemovalTally()
        var namesByNote: [(note: String, names: [String])] = []
        for app in apps {
            guard moved(app.bundleURL) else {
                tally.left += 1
                if RemovalNotes.waits(status(app.bundleURL)) {
                    tally.waiting.append(status(app.bundleURL))
                }
                // A file root staged follows its own step whatever became of the bundle: one that reached the Trash
                // counts as moved and one that waits outside the Trash is listed; the user's own files stay with the
                // app (spec 30-006, PC9; T11 review).
                for file in app.serviceFiles {
                    if moved(file) {
                        tally.moved += 1
                    } else if RemovalNotes.waits(status(file)) {
                        tally.left += 1
                        tally.waiting.append(status(file))
                    }
                }
                continue
            }
            tally.moved += 1
            for file in app.serviceFiles {
                guard !moved(file) else {
                    tally.moved += 1
                    continue
                }
                tally.left += 1
                if RemovalNotes.waits(status(file)) {
                    tally.waiting.append(status(file))
                    continue
                }
                let note = RemovalNotes.note(for: status(file)) ?? ""
                if let index = namesByNote.firstIndex(where: { $0.note == note }) {
                    namesByNote[index].names.append(file.lastPathComponent)
                } else {
                    namesByNote.append((note, [file.lastPathComponent]))
                }
            }
        }
        for file in groups.flatMap(\.serviceFiles) {
            if moved(file) {
                tally.moved += 1
            } else {
                tally.left += 1
                if RemovalNotes.waits(status(file)) {
                    tally.waiting.append(status(file))
                }
            }
        }
        tally.filesLeft = namesByNote.map { RemovalTally.FilesLeft(note: $0.note, names: $0.names) }
        return tally
    }

    /// A removal's outcomes with each app still open after Continue refused as running, so it stays where it is and its
    /// row says "This app is open. Quit it, then clean it again." (ADR-CLARIFY-2026-11-30-003).
    static func outcomesKeepingOpenApps(_ outcomes: [RemovalOutcome], stillOpen: [InstalledAppInfo]) -> [RemovalOutcome]
    {
        outcomes + stillOpen.map { RemovalOutcome(url: $0.bundleURL, status: .refused(.appRunning)) }
    }

    /// The completion's title and the words after its number, from what a removal did: everything, part of it, or
    /// nothing (ADR-CLARIFY-2026-10-29-004).
    static func completion(_ tally: RemovalTally) -> (title: String, subtitle: String) {
        if tally.moved == 0 {
            ("Nothing was removed", "moved to the Trash")
        } else if tally.left > 0 {
            ("Applications partly cleaned", "moved to the Trash")
        } else {
            ("Applications cleaned!", "processed cleanly")
        }
    }

    /// What a removal on `tab` asks the engine to remove: the selected apps on the Uninstaller, the ticked leftover
    /// groups with the files of their ticked subcategories, the selected installers, and nothing on the Updater.
    static func removalRequest(
        tab: Tab, apps: [InstalledAppInfo], leftovers: [LeftoverGroup], installers: [LeftoverGroup],
        selectedAppIDs: Set<UUID>, selectedLeftoverIDs: Set<UUID>, deselectedSubcategoryIDs: Set<UUID>,
        selectedInstallerIDs: Set<UUID>, expertMode: Bool = false,
        expertSelections: [UUID: NestedSelection] = [:], loadedFolderItems: [URL: [FolderItem]] = [:]
    ) -> (apps: [InstalledAppInfo], groups: [LeftoverGroup]) {
        let appsToRemove =
            tab == .uninstaller
            ? apps
                .filter { selectedAppIDs.contains($0.id) }
                .map {
                    resolvedUninstallApp(
                        $0, expertMode: expertMode, expertSelections: expertSelections,
                        loadedFolderItems: loadedFolderItems)
                }
            : []
        let leftoversToRemove =
            tab == .leftovers
            ? tickedLeftoverGroups(
                leftovers, selectedLeftoverIDs: selectedLeftoverIDs, deselectedSubcategoryIDs: deselectedSubcategoryIDs)
            : []
        let installersToRemove = tab == .installers ? installers.filter { selectedInstallerIDs.contains($0.id) } : []
        return (appsToRemove, leftoversToRemove + installersToRemove)
    }

    /// The groups a removal leaves, from its `outcomes`: a group none of whose files moved stays as it was, one with no
    /// file left goes, and one with files left stays with only those, smaller by what moved, its subcategories keeping
    /// their files left, smaller by what moved from them, and a subcategory with no file left dropped. A group the
    /// removal could not empty keeps why its first file left stayed; `locations` gives where a file of a group waits
    /// when the removal left it in a staging folder, for its row's Show in Finder; `keptBytes` is what those groups
    /// still take.
    static func groupsLeft(_ groups: [LeftoverGroup], outcomes: [RemovalOutcome]) -> (
        groups: [LeftoverGroup], notes: [UUID: String], locations: [UUID: URL], keptBytes: Int64
    ) {
        let statuses = Dictionary(outcomes.map { ($0.url, $0.status) }, uniquingKeysWith: { first, _ in first })
        func movedBytes(_ file: URL) -> Int64? {
            if case .moved(let bytes) = statuses[file] { bytes } else { nil }
        }
        func freed(_ files: [URL]) -> Int64 {
            files.reduce(Int64(0)) { $0 + (movedBytes($1) ?? 0) }
        }
        var notes: [UUID: String] = [:]
        var locations: [UUID: URL] = [:]
        var keptBytes: Int64 = 0
        let left: [LeftoverGroup] = groups.compactMap { group in
            let note = group.serviceFiles.lazy.compactMap { statuses[$0] }.compactMap(RemovalNotes.note(for:)).first
            let place = group.serviceFiles.lazy.compactMap { statuses[$0] }.compactMap(RemovalNotes.location(for:))
                .first
            let remaining = group.serviceFiles.filter { movedBytes($0) == nil }
            guard remaining.count < group.serviceFiles.count || note != nil else { return group }
            guard !remaining.isEmpty else { return nil }
            let subcategories = group.subcategories.compactMap { sub -> LeftoverSubcategory? in
                let files = sub.files.filter { movedBytes($0) == nil }
                guard files.count < sub.files.count else { return sub }
                guard !files.isEmpty else { return nil }
                return LeftoverSubcategory(
                    id: sub.id, title: sub.title, files: files, sizeBytes: max(0, sub.sizeBytes - freed(sub.files)))
            }
            let kept = LeftoverGroup(
                id: group.id, expectedBundleID: group.expectedBundleID, serviceFiles: remaining,
                totalSizeBytes: max(0, group.totalSizeBytes - freed(group.serviceFiles)),
                displayName: group.displayName,
                subcategories: subcategories)
            if let note {
                notes[group.id] = note
                keptBytes += kept.totalSizeBytes
            }
            if let place {
                locations[group.id] = place
            }
            return kept
        }
        return (left, notes, locations, keptBytes)
    }

    /// Whether the manager's action has anything to act on: on Leftovers a group with a ticked file, whatever it weighs,
    /// as the bento's Remove asks; on the other tabs selected bytes.
    static func canAct(
        tab: Tab, selectedBytes: Int64, leftovers: [LeftoverGroup], selectedLeftoverIDs: Set<UUID>,
        deselectedSubcategoryIDs: Set<UUID>
    ) -> Bool {
        if tab == .updater || tab == .defaultApps { return false }
        guard tab == .leftovers else { return selectedBytes > 0 }
        return !tickedLeftoverGroups(
            leftovers, selectedLeftoverIDs: selectedLeftoverIDs, deselectedSubcategoryIDs: deselectedSubcategoryIDs
        ).isEmpty
    }

    /// What a scan ticks: no app on the Uninstaller and every leftover group; the Updater ticks nothing.
    static func selectionAfterScan(leftovers: [LeftoverGroup]) -> (apps: Set<UUID>, leftovers: Set<UUID>) {
        ([], Set(leftovers.map(\.id)))
    }

    /// The leftover groups a removal takes, in the list's order: each ticked group, whole when none of its
    /// subcategories is unticked, else with only the files of its ticked subcategories; a group left with no file is
    /// left out.
    static func tickedLeftoverGroups(
        _ leftovers: [LeftoverGroup], selectedLeftoverIDs: Set<UUID>, deselectedSubcategoryIDs: Set<UUID>
    ) -> [LeftoverGroup] {
        leftovers.compactMap { group in
            guard selectedLeftoverIDs.contains(group.id) else { return nil }
            let ticked = group.subcategories.filter { !deselectedSubcategoryIDs.contains($0.id) }
            guard ticked.count < group.subcategories.count else { return group }
            let files = Set(ticked.flatMap(\.files))
            let kept = group.serviceFiles.filter { files.contains($0) }
            guard !kept.isEmpty else { return nil }
            return LeftoverGroup(
                id: group.id, expectedBundleID: group.expectedBundleID, serviceFiles: kept,
                totalSizeBytes: ticked.reduce(Int64(0)) { $0 + $1.sizeBytes }, displayName: group.displayName,
                subcategories: ticked)
        }
    }
}
