import ClarifyDomain
import Foundation
import Testing

/// The folders Storage Map lets no one select, as its screen worked them out before the rule moved into Domain.
@Suite("StorageMapSelectionPolicy")
struct StorageMapSelectionPolicyTests {
    private func isProtected(_ path: String, name: String? = nil) -> Bool {
        let url = URL(fileURLWithPath: path)
        return StorageMapSelectionPolicy.isSystemProtected(url: url, name: name ?? url.lastPathComponent)
    }

    @Test func theRootsSystemFoldersAreProtected() {
        let names = ["Users", "private", "System", "Applications", "Library", "usr", "opt", "bin", "sbin"]

        #expect(StorageMapSelectionPolicy.rootProtectedNames == Set(names))
        for name in names {
            #expect(isProtected("/\(name)"), "\(name)")
        }
    }

    @Test func eachUsersLibraryIsProtected() {
        #expect(isProtected("/Users/x/Library"))
        #expect(isProtected("/Users/someone else/Library"))
    }

    @Test func otherFoldersAreNot() {
        let paths = [
            "/etc", "/Volumes", "/tmp/Library", "/Users/x/Documents", "/Library/Caches", "/Users/x/Library/Caches",
            "/System/Library", "/Users/Library/x",
        ]

        for path in paths {
            #expect(!isProtected(path), "\(path)")
        }
    }

    /// The rule reads the name Storage Map shows, with the URL's parent folders, not the URL's last component.
    @Test func theNameShownDecides() {
        #expect(!isProtected("/Users", name: "Macintosh HD"))
        #expect(isProtected("/Volumes", name: "Users"))
        #expect(isProtected("/Users/x/Stuff", name: "Library"))
        #expect(!isProtected("/Users/x/Library", name: "Bibliothek"))
    }
}
