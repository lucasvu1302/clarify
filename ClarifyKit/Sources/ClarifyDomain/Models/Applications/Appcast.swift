import Foundation

/// Host OS and architecture parameters used to filter Sparkle appcast items.
public struct MacUpdateEnvironment: Equatable, Sendable {
    public let systemVersion: String
    public let isAppleSilicon: Bool

    public init(systemVersion: String, isAppleSilicon: Bool) {
        self.systemVersion = systemVersion
        self.isAppleSilicon = isAppleSilicon
    }
}

/// One parsed release item from a Sparkle RSS appcast.
public struct AppcastItem: Codable, Equatable, Sendable {
    public var version: String
    public var displayVersion: String
    public var hasExplicitBuildVersion: Bool
    public var minimumSystemVersion: String?
    public var maximumSystemVersion: String?
    public var hardwareRequirements: [String]
    public var channel: String?
    public var operatingSystem: String?
    public var enclosureLength: Int64?

    public init(
        version: String, displayVersion: String? = nil, hasExplicitBuildVersion: Bool = true,
        minimumSystemVersion: String? = nil, maximumSystemVersion: String? = nil,
        hardwareRequirements: [String] = [], channel: String? = nil, operatingSystem: String? = nil,
        enclosureLength: Int64? = nil
    ) {
        self.version = version
        self.displayVersion = displayVersion ?? version
        self.hasExplicitBuildVersion = hasExplicitBuildVersion
        self.minimumSystemVersion = minimumSystemVersion
        self.maximumSystemVersion = maximumSystemVersion
        self.hardwareRequirements = hardwareRequirements
        self.channel = channel
        self.operatingSystem = operatingSystem
        self.enclosureLength = enclosureLength
    }
}

/// Hardened Sparkle XML appcast parser with external entities and DTD declarations strictly disabled.
public enum Appcast {
    public static let sparkleNamespace = "http://www.andymatuschak.org/xml-namespaces/sparkle"
    public static let maximumItems = 1_000
    public static let maximumFieldBytes = 4 * 1024

    public enum Problem: Error, Equatable, Sendable {
        case notAnAppcast
        case tooManyItems
    }

    public static func items(in data: Data, feedURL: URL) throws(Problem) -> [AppcastItem] {
        if containsDoctypeBeforeRoot(data) {
            throw .notAnAppcast
        }
        let reader = AppcastReader(feedURL: feedURL)
        let parser = XMLParser(data: data)
        parser.shouldProcessNamespaces = true
        parser.shouldReportNamespacePrefixes = true
        parser.shouldResolveExternalEntities = false
        parser.externalEntityResolvingPolicy = .never
        parser.delegate = reader
        let finished = parser.parse()
        if let problem = reader.problem { throw problem }
        guard finished, reader.sawValidRoot else { throw .notAnAppcast }
        // A feed whose items all carry no version holds no release Clarify can compare, so it is not read as one with
        // no update (ADR-CLARIFY-2026-10-29-004).
        if reader.items.isEmpty && reader.itemCount > 0 { throw .notAnAppcast }
        return reader.items
    }

    /// Whether a DTD comes before the document's root element, read as libxml2 reads the document: in the encoding a
    /// byte order mark or the first four bytes name, past whitespace, processing instructions and comments. Any other
    /// declaration there counts as one, and bytes Clarify cannot read the way libxml2 would are refused.
    private static func containsDoctypeBeforeRoot(_ data: Data) -> Bool {
        guard let text = prologText(of: data) else { return true }
        var rest = text[...]
        while true {
            rest = rest.drop { $0 == " " || $0 == "\t" || $0 == "\n" || $0 == "\r" || $0 == "\r\n" }
            if rest.hasPrefix("<?") {
                guard let end = rest.range(of: "?>") else { return false }
                rest = rest[end.upperBound...]
            } else if rest.hasPrefix("<!--") {
                guard let end = rest.dropFirst(4).range(of: "-->") else { return false }
                rest = rest[end.upperBound...]
            } else {
                // The root element ends the prolog; any other declaration, a DOCTYPE above all, is refused.
                return rest.hasPrefix("<!") || rest.hasPrefix("\0")
            }
        }
    }

    /// The document as text, in the encoding libxml2 would find; nil for one it would find and Clarify cannot read.
    private static func prologText(of data: Data) -> String? {
        let head = [UInt8](data.prefix(4))
        func text(_ encoding: String.Encoding, skipping count: Int = 0) -> String? {
            String(data: data.dropFirst(count), encoding: encoding)
        }
        switch head {
        case let bytes where bytes.starts(with: [0xEF, 0xBB, 0xBF]):
            return String(decoding: data.dropFirst(3), as: UTF8.self)
        case let bytes where bytes.starts(with: [0x00, 0x00, 0xFE, 0xFF]):
            return text(.utf32BigEndian, skipping: 4)
        case let bytes where bytes.starts(with: [0xFF, 0xFE, 0x00, 0x00]):
            return text(.utf32LittleEndian, skipping: 4)
        case let bytes where bytes.starts(with: [0xFE, 0xFF]):
            return text(.utf16BigEndian, skipping: 2)
        case let bytes where bytes.starts(with: [0xFF, 0xFE]):
            return text(.utf16LittleEndian, skipping: 2)
        case [0x00, 0x00, 0x00, 0x3C]:
            return text(.utf32BigEndian)
        case [0x3C, 0x00, 0x00, 0x00]:
            return text(.utf32LittleEndian)
        case let bytes where bytes.starts(with: [0x00, 0x3C]):
            return text(.utf16BigEndian)
        case let bytes where bytes.starts(with: [0x3C, 0x00]):
            return text(.utf16LittleEndian)
        case let bytes where bytes.contains(0x00) || bytes == [0x4C, 0x6F, 0xA7, 0x94]:
            // UCS-4 in an unusual order, or EBCDIC: libxml2 reads them, Clarify does not.
            return nil
        default:
            return String(decoding: data, as: UTF8.self)
        }
    }

    /// The newest release on the default channel that fits this Mac, when it is newer than the installed version.
    /// Skips are Clarify's own (`InstalledAppInfo.isUpdateSkipped`): what an app's own updater skipped is not read.
    public static func bestCompatibleOffer(
        from items: [AppcastItem],
        localBuild: String,
        localShortVersion: String,
        environment: MacUpdateEnvironment
    ) -> AppcastItem? {
        var offered: AppcastItem?
        for item in items where fits(item, on: environment) && allowsSystem(of: environment, item) {
            if offered.map({ BundleVersionOrder.isNewer(item.version, than: $0.version) }) ?? true {
                offered = item
            }
        }
        guard let offered else { return nil }
        guard isNewer(offered, localBuild: localBuild, localShortVersion: localShortVersion) else {
            return nil
        }
        return offered
    }

    static func fits(_ item: AppcastItem, on mac: MacUpdateEnvironment) -> Bool {
        guard item.channel == nil else { return false }
        if let system = item.operatingSystem, system.lowercased() != "macos" { return false }
        if let maximum = item.maximumSystemVersion, BundleVersionOrder.isNewer(mac.systemVersion, than: maximum) {
            return false
        }
        var requirements = Set(item.hardwareRequirements)
        if let minimum = item.minimumSystemVersion, BundleVersionOrder.compare(minimum, "27") != .orderedAscending {
            requirements.insert("arm64")
        }
        if requirements.remove("arm64") != nil, !mac.isAppleSilicon { return false }
        return requirements.isEmpty
    }

    static func allowsSystem(of mac: MacUpdateEnvironment, _ item: AppcastItem) -> Bool {
        guard let minimum = item.minimumSystemVersion else { return true }
        return !BundleVersionOrder.isNewer(minimum, than: mac.systemVersion)
    }

    static func isNewer(_ item: AppcastItem, localBuild: String, localShortVersion: String) -> Bool {
        let cleanShort = trimVersionPrefix(localShortVersion)
        let cleanBuild = trimVersionPrefix(localBuild)
        let remoteDisplay = trimVersionPrefix(item.displayVersion)
        let remoteBuild = trimVersionPrefix(item.version)

        // Never "1.2 → 1.2": the same display version, letter for letter, is no update. Versions that only compare as
        // equal, such as "2.0" and "2.0-beta.3", are told apart by their builds.
        if !cleanShort.isEmpty, remoteDisplay.caseInsensitiveCompare(cleanShort) == .orderedSame {
            return false
        }
        if !cleanBuild.isEmpty, item.hasExplicitBuildVersion {
            return BundleVersionOrder.isNewer(remoteBuild, than: cleanBuild)
        }
        if !cleanShort.isEmpty {
            return BundleVersionOrder.isNewer(remoteDisplay, than: cleanShort)
        }
        if !cleanBuild.isEmpty {
            return BundleVersionOrder.isNewer(remoteBuild, than: cleanBuild)
        }
        return false
    }

    private static func trimVersionPrefix(_ raw: String) -> String {
        raw.trimmingCharacters(in: CharacterSet(charactersIn: "vV ").union(.whitespacesAndNewlines))
    }
}

private final class AppcastReader: NSObject, XMLParserDelegate {
    private struct Name: Equatable {
        let namespace: String
        let local: String

        static let rss = Name(namespace: "", local: "rss")
        static let channel = Name(namespace: "", local: "channel")
        static let item = Name(namespace: "", local: "item")
        static let enclosure = Name(namespace: "", local: "enclosure")

        static func sparkle(_ local: String) -> Name { Name(namespace: Appcast.sparkleNamespace, local: local) }
    }

    private enum Field {
        case version
        case shortVersion
        case minimumSystem
        case maximumSystem
        case hardware
        case channel
    }

    private struct Draft {
        var version: String?
        var shortVersion: String?
        var enclosureVersion: String?
        var enclosureShortVersion: String?
        var enclosureLength: Int64?
        var operatingSystem: String?
        var hasEnclosure = false
        var minimumSystem: String?
        var maximumSystem: String?
        var hardware: String?
        var channel: String?
    }

    private static let xmlNamespace = "http://www.w3.org/XML/1998/namespace"

    let feedURL: URL
    private(set) var items: [AppcastItem] = []
    private(set) var problem: Appcast.Problem?
    private(set) var sawValidRoot = false
    private var standaloneEnclosureRoot = false
    private var path: [Name] = []
    private var prefixes: [String: [String]] = [:]
    /// The items the feed holds, whether or not each carries a version.
    private(set) var itemCount = 0
    private var draft: Draft?
    private var field: (kind: Field, depth: Int)?
    private var text = ""
    private var textIsTooLong = false

    init(feedURL: URL) {
        self.feedURL = feedURL
    }

    private func stop(_ parser: XMLParser, _ problem: Appcast.Problem) {
        self.problem = problem
        parser.abortParsing()
    }

    func parser(
        _ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName: String?,
        attributes: [String: String] = [:]
    ) {
        var namespace = namespaceURI ?? ""
        // The sparkle prefix names Sparkle's namespace whatever URI the feed binds it to, as Sparkle reads it.
        if qualifiedName?.hasPrefix("sparkle:") == true {
            namespace = Appcast.sparkleNamespace
        }
        let name = Name(namespace: namespace, local: elementName)
        let depth = path.count
        path.append(name)
        switch depth {
        case 0:
            if name == .rss {
                break
            } else if name == .enclosure {
                sawValidRoot = true
                standaloneEnclosureRoot = true
                itemCount = 1
                draft = Draft()
                readEnclosure(attributes: attributes)
            } else {
                stop(parser, .notAnAppcast)
            }
        case 1:
            if name == .channel { sawValidRoot = true }
        case 2:
            guard path[1] == .channel, name == .item else { return }
            itemCount += 1
            if itemCount > Appcast.maximumItems { return stop(parser, .tooManyItems) }
            draft = Draft()
        case 3:
            guard draft != nil, path[2] == .item else { return }
            startItemChild(name, attributes: attributes)
        default:
            break
        }
    }

    private func startItemChild(_ name: Name, attributes: [String: String]) {
        switch name {
        case .sparkle("version"): capture(.version)
        case .sparkle("shortVersionString"): capture(.shortVersion)
        case .sparkle("minimumSystemVersion"): capture(.minimumSystem)
        case .sparkle("maximumSystemVersion"): capture(.maximumSystem)
        case .sparkle("hardwareRequirements"): capture(.hardware)
        case .sparkle("channel"): capture(.channel)
        case .enclosure:
            readEnclosure(attributes: attributes)
        default:
            break
        }
    }

    private func readEnclosure(attributes: [String: String]) {
        guard draft?.hasEnclosure == false else { return }
        draft?.hasEnclosure = true
        draft?.enclosureVersion = attribute(Appcast.sparkleNamespace, "version", in: attributes)
        draft?.enclosureShortVersion = attribute(Appcast.sparkleNamespace, "shortVersionString", in: attributes)
        draft?.operatingSystem = attribute(Appcast.sparkleNamespace, "os", in: attributes)
        // A size is a positive number of bytes written in digits alone.
        if let lengthStr = attribute("", "length", in: attributes),
            lengthStr.allSatisfy({ $0.isASCII && $0.isNumber }),
            let length = Int64(lengthStr), length > 0
        {
            draft?.enclosureLength = length
        }
    }

    private func capture(_ kind: Field) {
        field = (kind, path.count)
        text = ""
        textIsTooLong = false
    }

    func parser(
        _ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName: String?
    ) {
        if let field, field.depth == path.count {
            self.field = nil
            if !textIsTooLong { finish(field.kind, Self.trimmed(text)) }
        }
        path.removeLast()
        if standaloneEnclosureRoot, path.isEmpty, let draft {
            self.draft = nil
            if let item = makeItem(draft) { items.append(item) }
        } else if path.count == 2, path[1] == .channel, let draft {
            self.draft = nil
            if let item = makeItem(draft) { items.append(item) }
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        append(string)
    }

    func parser(_ parser: XMLParser, foundCDATA CDATABlock: Data) {
        append(String(decoding: CDATABlock, as: UTF8.self))
    }

    private func append(_ string: String) {
        guard let field, field.depth == path.count, !textIsTooLong else { return }
        text += string
        if text.utf8.count > Appcast.maximumFieldBytes {
            textIsTooLong = true
            text = ""
        }
    }

    private func finish(_ kind: Field, _ value: String?) {
        guard let value else { return }
        switch kind {
        case .version: draft?.version = value
        case .shortVersion: draft?.shortVersion = value
        case .minimumSystem: draft?.minimumSystem = value
        case .maximumSystem: draft?.maximumSystem = value
        case .hardware: draft?.hardware = value
        case .channel: draft?.channel = value
        }
    }

    private func makeItem(_ draft: Draft) -> AppcastItem? {
        let explicitBuild = draft.enclosureVersion ?? draft.version
        let display = draft.enclosureShortVersion ?? draft.shortVersion
        guard let version = explicitBuild ?? display else { return nil }
        let hardware = (draft.hardware ?? "")
            .split { $0.isWhitespace || $0 == "," }
            .map { $0.lowercased() }
        return AppcastItem(
            version: version, displayVersion: display ?? version,
            hasExplicitBuildVersion: explicitBuild != nil,
            minimumSystemVersion: draft.minimumSystem, maximumSystemVersion: draft.maximumSystem,
            hardwareRequirements: hardware, channel: draft.channel, operatingSystem: draft.operatingSystem,
            enclosureLength: draft.enclosureLength)
    }

    private func attribute(_ namespace: String, _ local: String, in attributes: [String: String]) -> String? {
        for (key, value) in attributes {
            // A name made of colons alone, which libxml2 hands on after a namespace error, has no local part.
            let prefix: String
            let name: String
            if let colon = key.firstIndex(of: ":") {
                prefix = String(key[..<colon])
                name = String(key[key.index(after: colon)...])
            } else {
                prefix = ""
                name = key
            }
            guard !name.isEmpty, name == local, self.namespace(of: prefix) == namespace else { continue }
            guard value.utf8.count <= Appcast.maximumFieldBytes else { return nil }
            return Self.trimmed(value)
        }
        return nil
    }

    private func namespace(of prefix: String) -> String {
        if prefix.isEmpty { return "" }
        if prefix == "xml" { return Self.xmlNamespace }
        // The sparkle prefix is Sparkle's whatever URI the feed binds it to, as Sparkle reads it.
        if prefix == "sparkle" { return Appcast.sparkleNamespace }
        return prefixes[prefix]?.last ?? ""
    }

    func parser(_ parser: XMLParser, didStartMappingPrefix prefix: String, toURI namespaceURI: String) {
        prefixes[prefix, default: []].append(namespaceURI)
    }

    func parser(_ parser: XMLParser, didEndMappingPrefix prefix: String) {
        prefixes[prefix]?.removeLast()
    }

    private static func trimmed(_ text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    // Refuse all DTD / entity declarations to prevent XXE and entity expansion attacks.
    func parser(_ parser: XMLParser, foundInternalEntityDeclarationWithName name: String, value: String?) {
        stop(parser, .notAnAppcast)
    }

    func parser(
        _ parser: XMLParser, foundExternalEntityDeclarationWithName name: String, publicID: String?, systemID: String?
    ) {
        stop(parser, .notAnAppcast)
    }

    func parser(
        _ parser: XMLParser, foundUnparsedEntityDeclarationWithName name: String, publicID: String?,
        systemID: String?, notationName: String?
    ) {
        stop(parser, .notAnAppcast)
    }

    func parser(
        _ parser: XMLParser, foundAttributeDeclarationWithName attributeName: String, forElement elementName: String,
        type: String?, defaultValue: String?
    ) {
        stop(parser, .notAnAppcast)
    }

    func parser(_ parser: XMLParser, foundElementDeclarationWithName elementName: String, model: String) {
        stop(parser, .notAnAppcast)
    }

    func parser(
        _ parser: XMLParser, foundNotationDeclarationWithName name: String, publicID: String?, systemID: String?
    ) {
        stop(parser, .notAnAppcast)
    }

    func parser(_ parser: XMLParser, resolveExternalEntityName name: String, systemID: String?) -> Data? {
        nil
    }
}
