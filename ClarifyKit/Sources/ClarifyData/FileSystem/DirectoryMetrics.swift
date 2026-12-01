import ClarifyDomain
import Darwin
import Foundation

/// A file's or a folder's size and file count, added up the same way for the Junk and Applications scanners.
enum DirectoryMetrics {
    /// Detailed tree measurement deduplicating hard-linked inodes and counting nested files and folders.
    struct TreeMeasure: Equatable, Sendable {
        let allocatedBytes: Int64
        let logicalBytes: Int64
        let counts: ItemCounts?
        /// False when the walk stopped as its task was cancelled: the figures then cover part of the tree only.
        var isComplete = true
    }

    private struct HardLinkID: Hashable {
        let dev: dev_t
        let ino: ino_t
    }

    /// Which size of a file counts.
    enum Size {
        /// The space it takes: its total allocated size, else its allocated size, else its length.
        case allocated
        /// Its length, else its total allocated size.
        case logical
    }

    private static let keyList: [URLResourceKey] = [
        .isDirectoryKey, .isSymbolicLinkKey, .totalFileAllocatedSizeKey, .fileAllocatedSizeKey, .fileSizeKey,
    ]
    private static let keys = Set(keyList)

    private static let treeKeyList: [URLResourceKey] = [
        .isRegularFileKey, .isDirectoryKey, .isSymbolicLinkKey, .totalFileAllocatedSizeKey, .fileAllocatedSizeKey,
        .totalFileSizeKey, .fileSizeKey, .linkCountKey,
    ]
    private static let treeKeys = Set(treeKeyList)

    /// The bytes and the number of files at `url`. A link counts nothing and a file counts itself. A folder counts the
    /// files in it, FIFOs and sockets included, and steps over its links and folders, until `maxFiles` files are
    /// counted; an empty folder counts one file, and a folder that cannot be walked nothing. A root whose values cannot
    /// be read is walked as a folder.
    static func measure(_ url: URL, maxFiles: Int, size: Size = .allocated) -> (bytes: Int64, count: Int) {
        if let values = try? url.resourceValues(forKeys: keys) {
            if values.isSymbolicLink == true {
                return (0, 0)
            }
            if values.isDirectory == false {
                return (bytes(of: values, size), 1)
            }
        }
        guard
            let enumerator = FileManager.default.enumerator(at: url, includingPropertiesForKeys: keyList, options: [])
        else { return (0, 0) }

        var total: Int64 = 0
        var count = 0
        while let itemURL = enumerator.nextObject() as? URL {
            if let values = try? itemURL.resourceValues(forKeys: keys) {
                if values.isSymbolicLink == true {
                    continue
                }
                if values.isDirectory != true {
                    total += bytes(of: values, size)
                    count += 1
                }
            }
            if count >= maxFiles { break }
        }
        return (total, max(count, 1))
    }

    private static func bytes(of values: URLResourceValues, _ size: Size) -> Int64 {
        switch size {
        case .allocated: Int64(values.totalFileAllocatedSize ?? values.fileAllocatedSize ?? values.fileSize ?? 0)
        case .logical: Int64(values.fileSize ?? values.totalFileAllocatedSize ?? 0)
        }
    }

    private static func treeAllocated(_ values: URLResourceValues) -> Int64 {
        Int64(values.totalFileAllocatedSize ?? values.fileAllocatedSize ?? 0)
    }

    private static func treeLogical(_ values: URLResourceValues) -> Int64 {
        Int64(values.totalFileSize ?? values.fileSize ?? 0)
    }

    private static func hardLinkID(of url: URL) -> HardLinkID? {
        var info = stat()
        guard lstat(url.path, &info) == 0 else { return nil }
        return HardLinkID(dev: info.st_dev, ino: info.st_ino)
    }

    /// Measures `url` deduplicating hard links by `(st_dev, st_ino)` and counting nested files and folders.
    /// Symbolic links are never followed.
    static func measureTree(_ url: URL) -> TreeMeasure {
        guard let values = try? url.resourceValues(forKeys: treeKeys) else {
            return TreeMeasure(allocatedBytes: 0, logicalBytes: 0, counts: nil)
        }
        if values.isSymbolicLink == true {
            return TreeMeasure(allocatedBytes: 0, logicalBytes: 0, counts: nil)
        }
        if values.isDirectory != true {
            return TreeMeasure(allocatedBytes: treeAllocated(values), logicalBytes: treeLogical(values), counts: nil)
        }

        guard
            let enumerator = FileManager.default.enumerator(
                at: url, includingPropertiesForKeys: treeKeyList, options: [], errorHandler: { _, _ in true })
        else {
            return TreeMeasure(allocatedBytes: 0, logicalBytes: 0, counts: nil)
        }

        var allocatedBytes: Int64 = 0
        var logicalBytes: Int64 = 0
        var files = 0
        var folders = 0
        var seenHardLinks = Set<HardLinkID>()

        while let entry = enumerator.nextObject() as? URL {
            if Task.isCancelled {
                return TreeMeasure(
                    allocatedBytes: allocatedBytes, logicalBytes: logicalBytes,
                    counts: ItemCounts(files: files, folders: folders), isComplete: false)
            }
            guard let entryValues = try? entry.resourceValues(forKeys: treeKeys) else { continue }
            if entryValues.isSymbolicLink == true {
                files += 1
                continue
            }
            if entryValues.isDirectory == true {
                folders += 1
                continue
            }
            guard entryValues.isRegularFile == true else { continue }
            if (entryValues.linkCount ?? 1) > 1, let id = hardLinkID(of: entry) {
                guard seenHardLinks.insert(id).inserted else { continue }
            }
            files += 1
            allocatedBytes += treeAllocated(entryValues)
            logicalBytes += treeLogical(entryValues)
        }

        return TreeMeasure(
            allocatedBytes: allocatedBytes, logicalBytes: logicalBytes,
            counts: ItemCounts(files: files, folders: folders))
    }

    /// Direct non-symlink children of `folder`, each measured with hard-link deduplication and ordered largest first;
    /// none when the task is cancelled before every child is measured.
    static func folderItems(in folder: URL) -> [FolderItem] {
        let linkKeys: Set<URLResourceKey> = [.isSymbolicLinkKey]
        let entries =
            (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: Array(linkKeys)))
            ?? []
        var items: [FolderItem] = []
        for entry in entries {
            if Task.isCancelled { return [] }
            guard (try? entry.resourceValues(forKeys: linkKeys))?.isSymbolicLink != true else { continue }
            let measured = measureTree(entry)
            guard measured.isComplete else { return [] }
            items.append(
                FolderItem(
                    url: entry, size: measured.allocatedBytes, logicalSize: measured.logicalBytes,
                    counts: measured.counts))
        }
        return FolderItem.ordered(items)
    }
}
