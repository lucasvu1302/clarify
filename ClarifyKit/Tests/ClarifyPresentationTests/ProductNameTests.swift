import ClarifyDomain
import Foundation
import Testing

/// Clarify's modules and groups carry names of their own (ADR-CLARIFY-2026-12-01-001). This suite scans the app's
/// sources, tests, catalogs, Info.plist, project, scripts, workflows, agent files and Markdown for the names they
/// replaced and for the lines of copy written after the other app (SPEC-CLARIFY-2026-12-01-002), so none comes back.
/// Three files are left out: that record, which keeps the table of old and new names, this suite and
/// IconCatalogTests, whose list holds the retired prototype tokens.
@Suite("Product names")
struct ProductNameTests {
    /// The replaced names, each matched in a line whose words are split at case changes, hyphens and underscores
    /// and lowercased, so `SpaceLensNode`, `space-lens` and "Space Lens" all match "space lens".
    static let replacedNames: [(name: String, pattern: String)] = [
        ("smart care", #"\bsmart ?care\b"#),
        ("clutter", #"clutter"#),
        ("space lens", #"\bspace ?lens\b"#),
        ("cloud cleanup", #"\bcloud ?cleanup\b"#),
        ("my tools", #"\bmy ?tools\b"#),
        ("my activity", #"\bmy ?activity\b"#),
        ("system junk", #"\bsystem ?junk\b"#),
        ("trash bins", #"\btrash ?bins\b"#),
        ("xcode junk", #"\bxcode ?junk\b"#),
        ("large and old", #"\blarge (and |& )?old\b"#),
        ("similar images", #"\bsimilar ?images?\b"#),
        ("malware removal", #"\bmalware ?removal\b"#),
        ("mac health", #"\bmac ?health\b"#),
        ("duplicate finder", #"\bduplicate ?finder\b"#),
        ("assistant", #"assistant"#),
        ("fresh duplicates", #"\bfresh ?(dup|similar)"#),
        ("clarify menu", #"\bclarify ?menu\b(?! ?bar)"#),
        ("bừa bộn", #"bừa bộn"#),
        ("sort through", #"\bsort through\b"#),
        ("to its max", #"\bto its max\b"#),
        ("top shape", #"\btop shape\b"#),
        ("in shape", #"\bin shape\b"#),
        ("in-depth visual map", #"\bin depth visual map\b"#),
        ("take control of your applications", #"\btake control of your applications\b"#),
        ("tidy up your cloud files", #"\btidy up your cloud files\b"#),
        ("clog up", #"\bclog up\b"#),
        ("the other app's module frameworks", #"module\.framework|\bmodule ui\."#),
        (
            "the other app's scan tasks and rules",
            #"\bcm (chrome|unused)\b|\bgroup collector\b|\bspecific rules\b|\blaof\b"#
        ),
        ("exact copy", #"\bexact clarify\b"#),
        // Lines of copy written after the other app, each by a run of its own words (SPEC-CLARIFY-2026-12-01-002).
        ("look what we found", #"\blook what we found\b"#),
        ("in great shape", #"\bin great shape\b"#),
        ("quick and extensive scan", #"\bquick and extensive scan\b"#),
        ("\"Performance Check\"", #""performance check""#),
        ("quick recommendations", #"\bquick recommendations or review\b"#),
        ("\"Review All Files\"", #""review all files""#),
        ("nearly identical photos", #"\bnearly identical photos\b"#),
        ("duplicate files from the last", #"\bof duplicate files from the last\b"#),
        ("share similar content", #"\bshare similar content\b"#),
        ("self-explanatory", #"\bself explanatory\b"#),
        ("every time you download a file", #"\bevery time you download a file\b"#),
        ("haven't opened in a while", #"\bhaven.t opened (in|for) a while\b"#),
        ("identical copies of files", #"\bidentical copies of files\b"#),
        ("manage background apps", #"\bmanage background apps and processes\b"#),
        ("identify and remove malicious", #"\bidentify and remove malicious\b"#),
        ("free up space by removing AI", #"\bfree up space by removing ai\b"#),
        ("of junk files on your Mac", #"\bof junk files on your mac\b"#),
        ("\"Review All Junk\"", #""review all junk""#),
        ("originally intended to improve", #"\boriginally intended to improve\b"#),
        ("intermediate build information", #"\bintermediate build information\b"#),
        ("temporary files created by AI tools", #"\btemporary files created by ai tools\b"#),
        ("items you have previously deleted", #"\bstores the items you have previously deleted\b"#),
        ("take up significant space", #"\btake up significant space\b"#),
        ("your Mac is safe", #"\byour mac is safe\b"#),
        ("keep your Mac safe", #"\bkeep your mac (safe|secure|tidy)\b"#),
        ("feel free to adjust", #"\bfeel free to adjust\b"#),
        ("scanning your Mac in the background", #"\bscanning your mac in the background\b"#),
        ("restrict some applications", #"\brestrict some applications\b"#),
        ("applications require various permissions", #"\bapplications require various permissions\b"#),
        ("malware protection is a crucial", #"\bmalware protection is a crucial\b"#),
        ("online and offline activity", #"\bonline and offline activit"#),
        ("aliases of recently accessed", #"\baliases of recently accessed\b"#),
        ("neutralized", #"\bneutrali[sz]ed\b"#),
        ("curated recommendations", #"\bcurated recommendations\b"#),
        ("performance tasks manually", #"\bperformance tasks manually\b"#),
        ("evaluating Mac performance", #"\bevaluating mac performance\b"#),
        ("open automatically when you start up", #"\bopen automatically when you start up\b"#),
        ("do you need all of them", #"\bdo you need all of them\b"#),
        // No word boundary in front: the line breaks before "not" with a `\n` that the normalized line keeps.
        ("not need or want part of them", #"not need or want part of them\b"#),
        ("we've found … apps on your Mac", #"\bwe.ve found \S+ apps on your mac\b"#),
        ("compatibility improvements", #"\bcompatibility improvements\b"#),
        ("consider removing some applications", #"\bconsider removing some applications\b"#),
        ("remove them completely to free up space", #"\bremove them completely to free up space\b"#),
        ("save gigabytes of space", #"\bsave gigabytes of space\b"#),
        ("previously uninstalled applications", #"\bpreviously uninstalled applications\b"#),
        ("latest features and security patches", #"\blatest features and security patches\b"#),
        ("sitting on your drive", #"\bsitting on your drive\b"#),
        ("free up local Mac storage", #"\bfree up local mac storage\b"#),
        ("unused locally synced", #"\bunused locally synced\b"#),
        ("visualizing your storage space", #"\bvisuali[sz]ing your storage space\b"#),
        ("hidden files uncovered", #"\bhidden files uncovered\b"#),
        ("screen deserves some care", #"\bscreen deserves some care\b"#),
        ("while you wipe your display", #"\bwhile you wipe your display\b"#),
        ("try screen cleaning mode", #"\btry screen cleaning mode\b"#),
        ("care for your Mac", #"\bcare for your mac\b"#),
        ("clean up unneeded junk files", #"\bclean up unneeded junk files\b"#),
        ("new features and stay secure", #"\bnew features and stay secure\b"#),
        ("screen is shining", #"\bscreen is shining\b"#),
        ("make it shine", #"\bmake it shine\b"#),
        ("a happy Mac", #"\ba happy mac\b"#),
        ("taking care of your Mac", #"\btaking care of your mac\b"#),
        ("\"Complete Cleaning\"", #""complete cleaning""#),
        // File Review's cards list every group when none is recent, so their titles say no "New" (owner, 2026-12-01).
        ("New … Found", #"\bnew (duplicates|look alike photos) found\b"#),
    ]

    /// The files that may name the replaced names: the record with the table, this suite and the legacy-token list.
    static let exempt: [String] = [
        "ADR-CLARIFY-2026-12-01-001", "ProductNameTests.swift", "IconCatalogTests.swift",
    ]

    /// The app repository: this file sits in ClarifyKit/Tests/ClarifyPresentationTests.
    static var repository: URL {
        URL(filePath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent()
    }

    /// The folders and files scanned, as paths from the repository's root.
    static let scanned = [
        "Clarify", "ClarifyHelper", "ClarifyKit/Sources", "ClarifyKit/Tests", "ClarifyKit/Package.swift",
        "Clarify.xcodeproj", "scripts", "Makefile", ".github", ".agents", ".agent-kit", "docs", "decisions",
        "README.md", "CHANGELOG.md", "AGENTS.md", "CLAUDE.md", "CONTRIBUTING.md", "SECURITY.md", "DECISIONS.md",
    ]

    /// The kinds of file read; the rest (pictures, the app icon) has no text to scan.
    static let textExtensions: Set<String> = [
        "swift", "xcstrings", "plist", "md", "sh", "py", "yml", "yaml", "json", "pbxproj", "xcscheme", "entitlements",
    ]

    /// A line with its words split at case changes, hyphens and underscores, in lower case.
    static func normalized(_ line: String) -> String {
        let characters = Array(line)
        var result = ""
        for (index, character) in characters.enumerated() {
            if character == "_" || character == "-" {
                result.append(" ")
                continue
            }
            if character.isUppercase, index > 0 {
                let previous = characters[index - 1]
                let nextIsLower = index + 1 < characters.count && characters[index + 1].isLowercase
                if previous.isLowercase || previous.isNumber || (previous.isUppercase && nextIsLower) {
                    result.append(" ")
                }
            }
            result.append(character)
        }
        return result.lowercased()
    }

    /// The patterns of `replacedNames`, compiled once.
    static let expressions: [(name: String, expression: NSRegularExpression)] = replacedNames.compactMap { entry in
        (try? NSRegularExpression(pattern: entry.pattern)).map { (entry.name, $0) }
    }

    /// The first replaced name the line holds, or nil.
    static func replacedName(in line: String) -> String? {
        let text = normalized(line)
        let range = NSRange(text.startIndex..., in: text)
        return expressions.first { $0.expression.firstMatch(in: text, range: range) != nil }?.name
    }

    /// Every text file under the scanned paths, outside build products and the exempt files.
    static func scannedFiles() -> [URL] {
        var files: [URL] = []
        for path in scanned {
            let root = repository.appending(path: path)
            var isFolder: ObjCBool = false
            guard FileManager.default.fileExists(atPath: root.path(percentEncoded: false), isDirectory: &isFolder)
            else { continue }
            guard isFolder.boolValue else {
                files.append(root)
                continue
            }
            let walk = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil)
            while let url = walk?.nextObject() as? URL {
                if ["build", ".build", "DerivedData", ".swiftpm", "xcuserdata"].contains(url.lastPathComponent) {
                    walk?.skipDescendants()
                    continue
                }
                if textExtensions.contains(url.pathExtension) { files.append(url) }
            }
        }
        return files.filter { url in !exempt.contains { url.lastPathComponent.hasPrefix($0) } }
    }

    @Test func theGuardReadsEveryCaseStyleOfAReplacedName() {
        #expect(Self.expressions.count == Self.replacedNames.count)
        #expect(Self.replacedName(in: "public struct SpaceLensNode: Sendable {") == "space lens")
        #expect(Self.replacedName(in: "case \"space-lens\":") == "space lens")
        #expect(Self.replacedName(in: "Text(\"Open Smart Care\")") == "smart care")
        #expect(Self.replacedName(in: "case \"smartcare\":") == "smart care")
        #expect(Self.replacedName(in: "let tile = AIClutterTile()") == "clutter")
        #expect(Self.replacedName(in: "\"%@ of Large and Old\\nFiles Found\"") == "large and old")
        #expect(Self.replacedName(in: "showAssistantRecs") == "assistant")
        #expect(Self.replacedName(in: "\"Tệp bừa bộn\"") == "bừa bộn")
        #expect(Self.replacedName(in: "Sort through your files and reduce the mess.") == "sort through")
        #expect(
            Self.replacedName(in: "// MARK: - Downloads (`CMChromeDownloadsScanTask`)")
                == "the other app's scan tasks and rules")
        #expect(Self.replacedName(in: "/// Coordinator (SmartModule.framework)") == "the other app's module frameworks")
        #expect(
            Self.replacedName(in: "Text(\"Your tasks are ready to run. Look what we found:\")") == "look what we found")
        #expect(
            Self.replacedName(in: "\"Locate and remove large files you haven’t opened for a while.\"")
                == "haven't opened in a while")
        // The catalog and the Swift literal both break this line with `\n` right before "not".
        let backgroundItems = "\"Manage the list of processes and applications that run in the background. You may"
        #expect(
            Self.replacedName(in: backgroundItems + "\\nnot need or want part of them.\"")
                == "not need or want part of them")
        #expect(Self.replacedName(in: "Text(\"Review All Junk\")") == "\"Review All Junk\"")
        #expect(Self.replacedName(in: "func reviewAllJunk() {}") == nil)
        #expect(Self.replacedName(in: "Text(\"What Checkup found\")") == nil)
        #expect(Self.replacedName(in: "public struct StorageMapNode: Sendable {") == nil)
        #expect(Self.replacedName(in: "The academy tools stay; the Clarify menu bar icon stays.") == nil)
    }

    /// The four generic module names are ordinary words elsewhere, so the catalog check looks for them as whole keys:
    /// no key is one of them, alone or as its manager's title (SPEC-CLARIFY-2026-12-01-001 R1.c).
    @Test func noCatalogKeyIsAReplacedGenericModuleName() throws {
        let catalog = Self.repository.appending(path: "Clarify/Localizable.xcstrings")
        let object = try JSONSerialization.jsonObject(with: Data(contentsOf: catalog))
        let keys = Set(((object as? [String: Any])?["strings"] as? [String: Any] ?? [:]).keys)
        #expect(keys.count > 500)
        let modules = ["Cleanup", "Protection", "Performance", "Applications"]
        let replaced = modules + modules.map { "\($0) Manager" }
        #expect(keys.intersection(replaced).isEmpty, "\(keys.intersection(replaced).sorted())")
    }

    /// The routes the modules had before their rename open nothing (SPEC-CLARIFY-2026-12-01-001 R4.b).
    @Test func theRoutesOfTheReplacedNamesOpenNothing() throws {
        let routes = [
            "smart-care", "smartcare", "space-lens", "my-clutter", "clutter", "cloud-cleanup", "my-tools",
            "my-activity",
            "activity", "cleanup", "system-junk", "protection", "performance", "applications",
        ]
        for route in routes {
            #expect(DeepLink.parse(try #require(URL(string: "clarify://\(route)"))) == nil, "\(route)")
        }
    }

    @Test func noFileNamesAReplacedModuleOrGroup() throws {
        let files = Self.scannedFiles()
        #expect(files.count > 300)
        var hits: [String] = []
        for url in files {
            let root = Self.repository.path(percentEncoded: false)
            let relative = String(url.path(percentEncoded: false).dropFirst(root.count))
            if let name = Self.replacedName(in: relative) { hits.append("\(relative) [\(name)]") }
            let text = try String(contentsOf: url, encoding: .utf8)
            for (index, line) in text.components(separatedBy: "\n").enumerated() {
                if let name = Self.replacedName(in: line) { hits.append("\(relative):\(index + 1) [\(name)]") }
            }
        }
        #expect(hits.isEmpty, "\(hits.count) lines name a replaced name: \(hits.prefix(40))")
    }
}
