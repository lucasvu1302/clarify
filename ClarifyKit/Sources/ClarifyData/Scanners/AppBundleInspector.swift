import ClarifyDomain
import CoreServices
import Darwin
import Foundation
import Security

/// Reads metadata, Mach-O architectures, SIP restriction flags, code-signature app groups, and embedded helper/tool
/// identifiers from an `.app` bundle without loading or executing any of its code.
enum AppBundleInspector {
    struct EmbeddedParts: Sendable, Equatable {
        var identifiers: [String] = []
        var executableNames: [String] = []
        var appGroups: [String] = []
        var names: [String] = []
        var developerNames: [String] = []
        var paths: [String: String] = [:]
    }

    static let cpuTypeX86_64: UInt32 = 0x0100_0007
    static let cpuTypeARM64: UInt32 = 0x0100_000C

    static let toolFolders: Set<String> = [
        "Agents", "Helpers", "LaunchServices", "MacOS", "bin", "libexec", "sbin",
    ]

    /// Reads `Info.plist` directly from disk so `Bundle` path caching never serves stale metadata.
    static func infoDictionary(of url: URL) -> [String: Any] {
        for relative in ["Contents/Info.plist", "WrappedBundle/Info.plist", "Info.plist"] {
            let plistURL = url.appendingPathComponent(relative)
            if let data = try? Data(contentsOf: plistURL),
                let dict = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil)
                    as? [String: Any]
            {
                return dict
            }
        }
        return [:]
    }

    static func bundleIdentifier(of url: URL) -> String? {
        (infoDictionary(of: url)["CFBundleIdentifier"] as? String).flatMap {
            let trimmed = $0.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        }
    }

    static func bundleName(of url: URL, info: [String: Any]? = nil) -> String? {
        let dict = info ?? infoDictionary(of: url)
        return (dict["CFBundleName"] as? String).flatMap {
            let trimmed = $0.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        }
    }

    /// The kinds of bundle whose contents belong to them: an app inside one is part of it.
    static let containingBundleExtensions: Set<String> = [
        "app", "appex", "bundle", "framework", "plugin", "systemextension", "xpc",
    ]

    /// Whether `url` lies inside another bundle, as a login item helper inside its app does: moving it would break the
    /// bundle that holds it, so it is never inspected, removed or reset on its own.
    static func isNestedInBundle(_ url: URL) -> Bool {
        let components = url.standardizedFileURL.pathComponents.dropLast()
        return components.contains { containingBundleExtensions.contains(($0 as NSString).pathExtension.lowercased()) }
    }

    /// Whether macOS guards the bundle under `/System` or with System Integrity Protection's `SF_RESTRICTED` flag.
    static func isSystemRestricted(_ url: URL) -> Bool {
        let resolved = url.resolvingSymlinksInPath().standardizedFileURL.path(percentEncoded: false)
        if resolved == "/System" || resolved.hasPrefix("/System/") {
            return true
        }
        var info = stat()
        guard lstat(resolved, &info) == 0 else { return false }
        return info.st_flags & UInt32(SF_RESTRICTED) != 0
    }

    /// Reads this Mac's operating system version and Apple silicon capability (`hw.optional.arm64`).
    static func currentMacEnvironment() -> MacUpdateEnvironment {
        let version = ProcessInfo.processInfo.operatingSystemVersion
        var arm64: Int32 = 0
        var size = MemoryLayout<Int32>.size
        let hasArm64 = sysctlbyname("hw.optional.arm64", &arm64, &size, nil, 0) == 0
        return MacUpdateEnvironment(
            systemVersion: "\(version.majorVersion).\(version.minorVersion).\(version.patchVersion)",
            isAppleSilicon: hasArm64 && arm64 == 1)
    }

    /// CPU architectures present in a Mach-O thin or universal executable header.
    static func architectures(ofExecutableAt url: URL) -> Set<CPUArchitecture> {
        guard (try? url.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true,
            let handle = try? FileHandle(forReadingFrom: url)
        else { return [] }
        defer { try? handle.close() }
        guard let header = try? handle.read(upToCount: 4096) else { return [] }
        return architectures(inHeader: header)
    }

    static func architectures(inHeader data: Data) -> Set<CPUArchitecture> {
        guard data.count >= 8 else { return [] }
        let bytes = [UInt8](data)
        func word(_ offset: Int, bigEndian: Bool) -> UInt32? {
            guard offset + 4 <= bytes.count else { return nil }
            let slice = bytes[offset..<offset + 4]
            return bigEndian
                ? slice.reduce(0) { $0 << 8 | UInt32($1) }
                : slice.reversed().reduce(0) { $0 << 8 | UInt32($1) }
        }
        let magicBig = word(0, bigEndian: true) ?? 0
        switch magicBig {
        case 0xCAFE_BABE, 0xCAFE_BABF:
            let entrySize = magicBig == 0xCAFE_BABE ? 20 : 32
            guard let count = word(4, bigEndian: true), count < 32 else { return [] }
            var found = Set<CPUArchitecture>()
            for index in 0..<Int(count) {
                if let cpu = word(8 + index * entrySize, bigEndian: true), let arch = architecture(cpu) {
                    found.insert(arch)
                }
            }
            return found
        case 0xFEED_FACF:
            return word(4, bigEndian: true).flatMap(architecture).map { [$0] } ?? []
        case 0xCFFA_EDFE:
            return word(4, bigEndian: false).flatMap(architecture).map { [$0] } ?? []
        default:
            return []
        }
    }

    private static func architecture(_ cpuType: UInt32) -> CPUArchitecture? {
        switch cpuType {
        case cpuTypeARM64: .arm64
        case cpuTypeX86_64: .x86_64
        default: nil
        }
    }

    /// Reads `com.apple.security.application-groups` from the bundle's static code signature entitlements.
    static func appGroups(of url: URL) -> [String] {
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(url as CFURL, [], &code) == errSecSuccess, let code else {
            return []
        }
        var information: CFDictionary?
        let flags = SecCSFlags(rawValue: kSecCSSigningInformation | kSecCSRequirementInformation)
        guard SecCodeCopySigningInformation(code, flags, &information) == errSecSuccess,
            let values = information as? [String: Any],
            let entitlements = values[kSecCodeInfoEntitlementsDict as String] as? [String: Any]
        else {
            return []
        }
        return entitlements["com.apple.security.application-groups"] as? [String] ?? []
    }

    /// The folders directly in `Contents` that hold no helper of the app's own but a great many files, as Xcode's do:
    /// the walk never enters them.
    static let heavyContentsFolders: Set<String> = ["Developer", "SharedFrameworks"]

    /// The parts each bundle was found to hold, by path and the date its Info.plist changed, so a bundle that did not
    /// change is walked once per launch.
    private static let partsCache = PartsCache()

    private final class PartsCache: @unchecked Sendable {
        private let lock = NSLock()
        private var parts: [String: (stamp: Date?, parts: EmbeddedParts)] = [:]

        func parts(for key: String, stamp: Date?) -> EmbeddedParts? {
            lock.withLock { parts[key].flatMap { $0.stamp == stamp ? $0.parts : nil } }
        }

        func keep(_ found: EmbeddedParts, for key: String, stamp: Date?) {
            lock.withLock { parts[key] = (stamp, found) }
        }
    }

    /// `embeddedParts(of:)` once per bundle and change of its Info.plist; a walk cut short by a cancelled task is not
    /// kept.
    static func cachedEmbeddedParts(of url: URL) -> EmbeddedParts {
        let key = url.standardizedFileURL.path
        let stamp =
            (try? url.appendingPathComponent("Contents/Info.plist").resourceValues(
                forKeys: [.contentModificationDateKey]))?.contentModificationDate
        if let kept = partsCache.parts(for: key, stamp: stamp) { return kept }
        let found = embeddedParts(of: url)
        if !Task.isCancelled { partsCache.keep(found, for: key, stamp: stamp) }
        return found
    }

    /// Walks `Contents/` up to `depthLimit` levels deep to collect nested bundles, helper labels, app groups,
    /// developer subfolder names, and command-line tools carrying an embedded `__TEXT,__info_plist` section. Only what
    /// lies inside the bundle counts: a `Contents`, `Contents/Library` or launchd folder that a link leads out of the
    /// bundle lends the app nothing. The walk skips `heavyContentsFolders` and stops when its task is cancelled.
    static func embeddedParts(of url: URL, depthLimit: Int = 9) -> EmbeddedParts {
        var parts = EmbeddedParts()
        let bundleReal = RemovalGuard.realPath(of: url.path) ?? url.standardizedFileURL.path
        func liesInside(_ folder: URL) -> Bool {
            guard let real = RemovalGuard.realPath(of: folder.path) else { return false }
            return real.hasPrefix(bundleReal + "/")
        }
        func insert(_ value: String?, into list: inout [String]) {
            guard let value, !value.isEmpty, !list.contains(value) else { return }
            list.append(value)
        }
        let base = url.standardizedFileURL.path(percentEncoded: false)
        let root = base.hasSuffix("/") ? base : base + "/"
        func insert(part identifier: String?, at entry: URL) {
            insert(identifier, into: &parts.identifiers)
            var path = entry.standardizedFileURL.path(percentEncoded: false)
            if path.hasSuffix("/") { path.removeLast() }
            guard let identifier, !identifier.isEmpty, parts.paths[identifier] == nil, path.hasPrefix(root) else {
                return
            }
            parts.paths[identifier] = String(path.dropFirst(root.count))
        }

        let topInfo = infoDictionary(of: url)
        if let executable = topInfo["CFBundleExecutable"] as? String {
            insert(executable, into: &parts.executableNames)
        }

        let contents = url.appendingPathComponent("Contents", isDirectory: true)
        guard liesInside(contents) else { return parts }
        let skippedExtensions: Set<String> = ["car", "dsym", "lproj", "metallib", "nib", "sdk", "storyboardc"]
        let skippedFolders: Set<String> = ["Headers", "PrivateHeaders", "SDKs", "_CodeSignature"]
        let nestedExtensions: Set<String> = ["app", "appex", "xpc", "systemextension"]

        if let walker = FileManager.default.enumerator(
            at: contents, includingPropertiesForKeys: [.isRegularFileKey], options: [], errorHandler: { _, _ in true })
        {
            while let entry = walker.nextObject() as? URL {
                if Task.isCancelled { return parts }
                if walker.level > depthLimit
                    || (walker.level == 1 && heavyContentsFolders.contains(entry.lastPathComponent))
                {
                    walker.skipDescendants()
                    continue
                }
                let ext = entry.pathExtension.lowercased()
                let parent = entry.deletingLastPathComponent()
                if nestedExtensions.contains(ext) {
                    let info = infoDictionary(of: entry)
                    insert(part: info["CFBundleIdentifier"] as? String, at: entry)
                    insert(info["CFBundleExecutable"] as? String, into: &parts.executableNames)
                    for group in appGroups(of: entry) {
                        insert(group, into: &parts.appGroups)
                    }
                    if ext == "app" {
                        insert(entry.deletingPathExtension().lastPathComponent, into: &parts.names)
                    }
                } else if skippedExtensions.contains(ext) || skippedFolders.contains(entry.lastPathComponent) {
                    walker.skipDescendants()
                } else if parent.lastPathComponent == "Developer",
                    parent.deletingLastPathComponent().lastPathComponent == "Library"
                {
                    insert(entry.lastPathComponent, into: &parts.developerNames)
                } else if toolFolders.contains(parent.lastPathComponent),
                    (try? entry.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true,
                    let info = embeddedInfo(ofExecutableAt: entry)
                {
                    insert(part: info["CFBundleIdentifier"] as? String, at: entry)
                    insert(entry.lastPathComponent, into: &parts.executableNames)
                }
            }
        }

        let library = contents.appendingPathComponent("Library", isDirectory: true)
        guard liesInside(library) else { return parts }
        let launchServicesDir = library.appendingPathComponent("LaunchServices", isDirectory: true)
        let launchTools =
            liesInside(launchServicesDir)
            ? (try? FileManager.default.contentsOfDirectory(at: launchServicesDir, includingPropertiesForKeys: nil))
                ?? [] : []
        for tool in launchTools {
            insert(part: tool.lastPathComponent, at: tool)
        }
        for folder in ["LaunchDaemons", "LaunchAgents"] {
            let dir = library.appendingPathComponent(folder, isDirectory: true)
            guard liesInside(dir) else { continue }
            let plists = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
            for plist in plists where plist.pathExtension.lowercased() == "plist" {
                if let data = try? Data(contentsOf: plist),
                    let dict = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil)
                        as? [String: Any]
                {
                    insert(part: dict["Label"] as? String, at: plist)
                }
            }
        }
        return parts
    }

    /// Whether the launchd job `plist` describes runs from inside `bundle` (its `Program`, or the first of its
    /// `ProgramArguments`), or names `bundleIdentifier` among its `AssociatedBundleIdentifiers`: the job is that app's
    /// even when its label is not of the app's family.
    static func launchJob(at plist: URL, belongsTo bundle: URL, bundleIdentifier: String) -> Bool {
        guard let data = try? Data(contentsOf: plist),
            let job = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
        else { return false }
        let associated = (job["AssociatedBundleIdentifiers"] as? [String]) ?? []
        if associated.contains(where: { $0.caseInsensitiveCompare(bundleIdentifier) == .orderedSame }) { return true }
        let inside = bundle.standardizedFileURL.path + "/"
        let program = (job["Program"] as? String) ?? (job["ProgramArguments"] as? [String])?.first
        return program.map { URL(fileURLWithPath: $0).standardizedFileURL.path.hasPrefix(inside) } ?? false
    }

    /// Whether `other` carries the same embedded identifier at the same bundle-relative path.
    static func carries(_ other: URL, identifier: String, at relativePath: String) -> Bool {
        let candidate = other.appendingPathComponent(relativePath)
        guard (try? FileManager.default.attributesOfItem(atPath: candidate.path)) != nil else { return false }
        let ext = candidate.pathExtension.lowercased()
        let found: String?
        switch ext {
        case "app", "appex", "xpc", "systemextension":
            found = infoDictionary(of: candidate)["CFBundleIdentifier"] as? String
        case "plist":
            if let data = try? Data(contentsOf: candidate),
                let dict = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil)
                    as? [String: Any]
            {
                found = dict["Label"] as? String
            } else {
                found = nil
            }
        default:
            found =
                candidate.deletingLastPathComponent().lastPathComponent == "LaunchServices"
                ? candidate.lastPathComponent
                : embeddedInfo(ofExecutableAt: candidate)?["CFBundleIdentifier"] as? String
        }
        return found?.lowercased() == identifier.lowercased()
    }

    /// Reads an executable's embedded `__TEXT,__info_plist` section if present.
    static func embeddedInfo(ofExecutableAt url: URL) -> [String: Any]? {
        guard (try? url.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true,
            let handle = try? FileHandle(forReadingFrom: url)
        else { return nil }
        defer { try? handle.close() }
        func read(_ offset: UInt64, _ count: Int) -> [UInt8]? {
            guard offset < 1 << 48, (try? handle.seek(toOffset: offset)) != nil,
                let data = try? handle.read(upToCount: count), data.count == count
            else { return nil }
            return [UInt8](data)
        }
        func big(_ bytes: [UInt8], _ at: Int) -> UInt64 {
            bytes[at..<at + 4].reduce(0) { $0 << 8 | UInt64($1) }
        }
        func little(_ bytes: [UInt8], _ at: Int, _ width: Int = 4) -> UInt64 {
            bytes[at..<at + width].reversed().reduce(0) { $0 << 8 | UInt64($1) }
        }
        func name(_ bytes: [UInt8], _ at: Int) -> String {
            String(decoding: bytes[at..<at + 16].prefix { $0 != 0 }, as: UTF8.self)
        }
        guard let start = read(0, 8) else { return nil }
        var base: UInt64 = 0
        switch big(start, 0) {
        case 0xCAFE_BABE:
            guard big(start, 4) >= 1, let arch = read(8, 20) else { return nil }
            base = big(arch, 8)
        case 0xCAFE_BABF:
            guard big(start, 4) >= 1, let arch = read(8, 32) else { return nil }
            base = arch[8..<16].reduce(0) { $0 << 8 | UInt64($1) }
        default:
            break
        }
        guard let header = read(base, 32), little(header, 0) == 0xFEED_FACF, little(header, 12) == 2 else {
            return nil
        }
        let count = Int(little(header, 16))
        let size = Int(little(header, 20))
        guard size > 0, size < 1 << 20, let commands = read(base + 32, size) else { return nil }
        var offset = 0
        for _ in 0..<count {
            guard offset + 8 <= commands.count else { return nil }
            let commandSize = Int(little(commands, offset + 4))
            guard commandSize >= 8, offset + commandSize <= commands.count else { return nil }
            if little(commands, offset) == 0x19, commandSize >= 72, name(commands, offset + 8) == "__TEXT" {
                for index in 0..<Int(little(commands, offset + 64)) {
                    let section = offset + 72 + index * 80
                    guard section + 80 <= offset + commandSize else { break }
                    guard name(commands, section) == "__info_plist" else { continue }
                    guard let length = Int(exactly: little(commands, section + 40, 8)), length > 0, length < 1 << 20,
                        let bytes = read(base + little(commands, section + 48), length)
                    else { return nil }
                    return (try? PropertyListSerialization.propertyList(from: Data(bytes), format: nil))
                        as? [String: Any]
                }
            }
            offset += commandSize
        }
        return nil
    }
}
