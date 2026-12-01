import ClarifyDomain
import Darwin
import Foundation
import Testing

@testable import ClarifyData

/// The stage step's refusals, run by `/bin/sh` as the user on temporary folders with `bootout: false`, never as root
/// and never through osascript: what it refuses goes back to its folder and its staging folder goes (spec 30-006, R3,
/// GV6).
extension AdministratorShellTests {
    /// A shell whose staged trees must belong to the user running the tests, running its scripts with `/bin/sh`.
    private static let rollbackShell = AdministratorShell(trustedOwner: getuid()) { script, _ in
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", script.replacingOccurrences(of: "/bin/launchctl", with: "/usr/bin/true")]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return .notStarted }
        let output = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return .output(String(decoding: output, as: UTF8.self))
    }

    /// The step that stages `item`, its folder resolved as the policy resolves it, unloading nothing.
    private static func stagingStep(_ item: URL, staging: URL, requireGone: URL? = nil) -> String {
        let folder = RemovalGuard.realPath(of: item.deletingLastPathComponent().path) ?? item.path
        return AdministratorShell.stageEntryStep(
            targetPath: folder + "/" + item.lastPathComponent, targetName: item.lastPathComponent, bootout: false,
            requireGonePath: requireGone?.path, staging: staging,
            owner: AdministratorShell.Owner(user: getuid(), group: getgid()))
    }

    private static func stagingFolder(_ folder: TemporaryFolder) throws -> URL {
        let staging = folder.url.appendingPathComponent("staging")
        try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
        return staging
    }

    /// A daemon is booted out only once its staging folder exists: when that folder cannot be made, the step never
    /// boots the daemon out, so nothing is left unloaded (T11 review, helper-staging#5). launchctl is a script that
    /// records its arguments in a temporary folder.
    @Test func aStagingFolderThatCannotBeMadeLeavesTheDaemonLoaded() async throws {
        let folder = try TemporaryFolder()
        let daemon = try folder.file("Library/LaunchDaemons/com.suite.daemon.plist", bytes: 4)
        let log = folder.url.appendingPathComponent("launchctl.log")
        let recorder = folder.url.appendingPathComponent("launchctl-recorder")
        try "#!/bin/sh\necho \"$@\" >> '\(log.path)'\n".write(to: recorder, atomically: true, encoding: .utf8)
        #expect(chmod(recorder.path, 0o755) == 0)
        let shell = AdministratorShell(trustedOwner: getuid()) { script, _ in
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/bin/sh")
            process.arguments = ["-c", script.replacingOccurrences(of: "/bin/launchctl", with: recorder.path)]
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            guard (try? process.run()) != nil else { return .notStarted }
            process.waitUntilExit()
            return .output("")
        }
        let parent = RemovalGuard.realPath(of: daemon.deletingLastPathComponent().path) ?? daemon.path
        let step = AdministratorShell.stageEntryStep(
            targetPath: parent + "/" + daemon.lastPathComponent, targetName: daemon.lastPathComponent, bootout: true,
            requireGonePath: nil, staging: folder.url.appendingPathComponent("no/such/staging"),
            owner: AdministratorShell.Owner(user: getuid(), group: getgid()))

        _ = await shell.run([step], prompt: "")

        #expect(FileManager.default.fileExists(atPath: daemon.path))
        #expect(
            !FileManager.default.fileExists(atPath: log.path),
            "launchctl ran: \((try? String(contentsOf: log, encoding: .utf8)) ?? "")")
    }

    @Test func anExternalHardLinkSendsTheItemBackAndItsStagingFolderGoes() async throws {
        let folder = try TemporaryFolder()
        let outside = try folder.file("outside/keep", bytes: 4)
        let item = folder.url.appendingPathComponent("Library/Vendor")
        try FileManager.default.createDirectory(at: item, withIntermediateDirectories: true)
        #expect(link(outside.path, item.appendingPathComponent("planted").path) == 0)
        let staging = try Self.stagingFolder(folder)

        let result = try #require(
            await Self.rollbackShell.run([Self.stagingStep(item, staging: staging)], prompt: "").first)

        #expect(result.result == .failed)
        #expect(result.said == [])
        #expect(FileManager.default.fileExists(atPath: item.appendingPathComponent("planted").path))
        #expect(try FileManager.default.contentsOfDirectory(atPath: staging.path) == [])
    }

    @Test func aPathThatMustBeGoneButIsStillThereStopsTheStep() async throws {
        let folder = try TemporaryFolder()
        let bundle = try folder.file("Applications/Suite.app/Contents/Info.plist", bytes: 4)
            .deletingLastPathComponent().deletingLastPathComponent()
        let daemon = try folder.file("Library/LaunchDaemons/com.suite.daemon.plist", bytes: 4)
        let staging = try Self.stagingFolder(folder)

        let result = try #require(
            await Self.rollbackShell.run(
                [Self.stagingStep(daemon, staging: staging, requireGone: bundle)], prompt: ""
            ).first)

        #expect(result.result == .failed)
        #expect(result.said == [])
        #expect(FileManager.default.fileExists(atPath: daemon.path))
        #expect(try FileManager.default.contentsOfDirectory(atPath: staging.path) == [])
    }

    @Test func aFolderWithAnAccessControlListSendsTheTreeBack() async throws {
        let folder = try TemporaryFolder()
        let item = folder.url.appendingPathComponent("Library/Vendor")
        try folder.file("Library/Vendor/Shared/data", bytes: 4)
        let shared = item.appendingPathComponent("Shared")
        let chmod = Process()
        chmod.executableURL = URL(fileURLWithPath: "/bin/chmod")
        chmod.arguments = ["+a", "everyone allow add_file", shared.path]
        try chmod.run()
        chmod.waitUntilExit()
        #expect(chmod.terminationStatus == 0)
        let staging = try Self.stagingFolder(folder)

        let result = try #require(
            await Self.rollbackShell.run([Self.stagingStep(item, staging: staging)], prompt: "").first)

        #expect(result.result == .failed)
        #expect(result.said == [])
        #expect(FileManager.default.fileExists(atPath: shared.appendingPathComponent("data").path))
        #expect(try FileManager.default.contentsOfDirectory(atPath: staging.path) == [])
    }

    @Test func aLockedFileSendsTheTreeBackBeforeAnyOwnerChanges() async throws {
        let folder = try TemporaryFolder()
        let item = folder.url.appendingPathComponent("Library/Vendor")
        let locked = try folder.file("Library/Vendor/license.dat", bytes: 4)
        try folder.file("Library/Vendor/Helper/helper", bytes: 4)
        #expect(chflags(locked.path, UInt32(UF_IMMUTABLE)) == 0)
        defer { _ = chflags(item.appendingPathComponent("license.dat").path, 0) }
        let staging = try Self.stagingFolder(folder)

        let result = try #require(
            await Self.rollbackShell.run([Self.stagingStep(item, staging: staging)], prompt: "").first)

        var info = stat()
        #expect(result.result == .failed)
        #expect(result.said == [])
        #expect(lstat(item.appendingPathComponent("license.dat").path, &info) == 0)
        #expect(info.st_flags & UInt32(UF_IMMUTABLE) != 0)
        #expect(FileManager.default.fileExists(atPath: item.appendingPathComponent("Helper/helper").path))
        #expect(try FileManager.default.contentsOfDirectory(atPath: staging.path) == [])
    }
}
