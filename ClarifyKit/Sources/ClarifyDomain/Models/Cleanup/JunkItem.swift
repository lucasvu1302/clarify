import Foundation

public struct JunkItem: Sendable, Identifiable {
    public let id = UUID()
    public let url: URL
    public let sizeBytes: Int64
    public let category: Category
    public let isSafeToAutoSelect: Bool
    public let itemCount: Int
    public let customTitle: String?

    public init(
        url: URL,
        sizeBytes: Int64,
        category: Category,
        isSafeToAutoSelect: Bool,
        itemCount: Int = 1,
        customTitle: String? = nil
    ) {
        self.url = url
        self.sizeBytes = sizeBytes
        self.category = category
        self.isSafeToAutoSelect = isSafeToAutoSelect
        self.itemCount = max(itemCount, 1)
        self.customTitle = customTitle
    }

    public enum Category: String, Sendable, CaseIterable, Identifiable {
        case userCache = "User Cache Files"
        case systemCache = "System Cache Files"
        case userLogs = "User Log Files"
        case systemLogs = "System & User Logs"
        case xcodeDerivedData = "Xcode DerivedData"
        case xcodeArchives = "Xcode Archives"
        case xcodeSimulators = "Simulator Caches"
        case aiFiles = "AI Caches & Models"
        case trashFolders = "Trash Folders"
        case brokenPreferences = "Broken Preferences"
        case brokenDownloads = "Incomplete Downloads"
        /// An app whose code holds a copy for another processor, which Clean cuts out (ADR-CLARIFY-2026-10-30-004).
        case universalBinaries = "Universal Binaries"

        public var id: String { rawValue }
    }
}
