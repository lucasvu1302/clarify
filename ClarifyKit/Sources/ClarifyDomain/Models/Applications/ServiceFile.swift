import Foundation

/// CPU instruction set architectures an executable Mach-O binary carries.
public enum CPUArchitecture: String, CaseIterable, Hashable, Sendable, Codable {
    case arm64
    case x86_64
}

/// The fourteen kinds of files an app spreads across macOS, ordered for display in an app's breakdown.
public enum ServiceFileKind: String, CaseIterable, Sendable, Codable {
    case bundle
    case commandLineTool
    case receipt
    case applicationSupport
    case developerData
    case caches
    case preferences
    case container
    case groupContainer
    case launchItem
    case savedState
    case webData
    case logs
    case homeFolder

    public var title: String {
        switch self {
        case .bundle: "Application Bundle"
        case .commandLineTool: "Command-Line Tool"
        case .receipt: "Installer Receipt"
        case .applicationSupport: "Application Support"
        case .developerData: "Developer Data"
        case .caches: "Caches"
        case .preferences: "Preferences"
        case .container: "App Container"
        case .groupContainer: "Group Container"
        case .launchItem: "Launch Agent / Daemon"
        case .savedState: "Saved Application State"
        case .webData: "Web & Cookie Data"
        case .logs: "Logs & Crash Reports"
        case .homeFolder: "Home Dot-Folder"
        }
    }
}

/// How many regular files and subfolders a directory holds across all depths.
public struct ItemCounts: Hashable, Sendable, Codable {
    public let files: Int
    public let folders: Int

    public init(files: Int, folders: Int) {
        self.files = files
        self.folders = folders
    }
}

/// One file or folder belonging to an installed application, with its measured sizes and safety flags.
public struct ServiceFile: Identifiable, Hashable, Sendable {
    public var id: URL { url }
    public let url: URL
    public let kind: ServiceFileKind
    public let size: Int64
    public let logicalSize: Int64?
    public let counts: ItemCounts?
    public let selectedByDefault: Bool
    public let isSymbolicLink: Bool
    public let isShared: Bool
    /// Whether an installer package put the item in place, as its receipt says: part of the installed app, which a
    /// Reset keeps.
    public let isFromReceipt: Bool

    public init(
        url: URL, kind: ServiceFileKind, size: Int64, logicalSize: Int64? = nil, counts: ItemCounts? = nil,
        selectedByDefault: Bool = true, isSymbolicLink: Bool = false, isShared: Bool = false,
        isFromReceipt: Bool = false
    ) {
        self.url = url
        self.kind = kind
        self.size = size
        self.logicalSize = logicalSize
        self.counts = counts
        self.selectedByDefault = selectedByDefault
        self.isSymbolicLink = isSymbolicLink
        self.isShared = isShared
        self.isFromReceipt = isFromReceipt
    }

    public var fileSize: Int64 { logicalSize ?? size }

    public func merging(selected: Bool, shared: Bool, fromReceipt: Bool = false) -> ServiceFile {
        ServiceFile(
            url: url, kind: kind, size: size, logicalSize: logicalSize, counts: counts,
            selectedByDefault: selectedByDefault && selected && !shared, isSymbolicLink: isSymbolicLink,
            isShared: isShared || shared, isFromReceipt: isFromReceipt || fromReceipt)
    }

    public var itemCount: Int { counts.map { 1 + $0.files + $0.folders } ?? 1 }

    public var opensInExpertMode: Bool { kind != .bundle && counts != nil && !isSymbolicLink }
}

/// One direct child inside a folder expanded in Expert Mode.
public struct FolderItem: Identifiable, Hashable, Sendable {
    public var id: URL { url }
    public let url: URL
    public let size: Int64
    public let logicalSize: Int64
    public let counts: ItemCounts?

    public init(url: URL, size: Int64, logicalSize: Int64? = nil, counts: ItemCounts? = nil) {
        self.url = url
        self.size = size
        self.logicalSize = logicalSize ?? size
        self.counts = counts
    }

    public var isFolder: Bool { counts != nil }

    public var itemCount: Int { counts.map { 1 + $0.files + $0.folders } ?? 1 }

    public static func ordered(_ items: [FolderItem]) -> [FolderItem] {
        items.sorted { first, second in
            guard first.size == second.size else { return first.size > second.size }
            return first.url.lastPathComponent.localizedStandardCompare(second.url.lastPathComponent)
                == .orderedAscending
        }
    }
}

/// Tracks partial sub-folder selection in Expert Mode without ever allowing partial deletion of `.app` bundles.
public struct NestedSelection: Sendable, Equatable {
    public enum State: Sendable, Equatable {
        case on
        case off
        case mixed
    }

    private var marks: [String: Bool] = [:]
    private var listings: [String: [URL]] = [:]

    public init(checked: Set<URL> = []) {
        for url in checked.sorted(by: { Self.key($0).count < Self.key($1).count }) where !isOn(url) {
            marks[Self.key(url)] = true
        }
    }

    public mutating func record(_ items: [URL], in folder: URL) {
        listings[Self.key(folder)] = items
    }

    public func items(in folder: URL) -> [URL]? {
        listings[Self.key(folder)]
    }

    public func isOn(_ url: URL) -> Bool {
        isOn(key: Self.key(url))
    }

    public func state(_ url: URL) -> State {
        state(key: Self.key(url))
    }

    public mutating func set(_ url: URL, _ on: Bool) {
        let key = Self.key(url)
        marks = marks.filter { !Self.isInside($0.key, key) }
        let inherited = Self.parent(of: key).map { isOn(key: $0) } ?? false
        marks[key] = inherited == on ? nil : on
    }

    public func targets(_ roots: [URL]) -> [URL] {
        roots.flatMap { targets(key: Self.key($0), url: $0) }
    }

    public static func contains(_ url: URL, in folder: URL) -> Bool {
        isInside(key(url), key(folder))
    }

    private func isOn(key: String) -> Bool {
        var current = key
        while true {
            if let mark = marks[current] { return mark }
            guard let parent = Self.parent(of: current) else { return false }
            current = parent
        }
    }

    private func hasMarks(inside key: String) -> Bool {
        marks.keys.contains { Self.isInside($0, key) }
    }

    private func state(key: String) -> State {
        guard hasMarks(inside: key) else { return isOn(key: key) ? .on : .off }
        guard let children = listings[key], !children.isEmpty else { return .mixed }
        var sawOn = false
        var sawOff = false
        for child in children {
            switch state(key: Self.key(child)) {
            case .on: sawOn = true
            case .off: sawOff = true
            case .mixed: return .mixed
            }
            if sawOn && sawOff { return .mixed }
        }
        return sawOn ? .on : .off
    }

    private func targets(key: String, url: URL) -> [URL] {
        guard hasMarks(inside: key) else { return isOn(key: key) ? [url] : [] }
        if isOn(key: key), state(key: key) == .on { return [url] }
        guard let children = listings[key] else { return [] }
        return children.flatMap { targets(key: Self.key($0), url: $0) }
    }

    static func key(_ url: URL) -> String {
        let path = url.standardizedFileURL.path(percentEncoded: false)
        return path.count > 1 && path.hasSuffix("/") ? String(path.dropLast()) : path
    }

    private static func parent(of key: String) -> String? {
        guard key != "/", let slash = key.lastIndex(of: "/") else { return nil }
        return slash == key.startIndex ? "/" : String(key[..<slash])
    }

    private static func isInside(_ key: String, _ folder: String) -> Bool {
        key != folder && key.hasPrefix(folder == "/" ? "/" : folder + "/")
    }
}
