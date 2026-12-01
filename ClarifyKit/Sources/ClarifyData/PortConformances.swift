import ClarifyDomain

// The engines answer the Domain ports with the methods they already have.

extension JunkScanner: JunkScanning {}
extension PersistenceScanner: PersistenceScanning {}
extension MaintenanceService: PerformanceMaintaining {}
extension PrivilegedCommandRunner: PrivilegedCommandRunning {}
extension ApplicationsService: ApplicationsManaging {}
extension FileReviewScanner: FileReviewScanning {}
extension StorageMapScanner: StorageMapScanning {}
extension PrivacyTraceScanner: PrivacyScanning {}
extension SystemTelemetryReader: TelemetrySampling {}
extension RunningAppQuitter: AppQuitting {}
