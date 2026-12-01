#if DEBUG
    import ClarifyComposition
    import ClarifyPresentation
    import SwiftUI

    /// Xcode previews of the main window and every screen, built by the composition root like the app.
    /// A preview shows a screen as it opens; nothing scans or cleans until a button in the canvas is pressed.
    struct ClarifyPreviews: PreviewProvider {
        static var previews: some View {
            let dependencies = ClarifyRuntime.live()
            let _ = ClarifyRuntime.configure(dependencies)
            MainShellView(dependencies: dependencies)
                .frame(width: 1200, height: 720)
                .previewDisplayName("Main window")
            CheckupScreen(orchestrator: dependencies.makeCheckup())
                .frame(width: 947, height: 720)
                .previewDisplayName("Checkup")
            JunkSweepScreen(engine: dependencies.makeJunkScanner())
                .frame(width: 947, height: 720)
                .previewDisplayName("Junk Sweep")
            SecurityScreen(
                scanner: dependencies.makePersistenceScanner(), fileSystem: dependencies.fileSystem,
                appQuitter: dependencies.appQuitter
            )
            .frame(width: 947, height: 720)
            .previewDisplayName("Security")
            UpkeepScreen(
                engine: dependencies.makePerformanceMaintainer(), helperClient: dependencies.makePrivilegedRunner(),
                appQuitter: dependencies.appQuitter
            )
            .frame(width: 947, height: 720)
            .previewDisplayName("Upkeep")
            AppsScreen(engine: dependencies.makeApplicationsManager())
                .frame(width: 947, height: 720)
                .previewDisplayName("Apps")
            FileReviewScreen(engine: dependencies.makeFileReviewScanner())
                .frame(width: 947, height: 720)
                .previewDisplayName("File Review")
            StorageMapScreen(engine: dependencies.makeStorageMapScanner())
                .frame(width: 947, height: 720)
                .previewDisplayName("Storage Map")
            CloudFilesScreen(cloudFiles: dependencies.cloudFiles)
                .frame(width: 947, height: 720)
                .previewDisplayName("Cloud Files")
            QuickToolsScreen { _ in }
                .frame(width: 947, height: 720)
                .previewDisplayName("Quick Tools")
            LiveMonitorScreen(service: dependencies.makeTelemetry())
                .frame(width: 947, height: 720)
                .previewDisplayName("Live Monitor")
        }
    }
#endif
