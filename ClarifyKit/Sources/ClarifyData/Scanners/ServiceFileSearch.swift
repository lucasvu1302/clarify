import ClarifyDomain
import Foundation

/// Discovers all 14 kinds of service files belonging to an installed application across `~/Library`, `/Library`,
/// `/Users/Shared/Library`, per-user Darwin cache/temp folders, CLI symlinks, installer receipts, and crash reports.
enum ServiceFileSearch {
    struct SearchRoots: Sendable {
        let userLibrary: URL
        let systemLibrary: URL
        let sharedLibrary: URL?
        let userCache: URL?
        let userTemp: URL?
        let commandLineFolders: [URL]
        let receipts: URL?

        var home: URL { userLibrary.deletingLastPathComponent() }
    }

    struct AppIdentity: Sendable {
        let name: String
        let bundleIdentifier: String?
        let appGroups: [String]
        let bundleName: String?
        let bundleURL: URL?
        let embeddedIdentifiers: [String]
        let executableNames: [String]
        let embeddedNames: [String]
        let developerNames: [String]
        let packages: [InstallerReceipts.PackageRecord]
        let sharedIdentifiers: [String]
        let sharedNames: [String]
        let otherAppNames: [String]
        /// The bundle ids of the other apps installed on this Mac.
        var otherIdentifiers: [String] = []
        /// Whether another copy of this app, under the same bundle id, is installed elsewhere.
        var hasOtherCopy = false
    }

    struct Probe: Sendable {
        enum Target: Sendable {
            case path(URL)
            case folder(URL)
            case entries(in: URL, where: @Sendable (String) -> Bool)
            case links(in: URL, into: URL)
            case reports(in: URL, executables: [String], bundle: URL?, identifiers: [String])
        }

        let kind: ServiceFileKind
        let target: Target
        let selectedByDefault: Bool
        let isShared: Bool
        /// Whether an installer package's receipt names what the probe finds.
        var fromReceipt = false
    }

    static let vendorFolders: Set<String> = [
        "Adobe", "Amazon", "Dropbox", "Epic Games", "Google", "JetBrains", "Microsoft", "Mozilla", "Oracle",
        "Spotify", "Valve",
    ]

    static let genericBundleNames: Set<String> = [
        "app", "application", "browser", "chromium", "client", "desktop", "electron", "helper", "installer",
        "java", "launcher", "main", "node", "nwjs", "player", "python", "runner", "setup", "uninstaller", "updater",
        "wrapper",
    ]

    static let sharedHomeFolders: Set<String> = [
        ".android", ".bash", ".bun", ".cache", ".cargo", ".cocoapods", ".config", ".deno", ".git", ".gnupg", ".gradle",
        ".local", ".m2", ".npm", ".nvm", ".oh-my-zsh", ".pyenv", ".rustup", ".ssh", ".swiftpm", ".trash", ".vim",
        ".zsh",
    ]

    static let userMadeDeveloperItems: Set<String> = ["Archives"]

    /// The folders macOS keeps in Application Support and Caches for itself: no app's name or id lists them.
    static let systemFolderNames: Set<String> = [
        "accounts", "addressbook", "apple", "callhistorydb", "callhistorytransactions", "clouddocs", "cloudkit",
        "crashreporter", "dock", "familycircle", "fileprovider", "geoservices", "icloud", "knowledge", "metadata",
        "mobilesync", "quicklook", "sharedfilelist", "spotlight", "syncservices", "ubiquity",
    ]

    /// Whether `name` is a folder macOS keeps for itself, or an Apple id outside `app`'s own family.
    static func isSystemFolderName(_ name: String, for app: AppIdentity) -> Bool {
        let lower = name.lowercased()
        if systemFolderNames.contains(lower) { return true }
        guard lower.hasPrefix("com.apple.") else { return false }
        return !(app.bundleIdentifier.map { sameFamily(name, $0) } ?? false)
    }

    /// The bundle ids of other installed apps that extend `app`'s own, as an app's beta, Canary or Community edition
    /// does: an item of theirs is never `app`'s, the longest id winning.
    static func siblingIdentifiers(of app: AppIdentity) -> [String] {
        guard let main = app.bundleIdentifier, !main.isEmpty else { return [] }
        return app.otherIdentifiers.filter { $0.count > main.count && sameFamily($0, main) }
    }

    /// The ids embedded in `app` outside its own bundle id's family, each with whether macOS or a shared framework
    /// owns it: items found by them alone are listed but not ticked.
    static func foreignIdentifiers(of app: AppIdentity) -> [(id: String, isSystem: Bool)] {
        guard let main = app.bundleIdentifier else { return [] }
        return identifiers(for: app).filter { !sameFamily($0, main) }.map { id in
            (id, id.lowercased().hasPrefix("com.apple.") || LeftoverFinder.isSharedOrSystemIdentifier(id))
        }
    }

    static let temporaryStopWords: Set<String> = [
        "agent", "cache", "caches", "daemon", "extension", "lock", "plugin", "server", "service", "temp", "tmp", "xpc",
    ]

    static func isUsableIdentifier(_ identifier: String) -> Bool {
        guard (1...255).contains(identifier.count), !identifier.contains("..") else { return false }
        return identifier.range(of: #"^[A-Za-z0-9][A-Za-z0-9._-]*$"#, options: .regularExpression) != nil
    }

    static func discover(for identity: AppIdentity, bundleSize: DirectoryMetrics.TreeMeasure, in roots: SearchRoots)
        -> [ServiceFile]
    {
        guard let bundleURL = identity.bundleURL else { return [] }
        var files = [
            ServiceFile(
                url: bundleURL, kind: .bundle, size: bundleSize.allocatedBytes,
                logicalSize: bundleSize.logicalBytes, counts: bundleSize.counts)
        ]
        var found: [String: Int] = [pathKey(bundleURL): 0]
        let siblings = siblingIdentifiers(of: identity)
        let foreign = foreignIdentifiers(of: identity)
        let ownIdentifiers = identifiers(for: identity).filter { id in
            identity.bundleIdentifier.map { sameFamily(id, $0) } ?? false
        }

        for probe in probes(for: identity, in: roots) {
            if Task.isCancelled { break }
            for url in matches(probe.target) {
                let key = pathKey(url)
                let name = url.lastPathComponent
                // Another installed app's item: its longer id wins (an app's beta or Community edition).
                if siblings.contains(where: { sameFamily(name, $0) }) { continue }
                var shared = probe.isShared || isShared(url, for: identity)
                var selected = probe.selectedByDefault
                // Another copy under the same id shares every file but the bundle.
                if identity.hasOtherCopy {
                    selected = false
                    shared = true
                }
                // An item found only by an id embedded from outside the app's family is listed, not ticked, unless
                // its launchd job runs from inside the app; one macOS or a shared framework owns is shared.
                if !probe.fromReceipt, !ownIdentifiers.contains(where: { sameFamily(name, $0) }),
                    let owner = foreign.first(where: { sameFamily(name, $0.id) })
                {
                    if owner.isSystem { shared = true }
                    let ownJob =
                        probe.kind == .launchItem && url.pathExtension.lowercased() == "plist"
                        && identity.bundleIdentifier.map {
                            AppBundleInspector.launchJob(at: url, belongsTo: bundleURL, bundleIdentifier: $0)
                        } == true
                    if !ownJob { selected = false }
                }
                if let index = found[key] {
                    if files[index].kind != .bundle {
                        files[index] = files[index].merging(
                            selected: selected, shared: shared, fromReceipt: probe.fromReceipt)
                    }
                    continue
                }
                guard !overlaps(url, bundle: bundleURL),
                    !isOtherAppsEntry(url, for: identity),
                    !SafetyExclusionPolicy.isProtected(url: url)
                else { continue }
                found[key] = files.count
                let isLink = (try? url.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == true
                let measured = DirectoryMetrics.measureTree(url)
                files.append(
                    ServiceFile(
                        url: url, kind: probe.kind, size: measured.allocatedBytes, logicalSize: measured.logicalBytes,
                        counts: isLink ? nil : measured.counts, selectedByDefault: selected && !shared,
                        isSymbolicLink: isLink, isShared: shared, isFromReceipt: probe.fromReceipt))
            }
        }
        return files
    }

    static func probes(for app: AppIdentity, in roots: SearchRoots) -> [Probe] {
        let names = candidateNames(for: app)
        let partNames = embeddedNames(for: app)
        let ids = identifiers(for: app)
        let embedded = ids.filter { $0 != app.bundleIdentifier }
        let isApple = app.bundleIdentifier?.lowercased().hasPrefix("com.apple.") == true
        var list: [Probe] = []
        func add(
            _ kind: ServiceFileKind, _ target: Probe.Target, selected: Bool = true, shared: Bool = false,
            fromReceipt: Bool = false
        ) {
            list.append(
                Probe(
                    kind: kind, target: target, selectedByDefault: selected, isShared: shared,
                    fromReceipt: fromReceipt))
        }

        let libraries =
            [(roots.userLibrary, false), (roots.systemLibrary, true)]
            + (roots.sharedLibrary.map { [($0, true)] } ?? [])
        // macOS's own folders are never an app's, whatever its name or ids; the names of apps embedded in it count only
        // where a folder carries that name letter for letter.
        let probedNames = (names + embedded).filter { !isSystemFolderName($0, for: app) }
        let exactNames = partNames.filter { !isSystemFolderName($0, for: app) }
        for (library, isSystem) in libraries {
            let support = library.appendingPathComponent("Application Support", isDirectory: true)
            let appleContent = isSystem && isApple
            for name in probedNames {
                add(
                    .applicationSupport, .path(support.appendingPathComponent(name)), selected: !appleContent,
                    shared: appleContent)
            }
            if !exactNames.isEmpty {
                add(
                    .applicationSupport, .entries(in: support) { exactNames.contains($0) }, selected: !appleContent,
                    shared: appleContent)
            }
            for vendor in vendorFolders.sorted() {
                let folder = support.appendingPathComponent(vendor, isDirectory: true)
                for name in vendorChildNames(for: app, vendor: vendor) {
                    add(
                        .applicationSupport, .path(folder.appendingPathComponent(name)), selected: !appleContent,
                        shared: appleContent)
                }
            }

            let caches = library.appendingPathComponent("Caches", isDirectory: true)
            for name in probedNames {
                add(.caches, .path(caches.appendingPathComponent(name)))
            }
            if !exactNames.isEmpty {
                add(.caches, .entries(in: caches) { exactNames.contains($0) })
            }
            for vendor in vendorFolders.sorted() {
                let vendorNames = vendorChildNames(for: app, vendor: vendor)
                add(
                    .caches,
                    .entries(in: caches.appendingPathComponent(vendor, isDirectory: true)) { entry in
                        vendorEntry(entry, belongsTo: vendorNames)
                    })
            }
        }

        let user = roots.userLibrary
        let family = IdentifierFamily(ids)
        @Sendable func belongs(_ entry: String) -> Bool { family.contains(entry) }
        if !ids.isEmpty {
            let preferences = user.appendingPathComponent("Preferences", isDirectory: true)
            for id in ids {
                add(.preferences, .path(preferences.appendingPathComponent("\(id).plist")))
            }
            add(
                .preferences,
                .entries(in: preferences.appendingPathComponent("ByHost", isDirectory: true)) { entry in
                    let lower = entry.lowercased()
                    return lower.hasSuffix(".plist") && ids.contains { lower.hasPrefix($0.lowercased() + ".") }
                })

            let groups = app.appGroups.filter(isUsableIdentifier)
            add(
                .container,
                .entries(in: user.appendingPathComponent("Containers", isDirectory: true)) { belongs($0) })
            let groupFamily = IdentifierFamily(groups)
            let scripts = user.appendingPathComponent("Application Scripts", isDirectory: true)
            add(.container, .entries(in: scripts) { belongs($0) })
            // An app group's scripts folder belongs to every app of the group, as its group container does.
            add(
                .container, .entries(in: scripts) { groupFamily.contains($0) && !belongs($0) }, selected: false,
                shared: true)

            let savedState = user.appendingPathComponent("Saved Application State", isDirectory: true)
            for id in ids {
                add(.savedState, .path(savedState.appendingPathComponent("\(id).savedState")))
                add(.webData, .path(user.appendingPathComponent("WebKit/\(id)")))
                add(.webData, .path(user.appendingPathComponent("HTTPStorages/\(id)")))
                add(.webData, .path(user.appendingPathComponent("HTTPStorages/\(id).binarycookies")))
                add(.webData, .path(user.appendingPathComponent("Cookies/\(id).binarycookies")))
            }

            if let cache = roots.userCache {
                add(.caches, .entries(in: cache) { belongs($0) })
            }
            if let temp = roots.userTemp {
                let made = TemporaryNames(temporaryTokens(for: ids))
                add(.caches, .entries(in: temp) { entry in belongs(entry) || made.contains(entry) })
            }

            add(
                .launchItem,
                .entries(in: roots.systemLibrary.appendingPathComponent("PrivilegedHelperTools", isDirectory: true)) {
                    belongs($0)
                })
        }

        let groupContainers = user.appendingPathComponent("Group Containers", isDirectory: true)
        for group in app.appGroups where isSafeFolderName(group) {
            add(.groupContainer, .path(groupContainers.appendingPathComponent(group)), selected: false, shared: true)
        }
        if let suffix = groupContainerSuffix(for: app) {
            add(
                .groupContainer,
                .entries(in: groupContainers) { entry in entry.lowercased().hasSuffix(suffix) },
                selected: false, shared: true)
        }

        let launchFolders = [
            user.appendingPathComponent("LaunchAgents", isDirectory: true),
            roots.systemLibrary.appendingPathComponent("LaunchAgents", isDirectory: true),
            roots.systemLibrary.appendingPathComponent("LaunchDaemons", isDirectory: true),
        ]
        for folder in launchFolders {
            add(
                .launchItem,
                .entries(in: folder) { entry in
                    launchItem(entry, belongsTo: app)
                        || embedded.contains { entry.lowercased() == $0.lowercased() + ".plist" }
                })
        }

        if isSafeFolderName(app.name) {
            add(.logs, .path(user.appendingPathComponent("Logs/\(app.name)")))
        }
        let executables = app.executableNames.filter { $0.count >= 3 && isSafeFolderName($0) }
        if !executables.isEmpty {
            for library in [user, roots.systemLibrary] {
                let reports = library.appendingPathComponent("Logs/DiagnosticReports", isDirectory: true)
                add(.logs, .reports(in: reports, executables: executables, bundle: app.bundleURL, identifiers: ids))
            }
        }

        if let bundle = app.bundleURL {
            for folder in roots.commandLineFolders {
                add(.commandLineTool, .links(in: folder, into: bundle))
            }
        }

        let developer = user.appendingPathComponent("Developer", isDirectory: true)
        for name in names {
            let folder = developer.appendingPathComponent(name, isDirectory: true)
            add(.developerData, .entries(in: folder) { !userMadeDeveloperItems.contains($0) })
            for item in userMadeDeveloperItems.sorted() {
                add(.developerData, .path(folder.appendingPathComponent(item)), selected: false)
            }
        }
        for name in partNames + app.developerNames.filter(isSafeFolderName) {
            add(.developerData, .path(developer.appendingPathComponent(name)))
        }

        for package in app.packages {
            // What a removal cannot move is listed, not ticked (`canMove`).
            for receipt in package.receipts {
                add(
                    .receipt, .path(receipt), selected: !package.isShared && canMove(receipt),
                    shared: package.isShared, fromReceipt: true)
            }
            for item in package.installed {
                add(
                    kind(ofInstalled: item), .path(item), selected: !package.isShared && canMove(item),
                    shared: package.isShared, fromReceipt: true)
            }
        }

        list.append(contentsOf: homeFolderProbes(for: app, in: roots))
        return list
    }

    /// Whether a removal can move `item`: the user may change its folder, or `ClarifyHelper` may stage it
    /// (`PrivilegedPathPolicy`).
    static func canMove(_ item: URL) -> Bool {
        if access(item.deletingLastPathComponent().path, W_OK) == 0 { return true }
        guard let target = PrivilegedPathPolicy.target(of: item) else { return false }
        return PrivilegedPathPolicy.allowsStaging(
            ofResolvedPath: target.path, isSymbolicLink: TrashMover.isSymbolicLink(item))
    }

    static func homeFolderProbes(for app: AppIdentity, in roots: SearchRoots) -> [Probe] {
        homeFolderNames(for: app).map { name in
            Probe(
                kind: .homeFolder, target: .folder(roots.home.appendingPathComponent(name, isDirectory: true)),
                selectedByDefault: false, isShared: false)
        }
    }

    static func identifiers(for app: AppIdentity) -> [String] {
        var ids: [String] = []
        for id in [app.bundleIdentifier].compactMap({ $0 }) + app.embeddedIdentifiers {
            let lower = id.lowercased()
            guard isUsableIdentifier(id),
                !LeftoverFinder.sharedFrameworkPrefixes.contains(where: { lower.hasPrefix($0) }),
                !ids.contains(where: { $0.lowercased() == lower })
            else { continue }
            ids.append(id)
        }
        return ids
    }

    static func candidateNames(for app: AppIdentity) -> [String] {
        var names: [String] = []
        let bundleName = app.bundleName.flatMap { name in
            name.count >= 3 && !genericBundleNames.contains(name.lowercased()) ? name : nil
        }
        for name in [app.bundleIdentifier, app.name, app.name.replacingOccurrences(of: " ", with: ""), bundleName] {
            guard let name, !name.isEmpty, isSafeFolderName(name), !names.contains(name) else { continue }
            names.append(name)
        }
        return names
    }

    static func embeddedNames(for app: AppIdentity) -> [String] {
        let own = Set(candidateNames(for: app).map { $0.lowercased() })
        var names: [String] = []
        for name in app.embeddedNames {
            let lower = name.lowercased()
            guard name.count >= 3, isSafeFolderName(name), !genericBundleNames.contains(lower), !own.contains(lower),
                !names.contains(where: { $0.lowercased() == lower })
            else { continue }
            names.append(name)
        }
        return names
    }

    static func homeFolderNames(for app: AppIdentity) -> [String] {
        let lastPart = app.bundleIdentifier?.split(separator: ".").last.map(String.init)
        var names: [String] = []
        for name in [app.name, app.bundleName, lastPart] {
            guard let name else { continue }
            let folder = "." + name.replacingOccurrences(of: " ", with: "").lowercased()
            guard folder.count >= 4, isSafeFolderName(folder), !sharedHomeFolders.contains(folder),
                !names.contains(folder)
            else { continue }
            names.append(folder)
        }
        return names
    }

    static func vendorChildNames(for app: AppIdentity, vendor: String) -> [String] {
        var names = candidateNames(for: app)
        let stripped = app.name.replacingOccurrences(of: vendor, with: "").trimmingCharacters(in: .whitespaces)
        if !stripped.isEmpty, stripped != app.name, isSafeFolderName(stripped), !names.contains(stripped) {
            names.append(stripped)
        }
        return names
    }

    static func otherAppNames(of url: URL, displayName: String? = nil, bundleName: String? = nil) -> [String] {
        let baseName = displayName ?? url.deletingPathExtension().lastPathComponent
        let dummy = AppIdentity(
            name: baseName, bundleIdentifier: nil, appGroups: [],
            bundleName: bundleName, bundleURL: nil, embeddedIdentifiers: [], executableNames: [], embeddedNames: [],
            developerNames: [], packages: [], sharedIdentifiers: [], sharedNames: [], otherAppNames: [])
        var names: [String] = []
        for vendor in vendorFolders.sorted() {
            for name in vendorChildNames(for: dummy, vendor: vendor) where !names.contains(name) {
                names.append(name)
            }
        }
        return names
    }

    /// Exact, space-collapsed, or trailing-version-stripped match against `names` without separator-prefix expansion.
    static func vendorDirectMatch(_ entry: String, belongsTo names: [String]) -> Bool {
        let entryKey = entry.lowercased()
        let entryCompact = entryKey.replacingOccurrences(of: " ", with: "")
        let entryBase = entryCompact.replacingOccurrences(of: #"[0-9._-]+$"#, with: "", options: .regularExpression)
        return names.contains { name in
            let nameKey = name.lowercased()
            let nameCompact = nameKey.replacingOccurrences(of: " ", with: "")
            guard nameCompact.count >= 3 else { return entryKey == nameKey }
            return entryKey == nameKey || entryCompact == nameCompact
                || (!entryBase.isEmpty && entryBase == nameCompact)
        }
    }

    /// Matches a vendor cache subfolder only when it directly matches one of `names` or starts with `name` followed by
    /// a clear separator. Never matches mid-word substrings (e.g. `"Code"` inside `"Adobe Media Encoder"`).
    static func vendorEntry(_ entry: String, belongsTo names: [String]) -> Bool {
        if vendorDirectMatch(entry, belongsTo: names) { return true }
        let entryKey = entry.lowercased()
        return names.contains { name in
            let nameKey = name.lowercased()
            let nameCompact = nameKey.replacingOccurrences(of: " ", with: "")
            guard nameCompact.count >= 3 else { return false }
            return [" ", ".", "-", "_"].contains { entryKey.hasPrefix(nameKey + $0) }
        }
    }

    /// Whether a launchd plist named `fileName` is `app`'s: its label is the app's id, or in its family, or holds the
    /// id between dots (as `application.<id>.123` does); never a longer id that only starts like it.
    static func launchItem(_ fileName: String, belongsTo app: AppIdentity) -> Bool {
        let file = fileName.lowercased()
        guard file.hasSuffix(".plist") else { return false }
        let label = String(file.dropLast(".plist".count))
        if let id = app.bundleIdentifier?.lowercased(), id.count >= 3 {
            if sameFamily(label, id) { return true }
            if let range = label.range(of: "." + id) {
                let next = label[range.upperBound...].first
                if next == nil || next == "." || next == "-" { return true }
            }
        }
        let name = app.name.replacingOccurrences(of: " ", with: "").lowercased()
        guard name.count >= 4 else { return false }
        return file.hasPrefix("\(name).") || file.contains(".\(name).") || file.hasSuffix(".\(name).plist")
            || file.contains("-\(name)-")
    }

    static func sameFamily(_ entry: String, _ bundleIdentifier: String) -> Bool {
        let entry = entry.lowercased()
        let id = bundleIdentifier.lowercased()
        return entry == id || entry.hasPrefix(id + ".") || entry.hasPrefix(id + "-")
    }

    static func isShared(_ url: URL, for app: AppIdentity) -> Bool {
        let name = url.lastPathComponent
        let lower = name.lowercased()
        let own = app.bundleIdentifier.map { sameFamily(name, $0) } ?? false
        if app.sharedNames.contains(where: { $0.lowercased() == lower }) { return true }
        if app.sharedIdentifiers.contains(where: { shared in
            sameFamily(name, shared) && !(own && app.bundleIdentifier.map { sameFamily($0, shared) } == true)
        }) {
            return true
        }
        return temporaryTokens(for: app.sharedIdentifiers).contains { isTemporaryFolder(name, of: $0) }
    }

    static func isOtherAppsEntry(_ url: URL, for app: AppIdentity) -> Bool {
        let vendor = url.deletingLastPathComponent().lastPathComponent
        let entry = url.lastPathComponent
        guard vendorFolders.contains(vendor),
            !vendorDirectMatch(entry, belongsTo: vendorChildNames(for: app, vendor: vendor))
        else { return false }
        return vendorEntry(entry, belongsTo: app.otherAppNames)
    }

    static func overlaps(_ url: URL, bundle: URL) -> Bool {
        let item = plainKey(url)
        let app = plainKey(bundle)
        return item == app || item.hasPrefix(app + "/") || app.hasPrefix(item + "/")
    }

    static func isTemporaryFolder(_ entry: String, of token: String) -> Bool {
        guard entry.count == token.count + 7, entry.hasPrefix(token) else { return false }
        let rest = entry.dropFirst(token.count)
        guard let separator = rest.first, "-._".contains(separator) else { return false }
        return rest.dropFirst().allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber) }
    }

    private static func temporaryTokens(for ids: [String]) -> [String] {
        var tokens: [String] = []
        for id in ids {
            guard let last = id.split(separator: ".").last.map(String.init) else { continue }
            for token in [last, last.split(separator: "-").first.map(String.init)].compactMap({ $0 }) {
                let lower = token.lowercased()
                guard token.count >= 3, !genericBundleNames.contains(lower), !temporaryStopWords.contains(lower),
                    !tokens.contains(token)
                else { continue }
                tokens.append(token)
            }
        }
        return tokens
    }

    private static func groupContainerSuffix(for app: AppIdentity) -> String? {
        guard let id = app.bundleIdentifier, isUsableIdentifier(id) else { return nil }
        let parts = id.split(separator: ".")
        guard parts.count >= 3 else { return nil }
        return "." + parts.suffix(2).joined(separator: ".").lowercased()
    }

    private static func kind(ofInstalled item: URL) -> ServiceFileKind {
        switch item.deletingLastPathComponent().lastPathComponent {
        case "LaunchAgents", "LaunchDaemons", "PrivilegedHelperTools": .launchItem
        case "Caches": .caches
        case "Preferences": .preferences
        case "Logs": .logs
        case "bin": .commandLineTool
        default: .applicationSupport
        }
    }

    /// Whether `name` names one folder: not empty or blank, which would name the folder it is in, and with no slash.
    private static func isSafeFolderName(_ name: String) -> Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !name.contains("/") && !name.contains("\0")
            && name != "." && name != ".." && !name.hasPrefix("..")
    }

    // MARK: - Probe evaluation

    private struct IdentifierFamily: Sendable {
        private let identifiers: [String]
        init(_ identifiers: [String]) { self.identifiers = identifiers.map { $0.lowercased() } }

        func contains(_ entry: String) -> Bool {
            let lower = entry.lowercased()
            return identifiers.contains { id in
                guard lower.hasPrefix(id) else { return false }
                let next = lower.dropFirst(id.count).first
                return next == nil || next == "." || next == "-"
            }
        }
    }

    private struct TemporaryNames: Sendable {
        private let tokens: [(token: String, length: Int)]
        init(_ tokens: [String]) { self.tokens = tokens.map { ($0, $0.count) } }

        func contains(_ entry: String) -> Bool {
            let length = entry.count
            return tokens.contains { length == $0.length + 7 && isTemporaryFolder(entry, of: $0.token) }
        }
    }

    private static func matches(_ target: Probe.Target) -> [URL] {
        switch target {
        case .path(let url):
            return exists(url) ? [url] : []
        case .folder(let url):
            return isDirectory(url) ? [url] : []
        case .entries(let folder, let predicate):
            return entries(of: folder).filter { predicate($0.lastPathComponent) }
        case .links(let folder, let bundle):
            let inside = plainKey(bundle) + "/"
            return entries(of: folder).filter { link in
                guard let destination = try? FileManager.default.destinationOfSymbolicLink(atPath: link.path) else {
                    return false
                }
                let resolved = URL(fileURLWithPath: destination, relativeTo: folder)
                return plainKey(resolved).hasPrefix(inside)
            }
        case .reports(let folder, let executables, let bundle, let identifiers):
            return entries(of: folder).filter { report in
                let name = report.lastPathComponent
                return isReport(name)
                    && executables.contains { isReport(name, of: $0) }
                    && reportMatches(head(of: report), bundle: bundle, identifiers: identifiers)
            }
        }
    }

    private static func isReport(_ entry: String) -> Bool {
        ["crash", "diag", "hang", "ips", "spin"].contains(
            URL(fileURLWithPath: entry).pathExtension.lowercased())
    }

    private static func isReport(_ entry: String, of executable: String) -> Bool {
        ["-", "_"].contains { separator in
            entry.hasPrefix(executable + separator) && entry.dropFirst(executable.count + 1).first?.isNumber == true
        }
    }

    private static func reportMatches(_ text: String, bundle: URL?, identifiers: [String]) -> Bool {
        func first(_ patterns: [Regex<(Substring, Substring)>]) -> String? {
            for pattern in patterns {
                guard let match = text.firstMatch(of: pattern) else { continue }
                let value = match.1.replacingOccurrences(of: "\\/", with: "/").trimmingCharacters(
                    in: .whitespacesAndNewlines)
                if !value.isEmpty { return value }
            }
            return nil
        }
        let procPath = first([#/"procPath"\s*:\s*"([^"]*)"/#, #/^Path:[ \t]+([^\n]+)/#.anchorsMatchLineEndings()])
        let bundleID = first([
            #/"bundleID"\s*:\s*"([^"]*)"/#, #/^Identifier:[ \t]+([^\n]+)/#.anchorsMatchLineEndings(),
        ])
        if let procPath, !procPath.contains("*") {
            guard let bundle else { return false }
            let inside = plainKey(bundle) + "/"
            let normalizedProc = normalizePrivatePrefix(procPath.lowercased())
            let normalizedInside = normalizePrivatePrefix(inside)
            return normalizedProc.hasPrefix(normalizedInside)
        }
        guard let bundleID = bundleID?.lowercased() else { return false }
        return identifiers.contains { $0.lowercased() == bundleID }
    }

    private static func normalizePrivatePrefix(_ path: String) -> String {
        for prefix in ["/var/", "/tmp/", "/etc/"] where path.hasPrefix(prefix) {
            return "/private" + path
        }
        return path
    }

    private static func head(of url: URL, bytes: Int = 65_536) -> String {
        guard (try? url.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true,
            let handle = try? FileHandle(forReadingFrom: url)
        else { return "" }
        defer { try? handle.close() }
        return String(decoding: (try? handle.read(upToCount: bytes)) ?? Data(), as: UTF8.self)
    }

    private static func exists(_ url: URL) -> Bool {
        (try? FileManager.default.attributesOfItem(atPath: url.path)) != nil
    }

    private static func isDirectory(_ url: URL) -> Bool {
        (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true
    }

    private static func entries(of folder: URL) -> [URL] {
        (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil))?
            .sorted { $0.lastPathComponent < $1.lastPathComponent } ?? []
    }

    static func plainKey(_ url: URL) -> String {
        let key = pathKey(url)
        return key.count > 1 && key.hasSuffix("/") ? String(key.dropLast()) : key
    }

    static func pathKey(_ url: URL) -> String {
        normalizePrivatePrefix(url.standardizedFileURL.path(percentEncoded: false).lowercased())
    }
}
