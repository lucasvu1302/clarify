import ClarifyDomain
import Foundation
import Testing

@testable import ClarifyData

/// The removal loops' check looks at a path as written and where its links lead, on temporary folders whose links
/// point at `/usr/bin` and `/`; nothing is moved.
@Suite("RemovalGuard")
struct RemovalGuardTests {
    @Test func aPathIsCheckedWhereItsLinksLead() throws {
        let folder = try TemporaryFolder()
        let file = try folder.file("a.bin", bytes: 10)
        let bin = folder.url.appendingPathComponent("sys")
        try FileManager.default.createSymbolicLink(at: bin, withDestinationURL: URL(fileURLWithPath: "/usr/bin"))
        let root = folder.url.appendingPathComponent("root")
        try FileManager.default.createSymbolicLink(at: root, withDestinationURL: URL(fileURLWithPath: "/"))
        let fileLink = folder.url.appendingPathComponent("a-link")
        try FileManager.default.createSymbolicLink(at: fileLink, withDestinationURL: file)

        #expect(RemovalGuard.isProtected(bin.appendingPathComponent("true")))
        #expect(RemovalGuard.isSystemOrRootProtected(bin.appendingPathComponent("true")))
        #expect(RemovalGuard.isSystemOrRootProtected(root))
        #expect(!RemovalGuard.isProtected(file))
        #expect(!RemovalGuard.isSystemOrRootProtected(file))
        #expect(!RemovalGuard.isSystemOrRootProtected(fileLink))
    }

    /// A `..` after a link is checked where the system goes, from the link's target, though the path written out
    /// without it names a harmless place in the folder.
    @Test func dotsAfterALinkAreCheckedWhereTheSystemGoes() throws {
        let folder = try TemporaryFolder()
        let sbin = folder.url.appendingPathComponent("sbin")
        try FileManager.default.createSymbolicLink(at: sbin, withDestinationURL: URL(fileURLWithPath: "/usr/sbin"))
        let dotted = URL(fileURLWithPath: sbin.path + "/../bin/true")

        #expect(dotted.standardized.path == folder.url.appendingPathComponent("bin/true").path)
        #expect(RemovalGuard.isProtected(dotted))
        #expect(RemovalGuard.isSystemOrRootProtected(dotted))
    }

    /// A path whose end does not exist is checked where the links of the part that exists lead.
    @Test func aMissingPathIsCheckedWhereItsExistingPartLeads() throws {
        let folder = try TemporaryFolder()
        let bin = folder.url.appendingPathComponent("sys")
        try FileManager.default.createSymbolicLink(at: bin, withDestinationURL: URL(fileURLWithPath: "/usr/bin"))
        let missing = bin.appendingPathComponent("clarify-nonexistent")

        #expect(RemovalGuard.isProtected(missing))
        #expect(RemovalGuard.isSystemOrRootProtected(missing))
    }

    /// The real path keeps `/private`, resolves the part that exists and keeps the rest as written.
    @Test func theRealPathKeepsPrivateAndTheMissingRest() {
        #expect(RemovalGuard.realPath(of: "/var/db/clarify-nonexistent/x") == "/private/var/db/clarify-nonexistent/x")
        #expect(RemovalGuard.realPath(of: "relative/x") == nil)
    }
}
