import Foundation

/// What the Protection screen's privacy and permission cards count, as `PersistenceScanning` reads it. A count is nil
/// when Clarify could not read it, and the screens show nothing for it (ADR-CLARIFY-2026-10-29-004).
public struct ProtectionAuditSnapshot: Sendable {
    public let chromeCookiesCount: Int?
    public let chromeHistoryCount: Int?
    public let chromeAutofillCount: Int?
    /// The downloads Chrome's Downloads list holds.
    public let chromeDownloadsCount: Int?
    public let recentServersCount: Int?
    public let recentAppsCount: Int?
    public let recentDocsCount: Int?
    public let safariHistoryCount: Int?
    public let openWifiCount: Int?
    public let secureWifiCount: Int?
    /// The apps that can ask for the camera, and those that can ask for the microphone: their Info.plist says why they
    /// would.
    public let cameraAppPaths: [String]
    public let microphoneAppPaths: [String]
    /// The apps macOS allows to use the camera, and those it allows to use the microphone, as its privacy database
    /// records them; both nil when Clarify could not read that database, as without Full Disk Access
    /// (ADR-CLARIFY-2026-11-30-003).
    public let cameraAllowedAppPaths: [String]?
    public let microphoneAllowedAppPaths: [String]?

    public init(
        chromeCookiesCount: Int? = nil,
        chromeHistoryCount: Int? = nil,
        chromeAutofillCount: Int? = nil,
        chromeDownloadsCount: Int? = nil,
        recentServersCount: Int? = nil,
        recentAppsCount: Int? = nil,
        recentDocsCount: Int? = nil,
        safariHistoryCount: Int? = nil,
        openWifiCount: Int? = nil,
        secureWifiCount: Int? = nil,
        cameraAppPaths: [String] = [],
        microphoneAppPaths: [String] = [],
        cameraAllowedAppPaths: [String]? = nil,
        microphoneAllowedAppPaths: [String]? = nil
    ) {
        self.chromeCookiesCount = chromeCookiesCount
        self.chromeHistoryCount = chromeHistoryCount
        self.chromeAutofillCount = chromeAutofillCount
        self.chromeDownloadsCount = chromeDownloadsCount
        self.recentServersCount = recentServersCount
        self.recentAppsCount = recentAppsCount
        self.recentDocsCount = recentDocsCount
        self.safariHistoryCount = safariHistoryCount
        self.openWifiCount = openWifiCount
        self.secureWifiCount = secureWifiCount
        self.cameraAppPaths = cameraAppPaths
        self.microphoneAppPaths = microphoneAppPaths
        self.cameraAllowedAppPaths = cameraAllowedAppPaths
        self.microphoneAllowedAppPaths = microphoneAllowedAppPaths
    }
}
