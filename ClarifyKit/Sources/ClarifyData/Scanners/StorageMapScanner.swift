import ClarifyDomain
@preconcurrency import Darwin
import Foundation

// MARK: - Thread-Safe Progress & Hardlink State

private final class BulkScanContext: @unchecked Sendable {
    private var countLock = os_unfair_lock()
    private var inodeLock = os_unfair_lock()
    private var scannedItems: Int = 0
    private var lastReportedItems: Int = 0
    private var lastReportTime: CFAbsoluteTime = 0
    private var visitedHardlinks: Set<HardLink> = []
    let scaleItems: Double
    /// Whether the walk stops once its task is cancelled: a scan's does, a drill-down's and a removal's measure do not.
    let stopsWhenCancelled: Bool
    let onProgress: @Sendable (String, Double, Int) -> Void
    /// The scan's date formatter, made once for all its folders. A DateFormatter may be used from several threads at
    /// once, though it is not Sendable.
    let dateFormatter = StorageMapScanner.makeDateFormatter()

    init(
        scaleItems: Double = 1_400_000.0,
        stopsWhenCancelled: Bool = false,
        onProgress: @Sendable @escaping (String, Double, Int) -> Void
    ) {
        self.scaleItems = max(scaleItems, 500.0)
        self.stopsWhenCancelled = stopsWhenCancelled
        self.onProgress = onProgress
    }

    /// Whether the walk should stop now: it stops when cancelled and its task is.
    var isStopped: Bool {
        stopsWhenCancelled && Task.isCancelled
    }

    /// A file with more than one link, by its volume and its inode: inodes repeat across volumes, and a scan of `/`
    /// crosses the system and data volumes.
    private struct HardLink: Hashable {
        let device: dev_t
        let inode: UInt64
    }

    /// Registers a file with `nlink > 1`. Returns `true` if this file, on this volume, has NOT been seen before.
    func registerHardlink(device: dev_t, inode: UInt64) -> Bool {
        guard inode != 0 else { return true }
        os_unfair_lock_lock(&inodeLock)
        let inserted = visitedHardlinks.insert(HardLink(device: device, inode: inode)).inserted
        os_unfair_lock_unlock(&inodeLock)
        return inserted
    }

    func recordItems(_ delta: Int, currentPath: String) {
        guard delta > 0 else { return }
        let now = CFAbsoluteTimeGetCurrent()
        var shouldReport = false
        var snapshotItems = 0

        os_unfair_lock_lock(&countLock)
        scannedItems += delta
        if (now - lastReportTime) >= 0.05 || (scannedItems - lastReportedItems) >= 4_000 {
            lastReportTime = now
            lastReportedItems = scannedItems
            snapshotItems = scannedItems
            shouldReport = true
        }
        os_unfair_lock_unlock(&countLock)

        if shouldReport {
            // Smooth asymptotic progress curve that advances steadily from 4% to 96%
            let rawProgress = 1.0 - exp(-Double(snapshotItems) / scaleItems)
            let fraction = min(0.96, max(0.04, rawProgress))
            onProgress(currentPath, fraction, snapshotItems)
        }
    }

    func currentItemCount() -> Int {
        os_unfair_lock_lock(&countLock)
        let value = scannedItems
        os_unfair_lock_unlock(&countLock)
        return value
    }
}

// MARK: - StorageMapScanner

public actor StorageMapScanner {
    /// Virtual mounts, firmlink loops, and synthesized root directories to skip so APFS volumes are never double-counted.
    nonisolated private static let skippedSystemPaths: Set<String> = [
        "/dev",
        "/Volumes",
        "/System/Volumes/Data",
        "/System/Volumes/Preboot",
        "/System/Volumes/VM",
        "/System/Volumes/Update",
        "/System/Volumes/BaseSystem",
        "/System/Volumes/Hardware",
        "/System/Volumes/Recovery",
        "/System/Volumes/iSCPreboot",
        "/System/Volumes/xarts",
        "/System/Volumes/FieldService",
        "/System/Volumes/FieldServiceDiagnostic",
        "/System/Volumes/FieldServiceRepair",
        "/net",
        "/home",
        "/cores",
    ]

    nonisolated private static let skippedMetadataNames: Set<String> = [
        ".DS_Store",
        ".localized",
        ".Spotlight-V100",
        ".fseventsd",
        ".DocumentRevisions-V100",
        ".TemporaryItems",
        ".vol",
        ".file",
        ".nofollow",
        ".resolve",
        ".VolumeIcon.icns",
    ]

    nonisolated private static let packageExtensions: Set<String> = [
        "app", "framework", "bundle", "plugin", "kext", "xcodeproj", "xcworkspace",
        "photoslibrary", "musiclibrary", "tvlibrary", "imovielibrary", "fcpbundle",
        "logicx", "band", "playground", "qlgenerator", "mdimporter", "prefpane",
        "saver", "wdgt", "appex", "xpc", "xcarchive",
    ]

    private let trashMover: TrashMover

    public init() {
        self.init(trashMover: .live)
    }

    /// A scanner that trashes through `trashMover`, for the tests.
    init(trashMover: TrashMover) {
        self.trashMover = trashMover
    }

    /// Moves explicitly selected Storage Map URLs to the user's Trash if allowed by `SafetyExclusionPolicy`, a link as
    /// it is rather than its target, and says what happened to each.
    public func removeItems(at urls: [URL]) async -> [RemovalOutcome] {
        urls.map { url in
            guard !RemovalGuard.isSystemOrRootProtected(url) else {
                return RemovalOutcome(url: url, status: .refused(.protectedLocation))
            }
            let status = trashMover.remove(url, skippingLinks: false) { Self.measureEntryBytes(at: url) }
            return RemovalOutcome(url: url, status: status)
        }
    }

    nonisolated private static func measureEntryBytes(at url: URL) -> Int64 {
        if let vals = try? url.resourceValues(forKeys: [
            .isDirectoryKey, .isSymbolicLinkKey, .totalFileAllocatedSizeKey, .fileAllocatedSizeKey, .fileSizeKey,
        ]) {
            if vals.isDirectory != true || vals.isSymbolicLink == true {
                return Int64(vals.totalFileAllocatedSize ?? vals.fileAllocatedSize ?? vals.fileSize ?? 0)
            }
        }
        let dummy = BulkScanContext(scaleItems: 100_000) { _, _, _ in }
        return measureSubtreeBulkIterative(rootDirPath: url.path, context: dummy).0
    }

    nonisolated public func queryVolumeMetrics() -> VolumeMetrics? {
        Self.queryVolumeMetrics()
    }

    /// The volume's own name and capacity at `url`, the startup disk's by default; nil when the total or the free
    /// space cannot be read, never a figure made up for it (ADR-CLARIFY-2026-10-29-004). A volume with no name goes by
    /// its path.
    nonisolated public static func queryVolumeMetrics(at url: URL = URL(fileURLWithPath: "/")) -> VolumeMetrics? {
        guard
            let values = try? url.resourceValues(forKeys: [
                .volumeNameKey,
                .volumeTotalCapacityKey,
                .volumeAvailableCapacityForImportantUsageKey,
                .volumeAvailableCapacityKey,
            ]),
            let totalCapacity = values.volumeTotalCapacity
        else { return nil }
        let free: Int64
        if let importantFree = values.volumeAvailableCapacityForImportantUsage, importantFree > 0 {
            free = importantFree
        } else if let standardFree = values.volumeAvailableCapacity {
            free = Int64(standardFree)
        } else {
            return nil
        }
        let total = Int64(totalCapacity)
        return VolumeMetrics(
            volumeName: values.volumeName ?? url.path,
            totalBytes: total,
            usedBytes: max(0, total - free),
            freeBytes: free
        )
    }

    /// Queries the APFS opportunistic used bytes (`total - volumeAvailableCapacityForOpportunisticUsage`),
    /// which includes purgeable/system container allocations reported at the root volume header.
    nonisolated private static func queryOpportunisticUsedBytes(at url: URL) -> Int64 {
        guard
            let values = try? url.resourceValues(forKeys: [
                .volumeTotalCapacityKey,
                .volumeAvailableCapacityForOpportunisticUsageKey,
            ]),
            let total = values.volumeTotalCapacity,
            let oppFree = values.volumeAvailableCapacityForOpportunisticUsage,
            oppFree >= 0
        else {
            return 0
        }
        return max(0, Int64(total) - oppFree)
    }

    /// Builds a real hierarchical disk tree starting at `rootURL` with no artificial item limits and zero blocking waits.
    public func buildDiskTree(
        rootURL: URL,
        maxDepth: Int = 3,
        onProgress: @Sendable @escaping (String, Double, Int) -> Void
    ) async -> StorageMapNode {
        if rootURL.path == "/" {
            let context = BulkScanContext(scaleItems: 1_400_000.0, stopsWhenCancelled: true, onProgress: onProgress)
            let rootNode = await Self.scanRootVolumeBulk(at: rootURL, context: context)
            onProgress(rootURL.path, 1.0, max(context.currentItemCount(), rootNode.itemCount, 1))
            return rootNode
        } else {
            let context = BulkScanContext(scaleItems: 120_000.0, stopsWhenCancelled: true, onProgress: onProgress)
            let effectiveDepth = max(maxDepth, 1)
            let rootNode = await Self.scanDirectoryTreeBulk(
                at: rootURL,
                currentDepth: 0,
                maxDepth: effectiveDepth,
                includeZeroByteItems: true,
                context: context
            )
            onProgress(rootURL.path, 1.0, max(context.currentItemCount(), rootNode.itemCount, 1))
            return rootNode
        }
    }

    /// Lazily scans and returns immediate children for any directory node when the user drills down into it.
    public func loadChildren(for node: StorageMapNode) async -> [StorageMapNode] {
        if !node.children.isEmpty {
            return node.children
        }
        guard node.isDirectory, !node.isSmallerCluster else {
            return []
        }

        let context = BulkScanContext(scaleItems: 100_000.0) { _, _, _ in }
        let expanded = await Self.scanDirectoryTreeBulk(
            at: node.url,
            currentDepth: 0,
            maxDepth: 2,
            includeZeroByteItems: true,
            context: context
        )
        return expanded.children
    }

    // MARK: - Root Volume (`/`) Full Parallel Scanner

    @concurrent
    nonisolated private static func scanRootVolumeBulk(
        at rootURL: URL,
        context: BulkScanContext
    ) async -> StorageMapNode {
        let df = context.dateFormatter
        let rootModDate =
            (try? rootURL.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? Date()
        let rootNode = StorageMapNode(
            url: rootURL,
            name: (try? rootURL.resourceValues(forKeys: [.volumeNameKey]).volumeName) ?? rootURL.path,
            isDirectory: true,
            subtitleKind: "Startup Disk",
            modifiedDateString: df.string(from: rootModDate)
        )

        let entries = readDirectoryEntriesBulk(atPath: rootURL.path, context: context)

        let rawChildren = await withTaskGroup(of: StorageMapNode?.self, returning: [StorageMapNode].self) { group in
            for entry in entries {
                if skippedMetadataNames.contains(entry.name) || entry.name.hasPrefix(".") {
                    continue
                }
                let childPath = "/\(entry.name)"
                if skippedSystemPaths.contains(childPath) {
                    continue
                }
                // Skip root-level symlinks (/etc -> private/etc, /tmp -> private/tmp, /var -> private/var)
                if entry.objType == VLNK.rawValue {
                    continue
                }

                let childURL = URL(fileURLWithPath: childPath, isDirectory: entry.objType == VDIR.rawValue)
                let entryName = entry.name

                group.addTask {
                    let depthForTopFolder = entryName == "Users" ? 3 : 2

                    let childNode = await scanDirectoryTreeBulk(
                        at: childURL,
                        currentDepth: 0,
                        maxDepth: depthForTopFolder,
                        includeZeroByteItems: false,
                        context: context
                    )
                    if childNode.isDirectory {
                        childNode.subtitleKind = "System folder"
                    }
                    if childNode.sizeBytes > 0 || !childNode.children.isEmpty {
                        return childNode
                    }
                    return nil
                }
            }

            var collected: [StorageMapNode] = []
            for await child in group {
                if let child {
                    collected.append(child)
                }
            }
            return collected
        }

        rootNode.children = groupAndSortChildren(rawChildren, parentURL: rootURL, dateFormatter: df)
        let childrenSum = rawChildren.reduce(Int64(0)) { $0 + $1.sizeBytes }
        let opportunisticUsed = queryOpportunisticUsedBytes(at: rootURL)
        rootNode.sizeBytes = max(childrenSum, opportunisticUsed)
        rootNode.itemCount = max(rawChildren.reduce(0) { $0 + $1.itemCount }, rootNode.children.count)
        return rootNode
    }

    // MARK: - Hierarchical Tree + Iterative Bulk Subtree Scanner

    private struct BulkDirEntry: Sendable {
        let name: String
        let objType: fsobj_type_t
        let sizeBytes: Int64
        let modTimeSec: time_t
    }

    /// One entry a bulk read returned: its name, volume, type, modification time when it was asked for and file id,
    /// then for a regular file its link count, total size and allocated size.
    private struct BulkAttributes {
        var name = ""
        var objType: fsobj_type_t = 0
        var modTimeSec: time_t = 0
        var deviceID: dev_t = 0
        var fileID: UInt64 = 0
        var linkCount: UInt32 = 1
        var totalSize: Int64 = 0
        var allocSize: Int64 = 0

        /// The bytes a regular file takes: its allocated size, or its length when nothing is allocated.
        var fileBytes: Int64 { allocSize > 0 ? allocSize : totalSize }
    }

    /// The attributes a bulk read asks for; only the tree asks for the modification time.
    nonisolated private static func bulkAttributeList(withModificationTime: Bool) -> attrlist {
        var attrList = attrlist()
        attrList.bitmapcount = u_short(ATTR_BIT_MAP_COUNT)
        attrList.commonattr =
            attrgroup_t(ATTR_CMN_RETURNED_ATTRS)
            | attrgroup_t(ATTR_CMN_NAME)
            | attrgroup_t(ATTR_CMN_DEVID)
            | attrgroup_t(ATTR_CMN_ERROR)
            | attrgroup_t(ATTR_CMN_OBJTYPE)
            | (withModificationTime ? attrgroup_t(ATTR_CMN_MODTIME) : 0)
            | attrgroup_t(ATTR_CMN_FILEID)
        attrList.fileattr =
            attrgroup_t(ATTR_FILE_LINKCOUNT)
            | attrgroup_t(ATTR_FILE_TOTALSIZE)
            | attrgroup_t(ATTR_FILE_ALLOCSIZE)
        return attrList
    }

    /// Reads the open directory `fd` with `getattrlistbulk(2)` into `buffer`, and calls `body` with each entry but those
    /// that returned an error.
    nonisolated private static func forEachBulkEntry(
        fd: Int32,
        attrList: inout attrlist,
        buffer: UnsafeMutableRawPointer,
        bufferSize: Int,
        _ body: (BulkAttributes) -> Void
    ) {
        while true {
            let count = getattrlistbulk(fd, &attrList, buffer, bufferSize, 0)
            if count <= 0 { break }

            var ptr = buffer
            for _ in 0..<count {
                let entryLen = Int(ptr.load(as: UInt32.self))
                if entryLen == 0 { break }
                if let entry = decodeBulkEntry(at: ptr) {
                    body(entry)
                }
                ptr = ptr.advanced(by: entryLen)
            }
        }
    }

    /// The attributes of the entry at `ptr`, in the order the buffer holds them; nil when the entry returned an error.
    nonisolated private static func decodeBulkEntry(at ptr: UnsafeMutableRawPointer) -> BulkAttributes? {
        let returned = ptr.advanced(by: 4).load(as: attribute_set_t.self)
        var offset = 4 + MemoryLayout<attribute_set_t>.size

        if (returned.commonattr & attrgroup_t(ATTR_CMN_ERROR)) != 0 {
            return nil
        }

        var entry = BulkAttributes()
        if (returned.commonattr & attrgroup_t(ATTR_CMN_NAME)) != 0 {
            let nameRef = ptr.advanced(by: offset).loadUnaligned(as: attrreference_t.self)
            let namePtr =
                ptr
                .advanced(by: offset + Int(nameRef.attr_dataoffset))
                .assumingMemoryBound(to: CChar.self)
            entry.name = String(cString: namePtr)
            offset += MemoryLayout<attrreference_t>.size
        }
        if (returned.commonattr & attrgroup_t(ATTR_CMN_DEVID)) != 0 {
            entry.deviceID = ptr.advanced(by: offset).loadUnaligned(as: dev_t.self)
            offset += MemoryLayout<dev_t>.size
        }
        if (returned.commonattr & attrgroup_t(ATTR_CMN_OBJTYPE)) != 0 {
            entry.objType = ptr.advanced(by: offset).loadUnaligned(as: fsobj_type_t.self)
            offset += MemoryLayout<fsobj_type_t>.size
        }
        if (returned.commonattr & attrgroup_t(ATTR_CMN_MODTIME)) != 0 {
            let ts = ptr.advanced(by: offset).loadUnaligned(as: timespec.self)
            entry.modTimeSec = ts.tv_sec
            offset += MemoryLayout<timespec>.size
        }
        if (returned.commonattr & attrgroup_t(ATTR_CMN_FILEID)) != 0 {
            entry.fileID = ptr.advanced(by: offset).loadUnaligned(as: UInt64.self)
            offset += MemoryLayout<UInt64>.size
        }
        if entry.objType == VREG.rawValue {
            if (returned.fileattr & attrgroup_t(ATTR_FILE_LINKCOUNT)) != 0 {
                entry.linkCount = ptr.advanced(by: offset).loadUnaligned(as: UInt32.self)
                offset += MemoryLayout<UInt32>.size
            }
            if (returned.fileattr & attrgroup_t(ATTR_FILE_TOTALSIZE)) != 0 {
                entry.totalSize = Int64(ptr.advanced(by: offset).loadUnaligned(as: off_t.self))
                offset += MemoryLayout<off_t>.size
            }
            if (returned.fileattr & attrgroup_t(ATTR_FILE_ALLOCSIZE)) != 0 {
                entry.allocSize = Int64(ptr.advanced(by: offset).loadUnaligned(as: off_t.self))
            }
        }
        return entry
    }

    /// Reads all immediate entries of `dirPath` in bulk using `getattrlistbulk(2)`.
    nonisolated private static func readDirectoryEntriesBulk(
        atPath dirPath: String,
        context: BulkScanContext
    ) -> [BulkDirEntry] {
        let fd = open(dirPath, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        guard fd >= 0 else { return [] }
        defer { close(fd) }

        var attrList = bulkAttributeList(withModificationTime: true)
        let bufSize = 64 * 1024
        let buf = UnsafeMutableRawPointer.allocate(byteCount: bufSize, alignment: 8)
        defer { buf.deallocate() }

        var results: [BulkDirEntry] = []
        var localItems = 0

        forEachBulkEntry(fd: fd, attrList: &attrList, buffer: buf, bufferSize: bufSize) { entry in
            if entry.name.isEmpty || entry.name == "." || entry.name == ".." {
                return
            }

            var sizeBytes: Int64 = 0
            if entry.objType == VREG.rawValue {
                if entry.linkCount > 1 {
                    sizeBytes =
                        context.registerHardlink(device: entry.deviceID, inode: entry.fileID) ? entry.fileBytes : 0
                } else {
                    sizeBytes = entry.fileBytes
                }
            }

            localItems += 1
            results.append(
                BulkDirEntry(
                    name: entry.name,
                    objType: entry.objType,
                    sizeBytes: sizeBytes,
                    modTimeSec: entry.modTimeSec
                )
            )
        }

        context.recordItems(localItems, currentPath: dirPath)
        return results
    }

    /// Recursively builds a `StorageMapNode` tree down to `maxDepth`, using non-blocking `withTaskGroup` and iterative `measureSubtreeBulk`.
    @concurrent
    nonisolated private static func scanDirectoryTreeBulk(
        at url: URL,
        currentDepth: Int,
        maxDepth: Int,
        includeZeroByteItems: Bool,
        context: BulkScanContext
    ) async -> StorageMapNode {
        let path = url.path
        if skippedSystemPaths.contains(path) {
            return StorageMapNode(url: url, isDirectory: false, sizeBytes: 0)
        }

        var st = stat()
        guard lstat(path, &st) == 0 else {
            return StorageMapNode(url: url, isDirectory: false, sizeBytes: 0)
        }

        let fileType = st.st_mode & S_IFMT
        if fileType == S_IFLNK {
            return StorageMapNode(url: url, isDirectory: false, sizeBytes: 0)
        }

        let df = context.dateFormatter
        let modDate = Date(timeIntervalSince1970: TimeInterval(st.st_mtimespec.tv_sec))
        let modString = df.string(from: modDate)

        if fileType != S_IFDIR {
            let alloc = Int64(st.st_blocks) * 512
            let logical = Int64(st.st_size)
            let size: Int64
            if st.st_nlink > 1 {
                size = context.registerHardlink(device: st.st_dev, inode: st.st_ino) ? (alloc > 0 ? alloc : logical) : 0
            } else {
                size = alloc > 0 ? alloc : logical
            }
            context.recordItems(1, currentPath: path)
            return StorageMapNode(
                url: url,
                isDirectory: false,
                sizeBytes: size,
                itemCount: 1,
                subtitleKind: "Document",
                modifiedDateString: modString
            )
        }

        let ext = url.pathExtension.lowercased()
        if packageExtensions.contains(ext) {
            let (pkgBytes, pkgItems) = measureSubtreeBulkIterative(rootDirPath: path, context: context)
            return StorageMapNode(
                url: url,
                isDirectory: false,
                sizeBytes: pkgBytes,
                itemCount: max(pkgItems, 1),
                subtitleKind: ext == "app" ? "Application" : "Package",
                modifiedDateString: modString
            )
        }

        let node = StorageMapNode(
            url: url,
            isDirectory: true,
            subtitleKind: url.lastPathComponent == "Library" ? "User Library" : "Folder",
            modifiedDateString: modString
        )
        guard !context.isStopped else { return node }

        guard currentDepth < maxDepth else {
            let (leafBytes, leafItems) = measureSubtreeBulkIterative(rootDirPath: path, context: context)
            node.sizeBytes = leafBytes
            node.itemCount = max(leafItems, 1)
            return node
        }

        let entries = readDirectoryEntriesBulk(atPath: path, context: context)
        guard !entries.isEmpty else {
            return node
        }

        var rawChildren: [StorageMapNode] = []
        var subdirsToScan: [URL] = []

        for entry in entries {
            if skippedMetadataNames.contains(entry.name) {
                continue
            }
            if path == "/Users" && entry.name.hasPrefix(".") {
                continue
            }
            let childPath = path == "/" ? "/\(entry.name)" : "\(path)/\(entry.name)"
            if skippedSystemPaths.contains(childPath) {
                continue
            }
            if entry.objType == VLNK.rawValue {
                continue
            }

            if entry.objType == VREG.rawValue {
                if entry.sizeBytes > 0 || (includeZeroByteItems && currentDepth == 0) {
                    let fileURL = URL(fileURLWithPath: childPath, isDirectory: false)
                    let fileDate = Date(timeIntervalSince1970: TimeInterval(entry.modTimeSec))
                    rawChildren.append(
                        StorageMapNode(
                            url: fileURL,
                            name: entry.name,
                            isDirectory: false,
                            sizeBytes: entry.sizeBytes,
                            itemCount: 1,
                            subtitleKind: "Document",
                            modifiedDateString: df.string(from: fileDate)
                        )
                    )
                }
            } else if entry.objType == VDIR.rawValue {
                subdirsToScan.append(URL(fileURLWithPath: childPath, isDirectory: true))
            }
        }

        if !subdirsToScan.isEmpty {
            let scannedSubdirs = await withTaskGroup(of: StorageMapNode?.self, returning: [StorageMapNode].self) {
                group in
                for childURL in subdirsToScan {
                    group.addTask {
                        let childNode = await scanDirectoryTreeBulk(
                            at: childURL,
                            currentDepth: currentDepth + 1,
                            maxDepth: maxDepth,
                            includeZeroByteItems: includeZeroByteItems,
                            context: context
                        )
                        if childNode.sizeBytes > 0 || !childNode.children.isEmpty
                            || (includeZeroByteItems && currentDepth == 0)
                        {
                            return childNode
                        }
                        return nil
                    }
                }

                var results: [StorageMapNode] = []
                results.reserveCapacity(subdirsToScan.count)
                for await res in group {
                    if let res {
                        results.append(res)
                    }
                }
                return results
            }
            rawChildren.append(contentsOf: scannedSubdirs)
        }

        let totalSize = rawChildren.reduce(Int64(0)) { $0 + $1.sizeBytes }
        let totalItems = rawChildren.reduce(0) { $0 + $1.itemCount }

        node.children = groupAndSortChildren(rawChildren, parentURL: url, dateFormatter: df)
        node.sizeBytes = totalSize
        node.itemCount = max(totalItems, rawChildren.count)
        return node
    }

    /// Lock-free, deadlock-free iterative directory subtree measurement using `getattrlistbulk(2)` and a single buffer per task.
    nonisolated private static func measureSubtreeBulkIterative(
        rootDirPath: String,
        context: BulkScanContext
    ) -> (Int64, Int) {
        if skippedSystemPaths.contains(rootDirPath) { return (0, 0) }

        var attrList = bulkAttributeList(withModificationTime: false)

        let bufSize = 64 * 1024
        let buf = UnsafeMutableRawPointer.allocate(byteCount: bufSize, alignment: 8)
        defer { buf.deallocate() }

        var totalBytes: Int64 = 0
        var totalItems: Int = 0
        var stack: [String] = [rootDirPath]
        stack.reserveCapacity(64)

        while let dirPath = stack.popLast() {
            if context.isStopped { break }
            if skippedSystemPaths.contains(dirPath) { continue }
            let fd = open(dirPath, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
            if fd < 0 { continue }

            var dirBytes: Int64 = 0
            var dirItems: Int = 0

            forEachBulkEntry(fd: fd, attrList: &attrList, buffer: buf, bufferSize: bufSize) { entry in
                if entry.objType == VREG.rawValue {
                    if entry.linkCount > 1 {
                        if context.registerHardlink(device: entry.deviceID, inode: entry.fileID) {
                            dirBytes += entry.fileBytes
                        }
                    } else {
                        dirBytes += entry.fileBytes
                    }
                    dirItems += 1
                } else if entry.objType == VDIR.rawValue {
                    let nameStr = entry.name
                    if !nameStr.isEmpty && nameStr != "." && nameStr != ".."
                        && !skippedMetadataNames.contains(nameStr)
                    {
                        dirItems += 1
                        let childPath = dirPath == "/" ? "/\(nameStr)" : "\(dirPath)/\(nameStr)"
                        if !skippedSystemPaths.contains(childPath) {
                            stack.append(childPath)
                        }
                    }
                } else {
                    dirItems += 1
                }
            }

            close(fd)

            if dirBytes > 0 || dirItems > 0 {
                totalBytes += dirBytes
                totalItems += dirItems
                context.recordItems(dirItems, currentPath: dirPath)
            }
        }

        return (totalBytes, totalItems)
    }

    // MARK: - Helpers

    /// Sorts children descending by size and groups any tail beyond 10 items into a drillable `"Smaller items"` cluster,
    /// whose own tail beyond 10 items goes into a cluster of its own, and so on. The chain is built from one sort, from
    /// the deepest level up; its clusters share one date.
    nonisolated private static func groupAndSortChildren(
        _ children: [StorageMapNode],
        parentURL: URL,
        dateFormatter: DateFormatter
    ) -> [StorageMapNode] {
        guard !children.isEmpty else { return [] }

        let sorted = children.sorted { lhs, rhs in
            if lhs.sizeBytes != rhs.sizeBytes {
                return lhs.sizeBytes > rhs.sizeBytes
            }
            return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
        }

        guard sorted.count > 10 else {
            return sorted
        }

        // Each level starts nine nodes after the one above it, as long as more than ten nodes are left from there.
        var levelStarts = [0]
        while sorted.count - levelStarts[levelStarts.count - 1] > 10 {
            levelStarts.append(levelStarts[levelStarts.count - 1] + 9)
        }
        let deepest = levelStarts[levelStarts.count - 1]
        let clusterDate = dateFormatter.string(from: Date())
        var level = Array(sorted[deepest...])
        // The size and item count of the nodes from the current tail's start to the end.
        var tailSize = level.reduce(Int64(0)) { $0 + $1.sizeBytes }
        var tailItems = level.reduce(0) { $0 + max($1.itemCount, 1) }
        for start in levelStarts.dropLast().reversed() {
            let tailStart = start + 9
            let smallerNode = StorageMapNode(
                url: parentURL.appendingPathComponent("Smaller items"),
                name: "Smaller items",
                isDirectory: true,
                sizeBytes: tailSize,
                itemCount: max(tailItems, sorted.count - tailStart),
                subtitleKind: "Grouped items",
                modifiedDateString: clusterDate,
                isSmallerCluster: true,
                children: level
            )
            let head = sorted[start..<tailStart]
            tailSize += head.reduce(Int64(0)) { $0 + $1.sizeBytes }
            tailItems += head.reduce(0) { $0 + max($1.itemCount, 1) }
            level = Array(head) + [smallerNode]
        }
        return level
    }

    nonisolated fileprivate static func makeDateFormatter() -> DateFormatter {
        let df = DateFormatter()
        df.dateFormat = String(localized: "MMM d, yyyy 'at' HH:mm", comment: "Date pattern")
        return df
    }
}
