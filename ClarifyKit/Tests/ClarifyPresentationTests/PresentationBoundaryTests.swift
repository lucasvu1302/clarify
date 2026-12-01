import Foundation
import Testing

/// ClarifyPresentation draws and drives the interface. Reading the file system, permission databases and
/// system counters, running processes or scripts, and asking for privileges belong to ClarifyData behind a
/// Domain port. The package graph already keeps ClarifyData out; this keeps the system APIs out too.
@Suite("Presentation boundary")
struct PresentationBoundaryTests {
    private static let forbidden = [
        "Process()", "NSAppleScript", "sqlite3_", "AXIsProcessTrusted", "UNUserNotificationCenter",
        "AEDeterminePermissionToAutomateTarget", "removexattr", "host_statistics", "getifaddrs", "statvfs",
        "FileHandle(", "import SQLite3", "import UserNotifications", "import ApplicationServices",
        "import ClarifyData", "import ServiceManagement", "import ClarifyHelperInterface", "SMAppService",
        "NSXPCConnection",
    ]

    private static var sourcesFolder: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/ClarifyPresentation")
    }

    /// The code of each line, without the comment that may end it.
    private static func codeLines() throws -> [(String, Int, String)] {
        var result: [(String, Int, String)] = []
        let files = FileManager.default.enumerator(at: sourcesFolder, includingPropertiesForKeys: nil)
        while let url = files?.nextObject() as? URL {
            guard url.pathExtension == "swift" else { continue }
            let text = try String(contentsOf: url, encoding: .utf8)
            for (index, line) in text.components(separatedBy: "\n").enumerated() {
                let code = line.components(separatedBy: "//").first ?? ""
                result.append((url.lastPathComponent, index + 1, code))
            }
        }
        return result
    }

    @Test func presentationUsesNoSystemAPIs() throws {
        let lines = try Self.codeLines()
        #expect(lines.count > 1_000)
        let hits = lines.filter { _, _, code in Self.forbidden.contains { code.contains($0) } }
        #expect(hits.isEmpty, "\(hits.map { "\($0.0):\($0.1)" })")
    }

    @Test func fileManagerOnlyGivesTheHomeFolder() throws {
        let hits = try Self.codeLines().filter { _, _, code in
            code.contains("FileManager.default") && !code.contains("FileManager.default.homeDirectoryForCurrentUser")
        }
        #expect(hits.isEmpty, "\(hits.map { "\($0.0):\($0.1)" })")
    }
}
