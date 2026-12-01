import ClarifyDomain
import Foundation
import os

/// Moves files to the Trash for the removal loops, through a closure the tests replace, so no test moves a file to the
/// owner's Trash. Each loop keeps its own guards and order.
struct TrashMover: Sendable {
    private let trashItem: @Sendable (URL) throws -> Void

    init(_ trashItem: @escaping @Sendable (URL) throws -> Void) {
        self.trashItem = trashItem
    }

    /// A mover whose `trashItem` says where each item landed in the Trash, which `ledger` records, so the Trash
    /// watcher knows Clarify moved it there.
    init(recordingInto ledger: TrashLedger, _ trashItem: @escaping @Sendable (URL) throws -> URL?) {
        self.trashItem = { url in
            if let landed = try trashItem(url) {
                ledger.record(landed)
            }
        }
    }

    /// The Trash itself; each item's landing place goes into `TrashLedger.shared`.
    static let live = TrashMover(recordingInto: .shared) { try trashItemReturningLanding($0) }

    /// Moves `url` to the Trash as `FileManager.trashItem(at:resultingItemURL:)` does and returns where it landed.
    static func trashItemReturningLanding(_ url: URL) throws -> URL? {
        var landed: NSURL?
        try FileManager.default.trashItem(at: url, resultingItemURL: &landed)
        return landed as URL?
    }

    /// Moves `url` to the Trash, records where it landed in `TrashLedger.shared` and returns that place, for the
    /// removals that trash outside a `TrashMover`, such as `AppThinner`'s swap.
    static func trashRecordingLanding(_ url: URL) throws -> URL? {
        let landed = try trashItemReturningLanding(url)
        if let landed {
            TrashLedger.shared.record(landed)
        }
        return landed
    }

    /// Moves `url` to the Trash, throwing as `FileManager.trashItem(at:resultingItemURL:)` does.
    func move(_ url: URL) throws {
        try trashItem(url)
    }

    /// Moves `url` to the Trash and says what happened: refused when it is a link and `skippingLinks`, or when nothing
    /// is there; moved, with the bytes `measure` gave before the move; or failed, and why. A link whose target is gone
    /// is still there.
    func remove(_ url: URL, skippingLinks: Bool = true, measure: () -> Int64) -> RemovalOutcome.Status {
        if skippingLinks && Self.isSymbolicLink(url) {
            return .refused(.link)
        }
        guard Self.isPresent(url) else {
            return .refused(.gone)
        }
        let bytes = measure()
        do {
            try trashItem(url)
            return .moved(bytes: bytes)
        } catch {
            return .failed(Self.isPermissionDenied(error) ? .noPermission : .other)
        }
    }

    /// Whether `error` says the move was not allowed, rather than failing for another reason.
    static func isPermissionDenied(_ error: Error) -> Bool {
        let error = error as NSError
        let deniedCocoa = [NSFileWriteNoPermissionError, NSFileReadNoPermissionError]
        let deniedPOSIX = [Int(EACCES), Int(EPERM)]
        return error.domain == NSCocoaErrorDomain && deniedCocoa.contains(error.code)
            || error.domain == NSPOSIXErrorDomain && deniedPOSIX.contains(error.code)
    }

    /// Whether something is at `url`, a link counted as itself.
    static func isPresent(_ url: URL) -> Bool {
        (try? FileManager.default.attributesOfItem(atPath: url.path)) != nil
    }

    /// Whether `url` is a symbolic link.
    static func isSymbolicLink(_ url: URL) -> Bool {
        (try? url.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == true
    }
}

/// What Clarify itself moved to the Trash lately, by the place each item landed, so the Trash watcher never takes one
/// of Clarify's own removals for the user's. A place is compared by its real path, whatever its case, as FSEvents
/// reports real paths and APFS ignores case; an entry lasts `lifetime` seconds.
final class TrashLedger: Sendable {
    static let shared = TrashLedger()

    let lifetime: TimeInterval

    /// The entries, when expired ones were last dropped, and the size at which they are dropped next: expired entries
    /// go once a minute, or when the book doubles past what the last sweep kept (4,096 entries at least), so a removal
    /// of thousands of items records each in constant time on average.
    private struct Book {
        var entries: [String: Date] = [:]
        var lastPrune = Date.distantPast
        var pruneAtCount = 4_096
    }

    private let book = OSAllocatedUnfairLock(initialState: Book())

    init(lifetime: TimeInterval = 600) {
        self.lifetime = lifetime
    }

    /// Writes down that Clarify moved an item to `url`, at `now`.
    func record(_ url: URL, at now: Date = Date()) {
        let key = Self.key(of: url)
        let lifetime = lifetime
        book.withLock { book in
            if now.timeIntervalSince(book.lastPrune) >= 60 || book.entries.count >= book.pruneAtCount {
                book.entries = book.entries.filter { now.timeIntervalSince($0.value) < lifetime }
                book.lastPrune = now
                book.pruneAtCount = max(4_096, book.entries.count * 2)
            }
            book.entries[key] = now
        }
    }

    /// Whether Clarify moved an item to `url` less than `lifetime` seconds before `now`.
    func contains(_ url: URL, at now: Date = Date()) -> Bool {
        let key = Self.key(of: url)
        let lifetime = lifetime
        return book.withLock { book in
            guard let recorded = book.entries[key] else { return false }
            return now.timeIntervalSince(recorded) < lifetime
        }
    }

    private static func key(of url: URL) -> String {
        let path = url.standardizedFileURL.path
        return (RemovalGuard.realPath(of: path) ?? path).lowercased()
    }
}
