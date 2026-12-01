import ClarifyDomain
import Foundation

/// Finds what apps no longer installed left in the user's Library, for `ApplicationsService.scanOrphanLeftovers`: the
/// items kept under a bundle id in the eleven places apps use, the items of one id and of the ids under it making one
/// leftover, each place a subcategory, at what they measure (ADR-CLARIFY-2026-10-30-008).
enum LeftoverFinder {
    /// A place in the user's Library where apps keep items under their bundle id.
    struct Place: Sendable {
        /// The folder, inside the user's Library.
        let folder: String
        /// The ending a name carries after the id, such as `.plist`, dropped to read the id.
        var ending: String?
        /// Whether a name must carry `ending`: a name without it is not an app's item.
        var endingRequired = false
        /// Whether a name may carry the id of a Mac after the bundle id, as in Preferences/ByHost.
        var endsInHostID = false
        /// Whether its items are containers, whose entries are what a removal moves.
        var holdsContainers = false
    }

    /// The eleven places, in the order a leftover lists its files.
    static let places: [Place] = [
        Place(folder: "Containers", holdsContainers: true),
        Place(folder: "Application Support"),
        Place(folder: "Caches"),
        Place(folder: "Preferences", ending: ".plist", endingRequired: true),
        Place(folder: "Preferences/ByHost", ending: ".plist", endingRequired: true, endsInHostID: true),
        Place(folder: "Saved Application State", ending: ".savedState", endingRequired: true),
        Place(folder: "HTTPStorages", ending: ".binarycookies"),
        Place(folder: "WebKit"),
        Place(folder: "Cookies", ending: ".binarycookies", endingRequired: true),
        Place(folder: "Logs", ending: ".log"),
        Place(folder: "Application Scripts"),
    ]

    /// The top-level domains other than a country's two letters that a bundle id may start with.
    static let genericTopLevelDomains: Set<String> = [
        "com", "org", "net", "edu", "gov", "info", "biz", "app", "dev", "pro", "xyz", "tech", "name", "cloud", "studio",
        "software", "design", "games", "tools", "systems",
    ]

    /// Frameworks and SDKs embedded inside many unrelated apps; never attributed as a single removed app's leftover.
    static let sharedFrameworkPrefixes: [String] = [
        "org.sparkle-project.", "com.github.electron", "com.firebase.", "com.google.firebase", "com.google.keystone",
        "io.sentry", "com.crashlytics", "com.onevcat.", "com.squirrel.", "com.bugsnag.", "com.segment.",
        "com.mixpanel.", "com.amplitude.", "net.hockeyapp.", "com.plausiblelabs.",
    ]

    /// System identifier prefixes beyond `"apple"`, such as macOS Shortcuts' legacy Workflow domain.
    static let systemIdentifierPrefixes: [String] = [
        "com.apple.", "is.workflow.",
    ]

    /// Normalizes a declared `com.apple.security.application-groups` entry by stripping any 10-character Team ID and
    /// `group.` / `groups.` prefix so installed apps keep matching Library entries.
    static func normalizedGroupIdentifier(_ raw: String) -> String {
        var key = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let team = key.range(of: #"^[A-Z0-9]{10}\."#, options: .regularExpression) {
            key.removeSubrange(team)
        }
        key = key.lowercased()
        for prefix in ["group.", "groups."] where key.hasPrefix(prefix) {
            key.removeFirst(prefix.count)
        }
        return key
    }

    static func isSharedOrSystemIdentifier(_ id: String) -> Bool {
        let low = id.lowercased()
        if low.contains("apple") { return true }
        if systemIdentifierPrefixes.contains(where: {
            low == $0.dropLast() || low.hasPrefix($0) || low.contains("." + $0)
        }) {
            return true
        }
        return sharedFrameworkPrefixes.contains { low.hasPrefix($0) }
    }

    /// Whether `id` is shaped like a bundle id: two labels or more of ASCII letters, digits, dashes and underscores,
    /// joined by dots, the first a country's two letters or one of `genericTopLevelDomains`. An app's name, a domain
    /// written forwards such as `zoom.us`, a log file's name, an app group's and a team's folder are not.
    static func isShapedLikeBundleID(_ id: String) -> Bool {
        let labels = id.split(separator: ".", omittingEmptySubsequences: false)
        guard labels.count >= 2,
            labels.allSatisfy({ label in
                !label.isEmpty
                    && label.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") }
            })
        else { return false }
        let first = labels[0].lowercased()
        return (first.count == 2 && first.allSatisfy(\.isLetter)) || genericTopLevelDomains.contains(first)
    }

    /// Whether `label` is a Mac's id as ByHost names carry it: a UUID, or twelve hexadecimal digits.
    static func isHostID(_ label: Substring) -> Bool {
        let digits = label.filter { $0 != "-" }
        guard digits.allSatisfy(\.isHexDigit) else { return false }
        return (label.count == 36 && digits.count == 32) || (label.count == 12 && digits.count == 12)
    }

    /// The bundle id `name` is kept under in `place`, or nil when it holds none: the name without its ending, and in
    /// ByHost without the Mac's id, when what is left is shaped like a bundle id.
    static func bundleID(in name: String, at place: Place) -> String? {
        var id = name
        if let ending = place.ending {
            if id.lowercased().hasSuffix(ending.lowercased()) {
                id.removeLast(ending.count)
            } else if place.endingRequired {
                return nil
            }
        }
        if place.endsInHostID, let dot = id.lastIndex(of: "."), isHostID(id[id.index(after: dot)...]) {
            id = String(id[..<dot])
        }
        return isShapedLikeBundleID(id) ? id : nil
    }

    /// An item kept under a bundle id: the id, one file a removal moves, and what that file measures.
    private struct Find {
        let id: String
        let file: URL
        let bytes: Int64
    }

    /// The leftovers in the Library at `library`: the items kept under an id `owned` says no installed app owns, given
    /// lowercased, but those whose id holds "apple", links, hidden names and what `SafetyExclusionPolicy` protects. A
    /// container gives its entries, and is left out when they cannot be read or there are none; every other item gives
    /// itself. The items of an id, and of each id that starts with it and a dot, make one leftover named after it;
    /// largest first, then by id from Z to A. A cancelled task gets nothing.
    static func groups(in library: URL, owned: (String) -> Bool) -> [LeftoverGroup] {
        var finds: [Find] = []
        for place in places {
            guard
                let items = try? FileManager.default.contentsOfDirectory(
                    at: library.appendingPathComponent(place.folder), includingPropertiesForKeys: [.isSymbolicLinkKey],
                    options: [.skipsHiddenFiles])
            else { continue }
            for item in items.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
                if Task.isCancelled { return [] }
                guard let id = bundleID(in: item.lastPathComponent, at: place),
                    !isSharedOrSystemIdentifier(id),
                    !owned(id.lowercased()),
                    (try? item.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) != true,
                    !SafetyExclusionPolicy.isProtected(url: item)
                else { continue }
                var files = [item]
                if place.holdsContainers {
                    guard
                        let entries = try? FileManager.default.contentsOfDirectory(
                            at: item, includingPropertiesForKeys: nil),
                        !entries.isEmpty
                    else { continue }
                    files = entries.sorted { $0.lastPathComponent < $1.lastPathComponent }
                }
                finds += files.map { Find(id: id, file: $0, bytes: DirectoryMetrics.measure($0, maxFiles: .max).bytes) }
            }
        }
        return group(finds).sorted {
            if $0.totalSizeBytes != $1.totalSizeBytes {
                return $0.totalSizeBytes > $1.totalSizeBytes
            }
            return $0.expectedBundleID.localizedCaseInsensitiveCompare($1.expectedBundleID) == .orderedDescending
        }
    }

    /// `finds` as leftovers, in the order their ids were first found: each find joins the shortest id found that its
    /// own id equals or starts with followed by a dot, case aside, and each leftover keeps its finds' order.
    private static func group(_ finds: [Find]) -> [LeftoverGroup] {
        let ids = Set(finds.map { $0.id.lowercased() })
        var order: [String] = []
        var members: [String: [Find]] = [:]
        for find in finds {
            let id = find.id.lowercased()
            let labels = id.split(separator: ".")
            let key =
                labels.indices.dropFirst().lazy.map { labels[...$0].joined(separator: ".") }.first(where: ids.contains)
                ?? id
            if members[key] == nil {
                order.append(key)
            }
            members[key, default: []].append(find)
        }
        return order.compactMap { key in
            guard let finds = members[key] else { return nil }
            let id = finds.first { $0.id.lowercased() == key }?.id ?? key
            let files = finds.map(\.file)
            let sizes = finds.map(\.bytes)
            return LeftoverGroup(
                expectedBundleID: id, serviceFiles: files, totalSizeBytes: sizes.reduce(0, +),
                displayName: LeftoverGroup.deriveDisplayName(from: id),
                subcategories: LeftoverGroup.subcategories(of: files, sizes: sizes))
        }
    }
}
