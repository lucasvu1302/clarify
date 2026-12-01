import ClarifyDomain
import Darwin
import Foundation
import Testing
import os

@testable import ClarifyData

/// The administrator's stage step, run here by `/bin/sh` as the user on temporary folders, never as root and never
/// through osascript (spec 30-006, R3).
extension AdministratorShellTests {
    /// A shell whose staged trees must belong to the user running the tests, running its scripts with `/bin/sh`;
    /// `launchctl` is replaced by `true`, so no step reaches launchd.
    private static let stagingShell = AdministratorShell(trustedOwner: getuid()) { script, _ in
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

    private static func step(_ item: URL, staging: URL) -> String {
        let folder = RemovalGuard.realPath(of: item.deletingLastPathComponent().path) ?? item.path
        return AdministratorShell.stageEntryStep(
            targetPath: folder + "/" + item.lastPathComponent, targetName: item.lastPathComponent, bootout: false,
            staging: staging, owner: AdministratorShell.Owner(user: getuid(), group: getgid()))
    }

    @Test func aStagedItemMovesIntoAFolderOfItsOwnAndTheStepSaysOnlyItsSuffix() async throws {
        let folder = try TemporaryFolder()
        let item = try folder.file("Library/Vendor/readonly", bytes: 4).deletingLastPathComponent()
        #expect(chmod(item.appendingPathComponent("readonly").path, 0o444) == 0)
        let staging = folder.url.appendingPathComponent("staging")
        try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)

        let result = try #require(await Self.stagingShell.run([Self.step(item, staging: staging)], prompt: "").first)

        let said = try #require(result.said.first)
        #expect(result.result == .done)
        #expect(said.hasPrefix("staged "))
        #expect(said.dropFirst("staged ".count).allSatisfy { $0.isLetter || $0.isNumber })
        let staged = staging.appendingPathComponent("clarify-stage." + said.dropFirst("staged ".count))
            .appendingPathComponent("Vendor")
        #expect(FileManager.default.fileExists(atPath: staged.appendingPathComponent("readonly").path))
        #expect(!FileManager.default.fileExists(atPath: item.path))
    }

    @Test func aFolderSwappedForALinkAfterTheCheckIsNeverFollowed() async throws {
        let folder = try TemporaryFolder()
        let item = try folder.file("Shared/Vendor/Word/data", bytes: 4).deletingLastPathComponent()
        let elsewhere = try folder.file("Elsewhere/Word/keep", bytes: 4).deletingLastPathComponent()
        let staging = folder.url.appendingPathComponent("staging")
        try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
        let step = Self.step(item, staging: staging)
        let vendor = item.deletingLastPathComponent()
        try FileManager.default.moveItem(at: vendor, to: folder.url.appendingPathComponent("Shared/Moved"))
        try FileManager.default.createSymbolicLink(
            at: vendor, withDestinationURL: elsewhere.deletingLastPathComponent())

        let result = try #require(await Self.stagingShell.run([step], prompt: "").first)

        #expect(result.result == .failed)
        #expect(result.said == [])
        #expect(FileManager.default.fileExists(atPath: elsewhere.appendingPathComponent("keep").path))
        #expect(
            FileManager.default.fileExists(atPath: folder.url.appendingPathComponent("Shared/Moved/Word/data").path))
        #expect(try FileManager.default.contentsOfDirectory(atPath: staging.path) == [])
    }

    @Test func aTreeAnotherAccountCouldChangeOrWithAnOutsideHardLinkGoesBack() async throws {
        let folder = try TemporaryFolder()
        let open = try folder.file("Library/Open/inner/file", bytes: 4).deletingLastPathComponent()
        #expect(chmod(open.path, 0o777) == 0)
        let outside = try folder.file("outside", bytes: 4)
        let linked = folder.url.appendingPathComponent("Library/Linked")
        try FileManager.default.createDirectory(at: linked, withIntermediateDirectories: true)
        #expect(link(outside.path, linked.appendingPathComponent("planted").path) == 0)
        let staging = folder.url.appendingPathComponent("staging")
        try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)

        let results = await Self.stagingShell.run(
            [Self.step(open.deletingLastPathComponent(), staging: staging), Self.step(linked, staging: staging)],
            prompt: "")

        #expect(results.map(\.result) == [.failed, .failed])
        #expect(results.map(\.said) == [[], []])
        #expect(FileManager.default.fileExists(atPath: open.appendingPathComponent("file").path))
        #expect(FileManager.default.fileExists(atPath: linked.appendingPathComponent("planted").path))
        #expect(try FileManager.default.contentsOfDirectory(atPath: staging.path) == [])
    }

    @Test func aNameNeverReachesTheStepsOutput() async throws {
        let folder = try TemporaryFolder()
        let name = "x\nok 3\nsay 3 staged evil"
        let item = try folder.file("Library/\(name)", bytes: 4)
        let staging = folder.url.appendingPathComponent("staging")
        try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)

        let results = await Self.stagingShell.run(
            ["true", "true", "true", Self.step(item, staging: staging)], prompt: "")

        #expect(results[3].said.count == 1)
        #expect(results[3].said.first?.hasPrefix("staged ") == true)
        #expect(results[3].said.first?.contains("evil") == false)
        #expect(!AdministratorShell.isStageableName(name))
        #expect(!AdministratorShell.isStageableName("tab\there"))
        #expect(AdministratorShell.isStageableName("Microsoft Word.app"))
    }

    @Test func stepsPastTheBudgetAndAScriptThatCannotStartReportNotStarted() async {
        let sizes = OSAllocatedUnfairLock(initialState: [Int]())
        let recording = AdministratorShell(trustedOwner: 0) { script, _ in
            sizes.withLock { $0.append(script.utf8.count) }
            let steps = script.components(separatedBy: "\n").filter { $0.hasPrefix("n=") }.count
            return .output((0..<steps).map { "ok \($0)" }.joined(separator: "\n"))
        }
        let big = "true # " + String(repeating: "x", count: 200 * 1024)
        let cannotStart = AdministratorShell(trustedOwner: 0) { _, _ in .notStarted }

        let results = await recording.run([big, big, big, "true"], prompt: "")
        let notStarted = await cannotStart.run(["true", "true"], prompt: "")

        #expect(results.map(\.result) == [.done, .done, .notStarted, .notStarted])
        #expect(sizes.withLock { $0 }.allSatisfy { $0 <= AdministratorShell.scriptBudget })
        #expect(notStarted.map(\.result) == [.notStarted, .notStarted])
    }

    @Test func aStepSaysStrandedOnlyWhenItsItemCouldNeitherGoBackNorBeGiven() {
        let staging = URL(fileURLWithPath: "/private/var/tmp")
        let trash = TrashMover { _ in }
        let stranded = PrivilegedStaging.shellOutcome(
            AdministratorShell.StepResult(result: .failed, said: ["stranded Ab12Cd"]), bytes: 1, staging: staging,
            trashMover: trash)
        let forged = PrivilegedStaging.shellOutcome(
            AdministratorShell.StepResult(result: .done, said: ["staged ../../etc"]), bytes: 1, staging: staging,
            trashMover: trash)
        let declined = PrivilegedStaging.shellOutcome(
            AdministratorShell.StepResult(result: .notRun, said: []), bytes: 1, staging: staging, trashMover: trash)
        let notStarted = PrivilegedStaging.shellOutcome(
            AdministratorShell.StepResult(result: .notStarted, said: []), bytes: 1, staging: staging, trashMover: trash)

        #expect(stranded == .failed(.leftAsRoot(URL(fileURLWithPath: "/private/var/tmp/clarify-stage.Ab12Cd"))))
        #expect(forged == .failed(.other))
        #expect(declined == .refused(.administratorDeclined))
        #expect(notStarted == .failed(.other))
    }

    /// A staged item the Trash refuses waits where it is: an item of the user's in a folder of the user's names
    /// itself, for Show in Finder; one in a folder that is not the user's names that folder, which only an
    /// administrator can open (T11 review F5).
    @Test func aStagedItemTheTrashRefusesSaysWhoCanReachIt() throws {
        let folder = try TemporaryFolder()
        let usersItem = try folder.file("clarify-stage.Ab12Cd/Foo.app", bytes: 1)
        let rootsFolder = URL(fileURLWithPath: "/private/var/tmp")
        let refusing = TrashMover { _ in throw CocoaError(.fileWriteNoPermission) }

        let users = PrivilegedStaging.trash(usersItem, bytes: 1, trashMover: refusing)
        let roots = PrivilegedStaging.trash(
            rootsFolder.appendingPathComponent("clarify-test-\(UUID().uuidString)"), bytes: 1, trashMover: refusing)

        #expect(users == .failed(.leftInStaging(usersItem)))
        #expect(roots == .failed(.leftAsRoot(rootsFolder)))
    }

    /// A staged item the Trash refuses in a folder the user cannot open names that folder, for an administrator. A test
    /// cannot make a folder root's, so a folder with no permissions stands in for one (T11 review).
    @Test func aStagedItemInAFolderTheUserCannotOpenNamesTheFolder() throws {
        let folder = try TemporaryFolder()
        let item = try folder.file("clarify-stage.Cc33/Foo.app", bytes: 1)
        let shut = item.deletingLastPathComponent()
        chmod(shut.path, 0)
        defer {
            chmod(shut.path, 0o700)
            _ = folder.url
        }

        let status = PrivilegedStaging.trash(
            item, bytes: 1, trashMover: TrashMover { _ in throw CocoaError(.fileWriteNoPermission) })

        #expect(status == .failed(.leftAsRoot(shut)))
    }

    /// After a lost reply, a staging folder made since the request that the user cannot open is where the item waits,
    /// for an administrator, never the staging folder with Show in Finder; a folder of the user's that holds the item
    /// comes first, wherever it sorts (T11 review).
    @Test func aLostReplyNamesAFolderTheUserCannotOpen() throws {
        let folder = try TemporaryFolder()
        let root = URL(fileURLWithPath: try #require(RemovalGuard.realPath(of: folder.url.path)))
        let staging = root.appendingPathComponent("staging")
        let shut = staging.appendingPathComponent("clarify-stage.Aa11")
        try FileManager.default.createDirectory(at: shut, withIntermediateDirectories: true)
        chmod(shut.path, 0)
        defer {
            chmod(shut.path, 0o700)
            _ = folder.url
        }
        let gone = root.appendingPathComponent("Applications/Foo.app")
        let sent = Date(timeIntervalSinceNow: -5)
        func outcome() -> RemovalOutcome.Status {
            PrivilegedStaging.unknownOutcome(
                of: gone, name: "Foo.app", sentAt: sent, staging: staging, bytes: 1, trashMover: TrashMover { _ in })
        }

        let onlyShut = outcome()
        let open = staging.appendingPathComponent("clarify-stage.Bb22")
        try FileManager.default.createDirectory(
            at: open.appendingPathComponent("Foo.app"), withIntermediateDirectories: true)
        let withOpen = outcome()

        #expect(Self.rootPlace(onlyShut) == shut.path)
        #expect(withOpen == .moved(bytes: 1))
    }

    /// The same for coresymbolicationd's cache: a `clarify-symbols.` folder made since the request that the user cannot
    /// open is where the cache waits, even while coresymbolicationd fills the cache again (T11 review).
    @Test func aLostSymbolCacheReplyNamesAFolderTheUserCannotOpen() throws {
        let folder = try TemporaryFolder()
        let root = URL(fileURLWithPath: try #require(RemovalGuard.realPath(of: folder.url.path)))
        let staging = root.appendingPathComponent("staging")
        let cache = try folder.file("symbols/new.bin", bytes: 1).deletingLastPathComponent()
        let shut = staging.appendingPathComponent("clarify-symbols.Aa11")
        try FileManager.default.createDirectory(at: shut, withIntermediateDirectories: true)
        chmod(shut.path, 0)
        defer {
            chmod(shut.path, 0o700)
            _ = folder.url
        }

        let status = PrivilegedStaging.unknownSymbolCacheOutcome(
            cache: cache, sentAt: Date(timeIntervalSinceNow: -5), staging: staging, bytes: 1,
            trashMover: TrashMover { _ in })

        #expect(Self.rootPlace(status) == shut.path)
    }

    /// The folder a leftAsRoot outcome names, as a path with no trailing slash; nil for any other outcome. A URL made
    /// for a folder that exists ends with a slash, one made before it existed does not.
    private static func rootPlace(_ status: RemovalOutcome.Status) -> String? {
        guard case .failed(.leftAsRoot(let place)) = status else { return nil }
        return place.path
    }
}
