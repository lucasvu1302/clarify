import Foundation

/// What a removal did with one item: moved it to the Trash, freeing the bytes it took, or left it where it is, and
/// why. Nothing a removal leaves is counted (ADR-CLARIFY-2026-10-29-001).
public struct RemovalOutcome: Sendable, Equatable {
    /// Why a removal left an item alone.
    public enum Refusal: Sendable, Equatable {
        /// The item is in the Trash already, which Clarify never empties.
        case inTrash
        /// The item is inside `/Applications`, where apps are removed from Applications.
        case inApplications
        /// `SafetyExclusionPolicy` protects the item, as written or where its links lead.
        case protectedLocation
        /// The item is a link, which the removal leaves in place.
        case link
        /// The item is no longer there.
        case gone
        /// The item is a login item, which macOS turns on and off in System Settings.
        case loginItem
        /// The item starts for every user of this Mac, so only an administrator may remove it.
        case forAllUsers
        /// The app is open; it is changed only once it has quit.
        case appRunning
        /// Cutting the app's code for another processor would break its signature, so the app stays as it was.
        case signatureWouldBreak
        /// Only an administrator may change the item, and the administrator's password was not given.
        case administratorDeclined
        /// The app belongs to another user or to the system, as an app installed for all users does; Clarify cuts only
        /// the user's own apps.
        case installedForAllUsers
    }

    /// Why a move to the Trash, or the cut of an app's code, failed.
    public enum Failure: Sendable, Equatable {
        case noPermission
        case other
        /// macOS did not let Clarify change the app it was cutting (App Management); the app is where it was.
        case cutNotAllowed
        /// The app could not be cut; it is where it was.
        case cutFailed
        /// The app went to the Trash, and neither its cut copy nor the app itself could take its place again.
        case leftInTrash
        /// Only root could move the item, and it left its folder but did not reach the Trash: it waits at this path,
        /// in a staging folder Clarify made, for the user to move it to the Trash (spec 30-001 D13).
        case leftInStaging(URL)
        /// Only root could move the item, and its hand-over to the user failed part way: it waits at this path, in a
        /// staging folder only an administrator can open (spec 30-001 R2.e).
        case leftAsRoot(URL)
    }

    public enum Status: Sendable, Equatable {
        /// The item went to the Trash, freeing these bytes.
        case moved(bytes: Int64)
        case refused(Refusal)
        case failed(Failure)
    }

    /// The item, as the removal was handed it.
    public let url: URL
    public let status: Status

    public init(url: URL, status: Status) {
        self.url = url
        self.status = status
    }

    /// The bytes the item freed: what it took if it was moved, nothing otherwise.
    public var movedBytes: Int64 {
        if case .moved(let bytes) = status { bytes } else { 0 }
    }
}
