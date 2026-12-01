import ClarifyDomain
import Foundation
import Testing

@testable import ClarifyPresentation

/// Clarify's String Catalogs have a checked Vietnamese translation for every entry, keep no key the code dropped,
/// keep the English text's placeholders, and keep the prototype's text as the English (ADR-CLARIFY-2026-10-26-004).
/// `make strings-check` runs only this suite.
@Suite("String Catalogs")
struct StringCatalogTests {
    /// The interface strings of the app and the package, and the texts of the permission prompts.
    static let interface = "Clarify/Localizable.xcstrings"
    static let infoPlist = "Clarify/InfoPlist.xcstrings"

    /// The clarify folder: this file sits in ClarifyKit/Tests/ClarifyPresentationTests.
    static var repository: URL {
        URL(filePath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent()
    }

    /// Every catalog in the repository, as a path from its root, outside build products and the prototype in docs.
    static func catalogs() -> [String] {
        let prefix = repository.path(percentEncoded: false)
        guard
            let walk = FileManager.default.enumerator(
                at: repository, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles])
        else { return [] }
        var found: [String] = []
        for case let url as URL in walk {
            let isFolder = (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
            if isFolder, ["build", "docs", "DerivedData"].contains(url.lastPathComponent) {
                walk.skipDescendants()
            } else if url.pathExtension == "xcstrings" {
                found.append(String(url.path(percentEncoded: false).dropFirst(prefix.count)))
            }
        }
        return found.map { $0.hasPrefix("/") ? String($0.dropFirst()) : $0 }.sorted()
    }

    /// The languages in the project's known regions besides Base and the English source.
    static func translatedLanguages() throws -> [String] {
        let project = try String(
            contentsOf: repository.appending(path: "Clarify.xcodeproj/project.pbxproj"), encoding: .utf8)
        guard let regions = project.firstMatch(of: /knownRegions = \(([^)]*)\);/) else { return [] }
        return regions.1.split { $0 == "," || $0.isWhitespace }
            .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "\"")) }
            .filter { !$0.isEmpty && $0 != "Base" && $0 != "en" }
    }

    /// Info.plist keys macOS shows people in their language, besides the permission prompts' usage descriptions.
    static let shownInfoKeys: Set<String> = ["CFBundleDisplayName", "NSHumanReadableCopyright"]

    /// The Info.plist texts people see, by key, from the app's Info.plist and its `INFOPLIST_KEY_` build settings. A
    /// command-line build does not add them to InfoPlist.xcstrings; Xcode does only when it builds the app itself.
    static func shownInfoTexts() throws -> [String: String] {
        let plist = try PropertyListSerialization.propertyList(
            from: Data(contentsOf: repository.appending(path: "Clarify/Info.plist")), format: nil)
        var texts = (plist as? [String: Any] ?? [:]).compactMapValues { $0 as? String }
        let project = try String(
            contentsOf: repository.appending(path: "Clarify.xcodeproj/project.pbxproj"), encoding: .utf8)
        for setting in project.matches(of: /INFOPLIST_KEY_(\w+) = "?(.*?)"?;/) {
            texts[String(setting.1)] = String(setting.2)
        }
        return texts.filter { $0.key.hasSuffix("UsageDescription") || shownInfoKeys.contains($0.key) }
    }

    /// The Swift the app is built from, where every key added by hand has to appear as a string literal.
    static func sources() throws -> String {
        var text = ""
        for folder in ["ClarifyKit/Sources", "Clarify"] {
            let walk = FileManager.default.enumerator(
                at: repository.appending(path: folder), includingPropertiesForKeys: nil)
            while let url = walk?.nextObject() as? URL {
                guard url.pathExtension == "swift" else { continue }
                text += try String(contentsOf: url, encoding: .utf8)
            }
        }
        return text
    }

    @Test("the project ships Vietnamese, the check finds the catalogs, and no catalog has a language the project lacks")
    func setup() throws {
        let languages = try Self.translatedLanguages()
        #expect(languages.contains("vi"))
        #expect(Self.catalogs() == [Self.infoPlist, Self.interface])
        // A column added without its region would ship a language nobody checks.
        for path in Self.catalogs() {
            let columns = Set(try Self.catalog(path).strings.values.flatMap { ($0.localizations ?? [:]).keys })
            let unknown = columns.subtracting(languages + ["en"]).sorted()
            #expect(unknown.isEmpty, "\(path) has \(unknown), which are not known regions of the project")
        }
    }

    @Test(
        "every entry is translated, checked and still in the code",
        arguments: ["Clarify/Localizable.xcstrings", "Clarify/InfoPlist.xcstrings"])
    func complete(_ path: String) throws {
        let catalog = try Self.catalog(path)
        let problems = catalog.problems(languages: try Self.translatedLanguages())
        #expect(catalog.sourceLanguage == "en")
        #expect(problems.isEmpty, "\(path)\n\(problems.joined(separator: "\n"))")
    }

    @Test("the English of every interface string is its key, the prototype's text")
    func englishIsThePrototypes() throws {
        let catalog = try Self.catalog(Self.interface)
        let changed = catalog.strings.keys.sorted().filter { key in
            guard let english = catalog.strings[key]?.localizations?["en"] else { return false }
            return english.plainText.map(Placeholders.positionless) != key
        }
        #expect(changed.isEmpty, "English that differs from its key: \(changed)")
    }

    /// Every key is manual, so Xcode's own sync leaves the catalog alone (scripts/strings_catalog.py), and none turns
    /// stale by itself when the code drops it.
    @Test("every key is still a string literal in the code, or holds a placeholder for make strings-in-sync to check")
    func keysAreInTheCode() throws {
        let catalog = try Self.catalog(Self.interface)
        let sources = try Self.sources()
        let missing = catalog.strings.keys.sorted().filter { key in
            // A one-line literal, or a multi-line one, whose lines sit in the source one by one. A key the compiler
            // made from an interpolation reads otherwise in the code: make strings-in-sync checks it against the
            // compiler's strings.
            let multiLine = key.contains("\n") && key.split(separator: "\n").allSatisfy { sources.contains($0) }
            let literal = sources.contains("\"" + SwiftLiteral.escaped(key) + "\"") || multiLine
            return !literal && Placeholders.of(key).isEmpty
        }
        #expect(missing.isEmpty, "Keys the code no longer has: \(missing)")
    }

    /// D16: the English is the key and the Vietnamese its translation, never written into an English key.
    @Test("no interface key holds Vietnamese, which belongs in its translation")
    func keysAreEnglish() throws {
        let catalog = try Self.catalog(Self.interface)
        let vietnameseLetters = CharacterSet(charactersIn: "ăâđêôơưĂÂĐÊÔƠƯ")
            .union(CharacterSet(charactersIn: UnicodeScalar(0x1EA0)!...UnicodeScalar(0x1EF9)!))
        let vietnamese = catalog.strings.keys.sorted().filter {
            $0.unicodeScalars.contains(where: vietnameseLetters.contains)
        }
        #expect(vietnamese.isEmpty, "Keys with Vietnamese in them: \(vietnamese)")
    }

    @Test("every key of the interface catalog is manual or stale, so building in Xcode keeps every key")
    func keysAreManual() throws {
        let catalog = try Self.catalog(Self.interface)
        let automatic = catalog.strings.filter { !["manual", "stale"].contains($0.value.extractionState) }.keys.sorted()
        #expect(automatic.isEmpty, "Keys Xcode would mark stale when it builds the app: \(automatic)")
    }

    /// The raw values the screens show through `translated`: every case of the enums whose cases name something on
    /// screen. The raw values themselves stay English, since they also identify the cases.
    static var shownRawValues: [String] {
        let groups: [[String]] = [
            NavigationSection.allCases.map(\.rawValue),
            SettingsTab.allCases.map(\.rawValue),
            SettingsScreen.ScanningModuleItem.allCases.map(\.rawValue),
            SettingsScreen.IgnoreListCategory.allCases.map(\.rawValue),
            CheckupScreen.PillarKind.allCases.map(\.rawValue),
            JunkSweepScreen.TopGroup.allCases.map(\.rawValue),
            JunkSweepScreen.SubCategory.allCases.map(\.rawValue),
            SecurityScreen.TopCategory.allCases.map(\.rawValue),
            SecurityScreen.PrivacySource.allCases.map(\.rawValue),
            SecurityScreen.PermissionKind.allCases.map(\.rawValue),
            PrivacyItem.Source.allCases.map(\.rawValue),
            UpkeepScreen.SectionTab.allCases.map(\.rawValue),
            AppsScreen.SubModuleTab.allCases.map(\.rawValue),
            AppsScreen.VendorFilter.allCases.map(\.rawValue),
            AppsScreen.AppSortOrder.allCases.map(\.rawValue),
            FileReviewScreen.SortOrder.allCases.map(\.rawValue),
            FileReviewCategoryKind.allCases.map(\.rawValue),
            FileReviewKindFilter.allCases.map(\.rawValue),
            FileReviewSizeFilter.allCases.map(\.rawValue),
            JunkItem.Category.allCases.map(\.rawValue),
            MaintenanceTaskType.allCases.map(\.rawValue),
            DefaultAppRole.allCases.map(\.rawValue),
            DefaultAppRole.allCases.map(\.subtitle),
            ServiceFileKind.allCases.map(\.title),
            PluginKind.allCases.map(\.rawValue),
        ]
        return groups.flatMap { $0 }
    }

    @Test("every raw value a screen shows has a Vietnamese translation, or is a name that needs none")
    func shownRawValuesAreTranslated() throws {
        let catalog = try Self.catalog(Self.interface)
        let missing = Self.shownRawValues.filter { value in
            guard let entry = catalog.strings[value] else { return true }
            return entry.shouldTranslate != false && entry.localizations?["vi"] == nil
        }
        #expect(missing.isEmpty, "Raw values shown without a translation: \(missing)")
    }

    @Test("every Info.plist text people see, permission prompts included, is in InfoPlist.xcstrings as it reads now")
    func infoPlistTexts() throws {
        let texts = try Self.shownInfoTexts()
        let catalog = try Self.catalog(Self.infoPlist)
        #expect(!texts.isEmpty)
        for (key, text) in texts.sorted(by: { $0.key < $1.key }) {
            let english = catalog.strings[key]?.localizations?["en"]?.plainText
            #expect(
                english == text, "InfoPlist.xcstrings: \(key) is missing or its English text differs from Info.plist")
        }
    }

    private static func catalog(_ path: String) throws -> StringCatalog {
        try JSONDecoder().decode(StringCatalog.self, from: Data(contentsOf: repository.appending(path: path)))
    }
}

/// The parts of a String Catalog the check reads.
nonisolated private struct StringCatalog: Decodable {
    struct Entry: Decodable {
        var extractionState: String?
        var shouldTranslate: Bool?
        var localizations: [String: Localization]?
    }

    struct Localization: Decodable {
        var stringUnit: StringUnit?
        var variations: [String: [String: Localization]]?
        var substitutions: [String: Substitution]?

        /// Every text in it, those of its variations and substitutions included.
        var units: [StringUnit] {
            let variants = (variations ?? [:]).values.flatMap(\.values)
            let substituted = (substitutions ?? [:]).values.flatMap { ($0.variations ?? [:]).values.flatMap(\.values) }
            return [stringUnit].compactMap { $0 } + (variants + substituted).flatMap(\.units)
        }

        /// One plain text, without plural or device variations.
        var plainText: String? {
            variations == nil && substitutions == nil ? stringUnit?.value : nil
        }
    }

    struct Substitution: Decodable {
        var variations: [String: [String: Localization]]?
    }

    struct StringUnit: Decodable {
        var state: String
        var value: String
    }

    var sourceLanguage: String
    var strings: [String: Entry]

    func problems(languages: [String]) -> [String] {
        strings.keys.sorted().flatMap { key -> [String] in
            guard let entry = strings[key], entry.shouldTranslate != false else { return [] }
            if entry.extractionState == "stale" { return ["stale, no longer in the code: \(key)"] }
            // Keys are the English text, except in InfoPlist.xcstrings, where the English value holds it.
            let source = entry.localizations?["en"]?.plainText ?? key
            return languages.flatMap { language -> [String] in
                guard let translation = entry.localizations?[language], !translation.units.isEmpty else {
                    return ["no \(language) translation: \(key)"]
                }
                var problems: [String] = []
                if translation.units.contains(where: { $0.state != "translated" }) {
                    problems.append("\(language) translation not checked: \(key)")
                }
                if let text = translation.plainText, Placeholders.of(text) != Placeholders.of(source) {
                    problems.append("\(language) placeholders differ from the English text: \(key)")
                }
                return problems
            }
        }
    }
}

/// Format placeholders by their conversion, ignoring positions, flags and widths: "%2$lld" counts as "lld".
nonisolated private enum Placeholders {
    static func of(_ text: String) -> [String] {
        let plain = text.replacing("%%", with: "").replacing(/%#@\w+@/, with: "")
        return plain.matches(
            of: /%(?:\d+\$)?[-+#0']*(?:\d+|\*)?(?:\.(?:\d+|\*))?(hh|h|ll|l|q|z|t|j)?([@dDiuUxXoOfFeEgGcCsSpaA])/
        )
        .map { String($0.output.1 ?? "") + String($0.output.2) }
        .sorted()
    }

    /// The text with positional placeholders made plain, as the key has them: "%1$lld" reads "%lld".
    static func positionless(_ text: String) -> String {
        text.replacing(/%\d+\$/, with: "%")
    }
}

/// How a key reads inside a Swift string literal.
nonisolated private enum SwiftLiteral {
    static func escaped(_ key: String) -> String {
        key.replacing("\\", with: "\\\\").replacing("\"", with: "\\\"").replacing("\n", with: "\\n")
            .replacing("\t", with: "\\t")
    }
}
