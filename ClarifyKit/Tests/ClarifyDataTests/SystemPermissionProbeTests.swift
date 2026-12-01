import ClarifyDomain
import Foundation
import SQLite3
import Testing

@testable import ClarifyData

/// The TCC checks on a database of their own in a temporary folder, and App Management's probe on a folder of made-up
/// apps through a recording call and a defaults suite of its own: no test reads the real TCC databases, touches
/// `/Applications`, writes Clarify's defaults or asks macOS anything.
@Suite("SystemPermissionProbe")
struct SystemPermissionProbeTests {
    /// Records the `Info.plist` paths the probe tried, and answers as `allows` says.
    private final class Attempts: @unchecked Sendable {
        private let lock = NSLock()
        private var tried: [String] = []
        let allows: Bool

        init(allows: Bool) {
            self.allows = allows
        }

        var paths: [String] { lock.withLock { tried } }

        func attempt(_ path: String) -> Bool {
            lock.withLock { tried.append(path) }
            return allows
        }
    }

    /// One row of the made-up TCC database.
    private struct Row {
        let service: String
        let client: String
        let target: String
        let auth: Int32
        let lastModified: Int64
    }

    /// Writes a TCC-like database at `path` holding `rows`.
    private static func database(at path: String, rows: [Row]) throws {
        var db: OpaquePointer?
        try #require(sqlite3_open(path, &db) == SQLITE_OK)
        defer { sqlite3_close(db) }
        let schema = """
            CREATE TABLE access (service TEXT, client TEXT, client_type INTEGER, auth_value INTEGER,
            indirect_object_identifier TEXT, last_modified INTEGER);
            """
        try #require(sqlite3_exec(db, schema, nil, nil, nil) == SQLITE_OK)
        for row in rows {
            let insert = """
                INSERT INTO access VALUES ('\(row.service)', '\(row.client)', 0, \(row.auth), '\(row.target)', \
                \(row.lastModified));
                """
            try #require(sqlite3_exec(db, insert, nil, nil, nil) == SQLITE_OK)
        }
    }

    /// A probe over `folder`: its TCC database, its `Applications` with one app whose `Info.plist` can be written, and
    /// the defaults suite `suite`.
    private static func probe(
        _ folder: TemporaryFolder, rows: [Row] = [], suite: String, attempts: Attempts
    ) throws -> (SystemPermissionProbe, plist: String) {
        let database = folder.url.appendingPathComponent("TCC.db").path
        try Self.database(at: database, rows: rows)
        let plist = try folder.file("Applications/Other.app/Contents/Info.plist", bytes: 10)
        let probe = SystemPermissionProbe(
            environment: SystemPermissionProbe.Environment(
                tccDatabasePaths: [database], applications: folder.url.appendingPathComponent("Applications"),
                defaultsSuite: suite, tryAttributeRemoval: { attempts.attempt($0) }))
        return (probe, plist.path)
    }

    /// Runs `body` with a defaults suite of its own, removed afterwards.
    private static func withSuite(_ body: (String) throws -> Void) throws {
        let suite = "clarify-tests-\(UUID().uuidString)"
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        try body(suite)
    }

    /// Automation counts Clarify's row toward System Events only: a newer row toward Finder does not change it.
    @Test func automationCountsClarifysRowTowardSystemEvents() throws {
        try Self.withSuite { suite in
            let folder = try TemporaryFolder()
            let (probe, _) = try Self.probe(
                folder,
                rows: [
                    Row(
                        service: "kTCCServiceAppleEvents", client: "com.lucasvu-labs.clarify",
                        target: "com.apple.systemevents", auth: 2, lastModified: 100),
                    Row(
                        service: "kTCCServiceAppleEvents", client: "com.lucasvu-labs.clarify",
                        target: "com.apple.finder", auth: 0, lastModified: 200),
                ], suite: suite, attempts: Attempts(allows: false))

            #expect(probe.tccAuthorization(service: "kTCCServiceAppleEvents", target: "com.apple.systemevents") == 2)
        }
    }

    /// Only Clarify's own bundle id counts: another client whose name holds "Clarify" is no answer.
    @Test func anotherClientNamedClarifyDoesNotCount() throws {
        try Self.withSuite { suite in
            let folder = try TemporaryFolder()
            let (probe, _) = try Self.probe(
                folder,
                rows: [
                    Row(
                        service: "kTCCServiceSystemPolicyAppBundles", client: "com.example.NotClarify",
                        target: "UNUSED",
                        auth: 2, lastModified: 300)
                ], suite: suite, attempts: Attempts(allows: false))

            #expect(probe.tccAuthorization(service: "kTCCServiceSystemPolicyAppBundles", target: nil) == nil)
        }
    }

    /// A service named at run time is read as it was when the query ran.
    @Test func aServiceNamedAtRunTimeFindsItsRow() throws {
        try Self.withSuite { suite in
            let folder = try TemporaryFolder()
            let (probe, _) = try Self.probe(
                folder,
                rows: [
                    Row(
                        service: "kTCCServiceSystemPolicyAppBundles", client: "com.lucasvu-labs.clarify",
                        target: "UNUSED", auth: 2, lastModified: 300)
                ], suite: suite, attempts: Attempts(allows: false))
            let service = ["kTCCService", "SystemPolicy", "AppBundles"].joined()

            #expect(probe.tccAuthorization(service: service, target: nil) == 2)
        }
    }

    /// Without Full Disk Access, the passive App Management check answers what the last Grant found, and tries no
    /// other app.
    @Test func thePassiveAppManagementCheckOnlyReads() throws {
        try Self.withSuite { suite in
            let folder = try TemporaryFolder()
            let attempts = Attempts(allows: true)
            let (probe, _) = try Self.probe(folder, suite: suite, attempts: attempts)

            let before = probe.checkAppManagementPermission(hasFDA: false)
            UserDefaults(suiteName: suite)?.set(true, forKey: SystemPermissionProbe.appManagementVerifiedKey)
            let after = probe.checkAppManagementPermission(hasFDA: false)

            #expect(before == false)
            #expect(after == true)
            #expect(attempts.paths.isEmpty)
        }
    }

    /// With Full Disk Access, App Management is read from TCC, and no other app is tried.
    @Test func withFullDiskAccessAppManagementIsReadFromTCC() throws {
        try Self.withSuite { suite in
            let folder = try TemporaryFolder()
            let attempts = Attempts(allows: true)
            let (probe, _) = try Self.probe(
                folder,
                rows: [
                    Row(
                        service: "kTCCServiceSystemPolicyAppBundles", client: "com.lucasvu-labs.clarify",
                        target: "UNUSED", auth: 0, lastModified: 300)
                ], suite: suite, attempts: attempts)
            UserDefaults(suiteName: suite)?.set(true, forKey: SystemPermissionProbe.appManagementVerifiedKey)

            #expect(probe.checkAppManagementPermission(hasFDA: true) == false)
            #expect(attempts.paths.isEmpty)
        }
    }

    /// A Grant that macOS refuses, as once App Management was revoked, clears the answer an earlier Grant kept, so the
    /// passive check reads the permission as off again.
    @Test func aRefusedGrantClearsTheKeptAnswer() throws {
        try Self.withSuite { suite in
            let folder = try TemporaryFolder()
            let (probe, _) = try Self.probe(folder, suite: suite, attempts: Attempts(allows: false))
            UserDefaults(suiteName: suite)?.set(true, forKey: SystemPermissionProbe.appManagementVerifiedKey)

            probe.probeAppManagementAccess()

            #expect(
                UserDefaults(suiteName: suite)?.bool(forKey: SystemPermissionProbe.appManagementVerifiedKey) == false)
            #expect(probe.checkAppManagementPermission(hasFDA: false) == false)
        }
    }

    /// Grant tries another app's `Info.plist`, which is how macOS shows its prompt, and keeps that macOS allowed it.
    @Test func grantTriesAnotherAppAndKeepsTheAnswer() throws {
        try Self.withSuite { suite in
            let folder = try TemporaryFolder()
            let attempts = Attempts(allows: true)
            let (probe, plist) = try Self.probe(folder, suite: suite, attempts: attempts)

            probe.probeAppManagementAccess()

            // The folder is read through its real path, /private/var rather than /var.
            #expect(
                attempts.paths.map { URL(fileURLWithPath: $0).resolvingSymlinksInPath().path } == [
                    URL(fileURLWithPath: plist).resolvingSymlinksInPath().path
                ])
            #expect(
                UserDefaults(suiteName: suite)?.bool(forKey: SystemPermissionProbe.appManagementVerifiedKey) == true)
        }
    }
}
