import Foundation

/// What Security's Remove may move to the Trash: a threat's file, unless the threat names none, the file sits in an
/// applications folder (an app is uninstalled from Applications), people edit it by hand like a crontab,
/// `SafetyExclusionPolicy` protects it or calls it a root, or it is a folder that holds an applications folder or a
/// crontab. Each rule looks at the path as written and at its real path, links resolved,
/// so a link cannot lead around it; folders compare without regard to case, as the Mac's disk does.
public struct ThreatRemovalPolicy: Sendable {
    /// What Remove does with a threat's file: moves the file at the URL, or refuses.
    public enum Verdict: Sendable, Equatable {
        case move(URL)
        case refuse(ThreatRemovalOutcome.Refusal)
    }

    /// The folders that hold apps, such as `/Applications` and `~/Applications`.
    public let applicationFolders: [URL]
    /// The files, or folders of files, that people edit by hand, such as `/etc/crontab`.
    public let handEditedPaths: [URL]

    public init(applicationFolders: [URL], handEditedPaths: [URL]) {
        self.applicationFolders = applicationFolders
        self.handEditedPaths = handEditedPaths
    }

    /// The verdict for a threat's file at `path`, whose real path, links resolved, is `realPath` when it is known.
    public func verdict(for path: String?, realPath: String? = nil) -> Verdict {
        guard let path, path.hasPrefix("/") else { return .refuse(.noFile) }
        let url = URL(fileURLWithPath: path).standardized
        let forms = [url] + (realPath.map { [URL(fileURLWithPath: $0).standardized] } ?? [])
        if forms.contains(where: { Self.isInside($0, anyOf: handEditedPaths) }) {
            return .refuse(.editByHand)
        }
        if forms.contains(where: { Self.isInside($0, anyOf: applicationFolders) }) {
            return .refuse(.application)
        }
        let refusedFolders = applicationFolders + handEditedPaths
        if forms.contains(where: { form in
            SafetyExclusionPolicy.isProtected(url: form) || SafetyExclusionPolicy.isSystemOrRootProtected(url: form)
                || refusedFolders.contains { Self.isInside($0, anyOf: [form]) }
        }) {
            return .refuse(.protectedLocation)
        }
        return .move(url)
    }

    /// Whether `url` is one of `folders` or inside one of them.
    private static func isInside(_ url: URL, anyOf folders: [URL]) -> Bool {
        let path = url.path.lowercased()
        return folders.contains { folder in
            let base = folder.standardized.path.lowercased()
            return path == base || path.hasPrefix(base + "/")
        }
    }
}
