import AppKit
import ClarifyDomain
import Foundation
import SQLite3

/// What the Protection screen's privacy and permission cards count, read for `PersistenceScanner`, and the Privacy
/// screen's traces, read for `PrivacyTraceScanner`: Chrome's and Safari's traces, Recent Items, the Wi-Fi networks this
/// Mac knows, and the apps that can ask for the camera or the microphone with those macOS allows to use them. Each
/// count is one Clarify read, or nil when it could not read it (ADR-CLARIFY-2026-10-29-004).
struct PrivacyAuditReader: Sendable {
    let roots: PersistenceScanner.Roots
    let recentItems: PersistenceScanner.RecentItems
    /// The path of the app with a bundle id, or nil when this Mac has none.
    let locateApp: @Sendable (String) -> String?

    /// The app with a bundle id, as Launch Services finds it.
    static let liveLocateApp: @Sendable (String) -> String? = {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0)?.path
    }

    /// The user's privacy database, where macOS records which apps may use the camera and the microphone.
    var privacyDatabase: URL {
        roots.home.appendingPathComponent("Library/Application Support/com.apple.TCC/TCC.db")
    }

    /// Chrome's profile folder, whose databases the audit counts.
    var chromeProfile: URL {
        roots.home.appendingPathComponent("Library/Application Support/Google/Chrome/Default")
    }

    /// Safari's history database.
    var safariHistory: URL {
        roots.home.appendingPathComponent("Library/Safari/History.db")
    }

    /// The preferences that list the Wi-Fi networks this Mac knows.
    var wifiPreferences: URL {
        roots.library.appendingPathComponent("Preferences/SystemConfiguration/com.apple.airport.preferences.plist")
    }

    /// The audit, with the apps that can ask for the camera or the microphone, and those macOS allows to, only when
    /// `listingApps`.
    func snapshot(listingApps: Bool = true) -> ProtectionAuditSnapshot {
        // 1. Google Chrome: the rows of its databases. Its cookies sit in Cookies or, in newer versions, in
        // Network/Cookies: the first that holds any counts, or the first Clarify can read.
        let cookieCounts = ["Cookies", "Network/Cookies"].compactMap {
            Self.querySQLiteRowCount(
                at: chromeProfile.appendingPathComponent($0).path, query: "SELECT COUNT(*) FROM cookies")
        }
        let chromeHistoryCount = Self.querySQLiteRowCount(
            at: chromeProfile.appendingPathComponent("History").path,
            query: "SELECT COUNT(*) FROM visits LEFT JOIN urls ON visits.url = urls.id"
        )
        let chromeAutofillCount = Self.querySQLiteRowCount(
            at: chromeProfile.appendingPathComponent("Web Data").path,
            query: "SELECT COUNT(*) FROM autofill"
        )
        // Its Downloads list, which sits in the history database too.
        let chromeDownloadsCount = Self.querySQLiteRowCount(
            at: chromeProfile.appendingPathComponent("History").path, query: "SELECT COUNT(*) FROM downloads")

        // 2. Recent Items, as CoreServices counts them; a list it cannot read is left out
        let recent = recentItems.count()

        // 3. Safari's history: its visits
        let safariHistoryCount = Self.querySQLiteRowCount(
            at: safariHistory.path, query: "SELECT COUNT(*) FROM history_visits")

        // 4. Wi-Fi networks from airport preferences plist
        let wifi = knownWiFiNetworks()

        // 5. The apps in /Applications that can ask for the camera or the microphone: those whose Info.plist says why
        // they would. No public API says which apps macOS allowed; its privacy database does, when Clarify can read it
        // (6).
        let appBundles =
            !listingApps
            ? []
            : (try? FileManager.default.contentsOfDirectory(
                at: roots.applications,
                includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
                options: [.skipsHiddenFiles]
            )) ?? []
        var cameraApps: [String] = []
        var micApps: [String] = []
        for bundleURL in appBundles.sorted(by: { $0.lastPathComponent < $1.lastPathComponent })
        where bundleURL.pathExtension == "app" {
            guard let info = Bundle(url: bundleURL)?.infoDictionary else { continue }
            if info["NSCameraUsageDescription"] != nil {
                cameraApps.append(bundleURL.path)
            }
            if info["NSMicrophoneUsageDescription"] != nil {
                micApps.append(bundleURL.path)
            }
        }
        // 6. The apps macOS allows to use the camera or the microphone, read only from its privacy database
        // (ADR-CLARIFY-2026-11-30-003)
        let allowed = listingApps ? allowedApps() : nil

        return ProtectionAuditSnapshot(
            chromeCookiesCount: cookieCounts.first { $0 > 0 } ?? cookieCounts.first,
            chromeHistoryCount: chromeHistoryCount,
            chromeAutofillCount: chromeAutofillCount,
            chromeDownloadsCount: chromeDownloadsCount,
            recentServersCount: recent[.servers],
            recentAppsCount: recent[.applications],
            recentDocsCount: recent[.documents],
            safariHistoryCount: safariHistoryCount,
            openWifiCount: wifi?.open,
            secureWifiCount: wifi?.secure,
            cameraAppPaths: cameraApps,
            microphoneAppPaths: micApps,
            cameraAllowedAppPaths: allowed?.camera,
            microphoneAllowedAppPaths: allowed?.microphone
        )
    }

    /// The apps macOS allows to use the camera and the microphone, from the user's privacy database, opened read only
    /// as `SystemPermissionProbe` opens it; nil when it cannot be opened or read, as without Full Disk Access. A client
    /// named by bundle id counts when this Mac has that app, one named by path while that file is there; each list is
    /// sorted by file name.
    private func allowedApps() -> (camera: [String], microphone: [String])? {
        var db: OpaquePointer?
        defer { sqlite3_close(db) }
        guard sqlite3_open_v2(privacyDatabase.path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else { return nil }
        let query = """
            SELECT service, client, client_type FROM access
            WHERE service IN ('kTCCServiceCamera', 'kTCCServiceMicrophone') AND auth_value = 2
            """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, query, -1, &stmt, nil) == SQLITE_OK else { return nil }
        defer { sqlite3_finalize(stmt) }

        var camera: Set<String> = []
        var microphone: Set<String> = []
        while true {
            let step = sqlite3_step(stmt)
            if step == SQLITE_DONE { break }
            guard step == SQLITE_ROW, let service = sqlite3_column_text(stmt, 0),
                let client = sqlite3_column_text(stmt, 1)
            else { return nil }
            let name = String(cString: client)
            let path =
                sqlite3_column_int(stmt, 2) == 1
                ? (FileManager.default.fileExists(atPath: name) ? name : nil) : locateApp(name)
            guard let path else { continue }
            if String(cString: service) == "kTCCServiceCamera" {
                camera.insert(path)
            } else {
                microphone.insert(path)
            }
        }
        let byName = { (paths: Set<String>) in
            paths.sorted { URL(fileURLWithPath: $0).lastPathComponent < URL(fileURLWithPath: $1).lastPathComponent }
        }
        return (byName(camera), byName(microphone))
    }

    /// How many open and how many other networks the airport preferences remember; nil when they cannot be read or
    /// list none in a form Clarify knows.
    private func knownWiFiNetworks() -> (open: Int, secure: Int)? {
        guard let dict = NSDictionary(contentsOf: wifiPreferences) as? [String: Any] else { return nil }
        let networks: [Any]
        if let known = dict["KnownNetworks"] as? [String: Any] {
            networks = Array(known.values)
        } else if let remembered = dict["RememberedNetworks"] as? [[String: Any]] {
            networks = remembered
        } else {
            return nil
        }
        let open = networks.filter { (($0 as? [String: Any])?["SecurityType"] as? String) == "Open" }.count
        return (open, networks.count - open)
    }

    /// The count `query` gives in the SQLite database at `path`, read from a copy, as its app may hold the file open;
    /// nil when the file is missing or cannot be copied, opened or queried. A database in WAL mode keeps its newest
    /// rows in its "-wal" file until a checkpoint, so that file is copied too.
    static func querySQLiteRowCount(at path: String, query: String) -> Int? {
        let fm = FileManager.default
        guard fm.fileExists(atPath: path) else { return nil }
        let tempDB = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent(
            "clarify_query_\(UUID().uuidString).db")
        // The copy goes with the files SQLite keeps beside it.
        defer {
            for suffix in ["", "-wal", "-shm", "-journal"] {
                try? fm.removeItem(atPath: tempDB.path + suffix)
            }
        }

        guard (try? fm.copyItem(atPath: path, toPath: tempDB.path)) != nil else {
            return nil
        }
        if fm.fileExists(atPath: path + "-wal") {
            guard (try? fm.copyItem(atPath: path + "-wal", toPath: tempDB.path + "-wal")) != nil else { return nil }
        }

        var db: OpaquePointer?
        defer { sqlite3_close(db) }
        // Read and write on Clarify's own copy, so SQLite can read the copied log; the original is never opened.
        guard sqlite3_open_v2(tempDB.path, &db, SQLITE_OPEN_READWRITE, nil) == SQLITE_OK else {
            return nil
        }

        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, query, -1, &stmt, nil) == SQLITE_OK else {
            return nil
        }
        defer { sqlite3_finalize(stmt) }

        guard sqlite3_step(stmt) == SQLITE_ROW else { return nil }
        return Int(sqlite3_column_int64(stmt, 0))
    }
}
