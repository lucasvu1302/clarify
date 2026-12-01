import ClarifyDomain
import Foundation
import SQLite3

/// Removes Google Chrome's cookies and downloads history for `PersistenceScanner`, which calls it only while Chrome is
/// closed (ADR-CLARIFY-2026-11-30-003):
/// - the cookies database, with the files SQLite keeps beside it, goes to the Trash, and Chrome makes an empty one;
/// - for the downloads history, a copy of the history database goes to the Trash first, then the downloads leave the
///   database, the browsing history staying. Without that copy in the Trash, nothing is deleted.
struct ChromeTraceRemover: Sendable {
    /// Chrome's profile folder.
    let profile: URL
    let trash: TrashMover

    /// The bundle id of the Chrome whose profile this is.
    static let bundleID = "com.google.Chrome"
    /// The folder the history's copy goes to the Trash in.
    static let backupName = "Google Chrome History (before Clarify cleared downloads)"

    /// Removes `traces`, each once, and returns those it removed with the items each held before.
    func remove(_ traces: [ChromeTrace]) -> [ChromeTrace: Int] {
        var removed: [ChromeTrace: Int] = [:]
        for trace in ChromeTrace.allCases where traces.contains(trace) {
            let held =
                switch trace {
                case .cookies: removeCookies()
                case .downloadsHistory: removeDownloads()
                }
            removed[trace] = held
        }
        return removed
    }

    /// The cookies databases there are: Network/Cookies, and Cookies in older versions.
    private var cookieDatabases: [URL] {
        ["Network/Cookies", "Cookies"].map { profile.appendingPathComponent($0) }.filter {
            FileManager.default.fileExists(atPath: $0.path)
        }
    }

    /// Moves each cookies database to the Trash with the files SQLite keeps beside it, and returns the cookies the
    /// moved ones held; nil when none could be counted and moved.
    private func removeCookies() -> Int? {
        var held: Int?
        for database in cookieDatabases where !RemovalGuard.isProtected(database) {
            guard
                let count = PrivacyAuditReader.querySQLiteRowCount(
                    at: database.path, query: "SELECT COUNT(*) FROM cookies"),
                (try? trash.move(database)) != nil
            else { continue }
            held = (held ?? 0) + count
            for suffix in ["-journal", "-wal", "-shm"] {
                let sibling = URL(fileURLWithPath: database.path + suffix)
                if TrashMover.isPresent(sibling) {
                    try? trash.move(sibling)
                }
            }
        }
        return held
    }

    /// Takes the downloads out of the history database once a copy of it is in the Trash, and returns how many there
    /// were; nil when the database cannot be read, the copy cannot go to the Trash, or the downloads could not all go.
    private func removeDownloads() -> Int? {
        let history = profile.appendingPathComponent("History")
        let count = {
            PrivacyAuditReader.querySQLiteRowCount(at: history.path, query: "SELECT COUNT(*) FROM downloads")
        }
        guard !RemovalGuard.isProtected(history), let held = count() else { return nil }
        guard held > 0 else { return 0 }
        guard backUp(history), Self.clearDownloads(in: history), count() == 0 else { return nil }
        return held
    }

    /// Copies the history database, with the files SQLite keeps beside it, into a folder of its own, and moves that
    /// folder to the Trash; whether the copy is in the Trash. The temporary folder it was made in is removed.
    private func backUp(_ history: URL) -> Bool {
        let fileManager = FileManager.default
        let scratch = fileManager.temporaryDirectory.appendingPathComponent("clarify_backup_\(UUID().uuidString)")
        let folder = scratch.appendingPathComponent(Self.backupName)
        defer { try? fileManager.removeItem(at: scratch) }
        do {
            try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
            for suffix in ["", "-journal", "-wal"] where fileManager.fileExists(atPath: history.path + suffix) {
                try fileManager.copyItem(
                    atPath: history.path + suffix, toPath: folder.appendingPathComponent("History" + suffix).path)
            }
            try trash.move(folder)
            return true
        } catch {
            return false
        }
    }

    /// Deletes every download, with its URL chain and its slices where the database has them, in one transaction;
    /// whether it went through. A database Chrome holds open is busy, and nothing changes.
    private static func clearDownloads(in history: URL) -> Bool {
        var db: OpaquePointer?
        defer { sqlite3_close(db) }
        guard sqlite3_open_v2(history.path, &db, SQLITE_OPEN_READWRITE, nil) == SQLITE_OK else { return false }
        let tables = ["downloads_url_chains", "downloads_slices", "downloads"].filter { hasTable($0, in: db) }
        let statements = "BEGIN IMMEDIATE;" + tables.map { "DELETE FROM \($0);" }.joined() + "COMMIT;"
        guard sqlite3_exec(db, statements, nil, nil, nil) == SQLITE_OK else {
            sqlite3_exec(db, "ROLLBACK;", nil, nil, nil)
            return false
        }
        return true
    }

    /// Whether the open database has a table named `name`.
    private static func hasTable(_ name: String, in db: OpaquePointer?) -> Bool {
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        let query = "SELECT 1 FROM sqlite_master WHERE type = 'table' AND name = ?"
        guard sqlite3_prepare_v2(db, query, -1, &stmt, nil) == SQLITE_OK else { return false }
        sqlite3_bind_text(stmt, 1, name, -1, Self.transient)
        return sqlite3_step(stmt) == SQLITE_ROW
    }

    /// SQLite's SQLITE_TRANSIENT: it copies the text it binds, as `SystemPermissionProbe` binds it.
    private static let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
}
