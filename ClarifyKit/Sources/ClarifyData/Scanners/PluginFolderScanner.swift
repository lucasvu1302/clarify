import ClarifyDomain
import Foundation

/// Scans third-party macOS plug-in bundles across user (`~/Library`) and system (`/Library`) folders.
enum PluginFolderScanner {
    static let locations: [(kind: PluginKind, folder: String, extensions: Set<String>)] = [
        (.preferencePane, "PreferencePanes", ["prefpane"]),
        (.quickLook, "QuickLook", ["qlgenerator"]),
        (.spotlight, "Spotlight", ["mdimporter"]),
        (.screenSaver, "Screen Savers", ["saver"]),
        (.audioPlugin, "Audio/Plug-Ins/Components", ["component"]),
        (.audioPlugin, "Audio/Plug-Ins/VST", ["vst"]),
        (.audioPlugin, "Audio/Plug-Ins/VST3", ["vst3"]),
        (.audioPlugin, "Audio/Plug-Ins/HAL", ["driver"]),
    ]

    /// The plug-ins in the user's and the system's Library folders, by name; none when the scan is cancelled, so a
    /// cancelled scan never passes for a whole one. Protected names count only in the system's folders, and only the
    /// plug-in's own name and identifier, never the folders above it: the user's own plug-ins are the user's, whatever
    /// they are called (spec 30-006, PS2, PS7, PS23).
    static func scan(userLibrary: URL, systemLibrary: URL) -> [PluginItem] {
        var discovered: [PluginItem] = []
        let fm = FileManager.default

        for (libraryRoot, isSystemWide) in [(userLibrary, false), (systemLibrary, true)] {
            for location in locations {
                if Task.isCancelled { return [] }
                let dir = libraryRoot.appendingPathComponent(location.folder, isDirectory: true)
                guard let entries = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) else {
                    continue
                }
                for entry in entries {
                    let ext = entry.pathExtension.lowercased()
                    guard location.extensions.contains(ext) else { continue }
                    guard !TrashMover.isSymbolicLink(entry),
                        !SafetyExclusionPolicy.isProtected(url: entry),
                        !AppBundleInspector.isSystemRestricted(entry)
                    else { continue }
                    if isSystemWide,
                        PrivilegedPathPolicy.isProtectedName(entry.lastPathComponent)
                            || AppBundleInspector.bundleIdentifier(of: entry).map(PrivilegedPathPolicy.isProtectedName)
                                == true
                    {
                        continue
                    }
                    let tree = DirectoryMetrics.measureTree(entry)
                    guard tree.isComplete else { return [] }
                    let bytes = tree.allocatedBytes > 0 ? tree.allocatedBytes : tree.logicalBytes
                    let name = entry.deletingPathExtension().lastPathComponent
                    discovered.append(
                        PluginItem(
                            url: entry,
                            name: name,
                            kind: location.kind,
                            sizeBytes: bytes,
                            isSystemWide: isSystemWide
                        )
                    )
                }
            }
        }

        return discovered.sorted {
            $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
    }
}
