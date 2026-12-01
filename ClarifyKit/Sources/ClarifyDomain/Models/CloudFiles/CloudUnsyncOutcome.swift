import Foundation

/// What Cloud Files's Unsync did with one file: took its copy off this Mac, which left the file in the cloud, or
/// failed and why.
public struct CloudUnsyncOutcome: Sendable, Equatable {
    /// Why a file's copy stayed on this Mac.
    public enum Failure: Sendable, Equatable {
        /// `SafetyExclusionPolicy` calls the place a root or a system folder, or the entry is a link.
        case protectedLocation
        /// The file is no longer on this Mac.
        case gone
        /// macOS did not take the copy off this Mac, as for a file that is not synced to a cloud.
        case notEvicted
    }

    public enum Status: Sendable, Equatable {
        /// The copy left this Mac, freeing the bytes it took on the disk.
        case evicted(bytes: Int64)
        case failed(Failure)
    }

    public let entryID: UUID
    public let status: Status

    public init(entryID: UUID, status: Status) {
        self.entryID = entryID
        self.status = status
    }
}
