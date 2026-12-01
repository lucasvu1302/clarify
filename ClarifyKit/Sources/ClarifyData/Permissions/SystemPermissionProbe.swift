import ApplicationServices
import ClarifyDomain
import Foundation
import SQLite3

/// Asks macOS about the privacy permissions Clarify uses, and triggers the prompts that register Clarify in System
/// Settings. Every check and prompt is the prototype's code, moved here unchanged from the
/// onboarding coordinator and the Settings permission monitor; the instance methods only name them for the port.
public struct SystemPermissionProbe: PermissionProbing {
    /// What the TCC checks read and the App Management probe touches: the TCC databases, in the order they are read,
    /// the folder of apps the probe tries, the defaults suite that keeps its answer (nil for the app's own), and the
    /// call that tries one app's `Info.plist`, true when macOS allowed it.
    struct Environment: Sendable {
        let tccDatabasePaths: [String]
        let applications: URL
        let defaultsSuite: String?
        let tryAttributeRemoval: @Sendable (String) -> Bool
    }

    private let environment: Environment
    private let helperManager: LaunchDaemonHelperManager

    private var defaults: UserDefaults {
        environment.defaultsSuite.flatMap { UserDefaults(suiteName: $0) } ?? .standard
    }

    public init() {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        self.init(
            environment: Environment(
                tccDatabasePaths: [
                    "\(home)/Library/Application Support/com.apple.TCC/TCC.db",
                    "/Library/Application Support/com.apple.TCC/TCC.db",
                ],
                applications: URL(fileURLWithPath: "/Applications"), defaultsSuite: nil,
                tryAttributeRemoval: { path in
                    // ENOATTR (93) means the kernel TCC hook allowed modifying xattr on the foreign bundle!
                    removexattr(path, "com.clarify.tcc.probe", 0) == 0 || errno == ENOATTR
                }))
    }

    /// A probe that reads the TCC databases and tries the apps `environment` names, for the tests.
    init(environment: Environment, helperManager: LaunchDaemonHelperManager = LaunchDaemonHelperManager()) {
        self.environment = environment
        self.helperManager = helperManager
    }

    // MARK: - Onboarding

    public func onboardingHasFullDiskAccess() -> Bool {
        Self.hasFullDiskAccess()
    }

    public func touchSafariFolderForFullDiskAccess() {
        // Touch a TCC-protected directory so macOS registers Clarify.app in the Full Disk Access list
        _ = try? FileManager.default.contentsOfDirectory(atPath: NSHomeDirectory() + "/Library/Safari")
    }

    // MARK: - Settings › Permissions

    public func checkAutomationPermission() -> Bool {
        let targetDesc = NSAppleEventDescriptor(bundleIdentifier: "com.apple.systemevents")
        let status = AEDeterminePermissionToAutomateTarget(
            targetDesc.aeDesc,
            typeWildCard,
            typeWildCard,
            false
        )
        if status == noErr {
            return true
        }
        if tccAuthorization(service: "kTCCServiceAppleEvents", target: "com.apple.systemevents") == 2 {
            return true
        }
        return false
    }

    public func checkAppManagementPermission(hasFDA: Bool) -> Bool {
        if hasFDA {
            if let auth = tccAuthorization(service: "kTCCServiceSystemPolicyAppBundles", target: nil) {
                return auth == 2
            }
        }
        // Without TCC's answer, what the last Grant found: the check only reads, and tries no other app.
        return defaults.bool(forKey: Self.appManagementVerifiedKey)
    }

    public func checkBackgroundHelperStatus() -> HelperStatus {
        helperManager.status()
    }

    public func touchProtectedPathsForFullDiskAccess() {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        // Touch protected TCC paths so macOS registers Clarify.app in the Full Disk Access list
        _ = try? FileManager.default.contentsOfDirectory(atPath: "/Library/Application Support/com.apple.TCC")
        _ = try? FileManager.default.contentsOfDirectory(atPath: "\(home)/Library/Safari")
        _ = FileHandle(forReadingAtPath: "/Library/Application Support/com.apple.TCC/TCC.db")
    }

    public func runSystemEventsAutomationProbe() {
        var errorDict: NSDictionary? = nil
        let script = NSAppleScript(source: "tell application \"System Events\" to get name of current user")
        _ = script?.executeAndReturnError(&errorDict)
    }

    public func probeAppManagementAccess() {
        // Trigger kTCCServiceSystemPolicyAppBundles by calling a no-op removexattr on a foreign bundle in /Applications,
        // and keep this Grant's answer, refused included, for the passive check.
        if let candidate = findForeignAppBundleInApplications() {
            let infoPlist = candidate.appendingPathComponent("Contents/Info.plist").path
            defaults.set(environment.tryAttributeRemoval(infoPlist), forKey: Self.appManagementVerifiedKey)
        }
    }

    public func registerBackgroundHelper() throws {
        try helperManager.register()
    }

    // MARK: - Full Disk Access check of the onboarding

    /// Real macOS TCC Full Disk Access check (`kTCCServiceSystemPolicyAllFiles`).
    /// Returns `true` ONLY when macOS TCC has actually granted Full Disk Access to Clarify.app.
    public static func hasFullDiskAccess() -> Bool {
        let tccPath = "/Library/Application Support/com.apple.TCC/TCC.db"
        let fd = open(tccPath, O_RDONLY)
        if fd >= 0 {
            close(fd)
            return true
        }
        let safariPath = NSHomeDirectory() + "/Library/Safari"
        if (try? FileManager.default.contentsOfDirectory(atPath: safariPath)) != nil {
            return true
        }
        return false
    }

    // MARK: - Probes of the permission monitor

    /// Where the App Management probe keeps that macOS let it try another app.
    static let appManagementVerifiedKey = "clarify.tcc.appManagementVerified"

    // MARK: - Private Low-Level OS Probes

    private func findForeignAppBundleInApplications() -> URL? {
        let appsURL = environment.applications
        guard let urls = try? FileManager.default.contentsOfDirectory(at: appsURL, includingPropertiesForKeys: nil)
        else {
            return nil
        }
        for url in urls where url.pathExtension == "app" {
            let infoPath = url.appendingPathComponent("Contents/Info.plist").path
            if FileManager.default.isWritableFile(atPath: infoPath) {
                return url
            }
        }
        return nil
    }

    /// The client TCC records Clarify under.
    private static let bundleID = "com.lucasvu-labs.clarify"

    /// Tells sqlite to copy a text it is handed, which Swift frees once the call returns.
    private static let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    /// The authorization TCC keeps for Clarify's `service`, toward `target` when the service has one, from the first
    /// database that answers: 2 is allowed, 0 denied; nil when none does. Only rows of Clarify's own bundle id count.
    func tccAuthorization(service: String, target: String?) -> Int? {
        for dbPath in environment.tccDatabasePaths {
            var db: OpaquePointer? = nil
            guard sqlite3_open_v2(dbPath, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else {
                if db != nil { sqlite3_close(db) }
                continue
            }
            defer { sqlite3_close(db) }

            let toTarget = target == nil ? "" : " AND indirect_object_identifier = ?"
            let sql =
                "SELECT auth_value FROM access WHERE service = ? AND client = ?\(toTarget) ORDER BY last_modified DESC LIMIT 1;"
            var stmt: OpaquePointer? = nil
            if sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK {
                defer { sqlite3_finalize(stmt) }
                sqlite3_bind_text(stmt, 1, service, -1, Self.transient)
                sqlite3_bind_text(stmt, 2, Self.bundleID, -1, Self.transient)
                if let target {
                    sqlite3_bind_text(stmt, 3, target, -1, Self.transient)
                }
                if sqlite3_step(stmt) == SQLITE_ROW {
                    return Int(sqlite3_column_int(stmt, 0))
                }
            }
        }
        return nil
    }
}
