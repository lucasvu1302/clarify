import Foundation

public struct LeftoverSubcategory: Sendable, Identifiable, Hashable {
    public let id: UUID
    public let title: String
    public let files: [URL]
    public let sizeBytes: Int64

    public init(id: UUID = UUID(), title: String, files: [URL] = [], sizeBytes: Int64 = 0) {
        self.id = id
        self.title = title
        self.files = files
        self.sizeBytes = sizeBytes
    }
}

public struct LeftoverGroup: Sendable, Identifiable {
    public let id: UUID
    public let displayName: String
    public let expectedBundleID: String
    public let serviceFiles: [URL]
    public var totalSizeBytes: Int64
    public var subcategories: [LeftoverSubcategory]

    public init(
        id: UUID = UUID(),
        expectedBundleID: String,
        serviceFiles: [URL],
        totalSizeBytes: Int64,
        displayName: String? = nil,
        subcategories: [LeftoverSubcategory] = []
    ) {
        self.id = id
        self.expectedBundleID = expectedBundleID
        self.serviceFiles = serviceFiles
        self.totalSizeBytes = totalSizeBytes
        self.displayName = displayName ?? LeftoverGroup.deriveDisplayName(from: expectedBundleID)
        if subcategories.isEmpty {
            self.subcategories = LeftoverGroup.deriveSubcategories(from: serviceFiles, totalSize: totalSizeBytes)
        } else {
            self.subcategories = subcategories
        }
    }

    public static func deriveDisplayName(from identifier: String) -> String {
        if identifier.hasSuffix(".plist") {
            return identifier
        }
        let parts = identifier.split(separator: ".")
        if let last = parts.last, last.count > 1, last != "mac" {
            return String(last)
        }
        if parts.count >= 2, parts[parts.count - 2] != "com" && parts[parts.count - 2] != "org" {
            return String(parts[parts.count - 2])
        }
        return identifier
    }

    /// The places of a Library whose files make a subcategory of their own, each with its subcategory's title.
    static let libraryPlaces: [(folder: String, title: String)] = [
        ("Application Support", "Application Support"), ("Caches", "Caches"),
        ("Saved Application State", "Saved State"), ("HTTPStorages", "Web Data"), ("WebKit", "Web Data"),
        ("Cookies", "Cookies"), ("Logs", "Logs"), ("Application Scripts", "Application Scripts"),
    ]

    /// The subcategory a leftover file belongs to, by where it is and what it is.
    static func category(of file: URL) -> String {
        let path = file.path
        let ext = file.pathExtension.lowercased()
        if path.contains("/Containers/") {
            return "Container"
        } else if let place = libraryPlaces.first(where: { path.contains("/Library/\($0.folder)/") }) {
            return place.title
        } else if path.contains("/Preferences/") || ext == "plist" {
            return "Preferences"
        } else if path.contains("Installer") || ["dmg", "pkg", "iso"].contains(ext) {
            return "Installers"
        } else if path.contains("/Caches/") {
            return "Caches"
        }
        return "Preferences"
    }

    /// The subcategories of `files`, whose measured sizes are `sizes`, in the same order: each holds its files and
    /// their sizes added up, by title.
    public static func subcategories(of files: [URL], sizes: [Int64]) -> [LeftoverSubcategory] {
        var byTitle: [String: (files: [URL], bytes: Int64)] = [:]
        for (file, size) in zip(files, sizes) {
            let title = category(of: file)
            byTitle[title, default: ([], 0)].files.append(file)
            byTitle[title, default: ([], 0)].bytes += size
        }
        return byTitle.map { LeftoverSubcategory(title: $0.key, files: $0.value.files, sizeBytes: $0.value.bytes) }
            .sorted { $0.title < $1.title }
    }

    /// The subcategories of a group made without its files' sizes, as the tests' are: `totalSize` split evenly.
    public static func deriveSubcategories(from files: [URL], totalSize: Int64) -> [LeftoverSubcategory] {
        var categorized: [String: [URL]] = [:]
        for file in files {
            categorized[category(of: file), default: []].append(file)
        }

        if categorized.isEmpty {
            return [LeftoverSubcategory(title: "Preferences", files: files, sizeBytes: totalSize)]
        }

        return categorized.map { title, urls in
            LeftoverSubcategory(title: title, files: urls, sizeBytes: totalSize / Int64(categorized.count))
        }
        .sorted { $0.title < $1.title }
    }
}
