import Foundation

/// Routes `clarify://` URLs and `.app` document opens into Clarify's shell and sub-managers.
public enum DeepLink: Equatable, Sendable {
    public enum Section: String, CaseIterable, Equatable, Sendable {
        case checkup
        case junkSweep
        case security
        case upkeep
        case apps
        case fileReview
        case storageMap
        case cloudFiles
        case quickTools
        case liveMonitor
    }

    public enum AppsDestination: String, Equatable, Sendable {
        case uninstaller
        case updater
        case leftovers
        case installers
        case defaultApps
    }

    case section(Section, startScan: Bool)
    case upkeepExtensions
    case appsTab(AppsDestination)
    case applicationAction(bundleID: String, reset: Bool)
    case inspectApplicationBundle(URL)

    public static func parse(_ url: URL) -> DeepLink? {
        if url.isFileURL {
            guard url.pathExtension.lowercased() == "app" else { return nil }
            return .inspectApplicationBundle(url.standardizedFileURL)
        }
        guard url.scheme?.lowercased() == "clarify",
            let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        else { return nil }

        let route = (components.host ?? components.path.trimmingCharacters(in: CharacterSet(charactersIn: "/")))
            .lowercased()
        let bundleID = components.queryItems?
            .first(where: { $0.name.lowercased() == "bundleid" || $0.name.lowercased() == "id" })?
            .value?
            .trimmingCharacters(in: .whitespacesAndNewlines)

        switch route {
        case "checkup":
            return .section(.checkup, startScan: false)
        case "scan":
            return .section(.checkup, startScan: true)
        case "junk-sweep", "junk":
            return .section(.junkSweep, startScan: false)
        case "security":
            return .section(.security, startScan: false)
        case "upkeep":
            return .section(.upkeep, startScan: false)
        case "extensions", "plugins":
            return .upkeepExtensions
        case "apps", "uninstaller":
            return .appsTab(.uninstaller)
        case "updater", "updates":
            return .appsTab(.updater)
        case "leftovers":
            return .appsTab(.leftovers)
        case "installers":
            return .appsTab(.installers)
        case "default-apps", "defaults":
            return .appsTab(.defaultApps)
        case "file-review":
            return .section(.fileReview, startScan: false)
        case "storage-map":
            return .section(.storageMap, startScan: false)
        case "cloud-files", "cloud":
            return .section(.cloudFiles, startScan: false)
        case "quick-tools", "tools":
            return .section(.quickTools, startScan: false)
        case "live-monitor", "monitor":
            return .section(.liveMonitor, startScan: false)
        case "uninstall":
            guard let bundleID, !bundleID.isEmpty else { return .appsTab(.uninstaller) }
            return .applicationAction(bundleID: bundleID, reset: false)
        case "reset":
            guard let bundleID, !bundleID.isEmpty else { return .appsTab(.uninstaller) }
            return .applicationAction(bundleID: bundleID, reset: true)
        default:
            return nil
        }
    }
}
