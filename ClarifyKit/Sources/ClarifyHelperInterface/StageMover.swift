import ClarifyDomain
import Darwin
import Foundation

/// Moves root-owned items into a fresh `0700` folder in `/private/var/tmp` and gives them to the caller, never through
/// a symbolic link and never to an inode it did not check (ADR-CLARIFY-2026-11-30-001, spec 30-006 D3).
///
/// - The check walks the moved tree through directory descriptors and records each node's device, inode, link count,
///   owner and mode. It refuses `SF_RESTRICTED`, immutable and append-only nodes, sockets, FIFOs and devices, a hard
///   link to a file outside the tree, and a requested name that is not the name the volume stores. When an account
///   other than the one staging could change a folder of the tree (its owner, a group or other write bit, or an access
///   control list), it refuses every file with more than one name: that account could move a name while the check
///   walks, so the names it counts prove nothing.
/// - The hand-over opens every node again, refuses one the check did not record or whose link count changed since, and
///   gives the open descriptor to the caller, children before their folder and the staging folder last.
/// - When the hand-over fails before any node changed owner, the tree returns to its folder without replacing anything
///   there. Once a node has changed owner, its new owner could have changed it, so the tree stays in the staging folder
///   only root may open, as it does when it cannot return, and the thrown `LeftInStaging` names it.
public enum StageMover {
    public struct Owner: Equatable, Sendable {
        public let user: uid_t
        public let group: gid_t

        public init(user: uid_t, group: gid_t) {
            self.user = user
            self.group = group
        }
    }

    public struct DirectoryStageOutcome: Sendable, Equatable {
        public let stagedURL: URL?
        public let error: String?

        public init(stagedURL: URL?, error: String?) {
            self.stagedURL = stagedURL
            self.error = error
        }
    }

    /// The item could neither be given to the caller nor put back: it waits at `stagedURL`.
    public struct LeftInStaging: Error, Equatable, Sendable {
        public let stagedURL: URL
        public let reason: String

        public init(stagedURL: URL, reason: String) {
            self.stagedURL = stagedURL
            self.reason = reason
        }
    }

    /// What a stage does at its two seams, which the tests replace: they run as the user, who cannot give files to
    /// another user, and they change the tree between the check and the hand-over.
    public struct Hooks: Sendable {
        /// The account the stage runs as: a folder another account owns could be changed while the check walks. Root in
        /// the helper, the user in the tests.
        public var stagingAccount: uid_t
        /// Runs as the check records each node, with the node's path.
        public var afterNodeCheck: @Sendable (_ path: String) throws -> Void
        /// Runs after the check, before any owner changes, with the staged item.
        public var afterCheck: @Sendable (_ stagedItem: URL) throws -> Void
        /// Gives the node open at `descriptor` (at `path`, for the record) to `owner`.
        public var changeOwner: @Sendable (_ descriptor: Int32, _ path: String, _ owner: Owner) throws -> Void

        public init(
            stagingAccount: uid_t = geteuid(),
            afterNodeCheck: @escaping @Sendable (_ path: String) throws -> Void = { _ in },
            afterCheck: @escaping @Sendable (_ stagedItem: URL) throws -> Void = { _ in },
            changeOwner: @escaping @Sendable (_ descriptor: Int32, _ path: String, _ owner: Owner) throws -> Void =
                StageMover.changeOwner
        ) {
            self.stagingAccount = stagingAccount
            self.afterNodeCheck = afterNodeCheck
            self.afterCheck = afterCheck
            self.changeOwner = changeOwner
        }

        /// The live stage: `fchown` on each open descriptor.
        public static let live = Hooks()

        /// Hooks that report each owner change to `observer` instead of making it.
        public static func observing(_ observer: @escaping @Sendable (String, Owner) throws -> Void) -> Hooks {
            Hooks(changeOwner: { _, path, owner in try observer(path, owner) })
        }
    }

    private struct InodeKey: Hashable {
        let dev: dev_t
        let ino: ino_t
    }

    private struct NodeRecord {
        let kind: mode_t
        let links: nlink_t
    }

    /// The nodes the check found, how many names it saw for each, and whether another account could change a folder.
    private struct Survey {
        var nodes: [InodeKey: NodeRecord] = [:]
        var names: [InodeKey: Int] = [:]
        var hasChangeableFolder = false
    }

    /// The flags that keep a node where it is: restricted by the system, immutable or append-only.
    private static let refusedFlags =
        UInt32(SF_RESTRICTED) | UInt32(UF_IMMUTABLE) | UInt32(UF_APPEND)
        | UInt32(SF_IMMUTABLE) | UInt32(SF_APPEND)

    /// How every node is opened for the hand-over: never following a link, never waiting on a FIFO.
    private static let nodeOpenFlags = O_RDONLY | O_SYMLINK | O_NONBLOCK | O_CLOEXEC

    @Sendable
    public static func changeOwner(_ descriptor: Int32, _ path: String, _ owner: Owner) throws {
        guard fchown(descriptor, owner.user, owner.group) == 0 else { throw POSIXError.current }
    }

    /// Stages `target` in a new `clarify-stage.` folder inside `stagingRoot` and gives it to `owner`.
    @Sendable
    public static func stage(
        _ target: PrivilegedPathPolicy.Target,
        in stagingRoot: URL,
        owner: Owner,
        hooks: Hooks = .live
    ) throws -> URL {
        guard isPlainName(target.name) else { throw POSIXError(.EINVAL) }
        let sourceFD = open(target.folder, O_RDONLY | O_DIRECTORY | O_NOFOLLOW_ANY | O_CLOEXEC)
        guard sourceFD >= 0 else { throw POSIXError.current }
        defer { close(sourceFD) }

        guard let stored = storedName(in: sourceFD, of: target.name) else { throw POSIXError.current }
        guard stored == target.name else { throw POSIXError(.EPERM) }
        var info = stat()
        guard fstatat(sourceFD, target.name, &info, AT_SYMLINK_NOFOLLOW) == 0 else { throw POSIXError.current }
        guard info.st_flags & refusedFlags == 0 else { throw POSIXError(.EPERM) }

        let container = try makeUniqueStagingDirectory(prefix: "clarify-stage.", in: stagingRoot)
        let stageFD = open(container.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW_ANY | O_CLOEXEC)
        guard stageFD >= 0 else {
            let error = POSIXError.current
            rmdir(container.path)
            throw error
        }
        defer { close(stageFD) }
        guard renameatx_np(sourceFD, target.name, stageFD, target.name, UInt32(RENAME_EXCL)) == 0 else {
            let error = POSIXError.current
            rmdir(container.path)
            throw error
        }
        let staged = container.appendingPathComponent(target.name)

        /// Puts the tree back after `error` while no node has changed owner; once one has, its new owner could have
        /// changed it, so the tree stays in the staging folder only root may open. The error to throw.
        func giveBack(after error: any Error, handedOver: Bool) -> any Error {
            if !handedOver, renameatx_np(stageFD, target.name, sourceFD, target.name, UInt32(RENAME_EXCL)) == 0 {
                rmdir(container.path)
                return error
            }
            return LeftInStaging(stagedURL: staged, reason: error.localizedDescription)
        }

        let survey: Survey
        do {
            survey = try Self.survey(parentFD: stageFD, name: target.name, path: staged.path, hooks: hooks)
            try hooks.afterCheck(staged)
        } catch {
            throw giveBack(after: error, handedOver: false)
        }

        var handedOver = false
        do {
            try handOver(
                parentFD: stageFD, name: target.name, path: staged.path, survey: survey, owner: owner, hooks: hooks,
                handedOver: &handedOver)
            try hooks.changeOwner(stageFD, container.path, owner)
        } catch {
            throw giveBack(after: error, handedOver: handedOver)
        }

        makeMovable(parentFD: stageFD, name: target.name)
        return staged
    }

    /// `stage(_:in:owner:hooks:)` reporting each owner change to `chownObserver`, when given, instead of making it.
    @Sendable
    public static func stage(
        _ target: PrivilegedPathPolicy.Target,
        in stagingRoot: URL,
        owner: Owner,
        chownObserver: (@Sendable (String, Owner) throws -> Void)?
    ) throws -> URL {
        try stage(target, in: stagingRoot, owner: owner, hooks: chownObserver.map(Hooks.observing) ?? .live)
    }

    /// Moves every entry of `directory` into a folder named `stagedName`, inside a new `clarify-symbols.` folder in
    /// `stagingRoot`, checking and handing over each entry as `stage` does. An entry that fails before any of its nodes
    /// changed owner goes back; one that fails later, or cannot go back, stays in the staged folder, which is handed
    /// over whenever anything stays in it, so what moved reaches the Trash. The outcome names the first error.
    @Sendable
    public static func stageDirectoryContents(
        of directory: URL,
        named stagedName: String,
        in stagingRoot: URL,
        owner: Owner,
        hooks: Hooks = .live
    ) throws -> DirectoryStageOutcome {
        guard isPlainName(stagedName), let resolved = PrivilegedPathPolicy.resolvedTarget(of: directory) else {
            throw POSIXError(.ENOENT)
        }
        let sourceFD = open(resolved.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW_ANY | O_CLOEXEC)
        guard sourceFD >= 0 else { throw POSIXError.current }
        defer { close(sourceFD) }

        let container = try makeUniqueStagingDirectory(prefix: "clarify-symbols.", in: stagingRoot)
        let stagedFolder = container.appendingPathComponent(stagedName)
        guard mkdir(stagedFolder.path, S_IRWXU) == 0 else {
            let error = POSIXError.current
            rmdir(container.path)
            throw error
        }
        let stageFD = open(container.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW_ANY | O_CLOEXEC)
        let folderFD = stageFD >= 0 ? openat(stageFD, stagedName, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC) : -1
        defer {
            if folderFD >= 0 { close(folderFD) }
            if stageFD >= 0 { close(stageFD) }
        }
        guard stageFD >= 0, folderFD >= 0 else {
            let error = POSIXError.current
            rmdir(stagedFolder.path)
            rmdir(container.path)
            throw error
        }

        var firstError: String?
        var handedOver = 0
        var stranded = 0
        for name in try entryNames(of: sourceFD) {
            guard renameatx_np(sourceFD, name, folderFD, name, UInt32(RENAME_EXCL)) == 0 else {
                firstError = firstError ?? POSIXError.current.localizedDescription
                continue
            }
            let path = stagedFolder.path + "/" + name
            var entryChanged = false
            do {
                let survey = try Self.survey(parentFD: folderFD, name: name, path: path, hooks: hooks)
                try hooks.afterCheck(URL(fileURLWithPath: path))
                try handOver(
                    parentFD: folderFD, name: name, path: path, survey: survey, owner: owner, hooks: hooks,
                    handedOver: &entryChanged)
                handedOver += 1
            } catch {
                firstError = firstError ?? error.localizedDescription
                if entryChanged || renameatx_np(folderFD, name, sourceFD, name, UInt32(RENAME_EXCL)) != 0 {
                    stranded += 1
                }
            }
        }

        guard handedOver > 0 || stranded > 0 else {
            rmdir(stagedFolder.path)
            rmdir(container.path)
            return DirectoryStageOutcome(stagedURL: nil, error: firstError)
        }
        do {
            try hooks.changeOwner(folderFD, stagedFolder.path, owner)
            try hooks.changeOwner(stageFD, container.path, owner)
        } catch {
            firstError = firstError ?? error.localizedDescription
        }
        return DirectoryStageOutcome(stagedURL: stagedFolder, error: firstError)
    }

    /// `stageDirectoryContents(of:named:in:owner:hooks:)` reporting each owner change to `chownObserver` instead of
    /// making it.
    @Sendable
    public static func stageDirectoryContents(
        of directory: URL,
        named stagedName: String,
        in stagingRoot: URL,
        owner: Owner,
        chownObserver: @escaping @Sendable (String, Owner) throws -> Void
    ) throws -> DirectoryStageOutcome {
        try stageDirectoryContents(
            of: directory, named: stagedName, in: stagingRoot, owner: owner, hooks: .observing(chownObserver))
    }

    @Sendable
    public static func isSymbolicLink(_ path: String) -> Bool {
        var info = stat()
        return lstat(path, &info) == 0 && (info.st_mode & S_IFMT) == S_IFLNK
    }

    @Sendable
    public static func isSystemRestricted(_ path: String) -> Bool {
        var info = stat()
        guard lstat(path, &info) == 0 else { return false }
        return (info.st_flags & UInt32(SF_RESTRICTED)) != 0
    }

    /// The name the volume stores for the entry `name` finds in the folder open at `folderFD`, which differs from
    /// `name` when the volume matched it by folding case (`ſ` for `s`); nil when there is no such entry.
    static func storedName(in folderFD: Int32, of name: String) -> String? {
        var request = attrlist()
        request.bitmapcount = u_short(ATTR_BIT_MAP_COUNT)
        request.commonattr = attrgroup_t(ATTR_CMN_NAME)
        var buffer = [UInt8](repeating: 0, count: 4 + MemoryLayout<attrreference_t>.size + Int(NAME_MAX) * 4 + 1)
        let status = buffer.withUnsafeMutableBytes { raw in
            getattrlistat(folderFD, name, &request, raw.baseAddress, raw.count, UInt(FSOPT_NOFOLLOW))
        }
        guard status == 0 else { return nil }
        return buffer.withUnsafeBytes { raw -> String? in
            let reference = raw.loadUnaligned(fromByteOffset: 4, as: attrreference_t.self)
            let start = 4 + Int(reference.attr_dataoffset)
            let length = Int(reference.attr_length)
            guard length > 1, start + length <= raw.count else { return nil }
            return String(decoding: raw[start..<(start + length - 1)], as: UTF8.self)
        }
    }

    private static func isPlainName(_ name: String) -> Bool {
        !name.isEmpty && name != "." && name != ".." && !name.contains("/") && !name.contains("\u{0}")
    }

    private static func makeUniqueStagingDirectory(prefix: String, in root: URL) throws -> URL {
        guard let resolvedCStr = realpath(root.path(percentEncoded: false), nil) else {
            throw POSIXError.current
        }
        let resolvedRoot = String(cString: resolvedCStr)
        free(resolvedCStr)
        let templateString = resolvedRoot + "/" + prefix + "XXXXXX"
        var cTemplate = Array(templateString.utf8CString)
        let created = cTemplate.withUnsafeMutableBufferPointer { buffer -> String? in
            guard let base = buffer.baseAddress, mkdtemp(base) != nil else { return nil }
            return String(cString: base)
        }
        guard let created else { throw POSIXError.current }
        return URL(fileURLWithPath: created)
    }

    /// Walks `name` in the folder open at `parentFD` without following links and records every node, refusing what
    /// may not be staged; a file with more names than the tree holds has a hard link outside it.
    private static func survey(parentFD: Int32, name: String, path: String, hooks: Hooks) throws -> Survey {
        var survey = Survey()
        func walk(_ folderFD: Int32, _ name: String, _ path: String) throws {
            var info = stat()
            guard fstatat(folderFD, name, &info, AT_SYMLINK_NOFOLLOW) == 0 else { throw POSIXError.current }
            guard info.st_flags & refusedFlags == 0 else { throw POSIXError(.EPERM) }
            let kind = info.st_mode & S_IFMT
            guard kind == S_IFDIR || kind == S_IFREG || kind == S_IFLNK else { throw POSIXError(.EPERM) }
            let key = InodeKey(dev: info.st_dev, ino: info.st_ino)
            survey.names[key, default: 0] += 1
            if survey.nodes[key] == nil {
                survey.nodes[key] = NodeRecord(kind: kind, links: info.st_nlink)
            }
            try hooks.afterNodeCheck(path)
            guard kind == S_IFDIR else { return }
            let childFD = openat(folderFD, name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
            guard childFD >= 0 else { throw POSIXError.current }
            defer { close(childFD) }
            if anotherAccountCanChange(folder: childFD, info, stagingAccount: hooks.stagingAccount) {
                survey.hasChangeableFolder = true
            }
            for child in try entryNames(of: childFD) {
                try walk(childFD, child, path + "/" + child)
            }
        }
        try walk(parentFD, name, path)
        for (key, record) in survey.nodes where record.kind != S_IFDIR && record.links > 1 {
            guard !survey.hasChangeableFolder, survey.names[key] == Int(record.links) else { throw POSIXError(.EPERM) }
        }
        return survey
    }

    /// Whether an account other than `stagingAccount` could add, remove or rename an entry of the folder open at `fd`,
    /// which `info` describes: another owner, a group or other write bit, or any access control list.
    private static func anotherAccountCanChange(folder fd: Int32, _ info: stat, stagingAccount: uid_t) -> Bool {
        guard info.st_uid == stagingAccount, info.st_mode & (S_IWGRP | S_IWOTH) == 0 else { return true }
        guard let acl = acl_get_fd_np(fd, ACL_TYPE_EXTENDED) else { return errno != ENOENT }
        defer { acl_free(UnsafeMutableRawPointer(acl)) }
        var entry: acl_entry_t?
        return acl_get_entry(acl, Int32(ACL_FIRST_ENTRY.rawValue), &entry) == 0
    }

    /// Gives `name` in the folder open at `parentFD`, and everything in it, to `owner`, children first, each through a
    /// descriptor whose node the check recorded with the same link count; sets `handedOver` once a node changed owner.
    /// A child gone since the folder was read is skipped.
    private static func handOver(
        parentFD: Int32, name: String, path: String, survey: Survey, owner: Owner, hooks: Hooks,
        handedOver: inout Bool, isTop: Bool = true
    ) throws {
        let fd = openat(parentFD, name, nodeOpenFlags)
        guard fd >= 0 else {
            if !isTop, errno == ENOENT { return }
            throw POSIXError.current
        }
        defer { close(fd) }
        var info = stat()
        guard fstat(fd, &info) == 0 else { throw POSIXError.current }
        let key = InodeKey(dev: info.st_dev, ino: info.st_ino)
        guard let record = survey.nodes[key], record.kind == info.st_mode & S_IFMT,
            info.st_flags & refusedFlags == 0, record.kind == S_IFDIR || info.st_nlink == record.links
        else { throw POSIXError(.EPERM) }
        if record.kind == S_IFDIR {
            for child in try entryNames(of: fd) {
                try handOver(
                    parentFD: fd, name: child, path: path + "/" + child, survey: survey, owner: owner, hooks: hooks,
                    handedOver: &handedOver, isTop: false)
            }
        }
        try hooks.changeOwner(fd, path, owner)
        handedOver = true
    }

    /// Lets the caller move the staged item: adds owner write to it, which renaming a folder needs, and clears its
    /// access control list, whose deny entries would stop the move.
    private static func makeMovable(parentFD: Int32, name: String) {
        let fd = openat(parentFD, name, nodeOpenFlags)
        guard fd >= 0 else { return }
        defer { close(fd) }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT != S_IFLNK else { return }
        if info.st_mode & S_IWUSR == 0 {
            _ = fchmod(fd, (info.st_mode & 0o7777) | S_IWUSR)
        }
        if let empty = acl_init(0) {
            _ = acl_set_fd_np(fd, empty, ACL_TYPE_EXTENDED)
            acl_free(UnsafeMutableRawPointer(empty))
        }
    }

    /// The names in the folder open at `folderFD`, `.` and `..` left out.
    private static func entryNames(of folderFD: Int32) throws -> [String] {
        let dupFD = dup(folderFD)
        guard dupFD >= 0 else { throw POSIXError.current }
        guard let stream = fdopendir(dupFD) else {
            let error = POSIXError.current
            close(dupFD)
            throw error
        }
        defer { closedir(stream) }
        rewinddir(stream)
        var names: [String] = []
        while let entry = readdir(stream) {
            let name = withUnsafePointer(to: entry.pointee.d_name) { pointer in
                pointer.withMemoryRebound(to: CChar.self, capacity: Int(entry.pointee.d_namlen) + 1) {
                    String(cString: $0)
                }
            }
            if name != "." && name != ".." {
                names.append(name)
            }
        }
        return names
    }
}

extension POSIXError {
    static var current: POSIXError {
        POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
    }
}
