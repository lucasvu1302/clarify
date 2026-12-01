import ClarifyDomain
import Darwin
import Foundation

/// Executes validated root operations inside `ClarifyHelper`, decoupled from XPC so tests verify every branch without root.
public struct PrivilegedOperations: Sendable {
    public typealias ProcessRunner =
        @Sendable (_ executable: String, _ arguments: [String]) -> (
            status: Int32, output: String
        )

    /// Whether the policy lets the helper stage `target`, given whether a link is allowed, whether it is a link and
    /// whether the system restricts it.
    public typealias StagingRule =
        @Sendable (_ target: PrivilegedPathPolicy.Target, _ allowSymlink: Bool, _ isLink: Bool, _ isRestricted: Bool) ->
        Bool

    private let caller: StageMover.Owner
    private let stagingRoot: URL
    private let symbolCache: URL
    private let spotlightVolume: String
    private let spotlightRereads: Int
    private let spotlightPauseSeconds: TimeInterval
    private let stage: @Sendable (PrivilegedPathPolicy.Target, URL, StageMover.Owner) throws -> URL
    private let stageContents: @Sendable (URL, String, URL, StageMover.Owner) throws -> StageMover.DirectoryStageOutcome
    private let runProcess: ProcessRunner
    private let isSymbolicLink: @Sendable (String) -> Bool
    private let isRestrictedApp: @Sendable (String) -> Bool
    private let allowsStaging: StagingRule
    private let allowsDaemonPlist: @Sendable (PrivilegedPathPolicy.Target) -> Bool
    private let bundleIdentifier: @Sendable (PrivilegedPathPolicy.Target) -> String?
    private let daemonOwner: uid_t
    private let systemJobFolders: [URL]

    public init(
        caller: StageMover.Owner,
        stagingRoot: URL = URL(fileURLWithPath: "/private/var/tmp"),
        symbolCache: URL = URL(fileURLWithPath: "/System/Library/Caches/com.apple.coresymbolicationd"),
        spotlightVolume: String = "/System/Volumes/Data",
        spotlightRereads: Int = 5,
        spotlightPauseSeconds: TimeInterval = 1,
        stage: @escaping @Sendable (PrivilegedPathPolicy.Target, URL, StageMover.Owner) throws -> URL = {
            target, root, owner in
            try StageMover.stage(target, in: root, owner: owner)
        },
        stageContents:
            @escaping @Sendable (URL, String, URL, StageMover.Owner) throws -> StageMover.DirectoryStageOutcome = {
                dir, name, root, owner in
                try StageMover.stageDirectoryContents(of: dir, named: name, in: root, owner: owner)
            },
        runProcess: @escaping ProcessRunner,
        isSymbolicLink: @escaping @Sendable (String) -> Bool = StageMover.isSymbolicLink,
        isRestrictedApp: @escaping @Sendable (String) -> Bool = StageMover.isSystemRestricted,
        allowsStaging: @escaping StagingRule = { target, allowSymlink, isLink, isRestricted in
            PrivilegedPathPolicy.allowsStaging(
                ofResolvedPath: target.path, allowSymlink: allowSymlink, isSymbolicLink: isLink,
                isRestrictedApp: isRestricted)
        },
        allowsDaemonPlist: @escaping @Sendable (PrivilegedPathPolicy.Target) -> Bool = {
            PrivilegedPathPolicy.allowsBootout(ofResolvedPath: $0.path)
        },
        bundleIdentifier: @escaping @Sendable (PrivilegedPathPolicy.Target) -> String? =
            PrivilegedOperations.bundleIdentifier(of:),
        daemonOwner: uid_t = 0,
        systemJobFolders: [URL] = [
            URL(fileURLWithPath: "/System/Library/LaunchDaemons"), URL(fileURLWithPath: "/System/Library/LaunchAgents"),
        ]
    ) {
        self.caller = caller
        self.stagingRoot = stagingRoot
        self.symbolCache = symbolCache
        self.spotlightVolume = spotlightVolume
        self.spotlightRereads = spotlightRereads
        self.spotlightPauseSeconds = spotlightPauseSeconds
        self.stage = stage
        self.stageContents = stageContents
        self.runProcess = runProcess
        self.isSymbolicLink = isSymbolicLink
        self.isRestrictedApp = isRestrictedApp
        self.allowsStaging = allowsStaging
        self.allowsDaemonPlist = allowsDaemonPlist
        self.bundleIdentifier = bundleIdentifier
        self.daemonOwner = daemonOwner
        self.systemJobFolders = systemJobFolders
    }

    /// Stages `path` for the Trash; with `unloadingDaemon`, unloads the job of the daemon whose plist `path` is first,
    /// and loads it again when the plist stays where it was. Replies as `ClarifyHelperProtocol.stageItemForTrash` does.
    public func stageItemForTrash(atPath path: String, allowSymlink: Bool, unloadingDaemon: Bool = false) -> (
        stagedPath: String?, error: String?
    ) {
        guard caller.user > 0 else {
            return (nil, "Refused: invalid caller user identifier.")
        }
        guard let target = PrivilegedPathPolicy.resolvedTarget(ofPath: path) else {
            return (nil, "Refused: the item could not be resolved.")
        }
        let link = isSymbolicLink(target.path)
        guard allowsStaging(target, allowSymlink, link, isRestrictedApp(target.path)) else {
            return (nil, "Refused: the item is outside what ClarifyHelper may stage.")
        }
        if let identifier = bundleIdentifier(target), PrivilegedPathPolicy.isProtectedName(identifier) {
            return (nil, "Refused: the app is one Clarify never removes.")
        }
        var unloaded = false
        if unloadingDaemon {
            guard !link, let label = thirdPartyDaemonLabel(at: target) else {
                return (nil, "Refused: the item is not a daemon ClarifyHelper may unload.")
            }
            unloaded = runProcess("/bin/launchctl", ["bootout", "system/\(label)"]).status == 0
        }
        do {
            let staged = try stage(target, stagingRoot, caller)
            return (staged.path(percentEncoded: false), nil)
        } catch let left as StageMover.LeftInStaging {
            return (left.stagedURL.path(percentEncoded: false), left.reason)
        } catch {
            if unloaded {
                _ = runProcess("/bin/launchctl", ["bootstrap", "system", target.path])
            }
            return (nil, error.localizedDescription)
        }
    }

    public func stageSymbolCache() -> (stagedPath: String?, error: String?) {
        guard caller.user > 0 else {
            return (nil, "Refused: invalid caller user identifier.")
        }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH-mm-ss"
        let name = "com.apple.coresymbolicationd \(formatter.string(from: Date()))"
        do {
            let outcome = try stageContents(symbolCache, name, stagingRoot, caller)
            if let staged = outcome.stagedURL {
                _ = runProcess("/usr/bin/killall", ["coresymbolicationd"])
                return (staged.path(percentEncoded: false), outcome.error)
            }
            return (nil, outcome.error ?? "Failed to stage symbol cache.")
        } catch {
            return (nil, error.localizedDescription)
        }
    }

    /// Enables or disables the job of the third-party daemon whose plist is at `plistPath`, by the label the plist
    /// holds; enabling also loads the job, and disabling unloads it.
    public func setDaemonEnabled(plistPath: String, enabled: Bool) -> String? {
        guard let target = PrivilegedPathPolicy.resolvedTarget(ofPath: plistPath), !isSymbolicLink(target.path),
            let label = thirdPartyDaemonLabel(at: target)
        else {
            return "Refused: the item is not a daemon ClarifyHelper may change."
        }
        let service = "system/\(label)"
        let result = runProcess("/bin/launchctl", [enabled ? "enable" : "disable", service])
        guard result.status == 0 else {
            return nonEmptyReason(result.output, status: result.status)
        }
        if enabled {
            _ = runProcess("/bin/launchctl", ["bootstrap", "system", target.path])
        } else {
            _ = runProcess("/bin/launchctl", ["bootout", service])
        }
        return nil
    }

    public func runMaintenanceTask(_ taskKey: String) -> String? {
        switch taskKey {
        case ClarifyHelperTaskKey.flushDNS:
            let flush = runProcess("/usr/bin/dscacheutil", ["-flushcache"])
            let reload = runProcess("/usr/bin/killall", ["-HUP", "mDNSResponder"])
            guard flush.status == 0 && reload.status == 0 else {
                return "Flush DNS Cache failed."
            }
            return nil

        case ClarifyHelperTaskKey.rebuildSpotlight:
            let before = readSpotlightScanBaseTime()
            let erase = runProcess("/usr/bin/mdutil", ["-E", spotlightVolume])
            guard erase.status == 0 else {
                return nonEmptyReason(erase.output, status: erase.status)
            }
            var after = readSpotlightScanBaseTime()
            var attempts = 0
            while let before, after == before, attempts < spotlightRereads {
                attempts += 1
                if spotlightPauseSeconds > 0 {
                    Thread.sleep(forTimeInterval: spotlightPauseSeconds)
                }
                after = readSpotlightScanBaseTime()
            }
            if let before, after == before {
                return "Spotlight index scan base time did not change."
            }
            return nil

        default:
            return "Refused: unknown maintenance task."
        }
    }

    /// The label of the daemon whose plist is `target`: a regular file of `daemonOwner`, writable by no one else,
    /// directly in `/Library/LaunchDaemons`, read without following links, whose label is well formed, not protected
    /// and not the label of a job macOS defines; nil otherwise.
    private func thirdPartyDaemonLabel(at target: PrivilegedPathPolicy.Target) -> String? {
        guard allowsDaemonPlist(target),
            let plist = Self.readPropertyList(folder: target.folder, components: [target.name], owner: daemonOwner),
            let label = plist["Label"] as? String,
            PrivilegedPathPolicy.allowsToggling(label: label),
            !systemJobLabels().contains(label)
        else { return nil }
        return label
    }

    /// The labels of the jobs macOS defines in `systemJobFolders`.
    private func systemJobLabels() -> Set<String> {
        var labels: Set<String> = []
        for folder in systemJobFolders {
            guard let resolved = PrivilegedPathPolicy.resolvedFolder(folder.path) else { continue }
            let entries = (try? FileManager.default.contentsOfDirectory(atPath: resolved)) ?? []
            for entry in entries where entry.hasSuffix(".plist") {
                if let plist = Self.readPropertyList(folder: resolved, components: [entry], owner: nil),
                    let label = plist["Label"] as? String
                {
                    labels.insert(label)
                }
            }
        }
        return labels
    }

    /// The bundle identifier in `Contents/Info.plist` of the bundle `target`, read without following links; nil when
    /// `target` is no bundle.
    @Sendable
    public static func bundleIdentifier(of target: PrivilegedPathPolicy.Target) -> String? {
        readPropertyList(folder: target.folder, components: [target.name, "Contents", "Info.plist"], owner: nil)?[
            "CFBundleIdentifier"] as? String
    }

    /// The property list at `components` inside `folder`, each step opened without following a link; with `owner`,
    /// only a regular file of that owner that neither its group nor others may write.
    private static func readPropertyList(folder: String, components: [String], owner: uid_t?) -> [String: Any]? {
        var fd = open(folder, O_RDONLY | O_DIRECTORY | O_NOFOLLOW_ANY | O_CLOEXEC)
        guard fd >= 0 else { return nil }
        for (index, component) in components.enumerated() {
            let last = index == components.count - 1
            let next = openat(
                fd, component, (last ? O_RDONLY | O_NONBLOCK : O_RDONLY | O_DIRECTORY) | O_NOFOLLOW | O_CLOEXEC)
            close(fd)
            guard next >= 0 else { return nil }
            fd = next
        }
        defer { close(fd) }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_size <= 4 * 1024 * 1024 else {
            return nil
        }
        if let owner, info.st_uid != owner || info.st_mode & (S_IWGRP | S_IWOTH) != 0 {
            return nil
        }
        let data = FileHandle(fileDescriptor: fd, closeOnDealloc: false).readDataToEndOfFile()
        return try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any]
    }

    private func readSpotlightScanBaseTime() -> String? {
        let status = runProcess("/usr/bin/mdutil", ["-s", "-v", spotlightVolume])
        guard
            let line = status.output.split(whereSeparator: \.isNewline).first(where: {
                $0.contains("Scan base time")
            })
        else {
            return nil
        }
        let prefix = line.split(separator: "(", maxSplits: 1).first.map(String.init) ?? String(line)
        let trimmed = prefix.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private func nonEmptyReason(_ output: String, status: Int32) -> String {
        let trimmed = output.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "Command exited with status \(status)." : trimmed
    }
}
