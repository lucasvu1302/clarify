import ClarifyDomain
import Darwin
import Foundation

/// Parses `launchctl print-disabled` output and resolves 4-tier `StartupItemOwnership` for LaunchAgents & LaunchDaemons.
enum LaunchdStartupScanner {
    /// Parses both `"label" => disabled` and `"label" => true` / `enabled` / `false` lines from `launchctl print-disabled`.
    static func disabledStates(fromPrintDisabled output: String) -> [String: Bool] {
        var states: [String: Bool] = [:]
        let pattern = /"([^"]+)"\s*=>\s*([A-Za-z]+)/
        for line in output.split(separator: "\n") {
            guard let match = line.firstMatch(of: pattern) else { continue }
            switch match.2.lowercased() {
            case "disabled", "true":
                states[String(match.1)] = true
            case "enabled", "false":
                states[String(match.1)] = false
            default:
                break
            }
        }
        return states
    }

    struct InstalledCatalog {
        let bundles: [(identifier: String, name: String, url: URL)]
        let appWithIdentifier: @Sendable (String) -> URL?

        init(applicationFolders: [URL], appWithIdentifier: @escaping @Sendable (String) -> URL?) {
            var seen = Set<String>()
            var collected: [(String, String, URL)] = []
            for folder in applicationFolders {
                for bundle in Self.appBundles(in: folder, maxDepth: 2) {
                    let info = AppBundleInspector.infoDictionary(of: bundle)
                    guard let rawID = info["CFBundleIdentifier"] as? String else { continue }
                    let id = rawID.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !id.isEmpty, seen.insert(id.lowercased()).inserted else { continue }
                    let display =
                        (info["CFBundleDisplayName"] as? String)
                        ?? (info["CFBundleName"] as? String)
                        ?? bundle.deletingPathExtension().lastPathComponent
                    collected.append((id, display, bundle))
                }
            }
            self.bundles = collected
            self.appWithIdentifier = appWithIdentifier
        }

        func resolveOwnership(plist: [String: Any], label: String) -> StartupItemOwnership {
            let arguments = (plist["ProgramArguments"] as? [String]) ?? []
            let program = (plist["Program"] as? String) ?? arguments.first

            // 1. AssociatedBundleIdentifiers
            for associated in StartupItemOwnership.associatedIdentifiers(plist["AssociatedBundleIdentifiers"]) {
                if let match = app(withIdentifier: associated) {
                    return .app(name: match.name, bundleURL: match.url)
                }
            }

            // 2. Program or ProgramArguments inside an existing .app bundle
            if let program, let bundle = Self.existingBundle(containing: program) {
                return .app(name: Self.displayName(of: bundle), bundleURL: bundle)
            }

            // 3. SMAuthorizedClients inside privileged helper executable or bundle Info.plist
            if let program, program.hasPrefix("/"),
                let client = authorizedClient(of: URL(fileURLWithPath: program))
            {
                return .app(name: client.name, bundleURL: client.url)
            }

            for arg in arguments.dropFirst() {
                if let bundle = Self.existingBundle(containing: arg) {
                    return .app(name: Self.displayName(of: bundle), bundleURL: bundle)
                }
            }

            // 4. Label family match against installed apps
            if let matchedID = StartupItemOwnership.app(forLabel: label, among: bundles.map(\.identifier)),
                let match = app(withIdentifier: matchedID)
            {
                return .app(name: match.name, bundleURL: match.url)
            }

            // Orphan check: explicit absolute executable path whose target is missing on disk
            if let program, program.hasPrefix("/"), Self.isMissing(program) {
                return .orphan(missingProgram: URL(fileURLWithPath: program))
            }

            // A developer named by the label, only when the label is a reverse domain name: `com.vendor.agent`, not
            // `homebrew.mxcl.redis` (PS21).
            let parts = label.split(separator: ".")
            if parts.count >= 2, Self.domainPrefixes.contains(parts[0].lowercased()) {
                let vendor = String(parts[1])
                if vendor.lowercased() != "apple" && vendor.count > 1 {
                    return .developer(vendor.capitalized)
                }
            }
            return .unidentified
        }

        /// The first parts of the reverse domain names labels start with.
        private static let domainPrefixes: Set<String> = [
            "com", "org", "net", "io", "co", "app", "dev", "me", "info", "biz", "edu", "gov", "us", "uk", "de", "fr",
            "jp", "cn", "kr", "ru", "nl", "se", "ch", "at", "be", "ca", "au", "it", "es", "pl", "cz", "dk", "fi", "no",
            "eu", "tv", "cc", "ai",
        ]

        /// Whether the program at `path` is known to be missing: the volume it lives on is here and the system says
        /// there is no such file. A folder Clarify may not look into (EACCES, EPERM) or a disk that is not connected
        /// leaves it unknown, never missing (PS10).
        static func isMissing(_ path: String, volumesRoot: String = "/Volumes") -> Bool {
            let parts = path.split(separator: "/", omittingEmptySubsequences: true)
            if path.hasPrefix(volumesRoot + "/"), parts.count >= 2 {
                var volume = stat()
                if lstat(volumesRoot + "/" + parts[1], &volume) != 0 {
                    return false
                }
            }
            var info = stat()
            if lstat(path, &info) == 0 {
                guard info.st_mode & S_IFMT == S_IFLNK else { return false }
                return stat(path, &info) != 0 && (errno == ENOENT || errno == ENOTDIR)
            }
            return errno == ENOENT || errno == ENOTDIR
        }

        private func app(withIdentifier identifier: String) -> (name: String, url: URL)? {
            let folded = identifier.lowercased()
            if let hit = bundles.first(where: { $0.identifier.lowercased() == folded }) {
                return (hit.name, hit.url)
            }
            guard let external = appWithIdentifier(identifier),
                FileManager.default.fileExists(atPath: external.path),
                !external.standardizedFileURL.pathComponents.contains(where: { $0 == ".Trash" || $0 == ".Trashes" })
            else { return nil }
            return (Self.displayName(of: external), external)
        }

        private func authorizedClient(of program: URL) -> (name: String, url: URL)? {
            let resolved = program.resolvingSymlinksInPath()
            let info: [String: Any]? =
                AppBundleInspector.embeddedInfo(ofExecutableAt: resolved)
                ?? {
                    guard resolved.deletingLastPathComponent().lastPathComponent == "MacOS" else { return nil }
                    let plistURL = resolved.deletingLastPathComponent().deletingLastPathComponent()
                        .appendingPathComponent("Info.plist")
                    guard let data = try? Data(contentsOf: plistURL) else { return nil }
                    return try? PropertyListSerialization.propertyList(from: data, options: [], format: nil)
                        as? [String: Any]
                }()
            let requirements = (info?["SMAuthorizedClients"] as? [String]) ?? []
            for req in requirements {
                for id in StartupItemOwnership.identifiers(inRequirement: req) {
                    if let match = app(withIdentifier: id) {
                        return match
                    }
                }
            }
            return nil
        }

        private static func existingBundle(containing path: String) -> URL? {
            guard path.hasPrefix("/") else { return nil }
            let rawURL = URL(fileURLWithPath: path).standardizedFileURL
            for candidate in [rawURL, rawURL.resolvingSymlinksInPath()] {
                guard let appPath = StartupItemOwnership.outermostApp(in: candidate.path) else { continue }
                let bundle = URL(fileURLWithPath: appPath, isDirectory: true)
                if FileManager.default.fileExists(atPath: bundle.path) {
                    return bundle
                }
            }
            return nil
        }

        private static func displayName(of bundle: URL) -> String {
            let info = AppBundleInspector.infoDictionary(of: bundle)
            return (info["CFBundleDisplayName"] as? String)
                ?? (info["CFBundleName"] as? String)
                ?? bundle.deletingPathExtension().lastPathComponent
        }

        private static func appBundles(in root: URL, maxDepth: Int) -> [URL] {
            guard maxDepth > 0,
                let entries = try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
            else { return [] }
            var found: [URL] = []
            for entry in entries {
                if entry.pathExtension.lowercased() == "app" {
                    found.append(entry)
                } else if maxDepth > 1,
                    (try? entry.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true,
                    (try? entry.resourceValues(forKeys: [.isSymbolicLinkKey]))?.isSymbolicLink != true
                {
                    found.append(contentsOf: appBundles(in: entry, maxDepth: maxDepth - 1))
                }
            }
            return found
        }
    }
}
