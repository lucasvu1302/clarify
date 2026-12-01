import Foundation

public struct InstalledAppInfo: Sendable, Identifiable {
    public let id: UUID
    public let bundleURL: URL
    public let bundleIdentifier: String
    public let bundleName: String?
    public let displayName: String
    public let version: String
    public let vendor: String
    public let architectures: Set<CPUArchitecture>
    public let isSystemRestricted: Bool
    public let totalSizeBytes: Int64
    public let serviceFiles: [URL]
    public let detailedServiceFiles: [ServiceFile]
    public let hasUpdateAvailable: Bool
    /// Whether the app's update check failed: its server did not answer, or answered with an error. Such an app is not
    /// known to be up to date (ADR-CLARIFY-2026-10-29-004).
    public let updateCheckFailed: Bool
    public let isAppStore: Bool
    /// When the app was last opened, as Spotlight recorded it; nil when Spotlight has no such date.
    public let lastUsedDate: Date?
    public let updateNewVersion: String?
    public let updateReleaseDate: Date?
    public let updateSizeBytes: Int64?
    public let updateReleaseNotes: String?
    /// The measured size of the bundle and of each of the app's own files, by the URL the app gives for it; empty when
    /// they were not measured one by one.
    public let fileSizes: [URL: Int64]

    public init(
        id: UUID = UUID(),
        bundleURL: URL, bundleIdentifier: String, displayName: String, version: String, vendor: String,
        totalSizeBytes: Int64, serviceFiles: [URL], hasUpdateAvailable: Bool = false, updateCheckFailed: Bool = false,
        isAppStore: Bool = false,
        lastUsedDate: Date? = nil, updateNewVersion: String? = nil, updateReleaseDate: Date? = nil,
        updateSizeBytes: Int64? = nil, updateReleaseNotes: String? = nil, fileSizes: [URL: Int64] = [:],
        bundleName: String? = nil, architectures: Set<CPUArchitecture> = [], isSystemRestricted: Bool = false,
        detailedServiceFiles: [ServiceFile] = []
    ) {
        self.id = id
        self.bundleURL = bundleURL
        self.bundleIdentifier = bundleIdentifier
        self.bundleName = bundleName
        self.displayName = displayName
        self.version = version
        self.vendor = vendor
        self.architectures = architectures
        self.isSystemRestricted = isSystemRestricted
        self.totalSizeBytes = totalSizeBytes
        self.serviceFiles = serviceFiles
        self.detailedServiceFiles = detailedServiceFiles
        self.hasUpdateAvailable = hasUpdateAvailable
        self.updateCheckFailed = updateCheckFailed
        self.isAppStore = isAppStore
        self.lastUsedDate = lastUsedDate
        self.updateNewVersion = updateNewVersion
        self.updateReleaseDate = updateReleaseDate
        self.updateSizeBytes = updateSizeBytes
        self.updateReleaseNotes = updateReleaseNotes
        self.fileSizes = fileSizes
    }

    /// Whether `updateNewVersion` has been suppressed by `skippedVersions` (until a strictly newer version ships). A
    /// version that only compares as equal to the skipped one, such as "2.0" after "2.0-rc1", is another release and
    /// is not suppressed.
    public func isUpdateSkipped(in skippedVersions: [String: String]) -> Bool {
        guard
            let skipped = skippedVersions[bundleIdentifier.lowercased()] ?? skippedVersions[bundleIdentifier],
            !skipped.isEmpty,
            let remote = updateNewVersion
        else { return false }
        let cleanRemote = remote.trimmingCharacters(in: CharacterSet(charactersIn: "vV "))
        let cleanSkipped = skipped.trimmingCharacters(in: CharacterSet(charactersIn: "vV "))
        guard !cleanSkipped.isEmpty else { return false }
        switch BundleVersionOrder.compare(cleanRemote, cleanSkipped) {
        case .orderedDescending: return false
        case .orderedSame: return cleanRemote.caseInsensitiveCompare(cleanSkipped) == .orderedSame
        case .orderedAscending: return true
        }
    }
}
