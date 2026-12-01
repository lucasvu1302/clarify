import ClarifyData
import ClarifyDomain
import ClarifyPresentation
import Foundation

/// The composition root: the one place that builds ClarifyData's adapters and hands them to the screens.
public enum ClarifyRuntime {
    /// Hands activation over to an already-running Clarify process (`ADR-WS-2026-10-23-001`): this copy passes on what it
    /// was launched to open and ends once launched.
    @MainActor
    public static func handOverIfAnotherCopyRuns() {
        SingleCopyLaunch.handOverIfAnotherCopyRuns()
    }

    /// Whether this copy hands over to an earlier one; the app delegate then sets up no window, menu or watcher.
    @MainActor
    public static var isHandingOver: Bool {
        SingleCopyLaunch.isHandingOver
    }

    /// Keeps `urls` for the earlier copy this one hands over to, and returns true; false when this copy opens them.
    @MainActor
    public static func handOverOpenedURLs(_ urls: [URL]) -> Bool {
        SingleCopyLaunch.handOverOpenedURLs(urls)
    }

    /// Reopens Clarify's window when a second copy launches and hands activation over to this one.
    public static func observeHandOvers() -> NSObjectProtocol? {
        SingleCopyLaunch.observeHandOvers()
    }

    /// The adapters the app runs with.
    public static func live() -> ClarifyDependencies {
        let settings = SettingsStoreRepository()
        return ClarifyDependencies(
            makeCheckup: {
                CheckupUseCase(
                    junkScanner: JunkScanner(),
                    performanceEngine: MaintenanceService(),
                    fileReviewEngine: FileReviewScanner(),
                    protectionScanner: PersistenceScanner(),
                    applicationsEngine: ApplicationsService(),
                    settings: settings,
                    sounds: SoundPlayerFeedback()
                )
            },
            makeJunkScanner: { JunkScanner() },
            makePersistenceScanner: { PersistenceScanner() },
            makePerformanceMaintainer: { MaintenanceService() },
            makePrivilegedRunner: { PrivilegedCommandRunner() },
            makeApplicationsManager: { ApplicationsService() },
            makeFileReviewScanner: { FileReviewScanner() },
            makeStorageMapScanner: { StorageMapScanner() },
            makePrivacyScanner: { PrivacyTraceScanner() },
            makeTelemetry: { SystemTelemetryReader() },
            cloudFiles: CloudDriveScanner(),
            fileSystem: LocalFileSystem(),
            appQuitter: RunningAppQuitter(),
            settings: settings,
            permissions: SystemPermissionProbe(),
            languages: AppLanguageStore(),
            relauncher: AppRelauncher(),
            trashWatcher: TrashFolderWatcher()
        )
    }

    /// Gives the long-lived window controllers what they need, before the first window or status item opens.
    @MainActor
    public static func configure(_ dependencies: ClarifyDependencies) {
        // Made once, so the Language setting knows the language Clarify started in.
        let language = LanguageCoordinator(store: dependencies.languages, relauncher: dependencies.relauncher)
        SettingsWindowController.shared.configure(
            settings: dependencies.settings, permissions: dependencies.permissions, language: language)
        StatusBarMenuController.shared.configure(
            settings: dependencies.settings,
            telemetry: SerialTelemetrySampler(dependencies.makeTelemetry())
        )
        TrashWatchController.shared.configure(
            watcher: dependencies.trashWatcher,
            settings: dependencies.settings
        )
    }
}
