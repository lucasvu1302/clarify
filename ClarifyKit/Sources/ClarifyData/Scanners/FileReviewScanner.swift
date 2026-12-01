import AppKit
import ClarifyDomain
import CoreGraphics
import CoreServices
import CryptoKit
import Foundation
import ImageIO
import SQLite3

/// File Review's engine: large unopened files, duplicates, look-alike photos and browser downloads.
/// - Finds the user's folders under each scan root, skipping system, Library, hidden and package folders.
/// - Leaves out the names in `ignoredNamesLower` and, for duplicates and photos, the extensions in
///   `ignoredDuplicateExtensions`.
/// - Large unopened files: 50 MiB or more and not opened for 365 days or more; 20 MB or more when no file is that old.
/// - Duplicates: grouped by size, filtered by a partial SHA-256 and confirmed by the whole content's SHA-256, `.app`
///   bundles by name and executable; new duplicates are the groups with a copy from the last 90 days.
/// - Look-alike photos: a 256-bit perceptual dHash, a few photos at a time, grouped by day and file stem.
/// - Downloads: Chrome's `History` database and `Local State` profiles, else the `Downloads` folder.
public actor FileReviewScanner {
    /// Folder and file names that no File Review scan looks into or lists.
    private static let ignoredNamesLower: Set<String> = [
        ".git", ".svn", ".trash", ".ds_store",
        "credits", "infoplist", "web-inf",
        "gemini duplicates", "gemini duplikate", "duplicati gemini", "duplikaty gemini",
        "duplicados gemini", "duplicatas do gemini", "gemini-duplicaten", "doublons gemini",
        "licence", "license", "node_modules", "gems", "backups.backupdb", "bower_components",
    ]

    /// Source, build and system extensions that the duplicate and look-alike photo scans leave out.
    private static let ignoredDuplicateExtensions: Set<String> = [
        "framework", "build", "lproj", "a", "so", "h", "pch", "c", "hpp", "h++", "cpp", "c++", "m",
        "swift", "java", "class", "idea", "py", "rb", "php", "css", "js", "json", "jar", "lib",
        "dylib", "dll", "ocx", "pth", "db", "rpl", "hds", "info", "def", "properties",
        "proofingtool", "bup", "ar", "tmp", "hg", "vsd", "xsd", "xslt", "xsl", "entitlements",
        "xcconfig", "sparsebundle", "dsym", "cer", "crt", "applescript", "version", "asset",
        "prefab", "unity", "html", "scss", "sh", "bash", "scala", "sc", "cs", "cake", "coffee",
        "cshtml", "csx", "ts", "vim", "vue", "plist", "yml", "yaml", "gradle", "md", "ruby",
        "gemfile", "gem", "sql", "photoslibrary", "musiclibrary", "xcassets",
    ]

    private static let supportedImageExtensions: Set<String> = [
        "png", "jpg", "jpeg", "heic", "webp", "tiff", "tif", "gif", "bmp",
    ]

    private static let packageDirectoryExtensions: Set<String> = [
        "app", "bundle", "xcodeproj", "xcworkspace", "playground", "pkg", "mpkg",
        "prefpane", "qlgenerator", "mdimporter", "plugin", "kext", "scptd",
        "photoslibrary", "musiclibrary", "sparsebundle", "framework", "dsym", "xcassets",
    ]

    private let trashMover: TrashMover

    public init() {
        self.init(trashMover: .live)
    }

    /// A scanner that trashes through `trashMover`, for the tests.
    init(trashMover: TrashMover) {
        self.trashMover = trashMover
    }

    public func scanFileReview(
        in roots: [URL],
        onProgress: @Sendable @escaping (String, Double) -> Void
    ) async -> FileReviewScanResult {
        await scan(in: roots, findingDuplicatesAndLookalikePhotos: true, onProgress: onProgress)
    }

    /// The large unopened files and the downloads alone: no candidate is gathered, no file hashed and no image compared
    /// (spec 30-011, R2).
    public func scanLargeUnopenedFiles(
        in roots: [URL],
        onProgress: @Sendable @escaping (String, Double) -> Void
    ) async -> FileReviewScanResult {
        await scan(in: roots, findingDuplicatesAndLookalikePhotos: false, onProgress: onProgress)
    }

    /// Walks the user folders of each root for the large unopened files and the downloads and, with
    /// `findingDuplicatesAndLookalikePhotos`, for the duplicates and look-alike photos, which it then hashes and compares.
    private func scan(
        in roots: [URL],
        findingDuplicatesAndLookalikePhotos: Bool,
        onProgress: @Sendable @escaping (String, Double) -> Void
    ) async -> FileReviewScanResult {
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser
        let userName = home.lastPathComponent
        let now = Date()

        let ignoredPrefixes: [String] = [
            "/System/",
            "/Library/",
            home.appendingPathComponent("Library").path + "/",
            home.appendingPathComponent("Music/Music").path + "/",
            home.appendingPathComponent("Music/iTunes").path + "/",
        ]

        // Discover top-level visible user folders dynamically in each root
        var scanTargets: [(url: URL, label: String)] = []
        for root in roots {
            let children =
                (try? fm.contentsOfDirectory(
                    at: root,
                    includingPropertiesForKeys: [.isDirectoryKey, .isPackageKey, .isSymbolicLinkKey, .isHiddenKey],
                    options: [.skipsHiddenFiles]
                )) ?? []

            for child in children.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
                let name = child.lastPathComponent
                let low = name.lowercased()
                guard !Self.shouldIgnoreName(low) else { continue }
                let childPathSlash = child.path.hasSuffix("/") ? child.path : child.path + "/"
                guard !ignoredPrefixes.contains(where: { childPathSlash.hasPrefix($0) }) else { continue }

                guard
                    let vals = try? child.resourceValues(forKeys: [
                        .isDirectoryKey, .isPackageKey, .isSymbolicLinkKey, .isHiddenKey,
                    ]),
                    vals.isHidden != true,
                    vals.isSymbolicLink != true,
                    vals.isDirectory == true,
                    vals.isPackage != true
                else { continue }

                let ext = child.pathExtension.lowercased()
                guard !Self.packageDirectoryExtensions.contains(ext) else { continue }
                scanTargets.append((child, "Scanning \(name)..."))
            }
        }

        var allLargeItems: [FileReviewItem] = []
        var oldLargeItems: [FileReviewItem] = []
        var folderDownloads: [FileReviewItem] = []
        var candidateImages: [FileReviewItem] = []
        var sizeBuckets: [Int64: [URL]] = [:]
        var discoveredAppBundles: [URL] = []

        let resourceKeys: [URLResourceKey] = [
            .fileSizeKey,
            .contentModificationDateKey,
            .contentAccessDateKey,
            .creationDateKey,
            .addedToDirectoryDateKey,
            .isRegularFileKey,
            .isDirectoryKey,
            .isPackageKey,
            .isSymbolicLinkKey,
            .isHiddenKey,
            .isUbiquitousItemKey,
        ]
        let resourceKeySet = Set(resourceKeys)

        let totalTargets = max(scanTargets.count, 1)
        for (idx, target) in scanTargets.enumerated() {
            let prog = 0.10 + (Double(idx) / Double(totalTargets)) * 0.65
            onProgress(target.label, prog)

            let isDownloadsSubtree = target.url.lastPathComponent == "Downloads"
            guard
                let enumerator = fm.enumerator(
                    at: target.url,
                    includingPropertiesForKeys: resourceKeys,
                    options: [.skipsHiddenFiles, .skipsPackageDescendants]
                )
            else { continue }

            while let fileURL = enumerator.nextObject() as? URL {
                if Task.isCancelled { break }
                let name = fileURL.lastPathComponent
                let lowName = name.lowercased()
                let ext = fileURL.pathExtension.lowercased()

                if Self.shouldIgnoreName(lowName) {
                    enumerator.skipDescendants()
                    continue
                }

                let fullPath = fileURL.path
                let dirSlash = fullPath.hasSuffix("/") ? fullPath : fullPath + "/"
                if ignoredPrefixes.contains(where: { dirSlash.hasPrefix($0) }) {
                    enumerator.skipDescendants()
                    continue
                }

                guard let vals = try? fileURL.resourceValues(forKeys: resourceKeySet) else { continue }
                if vals.isHidden == true || vals.isSymbolicLink == true || vals.isUbiquitousItem == true {
                    if vals.isDirectory == true {
                        enumerator.skipDescendants()
                    }
                    continue
                }

                if vals.isDirectory == true {
                    if ext == "app" {
                        if findingDuplicatesAndLookalikePhotos {
                            discoveredAppBundles.append(fileURL)
                        }
                        enumerator.skipDescendants()
                        continue
                    }
                    if Self.packageDirectoryExtensions.contains(ext) || Self.ignoredDuplicateExtensions.contains(ext) {
                        enumerator.skipDescendants()
                    }
                    continue
                }

                guard vals.isRegularFile == true,
                    let fSize = vals.fileSize.map(Int64.init),
                    fSize > 0
                else { continue }

                let dateMax = max(vals.contentModificationDate ?? .distantPast, vals.creationDate ?? .distantPast)
                let modDate = dateMax == .distantPast ? now : dateMax
                let accessDate = vals.contentAccessDate ?? modDate
                let accessAgeSeconds = now.timeIntervalSince(accessDate)

                // 1. Downloads folder scan (>= 2 MB)
                if isDownloadsSubtree && fSize >= 2_000_000 {
                    let crumb = makeBreadcrumb(for: fileURL, home: home, userName: userName)
                    folderDownloads.append(
                        FileReviewItem(
                            name: name,
                            url: fileURL,
                            breadcrumbPath: crumb,
                            sizeBytes: fSize,
                            category: .downloads,
                            kindFilter: classifyKindFilter(ext: ext),
                            sizeFilter: classifySizeFilter(bytes: fSize),
                            lastAccessDate: modDate,
                            iconType: classifyIconBadge(ext: ext)
                        )
                    )
                }

                // 2. Large unopened files: >= 50 MiB and >= 365 days since last access, or >= 20 MB as a fallback
                if fSize >= 20_000_000 {
                    let crumb = makeBreadcrumb(for: fileURL, home: home, userName: userName)
                    let item = FileReviewItem(
                        name: name,
                        url: fileURL,
                        breadcrumbPath: crumb,
                        sizeBytes: fSize,
                        category: .largeUnopened,
                        kindFilter: classifyKindFilter(ext: ext),
                        sizeFilter: classifySizeFilter(bytes: fSize),
                        lastAccessDate: modDate,
                        iconType: classifyIconBadge(ext: ext)
                    )
                    allLargeItems.append(item)
                    if fSize >= 52_428_800 && accessAgeSeconds >= 31_536_000.0
                        && !Self.ignoredDuplicateExtensions.contains(ext)
                    {
                        oldLargeItems.append(item)
                    }
                }

                // Leave out the excluded extensions for duplicates and look-alike photos
                guard findingDuplicatesAndLookalikePhotos, !Self.ignoredDuplicateExtensions.contains(ext) else {
                    continue
                }

                // 3. Candidate duplicates: >= 100 KiB (102,400 B)
                if fSize >= 102_400 {
                    sizeBuckets[fSize, default: []].append(fileURL)
                }

                // 4. Candidate look-alike photos: >= 100 KiB with an image extension
                if fSize >= 102_400 && Self.supportedImageExtensions.contains(ext) {
                    let crumb = makeBreadcrumb(for: fileURL, home: home, userName: userName)
                    candidateImages.append(
                        FileReviewItem(
                            name: name,
                            url: fileURL,
                            breadcrumbPath: crumb,
                            sizeBytes: fSize,
                            category: .lookalikePhotos,
                            kindFilter: .other,
                            sizeFilter: .small,
                            lastAccessDate: modDate,
                            iconType: .image
                        )
                    )
                }
            }
        }

        // A cancelled scan stops before the hashes; the screen that cancelled it drops what it returns.
        guard !Task.isCancelled else {
            return FileReviewScanResult(
                largeUnopenedItems: [], duplicateGroups: [], lookalikePhotoGroups: [], downloadItems: [])
        }
        if findingDuplicatesAndLookalikePhotos {
            onProgress("Comparing file hashes & photo similarity...", 0.85)
        }

        // Large unopened files: the year-old files of >= 50 MiB when there are any; otherwise all files of >= 20 MB
        let selectedLargePool = oldLargeItems.isEmpty ? allLargeItems : oldLargeItems
        var seenLargePaths: Set<String> = []
        let largeItems =
            selectedLargePool
            .filter { seenLargePaths.insert($0.url.standardizedFileURL.path).inserted }
            .sorted { $0.sizeBytes > $1.sizeBytes }

        var allDupGroups: [DuplicateGroup] = []
        var newDupGroups: [DuplicateGroup] = []
        var allSimGroups: [LookalikePhotoGroup] = []
        var recentSimGroups: [LookalikePhotoGroup] = []
        if findingDuplicatesAndLookalikePhotos {
            // Duplicates: build all duplicate groups (regular files + `.app` bundles), then keep the new ones
            // (a copy from the last 90 days)
            (allDupGroups, newDupGroups) = buildAllAndNewDuplicateGroups(
                from: sizeBuckets,
                appBundles: discoveredAppBundles,
                home: home,
                userName: userName,
                now: now
            )
            // Look-alike photos: build all groups, then keep the recent ones (last 30 days, top 10 by size)
            (allSimGroups, recentSimGroups) = buildAllAndRecentLookalikePhotoGroups(
                discovered: candidateImages,
                now: now
            )
        }
        let dupGroups = newDupGroups.isEmpty ? allDupGroups : newDupGroups
        let simGroups = recentSimGroups.isEmpty ? allSimGroups : recentSimGroups

        // Downloads: prefer the browser's download history, falling back to a scan of the `Downloads` folder
        let dlItems: [FileReviewItem]
        if let chromeItems = scanChromeDownloadHistory(roots: roots, home: home, userName: userName),
            !chromeItems.isEmpty
        {
            dlItems = chromeItems
        } else {
            dlItems = folderDownloads.sorted { $0.sizeBytes > $1.sizeBytes }
        }

        // Total sortable files across all 4 scanners, the count File Review's summary gives:
        // sum of all files in all duplicate groups + all look-alike photos + large unopened files + browser downloads
        let allDupFileCount = allDupGroups.reduce(0) { $0 + $1.badgeCount }
        let allSimFileCount = allSimGroups.reduce(0) { $0 + $1.photos.count }
        let totalSortableCount = allDupFileCount + allSimFileCount + largeItems.count + dlItems.count

        onProgress("Ready", 1.0)
        return FileReviewScanResult(
            largeUnopenedItems: largeItems,
            duplicateGroups: dupGroups,
            lookalikePhotoGroups: simGroups,
            downloadItems: dlItems,
            totalSortableFilesCount: totalSortableCount
        )
    }

    public func removeItems(at urls: [URL]) async -> [RemovalOutcome] {
        urls.map { url in
            let standardized = url.standardized
            guard !RemovalGuard.isSystemOrRootProtected(standardized) else {
                return RemovalOutcome(url: url, status: .refused(.protectedLocation))
            }
            let status = trashMover.remove(standardized) {
                Int64(
                    (try? standardized.resourceValues(forKeys: [.totalFileAllocatedSizeKey, .fileSizeKey]))
                        .flatMap { $0.totalFileAllocatedSize ?? $0.fileSize } ?? 0
                )
            }
            return RemovalOutcome(url: url, status: status)
        }
    }

    // MARK: - Ignore Rule Helpers

    private static func shouldIgnoreName(_ lowerName: String) -> Bool {
        if ignoredNamesLower.contains(lowerName) {
            return true
        }
        if lowerName.hasPrefix("credits.")
            || lowerName.hasPrefix("infoplist.")
            || lowerName.hasPrefix("web-inf.")
            || lowerName.hasPrefix("licence.")
            || lowerName.hasPrefix("license.")
        {
            return true
        }
        return false
    }

    // MARK: - Duplicates (size buckets, `.app` bundles, new groups)

    private func buildAllAndNewDuplicateGroups(
        from buckets: [Int64: [URL]],
        appBundles: [URL],
        home: URL,
        userName: String,
        now: Date
    ) -> (all: [DuplicateGroup], fresh: [DuplicateGroup]) {
        var allGroups: [DuplicateGroup] = []
        var freshGroups: [DuplicateGroup] = []
        let cal = Calendar.current
        let freshCutoff =
            cal.date(byAdding: .month, value: -3, to: now)
            ?? cal.date(byAdding: .day, value: -90, to: now)
            ?? now.addingTimeInterval(-90 * 86_400)

        // 1. Regular file size buckets -> a partial SHA-256 to filter -> the whole content's SHA-256 to confirm
        let candidateBuckets = buckets.filter { $0.value.count >= 2 }.sorted { $0.key > $1.key }
        for (fileSize, urls) in candidateBuckets {
            var byHash: [String: [URL]] = [:]
            for url in urls {
                if let digest = fastPartialSHA256(for: url, fileSize: fileSize) {
                    byHash[digest, default: []].append(url)
                }
            }

            // A partial match is only a candidate: a group forms from files whose whole contents are equal.
            let sameContent = byHash.values.filter { $0.count >= 2 }.flatMap { groupedByWholeContent($0) { $0 } }
            for matchingURLs in sameContent {
                let sortedURLs = matchingURLs.sorted { $0.path < $1.path }
                guard let firstURL = sortedURLs.first else { continue }
                let ext = firstURL.pathExtension.lowercased()
                let icon = classifyIconBadge(ext: ext)
                let kFilter = classifyKindFilter(ext: ext)
                let sFilter = classifySizeFilter(bytes: fileSize)

                let copies: [FileReviewItem] = sortedURLs.map { u in
                    let vals = try? u.resourceValues(forKeys: [
                        .contentModificationDateKey,
                        .creationDateKey,
                        .addedToDirectoryDateKey,
                    ])
                    let freshDate = max(
                        vals?.contentModificationDate ?? .distantPast,
                        vals?.creationDate ?? .distantPast,
                        vals?.addedToDirectoryDate ?? .distantPast
                    )
                    let displayDate = freshDate == .distantPast ? now : freshDate
                    return FileReviewItem(
                        name: u.lastPathComponent,
                        url: u,
                        breadcrumbPath: makeBreadcrumb(for: u, home: home, userName: userName),
                        sizeBytes: fileSize,
                        category: .duplicates,
                        kindFilter: kFilter,
                        sizeFilter: sFilter,
                        lastAccessDate: displayDate,
                        iconType: icon
                    )
                }

                let group = DuplicateGroup(
                    title: firstURL.lastPathComponent,
                    totalSizeBytes: fileSize * Int64(copies.count),
                    badgeCount: copies.count,
                    iconType: icon,
                    copies: copies
                )
                allGroups.append(group)

                // New duplicates: if any copy was created, added, or modified in the last 3 months,
                // the duplicate group is kept in new duplicates (with all its copies).
                if copies.contains(where: { $0.lastAccessDate >= freshCutoff }) {
                    freshGroups.append(group)
                }
            }
        }

        // 2. `.app` bundle duplicates, grouped by the hash of the bundle executable
        var appBySignature: [String: [(url: URL, sizeBytes: Int64, modDate: Date, executable: URL)]] = [:]
        // A signature starts with the bundle's name, lowercased, and only signatures two bundles share form a group: a
        // bundle whose name no other bundle has is not read.
        var bundlesByName: [String: Int] = [:]
        for bundleURL in appBundles {
            bundlesByName[bundleURL.lastPathComponent.lowercased(), default: 0] += 1
        }
        for bundleURL in appBundles where bundlesByName[bundleURL.lastPathComponent.lowercased(), default: 0] >= 2 {
            guard
                let (sig, bundleBytes, modDate, executable) = computeAppBundleSignature(
                    bundleURL: bundleURL, fallbackDate: now),
                bundleBytes >= 102_400
            else { continue }
            appBySignature[sig, default: []].append((bundleURL, bundleBytes, modDate, executable))
        }

        // Copies of an app share their name and their executable's whole content.
        let sameApps = appBySignature.values.filter { $0.count >= 2 }.flatMap {
            groupedByWholeContent($0) { $0.executable }
        }
        for matchingBundles in sameApps {
            let sorted = matchingBundles.sorted { $0.url.path < $1.url.path }
            let unitSize = sorted[0].sizeBytes
            let copies: [FileReviewItem] = sorted.map { entry in
                let rVals = try? entry.url.resourceValues(forKeys: [.creationDateKey, .addedToDirectoryDateKey])
                let bDate = max(
                    entry.modDate,
                    rVals?.creationDate ?? .distantPast,
                    rVals?.addedToDirectoryDate ?? .distantPast
                )
                return FileReviewItem(
                    name: entry.url.lastPathComponent,
                    url: entry.url,
                    breadcrumbPath: makeBreadcrumb(for: entry.url, home: home, userName: userName),
                    sizeBytes: unitSize,
                    category: .duplicates,
                    kindFilter: .other,
                    sizeFilter: classifySizeFilter(bytes: unitSize),
                    lastAccessDate: bDate == .distantPast ? entry.modDate : bDate,
                    iconType: .app
                )
            }
            let group = DuplicateGroup(
                title: copies[0].name,
                totalSizeBytes: unitSize * Int64(copies.count),
                badgeCount: copies.count,
                iconType: .app,
                copies: copies
            )
            allGroups.append(group)

            if copies.contains(where: { $0.lastAccessDate >= freshCutoff }) {
                freshGroups.append(group)
            }
        }

        return (
            allGroups.sorted { $0.totalSizeBytes > $1.totalSizeBytes },
            freshGroups.sorted { $0.totalSizeBytes > $1.totalSizeBytes }
        )
    }

    /// A bundle's name, lowercased, with its executable's partial SHA-256, the bytes of its regular files, its date and
    /// its executable.
    private func computeAppBundleSignature(bundleURL: URL, fallbackDate: Date) -> (String, Int64, Date, URL)? {
        let fm = FileManager.default
        let plistURL = bundleURL.appendingPathComponent("Contents/Info.plist")
        guard
            let plistData = try? Data(contentsOf: plistURL),
            let info = try? PropertyListSerialization.propertyList(from: plistData, options: [], format: nil)
                as? [String: Any],
            let execName = (info["CFBundleExecutable"] as? String) ?? (info["CFBundleName"] as? String)
        else { return nil }

        let execURL = bundleURL.appendingPathComponent("Contents/MacOS").appendingPathComponent(execName)
        guard
            let execVals = try? execURL.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey]),
            let execSize = execVals.fileSize.map(Int64.init),
            execSize > 0,
            let execHash = fastPartialSHA256(for: execURL, fileSize: execSize)
        else { return nil }

        // Sum regular files inside the `.app` bundle
        var totalSize: Int64 = 0
        if let enumerator = fm.enumerator(
            at: bundleURL,
            includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey, .isSymbolicLinkKey],
            options: []
        ) {
            while let u = enumerator.nextObject() as? URL {
                guard
                    let v = try? u.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey, .isSymbolicLinkKey]),
                    v.isSymbolicLink != true,
                    v.isRegularFile == true,
                    let sz = v.fileSize.map(Int64.init)
                else { continue }
                totalSize += sz
            }
        }
        let modDate =
            (try? bundleURL.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate)
            ?? execVals.contentModificationDate
            ?? fallbackDate
        return ("\(bundleURL.lastPathComponent.lowercased()):\(execHash)", max(totalSize, execSize), modDate, execURL)
    }

    /// `items` grouped by the whole content of each one's `file`: each group holds two or more items whose files'
    /// bytes are all equal; an item whose file cannot be read is left out.
    private func groupedByWholeContent<Item>(_ items: [Item], file: (Item) -> URL) -> [[Item]] {
        var byDigest: [SHA256.Digest: [Item]] = [:]
        for item in items {
            if let digest = wholeSHA256(for: file(item)) {
                byDigest[digest, default: []].append(item)
            }
        }
        return byDigest.values.filter { $0.count >= 2 }
    }

    /// The SHA-256 of `url`'s whole content, read 1 MiB at a time; nil when it cannot be read, or once the scan is
    /// cancelled.
    private func wholeSHA256(for url: URL) -> SHA256.Digest? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        var hasher = SHA256()
        do {
            while let chunk = try handle.read(upToCount: 1 << 20), !chunk.isEmpty {
                if Task.isCancelled { return nil }
                hasher.update(data: chunk)
            }
        } catch {
            return nil
        }
        return hasher.finalize()
    }

    private func fastPartialSHA256(for url: URL, fileSize: Int64) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }

        var hasher = SHA256()
        var sizeLE = fileSize.littleEndian
        withUnsafeBytes(of: &sizeLE) { hasher.update(bufferPointer: $0) }

        let chunkSize = 64 * 1024
        if let headData = try? handle.read(upToCount: chunkSize) {
            hasher.update(data: headData)
        } else {
            return nil
        }

        if fileSize > Int64(chunkSize * 2) {
            let midOffset = UInt64(fileSize / 2)
            if (try? handle.seek(toOffset: midOffset)) != nil,
                let midData = try? handle.read(upToCount: chunkSize)
            {
                hasher.update(data: midData)
            }
            let tailOffset = UInt64(fileSize - Int64(chunkSize))
            if (try? handle.seek(toOffset: tailOffset)) != nil,
                let tailData = try? handle.read(upToCount: chunkSize)
            {
                hasher.update(data: tailData)
            }
        }

        let digest = hasher.finalize()
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    // MARK: - Look-alike Photos (perceptual hashes, recent groups)

    private func buildAllAndRecentLookalikePhotoGroups(
        discovered: [FileReviewItem],
        now: Date
    ) -> (all: [LookalikePhotoGroup], recent: [LookalikePhotoGroup]) {
        guard discovered.count >= 2 else { return ([], []) }

        let df = DateFormatter()
        df.dateFormat = "MMM d, yyyy"
        let cal = Calendar.current
        let recentCutoff = cal.date(byAdding: .day, value: -30, to: now) ?? now.addingTimeInterval(-30 * 86_400)

        // 1. Decodable images: perceptual clustering, which groups identical photos with similar ones

        // 2. Compute 256-bit perceptual difference hash (4 x UInt64 words) for decodable images, several at a time
        struct HashedImage {
            let item: FileReviewItem
            let dHash: [UInt64]?
            /// The image's folder and the stem of its name, made once, for images without a hash.
            let folder: String
            let stem: String
        }

        let hashes = Self.perceptualHashes(for: discovered.map(\.url), width: Self.hashingWidth)
        let hashed: [HashedImage] = zip(discovered, hashes).map { item, dh in
            HashedImage(
                item: item, dHash: dh, folder: item.url.deletingLastPathComponent().path,
                stem: normalizedImageStem(item.name))
        }

        // 3. Cluster images by perceptual similarity (`Hamming distance <= 15` across 256 bits)
        // or fallback to same directory + normalized stem for synthetic test files without decodable bitmaps
        var clusters: [[HashedImage]] = []
        for entry in hashed {
            var matchedIdx: Int? = nil
            for idx in clusters.indices {
                if let h1 = entry.dHash {
                    // Compare against any photo already in the cluster
                    let foundMatch = clusters[idx].contains { member in
                        guard let h2 = member.dHash else { return false }
                        var dist = 0
                        for i in 0..<4 {
                            dist += (h1[i] ^ h2[i]).nonzeroBitCount
                            if dist > 15 { return false }
                        }
                        return true
                    }
                    if foundMatch {
                        matchedIdx = idx
                        break
                    }
                } else {
                    let rep = clusters[idx][0]
                    if entry.folder == rep.folder && entry.stem == rep.stem {
                        matchedIdx = idx
                        break
                    }
                }
            }
            if let matchedIdx {
                clusters[matchedIdx].append(entry)
            } else {
                clusters.append([entry])
            }
        }

        var allGroups: [LookalikePhotoGroup] = []
        var recentGroups: [LookalikePhotoGroup] = []

        for cluster in clusters where cluster.count >= 2 {
            let photos = cluster.map(\.item).sorted { $0.sizeBytes > $1.sizeBytes }
            let totalBytes = photos.reduce(Int64(0)) { $0 + $1.sizeBytes }
            let dateStr = df.string(from: photos[0].lastAccessDate)
            let group = LookalikePhotoGroup(
                title: photos[0].name,
                dateLabel: dateStr,
                totalSizeBytes: totalBytes,
                photos: photos
            )
            allGroups.append(group)

            if photos.contains(where: { $0.lastAccessDate >= recentCutoff }) {
                recentGroups.append(group)
            }
        }

        let sortedAll = allGroups.sorted { $0.totalSizeBytes > $1.totalSizeBytes }
        // The 10 most recent look-alike photo groups holding photos from the past 30 days are kept
        let sortedRecent = Array(recentGroups.sorted { $0.totalSizeBytes > $1.totalSizeBytes }.prefix(10))
        return (sortedAll, sortedRecent)
    }

    /// How many photos a scan hashes at once: one fewer than the cores, so one is left to the rest of the Mac, and at
    /// most four.
    private static var hashingWidth: Int {
        min(4, max(1, ProcessInfo.processInfo.activeProcessorCount - 1))
    }

    /// Each image's 256-bit dHash, in the order given; nil where an image cannot be decoded or is too small. Up to
    /// `width` workers hash at once: worker `w` takes the images at `w`, `w + workers` and so on, and writes each hash
    /// into its own slot, so the result is the one hashing them one at a time gives.
    nonisolated static func perceptualHashes(for urls: [URL], width: Int) -> [[UInt64]?] {
        var hashes = [[UInt64]?](repeating: nil, count: urls.count)
        let workers = min(max(1, width), urls.count)
        guard workers > 0 else { return hashes }
        hashes.withUnsafeMutableBufferPointer { buffer in
            let slots = HashSlots(buffer: buffer)
            DispatchQueue.concurrentPerform(iterations: workers) { worker in
                var index = worker
                while index < urls.count {
                    slots.buffer[index] = perceptualDHash256(for: urls[index])
                    index += workers
                }
            }
        }
        return hashes
    }

    /// The slots `perceptualHashes(for:width:)` writes; each worker writes only its own indices, so no two writes meet.
    private struct HashSlots: @unchecked Sendable {
        let buffer: UnsafeMutableBufferPointer<[UInt64]?>
    }

    /// The image's 256-bit difference hash: a 17×16 grayscale grid, one bit for each pixel brighter than its right-hand
    /// neighbour, four rows to a word. Nil when the image cannot be decoded, or is under 64 pixels on its long side or
    /// 16 on its short side.
    nonisolated static func perceptualDHash256(for url: URL) -> [UInt64]? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
            let image = CGImageSourceCreateImageAtIndex(source, 0, nil)
        else { return nil }

        let width = image.width
        let height = image.height
        guard max(width, height) >= 64, min(width, height) >= 16 else { return nil }

        let gridW = 17
        let gridH = 16
        var pixels = [UInt8](repeating: 0, count: gridW * gridH)
        let colorSpace = CGColorSpaceCreateDeviceGray()

        let drew = pixels.withUnsafeMutableBytes { ptr -> Bool in
            guard
                let baseAddress = ptr.baseAddress,
                let ctx = CGContext(
                    data: baseAddress,
                    width: gridW,
                    height: gridH,
                    bitsPerComponent: 8,
                    bytesPerRow: gridW,
                    space: colorSpace,
                    bitmapInfo: CGImageAlphaInfo.none.rawValue
                )
            else { return false }
            ctx.interpolationQuality = .low
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: gridW, height: gridH))
            return true
        }
        guard drew else { return nil }

        var h = [UInt64](repeating: 0, count: 4)
        for row in 0..<16 {
            var rowBits: UInt16 = 0
            let rowOffset = row * gridW
            for col in 0..<16 {
                if pixels[rowOffset + col] > pixels[rowOffset + col + 1] {
                    rowBits |= (1 << col)
                }
            }
            let wordIdx = row / 4
            let shift = (row % 4) * 16
            h[wordIdx] |= (UInt64(rowBits) << shift)
        }
        return h
    }

    // MARK: - Browser Downloads (Chrome's download history)

    private func scanChromeDownloadHistory(roots: [URL], home: URL, userName: String) -> [FileReviewItem]? {
        guard
            let chromeRoot = roots.lazy
                .map({ $0.appendingPathComponent("Library/Application Support/Google/Chrome") })
                .first(where: { FileManager.default.fileExists(atPath: $0.path) })
        else { return nil }
        guard
            let profileDirs = try? FileManager.default.contentsOfDirectory(
                at: chromeRoot,
                includingPropertiesForKeys: [.isDirectoryKey],
                options: [.skipsHiddenFiles]
            )
        else { return nil }

        // Read Chrome profile display names from `Local State` (`profile.info_cache`)
        var profileDisplayNames: [String: String] = [:]
        let localStateURL = chromeRoot.appendingPathComponent("Local State")
        if let data = try? Data(contentsOf: localStateURL),
            let rootObj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let profileObj = rootObj["profile"] as? [String: Any],
            let infoCache = profileObj["info_cache"] as? [String: Any]
        {
            for (dirName, rawInfo) in infoCache {
                if let info = rawInfo as? [String: Any],
                    let name = info["name"] as? String,
                    !name.isEmpty
                {
                    profileDisplayNames[dirName] = name
                }
            }
        }

        var seenPaths: Set<String> = []
        var items: [FileReviewItem] = []

        for profDir in profileDirs.sorted(by: { $0.lastPathComponent > $1.lastPathComponent }) {
            let historyURL = profDir.appendingPathComponent("History")
            guard FileManager.default.fileExists(atPath: historyURL.path) else { continue }
            let profileName = profileDisplayNames[profDir.lastPathComponent] ?? profDir.lastPathComponent
            let tempDB = FileManager.default.temporaryDirectory.appendingPathComponent(
                "clarify_chrome_\(UUID().uuidString).sqlite"
            )
            defer { try? FileManager.default.removeItem(at: tempDB) }
            guard (try? FileManager.default.copyItem(at: historyURL, to: tempDB)) != nil else { continue }

            var db: OpaquePointer?
            guard sqlite3_open_v2(tempDB.path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else {
                if let db { sqlite3_close(db) }
                continue
            }
            defer { sqlite3_close(db) }

            var stmt: OpaquePointer?
            let sql = "SELECT current_path, start_time, end_time, received_bytes, total_bytes FROM downloads"
            if sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK {
                while sqlite3_step(stmt) == SQLITE_ROW {
                    guard let cStr = sqlite3_column_text(stmt, 0) else { continue }
                    let path = String(cString: cStr)
                    guard !path.isEmpty, seenPaths.insert(path).inserted else { continue }
                    let fileURL = URL(fileURLWithPath: path)
                    guard
                        let vals = try? fileURL.resourceValues(forKeys: [
                            .fileSizeKey, .totalFileAllocatedSizeKey, .contentModificationDateKey,
                            .isRegularFileKey, .isSymbolicLinkKey,
                        ]),
                        vals.isSymbolicLink != true,
                        vals.isRegularFile == true
                    else { continue }
                    let logSize = Int64(vals.fileSize ?? vals.totalFileAllocatedSize ?? 0)
                    let md = MDItemCreateWithURL(kCFAllocatorDefault, fileURL as CFURL)
                    var physSize: Int64? = nil
                    if let md {
                        if let val = MDItemCopyAttribute(md, "kMDItemPhysicalSize" as CFString) as? NSNumber {
                            physSize = val.int64Value
                        }
                    }
                    let size = physSize ?? logSize
                    guard size > 0 else { continue }
                    let ext = fileURL.pathExtension.lowercased()
                    items.append(
                        FileReviewItem(
                            name: fileURL.lastPathComponent,
                            url: fileURL,
                            breadcrumbPath: makeBreadcrumb(for: fileURL, home: home, userName: userName),
                            sizeBytes: size,
                            category: .downloads,
                            kindFilter: classifyKindFilter(ext: ext),
                            sizeFilter: classifySizeFilter(bytes: size),
                            lastAccessDate: vals.contentModificationDate ?? Date(),
                            iconType: classifyIconBadge(ext: ext),
                            sourceProfile: profileName
                        )
                    )
                }
                sqlite3_finalize(stmt)
            }
        }

        return items.sorted { $0.sizeBytes > $1.sizeBytes }
    }

    private func normalizedImageStem(_ fileName: String) -> String {
        let base = (fileName as NSString).deletingPathExtension.lowercased()
        let trimmed = base.replacingOccurrences(
            of: #"[ _\-()0-9]+$"#,
            with: "",
            options: .regularExpression
        )
        return trimmed.isEmpty ? String(base.prefix(6)) : trimmed
    }

    // MARK: - Classification Helpers

    private func makeBreadcrumb(for url: URL, home: URL, userName: String) -> String {
        let dirPath = url.deletingLastPathComponent().path
        let homePath = home.path
        if dirPath.hasPrefix(homePath) {
            let rel = String(dirPath.dropFirst(homePath.count)).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            if rel.isEmpty { return userName }
            let parts = rel.split(separator: "/").map(String.init)
            return ([userName] + parts).joined(separator: " › ")
        }
        return dirPath.trimmingCharacters(in: CharacterSet(charactersIn: "/")).replacingOccurrences(
            of: "/", with: " › ")
    }

    private static let archiveExtensions: Set<String> = ["zip", "rar", "tar", "gz", "tgz", "7z", "bz2"]
    private static let documentExtensions: Set<String> = [
        "pdf", "sql", "csv", "doc", "docx", "xls", "xlsx", "ppt", "pptx", "txt", "md", "json",
    ]

    private func classifyKindFilter(ext: String) -> FileReviewKindFilter {
        if Self.archiveExtensions.contains(ext) {
            return .archives
        } else if Self.documentExtensions.contains(ext) {
            return .documents
        }
        return .other
    }

    private func classifySizeFilter(bytes: Int64) -> FileReviewSizeFilter {
        if bytes >= 1_000_000_000 {
            return .huge
        } else if bytes >= 500_000_000 {
            return .average
        }
        return .small
    }

    private func classifyIconBadge(ext: String) -> FileReviewItem.IconBadgeType {
        switch ext {
        case "rar": return .rar
        case "zip": return .zip
        case "gz", "tgz", "tar": return .gz
        case "dmg", "iso", "pkg": return .dmg
        case "sql": return .sql
        case "csv": return .csv
        case "mp4", "mov", "mkv": return .video
        case "app": return .app
        case "png", "jpg", "jpeg", "heic", "webp": return .image
        default: return .genericDoc
        }
    }
}
