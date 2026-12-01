import AppKit
import Foundation
import Testing

/// Every SF Symbol Clarify names exists on this macOS: a name that does not draws nothing, as Settings › Menu's Dock
/// row and Quick Tools' Privacy Items did (`menubar.Dock.rectangle`, `hand.raised.shield.fill`, 2026-10-30).
@Suite("System symbols")
struct SystemSymbolsTests {
    private static var packageFolder: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    }

    /// The symbol names Clarify's sources and the app target give as a `systemName:`, `systemImage:`, `fallbackSymbol:`,
    /// `fallbackHeroSymbol:`, `systemSymbolName:` or `symbol:` argument, each with the file it is in (US7).
    private static func namedSymbols() throws -> [(name: String, file: String)] {
        let pattern = try NSRegularExpression(
            pattern:
                #"(?:systemName|systemImage|fallbackSymbol|fallbackHeroSymbol|systemSymbolName|symbol): *"([A-Za-z0-9.]+)""#
        )
        let folders = [
            packageFolder.appendingPathComponent("Sources"),
            packageFolder.deletingLastPathComponent().appendingPathComponent("Clarify"),
        ]
        var found: [(String, String)] = []
        for folder in folders {
            let files = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil)
            while let file = files?.nextObject() as? URL {
                guard file.pathExtension == "swift" else { continue }
                let text = try String(contentsOf: file, encoding: .utf8)
                for match in pattern.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
                    if let range = Range(match.range(at: 1), in: text) {
                        found.append((String(text[range]), file.lastPathComponent))
                    }
                }
            }
        }
        return found
    }

    @Test func everySymbolClarifyNamesExists() throws {
        let symbols = try Self.namedSymbols()
        #expect(symbols.count > 50, "the scan found only \(symbols.count) symbol names")
        let missing = symbols.filter { NSImage(systemSymbolName: $0.name, accessibilityDescription: nil) == nil }
            .map { "\($0.file): \($0.name)" }
        #expect(missing == [])
    }
}
