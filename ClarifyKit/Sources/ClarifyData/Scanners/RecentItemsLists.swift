import ClarifyDomain
import Foundation

/// The Recent Items lists macOS keeps, counted and cleared through CoreServices' shared file lists. Swift marks those
/// functions deprecated, and warnings are errors, so they are looked up in Apple's CoreServices when called. This is
/// the one file `clarifyDataRunsNoOtherAppsCode` lets look up a symbol, and only in Apple's frameworks
/// (ADR-CLARIFY-2026-10-29-005).
enum RecentItemsLists {
    private typealias LSSharedFileListCreateFunc =
        @convention(c) (CFAllocator?, CFString, CFDictionary?) -> Unmanaged<AnyObject>?
    private typealias LSSharedFileListCopySnapshotFunc =
        @convention(c) (AnyObject, UnsafeMutablePointer<UInt32>) -> Unmanaged<CFArray>?
    private typealias LSSharedFileListRemoveAllItemsFunc = @convention(c) (AnyObject) -> OSStatus

    /// How many items each list holds; a list it cannot create or read is left out, every one of them when the
    /// functions cannot be found.
    static func count() -> [RecentItemsList: Int] {
        guard let handle = dlopen("/System/Library/Frameworks/CoreServices.framework/CoreServices", RTLD_LAZY) else {
            return [:]
        }
        defer { dlclose(handle) }

        guard
            let symCreate = dlsym(handle, "LSSharedFileListCreate"),
            let symCopy = dlsym(handle, "LSSharedFileListCopySnapshot")
        else {
            return [:]
        }

        let fCreate = unsafeBitCast(symCreate, to: LSSharedFileListCreateFunc.self)
        let fCopy = unsafeBitCast(symCopy, to: LSSharedFileListCopySnapshotFunc.self)

        func countList(_ list: RecentItemsList) -> Int? {
            guard let shared = fCreate(nil, sharedFileListID(list) as CFString, nil)?.takeRetainedValue() else {
                return nil
            }
            var seed: UInt32 = 0
            guard let items = fCopy(shared, &seed)?.takeRetainedValue() as? [AnyObject] else { return nil }
            return items.count
        }

        var counts: [RecentItemsList: Int] = [:]
        for list in RecentItemsList.allCases {
            counts[list] = countList(list)
        }
        return counts
    }

    /// Clears the lists given, and no other.
    static func clear(_ lists: [RecentItemsList]) {
        guard let handle = dlopen("/System/Library/Frameworks/CoreServices.framework/CoreServices", RTLD_LAZY) else {
            return
        }
        defer { dlclose(handle) }

        guard
            let symCreate = dlsym(handle, "LSSharedFileListCreate"),
            let symRemoveAll = dlsym(handle, "LSSharedFileListRemoveAllItems")
        else {
            return
        }

        let fCreate = unsafeBitCast(symCreate, to: LSSharedFileListCreateFunc.self)
        let fRemoveAll = unsafeBitCast(symRemoveAll, to: LSSharedFileListRemoveAllItemsFunc.self)

        for list in lists {
            if let shared = fCreate(nil, sharedFileListID(list) as CFString, nil)?.takeRetainedValue() {
                _ = fRemoveAll(shared)
            }
        }
    }

    /// The CoreServices name of a Recent Items list.
    static func sharedFileListID(_ list: RecentItemsList) -> String {
        switch list {
        case .applications: "com.apple.LSSharedFileList.RecentApplications"
        case .documents: "com.apple.LSSharedFileList.RecentDocuments"
        case .servers: "com.apple.LSSharedFileList.RecentServers"
        }
    }
}
