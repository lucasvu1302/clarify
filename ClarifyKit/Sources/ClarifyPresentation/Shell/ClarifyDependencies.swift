import ClarifyDomain

/// What the screens need from the outer layers, built once by the composition root (`ClarifyRuntime`).
///
/// Engines come as factories: a screen makes its own engine each time it is created, as the prototype's
/// screens did with `private let engine = Engine()`. Stateless services are shared.
public struct ClarifyDependencies {
    public var makeCheckup: () -> CheckupUseCase
    public var makeJunkScanner: () -> any JunkScanning
    public var makePersistenceScanner: () -> any PersistenceScanning
    public var makePerformanceMaintainer: () -> any PerformanceMaintaining
    public var makePrivilegedRunner: () -> any PrivilegedCommandRunning
    public var makeApplicationsManager: () -> any ApplicationsManaging
    public var makeFileReviewScanner: () -> any FileReviewScanning
    public var makeStorageMapScanner: () -> any StorageMapScanning
    public var makePrivacyScanner: () -> any PrivacyScanning
    public var makeTelemetry: () -> any TelemetrySampling
    public var cloudFiles: any CloudFileScanning
    public var fileSystem: any FileExistenceChecking
    /// Tells which apps are open and asks them to quit, for the steps that clean files an app keeps open.
    public var appQuitter: any AppQuitting
    public var settings: any SettingsRepository
    public var permissions: any PermissionProbing
    public var languages: any InterfaceLanguageStoring
    public var relauncher: any AppRelaunching
    public var trashWatcher: any TrashWatching

    public init(
        makeCheckup: @escaping () -> CheckupUseCase,
        makeJunkScanner: @escaping () -> any JunkScanning,
        makePersistenceScanner: @escaping () -> any PersistenceScanning,
        makePerformanceMaintainer: @escaping () -> any PerformanceMaintaining,
        makePrivilegedRunner: @escaping () -> any PrivilegedCommandRunning,
        makeApplicationsManager: @escaping () -> any ApplicationsManaging,
        makeFileReviewScanner: @escaping () -> any FileReviewScanning,
        makeStorageMapScanner: @escaping () -> any StorageMapScanning,
        makePrivacyScanner: @escaping () -> any PrivacyScanning,
        makeTelemetry: @escaping () -> any TelemetrySampling,
        cloudFiles: any CloudFileScanning,
        fileSystem: any FileExistenceChecking,
        appQuitter: any AppQuitting,
        settings: any SettingsRepository,
        permissions: any PermissionProbing,
        languages: any InterfaceLanguageStoring,
        relauncher: any AppRelaunching,
        trashWatcher: any TrashWatching = PassiveTrashWatcher()
    ) {
        self.makeCheckup = makeCheckup
        self.makeJunkScanner = makeJunkScanner
        self.makePersistenceScanner = makePersistenceScanner
        self.makePerformanceMaintainer = makePerformanceMaintainer
        self.makePrivilegedRunner = makePrivilegedRunner
        self.makeApplicationsManager = makeApplicationsManager
        self.makeFileReviewScanner = makeFileReviewScanner
        self.makeStorageMapScanner = makeStorageMapScanner
        self.makePrivacyScanner = makePrivacyScanner
        self.makeTelemetry = makeTelemetry
        self.cloudFiles = cloudFiles
        self.fileSystem = fileSystem
        self.appQuitter = appQuitter
        self.settings = settings
        self.permissions = permissions
        self.languages = languages
        self.relauncher = relauncher
        self.trashWatcher = trashWatcher
    }
}
