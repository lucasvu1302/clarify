import ClarifyDomain
import Foundation

/// Discovers installer package receipts (`.plist` and `.bom` in `/private/var/db/receipts`) and external items placed
/// by `.pkg` installers for an application bundle.
enum InstallerReceipts {
    struct PackageRecord: Sendable, Equatable {
        let identifier: String
        let receipts: [URL]
        let installed: [URL]
        let isShared: Bool

        init(identifier: String, receipts: [URL], installed: [URL] = [], isShared: Bool = false) {
            self.identifier = identifier
            self.receipts = receipts
            self.installed = installed
            self.isShared = isShared
        }
    }

    struct Receipt: Sendable, Equatable {
        let identifier: String
        let prefix: String
        let process: String
        let plist: URL
        let bom: URL?
    }

    static let libraryFolders = [
        "/Library/Application Support", "/Library/Audio/Plug-Ins/Components", "/Library/Audio/Plug-Ins/HAL",
        "/Library/Caches", "/Library/Extensions", "/Library/Frameworks", "/Library/Input Methods",
        "/Library/Internet Plug-Ins", "/Library/LaunchAgents", "/Library/LaunchDaemons", "/Library/Logs",
        "/Library/PreferencePanes", "/Library/Preferences", "/Library/PrivilegedHelperTools", "/Library/QuickLook",
        "/Library/Screen Savers", "/Library/Services", "/Library/Spotlight",
    ]

    static let containerFolders =
        libraryFolders + libraryFolders.map { "/Users/Shared" + $0 } + [
            "/Users/Shared", "/Applications", "/Applications/Utilities",
            "/Library/Application Support/Avid/Audio/Plug-Ins",
            "/Library/Application Support/Avid/Audio/Plug-Ins (Unused)",
        ]

    /// The most lines Clarify reads of one pkgutil answer; a longer list leaves its package shared, as Purgr did.
    static let maximumAnswerLines = 20_000

    /// The most entries a folder may hold for Clarify to check that one package put all of them in place.
    static let maximumCoveredEntries = 20_000

    static func receipts(in folder: URL) -> [Receipt] {
        let entries = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return
            entries
            .filter { $0.pathExtension.lowercased() == "plist" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
            .compactMap { plist in
                guard let data = try? Data(contentsOf: plist),
                    let dict = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil)
                        as? [String: Any],
                    let identifier = dict["PackageIdentifier"] as? String
                else { return nil }
                // A prefix that climbs with ".." could name any folder, its container's parent included.
                let rawPrefix = (dict["InstallPrefixPath"] as? String) ?? ""
                guard !rawPrefix.split(separator: "/").contains(where: { $0 == "." || $0 == ".." }) else { return nil }
                let bom = plist.deletingPathExtension().appendingPathExtension("bom")
                let hasBom = (try? FileManager.default.attributesOfItem(atPath: bom.path)) != nil
                return Receipt(
                    identifier: identifier,
                    prefix: plain("/" + ((dict["InstallPrefixPath"] as? String) ?? "")),
                    process: dict["InstallProcessName"] as? String ?? "",
                    plist: plist,
                    bom: hasBom ? bom : nil)
            }
    }

    static func packages(
        for bundle: URL,
        bundleIdentifier: String,
        receipts allReceipts: [Receipt],
        root: URL? = nil,
        pkgutil run: @Sendable ([String]) async -> [String]?
    ) async -> [PackageRecord] {
        guard !allReceipts.isEmpty, !Task.isCancelled else { return [] }
        let rootPath = root.map { plain($0.standardizedFileURL.path(percentEncoded: false)) } ?? "/"
        let fullPath = plain(bundle.standardizedFileURL.path(percentEncoded: false))
        /// A path as the receipts name it, from the disk's root (`root` in the tests).
        func fromRoot(_ path: String) -> String {
            guard rootPath != "/" else { return path }
            for base in [rootPath, "/private" + rootPath] where path.lowercased().hasPrefix(base.lowercased() + "/") {
                return String(path.dropFirst(base.count))
            }
            return path
        }
        func onDisk(_ path: String) -> String { rootPath == "/" ? path : rootPath + path }
        let bundlePath = fromRoot(fullPath)
        let owners = Set(packageIdentifiers(in: await run(["--file-info", bundlePath]) ?? []))
        guard !Task.isCancelled else { return [] }
        // A receipt is the app's when it installed at exactly the bundle's path, pkgutil names it as the bundle's
        // owner, or its id is in the family of the app's own bundle id; never by an id embedded in the app.
        let matched = allReceipts.filter { receipt in
            receipt.prefix.lowercased() == bundlePath.lowercased()
                || owners.contains(receipt.identifier)
                || ServiceFileSearch.sameFamily(receipt.identifier, bundleIdentifier)
        }
        guard !matched.isEmpty else { return [] }
        let own = owners.union(matched.filter { $0.prefix.lowercased() == bundlePath.lowercased() }.map(\.identifier))
        var records: [PackageRecord] = []
        for receipt in matched {
            if Task.isCancelled { return [] }
            let receiptFiles = [receipt.plist] + (receipt.bom.map { [$0] } ?? [])
            // The app's own package, installed at its path or by the App Store, gives its receipts alone; a store receipt
            // matched only by the id family is shared like any other.
            if receipt.prefix.lowercased() == bundlePath.lowercased()
                || (own.contains(receipt.identifier) && receipt.process.lowercased().contains("store"))
            {
                records.append(PackageRecord(identifier: receipt.identifier, receipts: receiptFiles))
                continue
            }
            // Nothing but the id says a package matched by its family is this app's, and a package that installed
            // another bundle still on the disk is that copy's: either is shared and unticked.
            let lowerPrefix = receipt.prefix.lowercased()
            let anotherBundle =
                lowerPrefix.hasSuffix(".app") && FileManager.default.fileExists(atPath: onDisk(receipt.prefix))
            guard let paths = await run(["--files", receipt.identifier]), paths.count <= maximumAnswerLines else {
                records.append(PackageRecord(identifier: receipt.identifier, receipts: receiptFiles, isShared: true))
                continue
            }
            let extracted = installedItems(paths, prefix: receipt.prefix, bundle: bundlePath, root: rootPath)
            var isShared = !own.contains(receipt.identifier) || anotherBundle || extracted.installsOtherApp
            for item in extracted.items where !isShared {
                if Task.isCancelled { return [] }
                guard let lines = await run(["--file-info", fromRoot(item.path)]) else {
                    isShared = true
                    break
                }
                isShared = packageIdentifiers(in: lines).contains { !own.contains($0) }
            }
            records.append(
                PackageRecord(
                    identifier: receipt.identifier, receipts: receiptFiles, installed: extracted.items,
                    isShared: isShared))
        }
        return records
    }

    /// Runs `executable` with `arguments` and returns its exit status and output; nil when it cannot start, does not
    /// end within `timeout`, or its caller's task is cancelled, the command then being stopped (ADR-PURGR's 20 s rule).
    static func boundedOutput(
        of executable: URL, arguments: [String], timeout: Duration
    ) async -> (status: Int32, output: Data)? {
        let process = Process()
        process.executableURL = executable
        process.arguments = arguments
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        let run = BoundedRun(process)
        let result = await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                run.start(continuation, reading: pipe.fileHandleForReading, timeout: timeout)
            }
        } onCancel: {
            run.stop()
        }
        withExtendedLifetime((process, pipe)) {}
        return result
    }

    /// The answers pkgutil gave, by the receipts folder's state and the arguments asked.
    private static let answers = AnswerCache()

    private final class AnswerCache: @unchecked Sendable {
        private let lock = NSLock()
        private var answers: [String: [String]] = [:]

        func answer(_ key: String) -> [String]? { lock.withLock { answers[key] } }

        func keep(_ answer: [String], _ key: String) {
            lock.withLock {
                if answers.count > 5_000 { answers.removeAll() }
                answers[key] = answer
            }
        }
    }

    /// `run`, its answers kept for as long as the receipts folder `receipts` does not change, so a scan asks pkgutil only
    /// what an earlier one did not; a failed answer is asked again.
    static func cachedPkgutil(
        _ run: @escaping @Sendable ([String]) async -> [String]?, receipts: URL
    ) -> @Sendable ([String]) async -> [String]? {
        // Read from the disk each time: a URL's resource values are kept with the URL.
        let changed = (try? FileManager.default.attributesOfItem(atPath: receipts.path))?[.modificationDate] as? Date
        let stamp = "\(receipts.standardizedFileURL.path)|\(changed?.timeIntervalSinceReferenceDate ?? 0)"
        return { arguments in
            let key = stamp + "|" + arguments.joined(separator: "\u{0}")
            if let kept = answers.answer(key) { return kept }
            let answer = await run(arguments)
            if let answer { answers.keep(answer, key) }
            return answer
        }
    }

    static func pkgutil(_ arguments: [String]) async -> [String]? {
        guard
            let (status, data) = await boundedOutput(
                of: URL(fileURLWithPath: "/usr/sbin/pkgutil"), arguments: arguments, timeout: .seconds(20)),
            status == 0
        else { return nil }
        let lines = String(decoding: data, as: UTF8.self).split(separator: "\n").map(String.init)
        return lines.count <= maximumAnswerLines ? lines : nil
    }

    private struct InstalledItems {
        var items: [URL]
        var installsOtherApp: Bool
    }

    /// What a package put in place, from its `paths` under `prefix`: for each path, the first folder below its container
    /// that holds no other container, app or vendor folder and whose every entry the package installed, or the path
    /// itself; never anything outside its container. `root` is where the paths start on the disk.
    private static func installedItems(
        _ paths: [String], prefix: String, bundle: String, root: String = "/",
        containers containerPaths: [String] = containerFolders
    ) -> InstalledItems {
        func onDisk(_ path: String) -> String { root == "/" ? path : root + path }
        let lowerBundle = bundle.lowercased()
        let containers = containerPaths.map(plain)
        let lowerContainers = containers.map { $0.lowercased() }
        let base = prefix == "/" ? "" : prefix
        let absolute: [String] = paths.compactMap { relative in
            let parts = relative.split(separator: "/").map(String.init).filter { $0 != "." }
            guard !parts.isEmpty, !parts.contains("..") else { return nil }
            let path = plain(base + "/" + parts.joined(separator: "/"))
            let lower = path.lowercased()
            guard lower != lowerBundle, !lower.hasPrefix(lowerBundle + "/"), !lowerBundle.hasPrefix(lower + "/") else {
                return nil
            }
            return path
        }
        var apps: [String] = []
        for path in absolute {
            let parts = path.split(separator: "/")
            guard let index = parts.firstIndex(where: { $0.lowercased().hasSuffix(".app") }) else { continue }
            let app = "/" + parts[...index].joined(separator: "/")
            guard !apps.contains(where: { $0.lowercased() == app.lowercased() }),
                FileManager.default.fileExists(atPath: onDisk(app))
            else { continue }
            apps.append(app)
        }
        let lowerApps = apps.map { $0.lowercased() }
        let installedPaths = Set(absolute.map { $0.lowercased() })
        var coverage: [String: Bool] = [:]
        /// Whether the package put in place every entry `path` holds, so it may stand for all of them.
        func isCovered(_ path: String) -> Bool {
            let lower = path.lowercased()
            if let known = coverage[lower] { return known }
            let covered = coversAll(onDisk(path), as: lower, installed: installedPaths)
            coverage[lower] = covered
            return covered
        }
        func holdsMore(_ lower: String, name: String, depth: Int, path: String) -> Bool {
            lowerContainers.contains { $0 == lower || $0.hasPrefix(lower + "/") }
                || lowerBundle.hasPrefix(lower + "/")
                || lowerApps.contains { $0.hasPrefix(lower + "/") }
                || (depth == 1 && ServiceFileSearch.vendorFolders.contains { $0.lowercased() == name.lowercased() })
                || !isCovered(path)
        }
        var seen = Set<String>()
        var items: [URL] = []
        for path in absolute {
            let lower = path.lowercased()
            guard
                let container = containers.indices.filter({ lower.hasPrefix(lowerContainers[$0] + "/") })
                    .max(by: { lowerContainers[$0].count < lowerContainers[$1].count }).map({ containers[$0] })
            else { continue }
            let rest = path.dropFirst(container.count + 1).split(separator: "/").map(String.init)
            guard !rest.isEmpty else { continue }
            func item(_ depth: Int) -> String { container + "/" + rest.prefix(depth).joined(separator: "/") }
            guard
                let depth = (1...rest.count).first(where: { depth in
                    !holdsMore(item(depth).lowercased(), name: rest[depth - 1], depth: depth, path: item(depth))
                })
            else { continue }
            let found = item(depth)
            let lowerFound = found.lowercased()
            guard !lowerFound.hasSuffix(".app"),
                URL(fileURLWithPath: found).standardizedFileURL.path.lowercased().hasPrefix(
                    container.lowercased() + "/"),
                !lowerApps.contains(where: { lowerFound == $0 || lowerFound.hasPrefix($0 + "/") }),
                seen.insert(lowerFound).inserted,
                FileManager.default.fileExists(atPath: onDisk(found))
            else { continue }
            items.append(URL(fileURLWithPath: onDisk(found)))
        }
        return InstalledItems(items: items, installsOtherApp: !apps.isEmpty)
    }

    /// Whether every entry of the folder at `diskPath`, named `lower` from the disk's root, is one of `installed`; a file
    /// holds nothing else. False when an entry is not, there are more than `maximumCoveredEntries`, or the folder or one
    /// inside it cannot be read: unreadable is never empty.
    private static func coversAll(_ diskPath: String, as lower: String, installed: Set<String>) -> Bool {
        var isFolder: ObjCBool = false
        guard FileManager.default.fileExists(atPath: diskPath, isDirectory: &isFolder), isFolder.boolValue else {
            return true
        }
        var failed = false
        guard FileManager.default.isReadableFile(atPath: diskPath),
            let walk = FileManager.default.enumerator(
                at: URL(fileURLWithPath: diskPath, isDirectory: true), includingPropertiesForKeys: nil,
                options: [.producesRelativePathURLs],
                errorHandler: { _, _ in
                    failed = true
                    return false
                })
        else { return false }
        var seen = 0
        while let entry = walk.nextObject() as? URL {
            seen += 1
            guard seen <= maximumCoveredEntries, installed.contains(lower + "/" + entry.relativePath.lowercased())
            else { return false }
        }
        return !failed
    }

    private static func packageIdentifiers(in lines: [String]) -> [String] {
        lines.compactMap { line in
            guard line.hasPrefix("pkgid:") else { return nil }
            return line.dropFirst("pkgid:".count).trimmingCharacters(in: .whitespaces)
        }
    }

    static func plain(_ path: String) -> String {
        var copy = path
        while copy.contains("//") { copy = copy.replacingOccurrences(of: "//", with: "/") }
        return copy.count > 1 && copy.hasSuffix("/") ? String(copy.dropLast()) : copy
    }
}

/// A command run until it ends, its time runs out or its caller gives up: the caller is resumed once, with the
/// command's status and output, or nil when it was stopped or could not start.
private final class BoundedRun: @unchecked Sendable {
    typealias Continuation = CheckedContinuation<(status: Int32, output: Data)?, Never>

    private let lock = NSLock()
    private let process: Process
    private var continuation: Continuation?
    private var output: Data?
    private var status: Int32?
    private var stopped = false
    /// Whether the command started, kept under the same lock as `stopped`.
    private var started = false

    init(_ process: Process) {
        self.process = process
    }

    func start(_ continuation: Continuation, reading reader: FileHandle, timeout: Duration) {
        process.terminationHandler = { [weak self] ended in self?.ended(ended.terminationStatus) }
        // The check and the start hold one lock: a stop comes either before, and nothing starts, or after, and finds
        // the command to stop.
        let launched = lock.withLock { () -> Bool in
            self.continuation = continuation
            guard !stopped else { return false }
            do {
                try process.run()
            } catch {
                return false
            }
            started = true
            return true
        }
        guard launched else { return finish(nil) }
        DispatchQueue.global().async { [weak self] in self?.read(reader.readDataToEndOfFile()) }
        let seconds = Double(timeout.components.seconds) + Double(timeout.components.attoseconds) / 1e18
        DispatchQueue.global().asyncAfter(deadline: .now() + seconds) { [weak self] in self?.stop() }
    }

    /// Stops the command and gives the caller nothing.
    func stop() {
        let started = lock.withLock { () -> Bool in
            stopped = true
            return self.started
        }
        if started, process.isRunning { process.terminate() }
        finish(nil)
    }

    private func read(_ data: Data) {
        complete { output = data }
    }

    private func ended(_ code: Int32) {
        complete { status = code }
    }

    private func complete(_ record: () -> Void) {
        let result = lock.withLock { () -> (status: Int32, output: Data)? in
            record()
            guard !stopped, let output, let status else { return nil }
            return (status, output)
        }
        if let result { finish(result) }
    }

    private func finish(_ result: (status: Int32, output: Data)?) {
        let waiting = lock.withLock { () -> Continuation? in
            defer { continuation = nil }
            return continuation
        }
        waiting?.resume(returning: result)
    }
}
