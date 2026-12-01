import AppKit
import ClarifyDomain
import Foundation
import UniformTypeIdentifiers

/// Reads and switches macOS default application handlers through `NSWorkspace` for the five `DefaultAppRole`s.
enum WorkspaceDefaultApps {
    /// What Clarify asks LaunchServices, through `NSWorkspace` on this Mac; the tests answer instead, so they never
    /// change a default app.
    struct Workspace: Sendable {
        var appForURL: @Sendable (URL) -> URL?
        var appsForURL: @Sendable (URL) -> [URL]
        var appForType: @Sendable (UTType) -> URL?
        var appsForType: @Sendable (UTType) -> [URL]
        var setForScheme: @Sendable (URL, String) async throws -> Void
        var setForType: @Sendable (URL, UTType) async throws -> Void
        var info: @Sendable (URL) -> [String: Any]

        static let live = Workspace(
            appForURL: { NSWorkspace.shared.urlForApplication(toOpen: $0) },
            appsForURL: { NSWorkspace.shared.urlsForApplications(toOpen: $0) },
            appForType: { NSWorkspace.shared.urlForApplication(toOpen: $0) },
            appsForType: { NSWorkspace.shared.urlsForApplications(toOpen: $0) },
            setForScheme: { try await NSWorkspace.shared.setDefaultApplication(at: $0, toOpenURLsWithScheme: $1) },
            setForType: { try await NSWorkspace.shared.setDefaultApplication(at: $0, toOpen: $1) },
            info: { AppBundleInspector.infoDictionary(of: $0) })
    }

    /// Each role's current app and the apps that can take it, read off the main thread: LaunchServices' answers and
    /// each app's Info.plist (`NSWorkspace`'s URL queries need no main thread).
    @concurrent static func loadBindings(workspace: Workspace = .live) async -> [DefaultAppBinding] {
        DefaultAppRole.allCases.map { role in
            DefaultAppBinding(
                role: role, currentHandler: currentHandler(for: role, workspace: workspace),
                candidates: availableHandlers(for: role, workspace: workspace))
        }
    }

    static func currentHandler(for role: DefaultAppRole, workspace: Workspace = .live) -> DefaultAppOption? {
        if let probe = probeURL(for: role) {
            return workspace.appForURL(probe).map { option(for: $0, workspace: workspace) }
        }
        if let type = contentType(for: role) {
            return workspace.appForType(type).map { option(for: $0, workspace: workspace) }
        }
        return nil
    }

    static func availableHandlers(for role: DefaultAppRole, workspace: Workspace = .live) -> [DefaultAppOption] {
        let urls: [URL]
        if let probe = probeURL(for: role) {
            urls = workspace.appsForURL(probe)
        } else if let type = contentType(for: role) {
            urls = workspace.appsForType(type)
        } else {
            urls = []
        }
        var seen = Set<String>()
        return
            urls
            .map { option(for: $0, workspace: workspace) }
            .filter { seen.insert($0.bundleIdentifier.lowercased()).inserted }
            .sorted { $0.displayName.localizedStandardCompare($1.displayName) == .orderedAscending }
    }

    /// Makes `bundleURL` the app for `role`; true once it is. Choosing the app that already is asks nothing; for the web
    /// browser, http decides, as macOS may answer the https request on its own after asking about http.
    static func setDefaultApplication(
        _ bundleURL: URL, for role: DefaultAppRole, workspace: Workspace = .live
    ) async -> Bool {
        if currentHandler(for: role, workspace: workspace)?.bundleURL.standardizedFileURL
            == bundleURL.standardizedFileURL
        {
            return true
        }
        do {
            switch role {
            case .webBrowser:
                try await workspace.setForScheme(bundleURL, "http")
                try? await workspace.setForScheme(bundleURL, "https")
            case .mail:
                try await workspace.setForScheme(bundleURL, "mailto")
            case .pdf, .archive, .plainText:
                guard let type = contentType(for: role) else { return false }
                try await workspace.setForType(bundleURL, type)
            }
            return true
        } catch {
            return false
        }
    }

    private static func probeURL(for role: DefaultAppRole) -> URL? {
        switch role {
        case .webBrowser: return URL(string: "https://example.com")
        case .mail: return URL(string: "mailto:user@example.com")
        case .pdf, .archive, .plainText: return nil
        }
    }

    private static func contentType(for role: DefaultAppRole) -> UTType? {
        switch role {
        case .webBrowser, .mail: return nil
        case .pdf: return .pdf
        case .archive: return .zip
        case .plainText: return .plainText
        }
    }

    private static func option(for url: URL, workspace: Workspace) -> DefaultAppOption {
        let info = workspace.info(url)
        let name =
            (info["CFBundleDisplayName"] as? String)
            ?? (info["CFBundleName"] as? String)
            ?? url.deletingPathExtension().lastPathComponent
        let id =
            (info["CFBundleIdentifier"] as? String)
            ?? Bundle(url: url)?.bundleIdentifier
            ?? url.standardizedFileURL.path
        return DefaultAppOption(bundleURL: url, bundleIdentifier: id, displayName: name)
    }
}
