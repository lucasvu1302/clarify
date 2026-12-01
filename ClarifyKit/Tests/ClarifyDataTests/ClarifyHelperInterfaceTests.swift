import ClarifyDomain
import ClarifyHelperInterface
import Foundation
import Security
import Testing
import os

@Suite("ClarifyHelperInterface")
struct ClarifyHelperInterfaceTests {
    @Test(
        "code signing requirements compile and pin identifier, team and Developer ID in Release",
        arguments: [false, true])
    func requirementsCompile(developerIDOnly: Bool) {
        let pairs = [
            (
                ClarifyHelperService.appRequirement(teamIdentifier: "ABCDE12345", developerIDOnly: developerIDOnly),
                "com.lucasvu-labs.clarify"
            ),
            (
                ClarifyHelperService.helperRequirement(teamIdentifier: "ABCDE12345", developerIDOnly: developerIDOnly),
                "com.lucasvu-labs.clarify.helper"
            ),
        ]
        for (requirement, identifier) in pairs {
            var compiled: SecRequirement?
            #expect(SecRequirementCreateWithString(requirement as CFString, [], &compiled) == errSecSuccess)
            #expect(requirement.contains("identifier \"\(identifier)\""))
            #expect(requirement.contains("certificate leaf[subject.OU] = \"ABCDE12345\""))
            #expect(requirement.contains("1.2.840.113635.100.6.1.13") == developerIDOnly)
            #expect(requirement.contains("1.2.840.113635.100.6.2.6") == developerIDOnly)
        }
    }

    @Test("connection policy fails closed without a team and drops unpinned callers when team is set")
    func connectionPolicyFailsClosed() async {
        let unsignedListener = PolicyListener(
            policy: HelperConnectionPolicy(teamIdentifier: nil, inspect: { _ in Self.trustedCaller }))
        #expect(await queryVersion(from: unsignedListener.connect()) == nil)
        #expect(unsignedListener.counts == (accepted: 0, refused: 1))

        let teamPinnedListener = PolicyListener(
            policy: HelperConnectionPolicy(teamIdentifier: "ABCDE12345", inspect: { _ in Self.trustedCaller }))
        #expect(await queryVersion(from: teamPinnedListener.connect()) == nil)
        #expect(teamPinnedListener.counts == (accepted: 1, refused: 0))
    }

    /// The facts of a caller the helper serves: an administrator's Clarify with the Hardened Runtime and nothing that
    /// lets other code in.
    static let trustedCaller = CallerFacts(
        user: 501, isAdministrator: true, hasHardenedRuntime: true, isDebuggable: false, weakensRuntime: false)

    @Test("SigningIdentity detects Developer ID OIDs dynamically so Apple Development Release builds pin by Team ID")
    func runtimeDeveloperIDDetectionMatchesStaticCode() throws {
        var lsCode: SecStaticCode?
        let status = SecStaticCodeCreateWithPath(URL(fileURLWithPath: "/bin/ls") as CFURL, [], &lsCode)
        #expect(status == errSecSuccess)
        let unwrappedLS = try #require(lsCode)
        // /bin/ls is Apple platform-signed, not Developer ID Application-signed, and neither is the test runner
        #expect(SigningIdentity.hasDeveloperIDCertificate(unwrappedLS) == false)
        #expect(!ClarifyHelperService.requiresDeveloperID)
    }

    @Test("StageMover moves folders and symlinks into staging without following symlinks on move or chown")
    func stageMoverPreservesTargetsAndAvoidsFollowingSymlinks() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("clarify-stage-mover-\(UUID().uuidString)")
        let sourceRoot = root.appendingPathComponent("Source")
        let stagingRoot = root.appendingPathComponent("Staging")
        let externalKeep = root.appendingPathComponent("ExternalKeep")
        try FileManager.default.createDirectory(at: sourceRoot, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: stagingRoot, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: externalKeep, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let externalSecret = externalKeep.appendingPathComponent("keep.txt")
        try Data("precious".utf8).write(to: externalSecret)

        // 1. Folder containing a regular file and a symlink pointing outside.
        let vendorFolder = sourceRoot.appendingPathComponent("Vendor")
        try FileManager.default.createDirectory(at: vendorFolder, withIntermediateDirectories: true)
        try Data("payload".utf8).write(to: vendorFolder.appendingPathComponent("cache.bin"))
        try FileManager.default.createSymbolicLink(
            at: vendorFolder.appendingPathComponent("escape-link"),
            withDestinationURL: externalKeep)

        let chownedPaths = OSAllocatedUnfairLock(initialState: [String]())
        let folderTarget = try #require(PrivilegedPathPolicy.resolvedTarget(of: vendorFolder))
        let stagedFolder = try StageMover.stage(
            folderTarget,
            in: stagingRoot,
            owner: StageMover.Owner(user: 501, group: 20)
        ) { path, _ in
            chownedPaths.withLock { $0.append(path) }
        }

        #expect(!FileManager.default.fileExists(atPath: vendorFolder.path))
        #expect(
            try Data(contentsOf: stagedFolder.appendingPathComponent("cache.bin")) == Data("payload".utf8))
        #expect(StageMover.isSymbolicLink(stagedFolder.appendingPathComponent("escape-link").path))
        #expect(try Data(contentsOf: externalSecret) == Data("precious".utf8))
        let recordedChowns = chownedPaths.withLock { $0 }
        #expect(!recordedChowns.isEmpty)
        #expect(!recordedChowns.contains { $0.hasPrefix(externalKeep.resolvingSymlinksInPath().path) })
        // Strict post-order chown: children first, staged folder next, staging container directory very last (F1).
        #expect(recordedChowns.last == stagedFolder.deletingLastPathComponent().path)
        let vendorIdx = try #require(recordedChowns.firstIndex(of: stagedFolder.path))
        let cacheIdx = try #require(
            recordedChowns.firstIndex(of: stagedFolder.appendingPathComponent("cache.bin").path))
        #expect(cacheIdx < vendorIdx)
        #expect(vendorIdx < recordedChowns.count - 1)

        // 1b. Internal hard links (both links inside staged tree) succeed; external hard links roll back before any chown (F1).
        let internalLinksDir = sourceRoot.appendingPathComponent("InternalHardLinks")
        try FileManager.default.createDirectory(at: internalLinksDir, withIntermediateDirectories: true)
        let linkOne = internalLinksDir.appendingPathComponent("one.bin")
        let linkTwo = internalLinksDir.appendingPathComponent("two.bin")
        try Data("shared-internal".utf8).write(to: linkOne)
        #expect(link(linkOne.path, linkTwo.path) == 0)
        let internalTarget = try #require(PrivilegedPathPolicy.resolvedTarget(of: internalLinksDir))
        let stagedInternal = try StageMover.stage(
            internalTarget,
            in: stagingRoot,
            owner: StageMover.Owner(user: 501, group: 20)
        ) { _, _ in }
        #expect(FileManager.default.fileExists(atPath: stagedInternal.appendingPathComponent("one.bin").path))
        #expect(FileManager.default.fileExists(atPath: stagedInternal.appendingPathComponent("two.bin").path))

        let evilSharedDir = sourceRoot.appendingPathComponent("EvilHardLink")
        try FileManager.default.createDirectory(at: evilSharedDir, withIntermediateDirectories: true)
        #expect(link(externalSecret.path, evilSharedDir.appendingPathComponent("planted-hosts").path) == 0)
        let evilChowns = OSAllocatedUnfairLock(initialState: [String]())
        let evilTarget = try #require(PrivilegedPathPolicy.resolvedTarget(of: evilSharedDir))
        #expect(throws: POSIXError.self) {
            _ = try StageMover.stage(
                evilTarget,
                in: stagingRoot,
                owner: StageMover.Owner(user: 501, group: 20)
            ) { path, _ in
                evilChowns.withLock { $0.append(path) }
            }
        }
        #expect(evilChowns.withLock { $0 }.isEmpty)
        #expect(FileManager.default.fileExists(atPath: evilSharedDir.appendingPathComponent("planted-hosts").path))

        // 2. Top-level CLI symlink moves as a link without touching destination.
        let cliLink = sourceRoot.appendingPathComponent("tool-cli")
        try FileManager.default.createSymbolicLink(at: cliLink, withDestinationURL: externalSecret)
        let linkFolder = try #require(PrivilegedPathPolicy.resolvedTarget(of: cliLink))
        let stagedLink = try StageMover.stage(
            linkFolder,
            in: stagingRoot,
            owner: StageMover.Owner(user: 501, group: 20)
        ) { _, _ in }

        #expect(!StageMover.isSymbolicLink(cliLink.path))
        #expect(StageMover.isSymbolicLink(stagedLink.path))
        #expect(try Data(contentsOf: externalSecret) == Data("precious".utf8))

        // 3. Parent path containing a symlink is refused with POSIXError (O_NOFOLLOW_ANY).
        let parentAlias = root.appendingPathComponent("ParentAlias")
        try FileManager.default.createSymbolicLink(at: parentAlias, withDestinationURL: externalKeep)
        let resolvedRoot = try #require(PrivilegedPathPolicy.resolvedTarget(of: parentAlias)?.folder)
        #expect(throws: POSIXError.self) {
            _ = try StageMover.stage(
                PrivilegedPathPolicy.Target(folder: resolvedRoot + "/ParentAlias", name: "keep.txt"),
                in: stagingRoot,
                owner: StageMover.Owner(user: 501, group: 20)
            ) { _, _ in }
        }
        #expect(FileManager.default.fileExists(atPath: externalSecret.path))
    }

    @Test("PrivilegedOperations stages symbol cache, boots out daemons, toggles labels and runs maintenance")
    func privilegedOperationsEndToEnd() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("clarify-priv-ops-\(UUID().uuidString)")
        let cacheDir = root.appendingPathComponent("coresymbolicationd")
        let stagingDir = root.appendingPathComponent("staging")
        try FileManager.default.createDirectory(at: cacheDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: stagingDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        try Data("sym1".utf8).write(to: cacheDir.appendingPathComponent("entry1.bin"))
        try Data("sym2".utf8).write(to: cacheDir.appendingPathComponent(".hidden"))

        let commands = OSAllocatedUnfairLock(initialState: [(String, [String])]())
        let scanReads = OSAllocatedUnfairLock(initialState: 0)

        let ops = PrivilegedOperations(
            caller: StageMover.Owner(user: getuid(), group: getgid()),
            stagingRoot: stagingDir,
            symbolCache: cacheDir,
            spotlightVolume: "/System/Volumes/Data",
            spotlightRereads: 2,
            spotlightPauseSeconds: 0.01,
            stageContents: { dir, name, stageRoot, owner in
                try StageMover.stageDirectoryContents(
                    of: dir, named: name, in: stageRoot, owner: owner, hooks: .observing { _, _ in })
            },
            runProcess: { executable, args in
                commands.withLock { $0.append((executable, args)) }
                if executable == "/usr/bin/mdutil" && args.first == "-s" {
                    let count = scanReads.withLock { state -> Int in
                        state += 1
                        return state
                    }
                    let stamp = count == 1 ? "2026-11-24 10:00:00 +0700" : "2026-11-25 21:30:00 +0700"
                    return (0, "Indexing enabled.\n\tScan base time: \(stamp) (10 seconds ago)")
                }
                return (0, "")
            }
        )

        let cacheResult = ops.stageSymbolCache()
        #expect(cacheResult.error == nil)
        let stagedCachePath = try #require(cacheResult.stagedPath)
        #expect(FileManager.default.fileExists(atPath: stagedCachePath + "/entry1.bin"))
        #expect(FileManager.default.fileExists(atPath: stagedCachePath + "/.hidden"))
        #expect(FileManager.default.fileExists(atPath: cacheDir.path))
        #expect((try FileManager.default.contentsOfDirectory(atPath: cacheDir.path)).isEmpty)

        #expect(ops.setDaemonEnabled(plistPath: "/Library/LaunchDaemons/com.apple.tccd.plist", enabled: false) != nil)
        #expect(ops.runMaintenanceTask(ClarifyHelperTaskKey.flushDNS) == nil)
        #expect(ops.runMaintenanceTask(ClarifyHelperTaskKey.rebuildSpotlight) == nil)
        #expect(ops.runMaintenanceTask("rm -rf /") != nil)

        let executed = commands.withLock { $0 }
        #expect(executed.contains { $0.0 == "/usr/bin/killall" && $0.1 == ["coresymbolicationd"] })
        #expect(executed.contains { $0.0 == "/usr/bin/dscacheutil" && $0.1 == ["-flushcache"] })
        #expect(executed.contains { $0.0 == "/usr/bin/killall" && $0.1 == ["-HUP", "mDNSResponder"] })
        #expect(executed.contains { $0.0 == "/usr/bin/mdutil" && $0.1 == ["-E", "/System/Volumes/Data"] })
    }

    private func queryVersion(from connection: NSXPCConnection) async -> String? {
        let boxed = TestXPCBox(connection)
        boxed.value.remoteObjectInterface = ClarifyHelperService.makeInterface()
        boxed.value.resume()
        let answered = OSAllocatedUnfairLock(initialState: false)
        return await withCheckedContinuation { continuation in
            let finish: @Sendable (String?) -> Void = { value in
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
            helper.helperVersion { version in finish(version) }
            DispatchQueue.global().asyncAfter(deadline: .now() + 1.5) { finish(nil) }
        }
    }
}

private final class TestXPCBox: @unchecked Sendable {
    let value: NSXPCConnection

    init(_ value: NSXPCConnection) {
        self.value = value
    }
}

private final class PolicyListener: NSObject, NSXPCListenerDelegate, @unchecked Sendable {
    private let listener = NSXPCListener.anonymous()
    private let policy: HelperConnectionPolicy
    private let state = OSAllocatedUnfairLock(initialState: (accepted: 0, refused: 0))

    init(policy: HelperConnectionPolicy) {
        self.policy = policy
        super.init()
        listener.delegate = self
        listener.resume()
    }

    deinit {
        listener.invalidate()
    }

    var counts: (accepted: Int, refused: Int) { state.withLock { $0 } }

    func connect() -> NSXPCConnection {
        NSXPCConnection(listenerEndpoint: listener.endpoint)
    }

    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
        let accepted = policy.accept(connection) { _, _ in StubHelperObject() }
        state.withLock { counts in
            if accepted { counts.accepted += 1 } else { counts.refused += 1 }
        }
        return accepted
    }
}

private final class StubHelperObject: NSObject, ClarifyHelperProtocol, @unchecked Sendable {
    func helperVersion(withReply reply: @escaping @Sendable (String) -> Void) { reply("1.0.0") }
    func stageItemForTrash(
        atPath path: String, allowSymlink: Bool, unloadingDaemon: Bool,
        withReply reply: @escaping @Sendable (String?, String?) -> Void
    ) {
        reply(nil, nil)
    }
    func stageSymbolCache(withReply reply: @escaping @Sendable (String?, String?) -> Void) { reply(nil, nil) }
    func setDaemonEnabled(plistPath: String, enabled: Bool, withReply reply: @escaping @Sendable (String?) -> Void) {
        reply(nil)
    }
    func runMaintenanceTask(_ taskKey: String, withReply reply: @escaping @Sendable (String?) -> Void) { reply(nil) }
}
