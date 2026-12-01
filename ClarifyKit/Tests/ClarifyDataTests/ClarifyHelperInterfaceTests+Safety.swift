import ClarifyDomain
import Darwin
import Foundation
import Testing
import os

@testable import ClarifyHelperInterface

/// The helper's safety rules, run as the user on temporary folders: the caller it serves, the stage's check and
/// hand-over, the operations' refusals, its idle exit and its log (spec 30-006, R1, R2, R6).
extension ClarifyHelperInterfaceTests {
    /// The owner a test stage hands nodes to: nobody real, so a hand-over and a restore can be told apart.
    static let someone = StageMover.Owner(user: 4_242, group: 4_242)

    // MARK: - Callers (R1)

    @Test func theHelperServesOnlyAnAdministratorsHardenedUndebuggableCaller() {
        let trusted = Self.trustedCaller
        var standard = trusted
        standard.isAdministrator = false
        var root = trusted
        root.user = 0
        var notHardened = trusted
        notHardened.hasHardenedRuntime = false
        var debuggable = trusted
        debuggable.isDebuggable = true
        var weakened = trusted
        weakened.weakensRuntime = true

        #expect(HelperConnectionPolicy.admits(trusted))
        #expect(
            [standard, root, notHardened, debuggable, weakened].map(HelperConnectionPolicy.admits)
                == [false, false, false, false, false])
    }

    @Test func aCallersFactsComeFromItsRunningSignature() {
        func facts(flags: UInt32 = 0, status: UInt32 = 1, entitlements: [String: Any] = [:]) -> CallerFacts {
            CallerInspector.facts(
                fromSigningInformation: [
                    kSecCodeInfoFlags as String: NSNumber(value: flags),
                    kSecCodeInfoStatus as String: NSNumber(value: status),
                    kSecCodeInfoEntitlementsDict as String: entitlements,
                ], user: 501, isAdministrator: true)
        }
        let hardened = facts(flags: 0x1_0000)
        let debugRelease = facts(flags: 0x1_0000, entitlements: ["com.apple.security.get-task-allow": true])
        let attached = facts(flags: 0x1_0000, status: 0x1000_0001)
        let libraries = facts(
            flags: 0x1_0000, entitlements: ["com.apple.security.cs.disable-library-validation": true])
        let dyld = facts(
            flags: 0x1_0000, entitlements: ["com.apple.security.cs.allow-dyld-environment-variables": true])

        #expect(HelperConnectionPolicy.admits(hardened))
        #expect(!facts().hasHardenedRuntime)
        #expect(debugRelease.isDebuggable && attached.isDebuggable && !hardened.isDebuggable)
        #expect(libraries.weakensRuntime && dyld.weakensRuntime && !hardened.weakensRuntime)
        #expect(!CallerInspector.isAdministrator(4_000_000))
    }

    @Test func aCallerThePolicyDoesNotAdmitIsRefusedAndAnAdmittedOneIsServed() async {
        var standard = Self.trustedCaller
        standard.isAdministrator = false
        let refusing = PolicyListenerForSafety(facts: standard)
        let serving = PolicyListenerForSafety(facts: Self.trustedCaller)

        let refused = await Self.version(from: refusing.connect())
        let served = await Self.version(from: serving.connect())

        #expect(refused == nil)
        #expect(served == "identity-1")
        #expect(refusing.inspected.withLock { $0 } >= 1)
    }

    @Test func theLiveInspectionReadsTheConnectedProcess() async throws {
        let seen = OSAllocatedUnfairLock<CallerFacts?>(initialState: nil)
        let listener = PolicyListenerForSafety(facts: nil) { connection in
            let facts = CallerInspector.facts(of: connection)
            seen.withLock { $0 = facts }
            return facts
        }
        _ = await Self.version(from: listener.connect())
        let facts = try #require(seen.withLock { $0 })
        #expect(facts.user == geteuid())
    }

    // MARK: - Stage (R2)

    /// R2.a and R2.e: a link to a file outside the tree, planted after the check where the hand-over meets it once a
    /// node changed owner, is never handed over, and the tree stays in staging.
    @Test func aHardLinkPlantedAfterTheCheckIsNeverHandedOver() throws {
        let folder = try TemporaryFolder()
        let outside = try folder.file("outside/secret", bytes: 8)
        let vendor = folder.url.appendingPathComponent("Source/Vendor")
        for name in ["a", "b"] {
            try FileManager.default.createDirectory(
                at: vendor.appendingPathComponent(name), withIntermediateDirectories: true)
        }
        let order = try FileManager.default.contentsOfDirectory(atPath: vendor.path)
        try folder.file("Source/Vendor/\(order[0])/one", bytes: 4)
        let staging = try Self.stagingFolder(in: folder)
        let target = try #require(PrivilegedPathPolicy.resolvedTarget(of: vendor))
        let log = OwnerChanges()
        let hooks = StageMover.Hooks(
            afterCheck: { staged in
                _ = link(outside.path, staged.appendingPathComponent("\(order[1])/planted").path)
            },
            changeOwner: log.record)

        var left: StageMover.LeftInStaging?
        do {
            _ = try StageMover.stage(target, in: staging, owner: Self.someone, hooks: hooks)
        } catch let error as StageMover.LeftInStaging {
            left = error
        }

        let stagedItem = try #require(left?.stagedURL)
        #expect(!log.inodes.contains(Self.inode(of: outside)))
        #expect(log.changes.contains { $0.path.hasSuffix("/\(order[0])/one") })
        #expect(FileManager.default.fileExists(atPath: stagedItem.appendingPathComponent("\(order[0])/one").path))
        #expect(!FileManager.default.fileExists(atPath: vendor.path))
    }

    @Test func aNameMovedWhileTheCheckWalksNeverHandsOverAFileOutsideTheTree() throws {
        let folder = try TemporaryFolder()
        let outside = try folder.file("outside/tool", bytes: 8)
        let shared = folder.url.appendingPathComponent("Source/Vendor/shared")
        for name in ["first", "second"] { try folder.file("Source/Vendor/shared/\(name)", bytes: 4) }
        #expect(chmod(shared.path, 0o777) == 0)
        let order = try FileManager.default.contentsOfDirectory(atPath: shared.path)
        #expect(unlink(shared.appendingPathComponent(order[0]).path) == 0)
        #expect(link(outside.path, shared.appendingPathComponent(order[0]).path) == 0)
        let staging = try Self.stagingFolder(in: folder)
        let target = try #require(
            PrivilegedPathPolicy.resolvedTarget(of: folder.url.appendingPathComponent("Source/Vendor")))
        let log = OwnerChanges()
        // Right after the check counts the outside file, its name moves over one the check has yet to read.
        let hooks = StageMover.Hooks(
            afterNodeCheck: { path in
                guard path.hasSuffix("/shared/" + order[0]) else { return }
                let folder = URL(fileURLWithPath: path).deletingLastPathComponent()
                _ = rename(path, folder.appendingPathComponent(order[1]).path)
            },
            changeOwner: log.record)

        #expect(throws: POSIXError.self) {
            _ = try StageMover.stage(target, in: staging, owner: Self.someone, hooks: hooks)
        }

        #expect(!log.inodes.contains(Self.inode(of: outside)))
        #expect(try FileManager.default.contentsOfDirectory(atPath: staging.path) == [])
    }

    @Test func aFileWithTwoNamesIsRefusedWhenAnotherAccountCouldChangeAFolderOfTheTree() throws {
        let folder = try TemporaryFolder()
        let staging = try Self.stagingFolder(in: folder)
        let log = OwnerChanges()
        var staged: [String] = []
        for name in ["Writable", "Listed", "Foreign", "Plain"] {
            let one = try folder.file("Source/\(name)/data/one", bytes: 4)
            let data = one.deletingLastPathComponent()
            #expect(link(one.path, data.appendingPathComponent("two").path) == 0)
            if name == "Writable" { #expect(chmod(data.path, 0o775) == 0) }
            if name == "Listed" { #expect(Self.run("/bin/chmod", ["+a", "everyone allow add_file", data.path]) == 0) }
            let target = try #require(PrivilegedPathPolicy.resolvedTarget(of: data.deletingLastPathComponent()))
            // "Foreign" stages as another account than the one owning its folders, as the helper stages a user's folder.
            let hooks = StageMover.Hooks(
                stagingAccount: name == "Foreign" ? geteuid() + 1 : geteuid(), changeOwner: log.record)
            if (try? StageMover.stage(target, in: staging, owner: Self.someone, hooks: hooks)) != nil {
                staged.append(name)
            }
        }

        #expect(staged == ["Plain"])
        #expect(!log.changes.contains { ["/Writable", "/Listed", "/Foreign"].contains(where: $0.path.contains) })
        #expect(FileManager.default.fileExists(atPath: folder.url.appendingPathComponent("Source/Writable").path))
        #expect(FileManager.default.fileExists(atPath: folder.url.appendingPathComponent("Source/Listed").path))
    }

    /// R2.b: an owner change that fails before any node changed owner puts the tree back as it was.
    @Test func aHandOverThatFailsBeforeAnyOwnerChangePutsTheTreeBackAsItWas() throws {
        let folder = try TemporaryFolder()
        let files = try ["x", "y", "z"].map { try folder.file("Source/Vendor/\($0)", bytes: 4) }
        let staging = try Self.stagingFolder(in: folder)
        let target = try #require(
            PrivilegedPathPolicy.resolvedTarget(of: folder.url.appendingPathComponent("Source/Vendor")))
        let log = OwnerChanges(failingHandOver: 1, to: Self.someone)

        #expect(throws: POSIXError.self) {
            _ = try StageMover.stage(
                target, in: staging, owner: Self.someone, hooks: StageMover.Hooks(changeOwner: log.record))
        }

        #expect(log.changes.count == 1)
        #expect(files.allSatisfy { FileManager.default.fileExists(atPath: $0.path) })
        #expect(try FileManager.default.contentsOfDirectory(atPath: staging.path) == [])
    }

    /// R2.e: once a node changed owner, a failed hand-over leaves the item in the staging folder only root may open,
    /// gives no owner back and puts nothing back in root's place.
    @Test func aHandOverThatFailsAfterAnOwnerChangeLeavesTheItemInStaging() throws {
        let folder = try TemporaryFolder()
        for name in ["x", "y", "z"] { try folder.file("Source/Vendor/\(name)", bytes: 4) }
        let place = folder.url.appendingPathComponent("Source/Vendor")
        let original = Self.owner(of: place)
        let staging = try Self.stagingFolder(in: folder)
        let target = try #require(PrivilegedPathPolicy.resolvedTarget(of: place))
        let log = OwnerChanges(failingHandOver: 3, to: Self.someone)

        var left: StageMover.LeftInStaging?
        do {
            _ = try StageMover.stage(
                target, in: staging, owner: Self.someone, hooks: StageMover.Hooks(changeOwner: log.record))
        } catch let error as StageMover.LeftInStaging {
            left = error
        }

        let stagedItem = try #require(left?.stagedURL)
        #expect(log.changes.filter { $0.owner == Self.someone }.count == 3)
        #expect(!log.changes.contains { $0.owner == original })
        #expect(!FileManager.default.fileExists(atPath: place.path))
        #expect(try FileManager.default.contentsOfDirectory(atPath: stagedItem.path).sorted() == ["x", "y", "z"])
    }

    @Test func aRollbackNeverReplacesWhatTookTheItemsPlace() throws {
        let folder = try TemporaryFolder()
        try folder.file("Source/Vendor/x", bytes: 4)
        let place = folder.url.appendingPathComponent("Source/Vendor")
        let staging = try Self.stagingFolder(in: folder)
        let target = try #require(PrivilegedPathPolicy.resolvedTarget(of: place))
        let hooks = StageMover.Hooks(
            afterCheck: { _ in try FileManager.default.createDirectory(at: place, withIntermediateDirectories: false) },
            changeOwner: { _, _, _ in throw POSIXError(.EPERM) })

        var left: StageMover.LeftInStaging?
        do {
            _ = try StageMover.stage(target, in: staging, owner: Self.someone, hooks: hooks)
        } catch let error as StageMover.LeftInStaging {
            left = error
        }

        let stagedItem = try #require(left?.stagedURL)
        #expect(FileManager.default.fileExists(atPath: stagedItem.appendingPathComponent("x").path))
        #expect(try FileManager.default.contentsOfDirectory(atPath: place.path) == [])
    }

    @Test func lockedNodesSpecialFilesAndAnotherNameThanTheStoredOneAreRefusedBeforeAnyHandOver() throws {
        let folder = try TemporaryFolder()
        let locked = try folder.file("Source/Locked/file", bytes: 4)
        #expect(chflags(locked.path, UInt32(UF_IMMUTABLE)) == 0)
        defer { _ = chflags(locked.path, 0) }
        try FileManager.default.createDirectory(
            at: folder.url.appendingPathComponent("Source/Piped"), withIntermediateDirectories: true)
        #expect(mkfifo(folder.url.appendingPathComponent("Source/Piped/pipe").path, 0o600) == 0)
        try folder.file("Source/lowercase", bytes: 4)
        try folder.file("Source/Diagnosticreports", bytes: 4)
        let staging = try Self.stagingFolder(in: folder)
        let source = try #require(
            PrivilegedPathPolicy.resolvedTarget(of: folder.url.appendingPathComponent("Source/x")))
        let log = OwnerChanges()

        for name in ["Locked", "Piped", "LOWERCASE", "Diagnoſticreports"] {
            let target = PrivilegedPathPolicy.Target(folder: source.folder, name: name)
            #expect(throws: POSIXError.self, "\(name)") {
                _ = try StageMover.stage(
                    target, in: staging, owner: Self.someone, hooks: StageMover.Hooks(changeOwner: log.record))
            }
        }

        #expect(log.changes.isEmpty)
        #expect(
            try FileManager.default.contentsOfDirectory(atPath: folder.url.appendingPathComponent("Source").path)
                .sorted()
                == ["Diagnosticreports", "Locked", "Piped", "lowercase"])
        #expect(try FileManager.default.contentsOfDirectory(atPath: staging.path) == [])
    }

    @Test func theStagedItemIsLeftMovableByItsNewOwner() throws {
        let folder = try TemporaryFolder()
        let file = try folder.file("Source/readonly.plist", bytes: 4)
        #expect(chmod(file.path, 0o444) == 0)
        let staging = try Self.stagingFolder(in: folder)
        let target = try #require(PrivilegedPathPolicy.resolvedTarget(of: file))
        let hooks = StageMover.Hooks(
            afterCheck: { staged in
                #expect(Self.run("/bin/chmod", ["+a", "everyone deny delete", staged.path]) == 0)
                #expect(Self.aclEntries(of: staged.path) == 1)
            },
            changeOwner: { _, _, _ in })

        let staged = try StageMover.stage(target, in: staging, owner: Self.someone, hooks: hooks)

        var info = stat()
        #expect(lstat(staged.path, &info) == 0)
        #expect(info.st_mode & S_IWUSR != 0)
        #expect(Self.aclEntries(of: staged.path) == 0)
    }

    @Test func aSymbolCacheEntryThatCannotBeHandedOverGoesBackWhileTheOthersStayStaged() throws {
        let folder = try TemporaryFolder()
        let cache = folder.url.appendingPathComponent("cache")
        for name in ["a", "b", "c"] { try folder.file("cache/\(name)", bytes: 4) }
        let staging = try Self.stagingFolder(in: folder)
        let refuseB = StageMover.Hooks(changeOwner: { _, path, _ in
            if path.hasSuffix("/b") { throw POSIXError(.EPERM) }
        })
        let refuseAll = StageMover.Hooks(changeOwner: { _, path, _ in
            if !path.hasSuffix(".1") { throw POSIXError(.EPERM) }
        })

        let partly = try StageMover.stageDirectoryContents(
            of: cache, named: "symbols 1", in: staging, owner: Self.someone, hooks: refuseB)
        let leftInCache = try FileManager.default.contentsOfDirectory(atPath: cache.path)
        let stagedFolder = try #require(partly.stagedURL)
        let none = try StageMover.stageDirectoryContents(
            of: cache, named: "symbols 2", in: staging, owner: Self.someone, hooks: refuseAll)

        #expect(partly.error != nil)
        #expect(leftInCache == ["b"])
        #expect(try FileManager.default.contentsOfDirectory(atPath: stagedFolder.path).sorted() == ["a", "c"])
        #expect(none == StageMover.DirectoryStageOutcome(stagedURL: nil, error: none.error))
        #expect(none.error != nil)
        #expect(try FileManager.default.contentsOfDirectory(atPath: cache.path) == ["b"])
        #expect(try FileManager.default.contentsOfDirectory(atPath: staging.path).count == 1)
    }

    /// R2.e for the symbol cache: an entry that fails after one of its nodes changed owner stays in the staged folder.
    @Test func aSymbolCacheEntryThatFailsPartWayStaysStaged() throws {
        let folder = try TemporaryFolder()
        let cache = folder.url.appendingPathComponent("cache")
        for name in ["one", "two"] { try folder.file("cache/d/\(name)", bytes: 4) }
        let staging = try Self.stagingFolder(in: folder)
        let log = OwnerChanges(failingHandOver: 2, to: Self.someone)

        let outcome = try StageMover.stageDirectoryContents(
            of: cache, named: "symbols", in: staging, owner: Self.someone,
            hooks: StageMover.Hooks(changeOwner: log.record))

        let stagedFolder = try #require(outcome.stagedURL)
        #expect(outcome.error != nil)
        #expect(try FileManager.default.contentsOfDirectory(atPath: cache.path) == [])
        #expect(try FileManager.default.contentsOfDirectory(atPath: stagedFolder.path) == ["d"])
    }

    // MARK: - Operations (R6, HX12)

    @Test func operationsRefuseRootCallersLinksRestrictedAppsAndProtectedBundles() throws {
        let staged = OSAllocatedUnfairLock(initialState: [String]())
        func operations(
            user: uid_t = 501, link: Bool = false, restricted: Bool = false, identifier: String? = nil
        ) -> PrivilegedOperations {
            PrivilegedOperations(
                caller: StageMover.Owner(user: user, group: 20),
                stage: { target, _, _ in
                    staged.withLock { $0.append(target.path) }
                    return URL(fileURLWithPath: "/private/var/tmp/clarify-stage.test/" + target.name)
                },
                runProcess: { _, _ in (0, "") },
                isSymbolicLink: { _ in link }, isRestrictedApp: { _ in restricted },
                bundleIdentifier: { _ in identifier })
        }
        let app = "/Applications/ClarifyTestNotInstalled.app"

        let fine = operations().stageItemForTrash(atPath: app, allowSymlink: false)
        let outcomes = [
            operations(user: 0).stageItemForTrash(atPath: app, allowSymlink: false),
            operations(link: true).stageItemForTrash(atPath: app, allowSymlink: false),
            operations(restricted: true).stageItemForTrash(atPath: app, allowSymlink: false),
            operations(identifier: "com.crowdstrike.falcon").stageItemForTrash(atPath: app, allowSymlink: false),
            operations(identifier: "com.apple.Safari").stageItemForTrash(atPath: app, allowSymlink: false),
        ]

        #expect(fine.error == nil)
        #expect(outcomes.allSatisfy { $0.stagedPath == nil && $0.error?.hasPrefix("Refused") == true })
        #expect(staged.withLock { $0 } == ["/Applications/ClarifyTestNotInstalled.app"])
    }

    @Test func aBundlesIdentifierIsReadWithoutFollowingLinks() throws {
        let folder = try TemporaryFolder()
        let info = try folder.file("Falcon.app/Contents/Info.plist", bytes: 0)
        try PropertyListSerialization.data(
            fromPropertyList: ["CFBundleIdentifier": "com.crowdstrike.falcon"], format: .xml, options: 0
        ).write(to: info)
        try FileManager.default.createDirectory(
            at: folder.url.appendingPathComponent("Linked.app"), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(
            at: folder.url.appendingPathComponent("Linked.app/Contents"),
            withDestinationURL: folder.url.appendingPathComponent("Falcon.app/Contents"))
        let resolved = try #require(PrivilegedPathPolicy.resolvedTarget(of: info))

        let root = URL(fileURLWithPath: resolved.folder).deletingLastPathComponent().deletingLastPathComponent().path
        #expect(
            PrivilegedOperations.bundleIdentifier(of: .init(folder: root, name: "Falcon.app"))
                == "com.crowdstrike.falcon")
        #expect(PrivilegedOperations.bundleIdentifier(of: .init(folder: root, name: "Linked.app")) == nil)
    }

    @Test func unloadingADaemonReadsItsOwnLabelAndLoadsItAgainWhenTheStageFails() throws {
        let folder = try TemporaryFolder()
        let daemons = try Self.daemonFolders(in: folder)
        let vendor = try Self.plist(label: "com.vendor.daemon", in: daemons.library, named: "vendor.plist")
        let sshd = try Self.plist(label: "com.openssh.sshd", in: daemons.library, named: "ssh.plist")
        let jamf = try Self.plist(label: "com.jamf.protect.daemon", in: daemons.library, named: "jamf.plist")
        let writable = try Self.plist(label: "com.vendor.open", in: daemons.library, named: "open.plist")
        #expect(chmod(writable.path, 0o666) == 0)
        let commands = OSAllocatedUnfairLock(initialState: [String]())
        func operations(stageFails: Bool) -> PrivilegedOperations {
            Self.daemonOperations(daemons, commands: commands, stageFails: stageFails)
        }

        let done = operations(stageFails: false).stageItemForTrash(
            atPath: vendor.path, allowSymlink: false, unloadingDaemon: true)
        let afterDone = commands.withLock { $0 }
        commands.withLock { $0 = [] }
        let failed = operations(stageFails: true).stageItemForTrash(
            atPath: vendor.path, allowSymlink: false, unloadingDaemon: true)
        let afterFailure = commands.withLock { $0 }
        commands.withLock { $0 = [] }
        let refused = [sshd, jamf, writable].map {
            operations(stageFails: false).stageItemForTrash(atPath: $0.path, allowSymlink: false, unloadingDaemon: true)
        }

        #expect(done.error == nil)
        #expect(afterDone == ["bootout system/com.vendor.daemon"])
        #expect(failed.stagedPath == nil)
        #expect(
            afterFailure == ["bootout system/com.vendor.daemon", "bootstrap system \(daemons.resolved)/vendor.plist"])
        #expect(refused.allSatisfy { $0.error?.hasPrefix("Refused") == true })
        #expect(commands.withLock { $0 } == [])
    }

    @Test func switchingADaemonGoesByItsPlistAndLoadsOrUnloadsItsJob() throws {
        let folder = try TemporaryFolder()
        let daemons = try Self.daemonFolders(in: folder)
        let vendor = try Self.plist(label: "com.vendor.daemon", in: daemons.library, named: "vendor.plist")
        let sshd = try Self.plist(label: "com.openssh.sshd", in: daemons.library, named: "ssh.plist")
        let link = daemons.library.appendingPathComponent("link.plist")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: vendor)
        let commands = OSAllocatedUnfairLock(initialState: [String]())
        let operations = Self.daemonOperations(daemons, commands: commands, stageFails: false)

        let enabled = operations.setDaemonEnabled(plistPath: vendor.path, enabled: true)
        let disabled = operations.setDaemonEnabled(plistPath: vendor.path, enabled: false)
        let ran = commands.withLock { $0 }
        let refused = [sshd, link].map { operations.setDaemonEnabled(plistPath: $0.path, enabled: false) }

        #expect(enabled == nil && disabled == nil)
        #expect(
            ran == [
                "enable system/com.vendor.daemon", "bootstrap system \(daemons.resolved)/vendor.plist",
                "disable system/com.vendor.daemon", "bootout system/com.vendor.daemon",
            ])
        #expect(refused.allSatisfy { $0?.hasPrefix("Refused") == true })
        #expect(commands.withLock { $0 } == ran)
    }

    @Test func theHelperServiceAnswersWithItsIdentityAndRunsItsCallersRequests() async throws {
        let staged = OSAllocatedUnfairLock(initialState: [String]())
        let listener = PolicyListenerForSafety(facts: Self.trustedCaller) { _ in
            Self.trustedCaller
        } operations: { caller in
            PrivilegedOperations(
                caller: caller,
                stage: { target, _, owner in
                    staged.withLock { $0.append("\(owner.user) \(target.name)") }
                    return URL(fileURLWithPath: "/private/var/tmp/clarify-stage.test/" + target.name)
                },
                runProcess: { _, _ in (0, "") }, bundleIdentifier: { _ in nil })
        }

        let identity = await Self.version(from: listener.connect())
        let reply = await Self.stage("/Applications/ClarifyTestNotInstalled.app", from: listener.connect())

        #expect(identity == "identity-1")
        #expect(reply.path == "/private/var/tmp/clarify-stage.test/ClarifyTestNotInstalled.app")
        #expect(staged.withLock { $0 } == ["501 ClarifyTestNotInstalled.app"])
    }

    @Test func theHelperExitsOnlyAfterAMinuteWithNothingToDo() {
        let scheduled = OSAllocatedUnfairLock(initialState: [(TimeInterval, @Sendable () -> Void)]())
        let exits = OSAllocatedUnfairLock(initialState: 0)
        let activity = HelperActivity(
            schedule: { delay, work in scheduled.withLock { $0.append((delay, work)) } },
            exit: { exits.withLock { $0 += 1 } })
        func runScheduled() {
            let works = scheduled.withLock { list -> [@Sendable () -> Void] in
                defer { list = [] }
                return list.map(\.1)
            }
            works.forEach { $0() }
        }

        activity.start()
        activity.begin()
        runScheduled()
        let whileBusy = exits.withLock { $0 }
        activity.end()
        activity.begin()
        runScheduled()
        let afterNewWork = exits.withLock { $0 }
        activity.end()
        let delays = scheduled.withLock { $0.map(\.0) }
        runScheduled()

        #expect(whileBusy == 0)
        #expect(afterNewWork == 0)
        #expect(delays == [60])
        #expect(exits.withLock { $0 } == 1)
    }

    @Test func aConnectionThatArrivesWhileTheHelperDecidesToExitWaitsUntilItHasExited() {
        let scheduled = OSAllocatedUnfairLock(initialState: [@Sendable () -> Void]())
        let holder = OSAllocatedUnfairLock<HelperActivity?>(initialState: nil)
        let begunWhileExiting = OSAllocatedUnfairLock(initialState: false)
        let arrived = DispatchGroup()
        let activity = HelperActivity(
            schedule: { _, work in scheduled.withLock { $0.append(work) } },
            exit: {
                arrived.enter()
                DispatchQueue.global().async {
                    holder.withLock { $0 }?.begin()
                    arrived.leave()
                }
                let begun = arrived.wait(timeout: .now() + 0.3) == .success
                begunWhileExiting.withLock { $0 = begun }
            })
        holder.withLock { $0 = activity }

        activity.start()
        scheduled.withLock { $0 }.forEach { $0() }
        _ = arrived.wait(timeout: .now() + 5)

        #expect(!begunWhileExiting.withLock { $0 })
    }

    @Test func theHelperLogsNothingInTheClear() throws {
        let tests = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        let kit = tests.deletingLastPathComponent().deletingLastPathComponent()
        let sources = [
            kit.appendingPathComponent("Sources/ClarifyHelperInterface/HelperService.swift"),
            kit.deletingLastPathComponent().appendingPathComponent("ClarifyHelper/main.swift"),
            kit.appendingPathComponent("Sources/ClarifyData/Maintenance/PrivilegedHelperClient.swift"),
        ]
        for source in sources {
            let text = try String(contentsOf: source, encoding: .utf8)
            #expect(!text.contains("privacy: .public"), "\(source.lastPathComponent)")
        }
    }

    // MARK: - Helpers

    private static func stagingFolder(in folder: TemporaryFolder) throws -> URL {
        let staging = folder.url.appendingPathComponent("Staging")
        try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
        return staging
    }

    private static func inode(of url: URL) -> ino_t {
        var info = stat()
        _ = lstat(url.path, &info)
        return info.st_ino
    }

    private static func owner(of url: URL) -> StageMover.Owner {
        var info = stat()
        _ = lstat(url.path, &info)
        return StageMover.Owner(user: info.st_uid, group: info.st_gid)
    }

    private static func run(_ executable: String, _ arguments: [String]) -> Int32 {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        guard (try? process.run()) != nil else { return -1 }
        process.waitUntilExit()
        return process.terminationStatus
    }

    private static func aclEntries(of path: String) -> Int {
        guard let acl = acl_get_link_np(path, ACL_TYPE_EXTENDED) else { return 0 }
        defer { acl_free(UnsafeMutableRawPointer(acl)) }
        var entry: acl_entry_t?
        var count = 0
        var which = ACL_FIRST_ENTRY.rawValue
        while acl_get_entry(acl, Int32(which), &entry) == 0 {
            count += 1
            which = ACL_NEXT_ENTRY.rawValue
        }
        return count
    }

    private struct DaemonFolders {
        let library: URL
        let system: URL
        let resolved: String
    }

    private static func daemonFolders(in folder: TemporaryFolder) throws -> DaemonFolders {
        let library = folder.url.appendingPathComponent("LaunchDaemons")
        let system = folder.url.appendingPathComponent("SystemLaunchDaemons")
        try FileManager.default.createDirectory(at: library, withIntermediateDirectories: true)
        _ = try plist(label: "com.openssh.sshd", in: system, named: "ssh.plist")
        let resolved = try #require(PrivilegedPathPolicy.resolvedTarget(of: library.appendingPathComponent("x")))
        return DaemonFolders(library: library, system: system, resolved: resolved.folder)
    }

    private static func plist(label: String, in folder: URL, named name: String) throws -> URL {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent(name)
        try PropertyListSerialization.data(fromPropertyList: ["Label": label], format: .xml, options: 0).write(to: url)
        #expect(chmod(url.path, 0o644) == 0)
        return url
    }

    private static func daemonOperations(
        _ daemons: DaemonFolders, commands: OSAllocatedUnfairLock<[String]>, stageFails: Bool
    ) -> PrivilegedOperations {
        PrivilegedOperations(
            caller: StageMover.Owner(user: 501, group: 20),
            stage: { target, _, _ in
                if stageFails { throw POSIXError(.EPERM) }
                return URL(fileURLWithPath: "/private/var/tmp/clarify-stage.test/" + target.name)
            },
            runProcess: { executable, arguments in
                commands.withLock { $0.append(arguments.joined(separator: " ")) }
                return (0, "")
            },
            allowsStaging: { target, _, _, _ in target.folder == daemons.resolved },
            allowsDaemonPlist: { $0.folder == daemons.resolved && $0.name.hasSuffix(".plist") },
            bundleIdentifier: { _ in nil },
            daemonOwner: geteuid(),
            systemJobFolders: [daemons.system])
    }

    private static func version(from connection: NSXPCConnection) async -> String? {
        await reply(from: connection) { helper, finish in helper.helperVersion { finish($0) } }
    }

    private static func stage(_ path: String, from connection: NSXPCConnection) async -> (path: String?, error: String?)
    {
        await reply(from: connection) { helper, finish in
            helper.stageItemForTrash(atPath: path, allowSymlink: false, unloadingDaemon: false) { staged, error in
                finish((staged, error))
            }
        } ?? (nil, "no reply")
    }

    private static func reply<Value: Sendable>(
        from connection: NSXPCConnection,
        _ send: @escaping @Sendable (ClarifyHelperProtocol, @escaping @Sendable (Value) -> Void) -> Void
    ) async -> Value? {
        let boxed = SafetyXPCBox(connection)
        boxed.value.remoteObjectInterface = ClarifyHelperService.makeInterface()
        boxed.value.resume()
        let answered = OSAllocatedUnfairLock(initialState: false)
        return await withCheckedContinuation { continuation in
            let finish: @Sendable (Value?) -> Void = { value in
                let first = answered.withLock { done in
                    defer { done = true }
                    return !done
                }
                guard first else { return }
                continuation.resume(returning: value)
                boxed.value.invalidate()
            }
            let proxy = boxed.value.remoteObjectProxyWithErrorHandler { _ in finish(nil) }
            guard let helper = proxy as? ClarifyHelperProtocol else {
                finish(nil)
                return
            }
            send(helper) { finish($0) }
            DispatchQueue.global().asyncAfter(deadline: .now() + 3) { finish(nil) }
        }
    }
}

/// Records each owner change a stage makes, with the inode it was made on; with `failingHandOver`, the hand-over to
/// `to` with that number throws.
private final class OwnerChanges: @unchecked Sendable {
    struct Change: Equatable {
        let path: String
        let owner: StageMover.Owner
        let inode: ino_t
    }

    private let lock = NSLock()
    private var recorded: [Change] = []
    private let failingHandOver: Int?
    private let failingOwner: StageMover.Owner?

    init(failingHandOver: Int? = nil, to owner: StageMover.Owner? = nil) {
        self.failingHandOver = failingHandOver
        self.failingOwner = owner
    }

    var changes: [Change] { lock.withLock { recorded } }
    var inodes: [ino_t] { changes.map(\.inode) }

    func record(_ descriptor: Int32, _ path: String, _ owner: StageMover.Owner) throws {
        var info = stat()
        _ = fstat(descriptor, &info)
        let handOvers = lock.withLock { () -> Int in
            recorded.append(Change(path: path, owner: owner, inode: info.st_ino))
            return recorded.filter { $0.owner == failingOwner }.count
        }
        if let failingHandOver, owner == failingOwner, handOvers == failingHandOver {
            throw POSIXError(.EPERM)
        }
    }
}

/// An anonymous listener whose connections a `HelperListenerDelegate` judges with the given caller facts, without
/// pinning the test runner's signature.
private final class PolicyListenerForSafety: NSObject, NSXPCListenerDelegate, @unchecked Sendable {
    private let listener = NSXPCListener.anonymous()
    private let delegate: HelperListenerDelegate
    let inspected: OSAllocatedUnfairLock<Int>

    init(
        facts: CallerFacts?,
        inspect: (@Sendable (NSXPCConnection) -> CallerFacts?)? = nil,
        operations: @escaping @Sendable (StageMover.Owner) -> PrivilegedOperations = { caller in
            PrivilegedOperations(caller: caller, runProcess: { _, _ in (0, "") })
        }
    ) {
        let counter = OSAllocatedUnfairLock(initialState: 0)
        inspected = counter
        let policy = HelperConnectionPolicy(unpinnedForTesting: { connection in
            counter.withLock { $0 += 1 }
            return inspect?(connection) ?? facts
        })
        delegate = HelperListenerDelegate(
            policy: policy, activity: nil, identity: { "identity-1" }, makeOperations: operations)
        super.init()
        listener.delegate = self
        listener.resume()
    }

    deinit {
        listener.invalidate()
    }

    func connect() -> NSXPCConnection {
        NSXPCConnection(listenerEndpoint: listener.endpoint)
    }

    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
        delegate.listener(listener, shouldAcceptNewConnection: connection)
    }
}

private final class SafetyXPCBox: @unchecked Sendable {
    let value: NSXPCConnection

    init(_ value: NSXPCConnection) {
        self.value = value
    }
}
