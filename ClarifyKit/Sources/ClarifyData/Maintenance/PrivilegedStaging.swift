import ClarifyDomain
import Darwin
import Foundation

extension PrivilegedPathPolicy {
    /// The policy's target for `url`: its parent folder with every symbolic link resolved by `realpath`, as
    /// ClarifyHelper resolves it, and its unexpanded last component; nil when the parent folder does not exist.
    static func target(of url: URL) -> Target? {
        target(ofPath: url.path(percentEncoded: false)) { folder in
            guard let resolved = realpath(folder, nil) else { return nil }
            defer { free(resolved) }
            return String(cString: resolved)
        }
    }
}

/// What the removals of Applications and Performance do with an item only root may move, through `ClarifyHelper` or
/// one `AdministratorShell` step, once the item is staged: put it in the Trash as the user, or say where it waits
/// (spec 30-001 D13, spec 30-006 D5).
enum PrivilegedStaging {
    /// Stages `item` through `helperClient` and puts the staged item in the Trash. Nil when the helper is unavailable
    /// and nothing was sent, so the caller plans the administrator's step instead.
    static func stageThroughHelper(
        _ item: URL, name: String, allowSymlink: Bool, unloadingDaemon: Bool, bytes: Int64,
        helperClient: PrivilegedHelperClient, staging: URL, trashMover: TrashMover
    ) async -> RemovalOutcome.Status? {
        let sent = Date()
        do {
            let staged = try await helperClient.stageItemForTrash(
                at: item, allowSymlink: allowSymlink, unloadingDaemon: unloadingDaemon)
            guard isInStagingFolder(staged, staging: staging) else { return .failed(.other) }
            return trash(staged, bytes: bytes, trashMover: trashMover)
        } catch PrivilegedHelperError.unavailable {
            return nil
        } catch PrivilegedHelperError.leftInStaging(let place) {
            // The helper's hand-over failed part way: the item waits in a folder only root may open.
            return .failed(.leftAsRoot(place))
        } catch PrivilegedHelperError.outcomeUnknown {
            return unknownOutcome(
                of: item, name: name, sentAt: sent, staging: staging, bytes: bytes, trashMover: trashMover)
        } catch PrivilegedHelperError.failed(let reason) where reason.hasPrefix("Refused") {
            return .refused(.protectedLocation)
        } catch {
            return .failed(.noPermission)
        }
    }

    /// What one administrator's stage step did: the user's password not given, the step not started, the item
    /// staged and put in the Trash, or the item stranded in a staging folder only root may open.
    static func shellOutcome(
        _ outcome: AdministratorShell.StepResult?, bytes: Int64, staging: URL, trashMover: TrashMover
    ) -> RemovalOutcome.Status {
        guard let outcome else { return .failed(.other) }
        switch outcome.result {
        case .notRun:
            return .refused(.administratorDeclined)
        case .notStarted:
            return .failed(.other)
        case .failed:
            if let folder = stagingFolder(saying: "stranded", in: outcome.said, staging: staging) {
                return .failed(.leftAsRoot(folder))
            }
            return .failed(.noPermission)
        case .done:
            guard let folder = stagingFolder(saying: "staged", in: outcome.said, staging: staging) else {
                return .failed(.other)
            }
            guard let entries = try? FileManager.default.contentsOfDirectory(atPath: folder.path), entries.count == 1
            else { return .failed(.leftInStaging(folder)) }
            return trash(folder.appendingPathComponent(entries[0]), bytes: bytes, trashMover: trashMover)
        }
    }

    /// Puts the staged item in the Trash and removes its staging folder. When the Trash refuses it, it stays staged and
    /// the outcome says where: its folder when the user cannot open that folder, which only an administrator can; the
    /// item itself when it is not the user's, the same way; otherwise the item, the user's, for Show in Finder (spec
    /// 30-001 D13, T11 review F5).
    static func trash(_ staged: URL, bytes: Int64, trashMover: TrashMover) -> RemovalOutcome.Status {
        do {
            try trashMover.move(staged)
            rmdir(staged.deletingLastPathComponent().path)
            return .moved(bytes: bytes)
        } catch {
            let folder = staged.deletingLastPathComponent()
            if onlyRootOpens(folder) {
                return .failed(.leftAsRoot(folder))
            }
            if let owner = owner(of: staged), owner != getuid() {
                return .failed(.leftAsRoot(staged))
            }
            return .failed(.leftInStaging(staged))
        }
    }

    /// The owner of the node at `url`, not followed when it is a link; nil when it cannot be read.
    private static func owner(of url: URL) -> uid_t? {
        var info = stat()
        return lstat(url.path, &info) == 0 ? info.st_uid : nil
    }

    /// Whether the folder at `url` exists and is not one this user may open: another account owns it, or this user
    /// cannot search it.
    private static func onlyRootOpens(_ url: URL) -> Bool {
        guard let owner = owner(of: url) else { return false }
        return owner != getuid() || access(url.path, R_OK | X_OK) != 0
    }

    /// What became of an item the helper was asked to stage without a reply: still in its place, nothing moved; or
    /// found in a staging folder made since the request, the user's, put in the Trash; or else, when a folder made
    /// since then is one only root may open, or holds the item still root's, waiting there for an administrator; or
    /// else waiting somewhere in the staging folder (T11 review).
    static func unknownOutcome(
        of item: URL, name: String, sentAt sent: Date, staging: URL, bytes: Int64, trashMover: TrashMover
    ) -> RemovalOutcome.Status {
        if TrashMover.isPresent(item) || TrashMover.isSymbolicLink(item) {
            return .failed(.other)
        }
        let base = URL(fileURLWithPath: RemovalGuard.realPath(of: staging.path) ?? staging.standardized.path)
        let folders = (try? FileManager.default.contentsOfDirectory(atPath: base.path)) ?? []
        var rootOnly: URL?
        for folder in folders.sorted() where folder.hasPrefix("clarify-stage.") {
            let container = base.appendingPathComponent(folder)
            var containerInfo = stat()
            guard lstat(container.path, &containerInfo) == 0,
                Double(containerInfo.st_birthtimespec.tv_sec) >= sent.timeIntervalSince1970.rounded(.down) - 1
            else { continue }
            let staged = container.appendingPathComponent(name)
            var itemInfo = stat()
            if lstat(staged.path, &itemInfo) == 0 {
                guard itemInfo.st_uid == getuid() else {
                    rootOnly = rootOnly ?? staged
                    continue
                }
                return trash(staged, bytes: bytes, trashMover: trashMover)
            }
            if onlyRootOpens(container) {
                rootOnly = rootOnly ?? container
            }
        }
        if let rootOnly {
            return .failed(.leftAsRoot(rootOnly))
        }
        return .failed(.leftInStaging(base))
    }

    /// What became of coresymbolicationd's cache when the helper's reply was lost. A `clarify-symbols.` staging folder
    /// made since the request comes first, as coresymbolicationd may have written to the cache again by then: the one
    /// folder of the user's in it goes to the Trash, or the outcome says where it waits; a folder only root may open
    /// counts only when there is none of the user's, as it may be another run's, and then the cache waits there for an
    /// administrator. With no such folder, nothing moved while the cache still holds entries; otherwise the outcome
    /// says the cache waits somewhere in the staging folder (spec 30-001 D13, T11 review F4).
    static func unknownSymbolCacheOutcome(
        cache: URL, sentAt sent: Date, staging: URL, bytes: Int64, trashMover: TrashMover
    ) -> RemovalOutcome.Status {
        let base = URL(fileURLWithPath: RemovalGuard.realPath(of: staging.path) ?? staging.standardized.path)
        let folders = (try? FileManager.default.contentsOfDirectory(atPath: base.path)) ?? []
        // A folder of the user's comes before one only root may open, which may be another run's.
        var rootOnly: URL?
        for folder in folders.sorted() where folder.hasPrefix("clarify-symbols.") {
            let container = base.appendingPathComponent(folder)
            var containerInfo = stat()
            guard lstat(container.path, &containerInfo) == 0,
                Double(containerInfo.st_birthtimespec.tv_sec) >= sent.timeIntervalSince1970.rounded(.down) - 1
            else { continue }
            guard !onlyRootOpens(container) else {
                rootOnly = rootOnly ?? container
                continue
            }
            guard let inner = try? FileManager.default.contentsOfDirectory(atPath: container.path), inner.count == 1
            else { return .failed(.leftInStaging(container)) }
            let staged = container.appendingPathComponent(inner[0])
            var stagedInfo = stat()
            guard lstat(staged.path, &stagedInfo) == 0 else { return .failed(.leftInStaging(container)) }
            guard stagedInfo.st_uid == getuid() else {
                rootOnly = rootOnly ?? staged
                continue
            }
            return trash(staged, bytes: bytes, trashMover: trashMover)
        }
        if let rootOnly {
            return .failed(.leftAsRoot(rootOnly))
        }
        if let entries = try? FileManager.default.contentsOfDirectory(atPath: cache.path), !entries.isEmpty {
            return .failed(.other)
        }
        return .failed(.leftInStaging(base))
    }

    /// Whether `staged` sits directly in a `clarify-stage.` folder of `staging`.
    static func isInStagingFolder(_ staged: URL, staging: URL) -> Bool {
        let base = RemovalGuard.realPath(of: staging.path) ?? staging.standardized.path
        let parent = staged.deletingLastPathComponent()
        let resolvedParent = RemovalGuard.realPath(of: parent.path) ?? parent.standardized.path
        return resolvedParent.hasPrefix(base + "/clarify-stage.")
            && !resolvedParent.dropFirst(base.count + 1).contains("/")
    }

    /// The staging folder a step's last `say <word> <suffix>` line names; nil when it said none, or something that
    /// is not a `mktemp` suffix.
    private static func stagingFolder(saying word: String, in said: [String], staging: URL) -> URL? {
        guard let line = said.last(where: { $0.hasPrefix(word + " ") }) else { return nil }
        let suffix = line.dropFirst(word.count + 1)
        guard !suffix.isEmpty, suffix.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }) else { return nil }
        let base = RemovalGuard.realPath(of: staging.path) ?? staging.standardized.path
        return URL(fileURLWithPath: base).appendingPathComponent("clarify-stage." + suffix)
    }
}
