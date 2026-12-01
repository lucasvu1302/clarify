import Foundation

/// One file or folder a trashed app left in the user's home folder, with the space it takes, as the Trash prompt lists
/// it.
public struct TrashedLeftover: Identifiable, Equatable, Sendable {
    public var id: URL { url }
    public let url: URL
    public let sizeBytes: Int64

    public init(url: URL, sizeBytes: Int64) {
        self.url = url
        self.sizeBytes = sizeBytes
    }
}

/// An application moved to the Trash whose leftovers remain in the user's home folder.
public struct TrashedAppCandidate: Identifiable, Equatable, Sendable {
    public var id: URL { bundleURL }
    public let bundleURL: URL
    public let bundleIdentifier: String
    public let displayName: String
    public let leftovers: [TrashedLeftover]

    public init(bundleURL: URL, bundleIdentifier: String, displayName: String, leftovers: [TrashedLeftover]) {
        self.bundleURL = bundleURL
        self.bundleIdentifier = bundleIdentifier
        self.displayName = displayName
        self.leftovers = leftovers
    }

    public var leftoverURLs: [URL] { leftovers.map(\.url) }

    public var leftoverSizeBytes: Int64 { leftovers.reduce(Int64(0)) { $0 + $1.sizeBytes } }
}

/// Port for watching Trash folders via FSEvents, inspecting trashed `.app` bundles, and moving the leftovers the user
/// ticked to the Trash. The file work runs off the caller's actor.
public protocol TrashWatching: Sendable {
    func start(onAppTrashed: @escaping @Sendable (URL) -> Void)
    func stop()
    /// The trashed bundles in `bundleURLs` whose app is gone and left files in the user's home folder, each with the
    /// leftovers the prompt may offer.
    @concurrent func inspectTrashedBundles(_ bundleURLs: [URL], ignoredBundleIDs: Set<String>) async
        -> [TrashedAppCandidate]
    /// The candidates of `candidates` whose bundle is still in the Trash, in their order.
    @concurrent func candidatesStillInTrash(_ candidates: [TrashedAppCandidate]) async -> [TrashedAppCandidate]
    /// Moves the leftovers of `candidates` that are in `selected` to the Trash, after checking each candidate and each
    /// leftover again, and says what happened to each URL of `selected` it was offered.
    @concurrent func cleanTrashedAppLeftovers(_ candidates: [TrashedAppCandidate], selected: Set<URL>) async
        -> [RemovalOutcome]
}

/// Inert default implementation for isolated screen tests and snapshot rendering.
public struct PassiveTrashWatcher: TrashWatching {
    public init() {}
    public func start(onAppTrashed: @escaping @Sendable (URL) -> Void) {}
    public func stop() {}
    @concurrent
    public func inspectTrashedBundles(_ bundleURLs: [URL], ignoredBundleIDs: Set<String>) async
        -> [TrashedAppCandidate]
    { [] }
    @concurrent
    public func candidatesStillInTrash(_ candidates: [TrashedAppCandidate]) async -> [TrashedAppCandidate] { [] }
    @concurrent
    public func cleanTrashedAppLeftovers(_ candidates: [TrashedAppCandidate], selected: Set<URL>) async
        -> [RemovalOutcome]
    { [] }
}
