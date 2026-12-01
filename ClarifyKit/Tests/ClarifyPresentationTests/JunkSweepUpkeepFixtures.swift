import ClarifyDomain
import Foundation

/// Junk of every category for the Cleanup tests, and maintenance tasks and startup items for the Performance tests.
/// Their paths are under `/tmp/clarify-tests-cleanup`, and nothing reads them.
nonisolated enum JunkSweepUpkeepFixtures {
    static let root = URL(fileURLWithPath: "/tmp/clarify-tests-cleanup")

    static func junk(
        _ path: String, bytes: Int64, _ category: JunkItem.Category, safe: Bool, count: Int = 1, title: String? = nil
    ) -> JunkItem {
        JunkItem(
            url: root.appendingPathComponent(path), sizeBytes: bytes, category: category, isSafeToAutoSelect: safe,
            itemCount: count, customTitle: title)
    }

    static let junk: [JunkItem] = [
        junk("Library/Caches/com.apple.Safari", bytes: 120_000_000, .systemCache, safe: true, count: 40),
        junk("Library/Caches/com.google.Chrome", bytes: 300_000_000, .userCache, safe: true, count: 900),
        junk("Library/Caches/Electron", bytes: 0, .userCache, safe: true),
        junk("private/var/log/system.log", bytes: 5_000_000, .systemLogs, safe: false),
        junk("Library/Logs/DiagnosticReports", bytes: 2_000_000, .userLogs, safe: true, count: 12),
        junk("Library/Preferences/old.plist", bytes: 4_000, .brokenPreferences, safe: true),
        junk(
            "Library/Developer/DerivedData/Project-abc", bytes: 2_000_000_000, .xcodeDerivedData, safe: true,
            title: "Project"),
        junk("Library/Developer/CoreSimulator/Caches", bytes: 700_000_000, .xcodeSimulators, safe: true),
        junk(".ollama/models", bytes: 4_000_000_000, .aiFiles, safe: false, count: 3),
        junk(".Trash", bytes: 600_000_000, .trashFolders, safe: true, count: 70),
        junk(".Trash/installer.pkg", bytes: 50_000_000, .trashFolders, safe: true),
        junk("Downloads/movie.mp4.download", bytes: 1_500_000, .brokenDownloads, safe: true),
    ]

    static let tasks: [MaintenanceTaskItem] = MaintenanceTaskType.allCases.enumerated().map { index, kind in
        MaintenanceTaskItem(
            kind: kind, description: "Runs \(kind.rawValue).",
            isSelected: index % 2 == 0)
    }

    static func startup(_ name: String, kind: StartupItem.StartupKind, selected: Bool = false) -> StartupItem {
        StartupItem(
            name: name, path: root.appendingPathComponent("LaunchAgents/\(name).plist"),
            iconPath: root.appendingPathComponent("Applications/\(name).app").path, kind: kind,
            isSelectedForRemoval: selected)
    }

    static let startupItems: [StartupItem] = [
        startup("Dropbox", kind: .loginItem, selected: true),
        startup("Raycast", kind: .loginItem),
        startup("Spotify", kind: .loginItem),
        startup("com.example.updater", kind: .backgroundAgent, selected: true),
        startup("com.example.helper", kind: .backgroundAgent),
        startup("com.vendor.sync", kind: .backgroundAgent, selected: true),
        startup("org.tool.daemon", kind: .backgroundAgent),
    ]
}
