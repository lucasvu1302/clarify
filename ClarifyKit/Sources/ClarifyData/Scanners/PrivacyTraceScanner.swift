import ClarifyDomain
import Foundation

/// The Privacy screen's traces: what `PrivacyAuditReader` counted in Safari, Chrome, Recent Items and the Wi-Fi
/// networks, one item for each count it could read (ADR-CLARIFY-2026-10-29-004). Clarify clears none of them there.
public actor PrivacyTraceScanner {
    let reader: PrivacyAuditReader

    public init() {
        self.init(
            reader: PrivacyAuditReader(roots: .live, recentItems: .live, locateApp: PrivacyAuditReader.liveLocateApp))
    }

    /// A scanner that counts through `reader`, for the tests.
    init(reader: PrivacyAuditReader) {
        self.reader = reader
    }

    public func scanPrivacyTraces() async -> PrivacyScanResult {
        // The screen lists no permission, so the reader walks no app.
        let audit = reader.snapshot(listingApps: false)
        let recentItems = reader.roots.home.appendingPathComponent(
            "Library/Application Support/com.apple.sharedfilelist")
        let chrome = reader.chromeProfile
        // Each trace's source, its name as the Protection manager shows it, where it lives, and its count.
        let traces: [(PrivacyItem.Source, String, URL, Int?)] = [
            (.safari, "Browsing History", reader.safariHistory, audit.safariHistoryCount),
            (.chrome, "Browsing History", chrome.appendingPathComponent("History"), audit.chromeHistoryCount),
            (.chrome, "Cookies", chrome, audit.chromeCookiesCount),
            (.chrome, "Autofill Values", chrome.appendingPathComponent("Web Data"), audit.chromeAutofillCount),
            (.recentItems, "Recently Launched Applications", recentItems, audit.recentAppsCount),
            (.recentItems, "Recently Opened Documents", recentItems, audit.recentDocsCount),
            (.recentItems, "Recently Accessed Servers", recentItems, audit.recentServersCount),
            (.wifiNetworks, "Open Wi-Fi Networks", reader.wifiPreferences, audit.openWifiCount),
            (.wifiNetworks, "Secure Wi-Fi Networks", reader.wifiPreferences, audit.secureWifiCount),
        ]
        return PrivacyScanResult(
            items: traces.compactMap { source, name, path, count in
                count.map { PrivacyItem(source: source, name: name, subtitle: path.path, path: path, itemCount: $0) }
            })
    }
}
