import Foundation

public struct PrivacyItem: Sendable, Identifiable {
    public let id = UUID()
    public let source: Source
    public let name: String
    public let subtitle: String
    public let path: URL
    public let itemCount: Int

    public init(source: Source, name: String, subtitle: String, path: URL, itemCount: Int) {
        self.source = source
        self.name = name
        self.subtitle = subtitle
        self.path = path
        self.itemCount = itemCount
    }

    public enum Source: String, Sendable, CaseIterable, Identifiable {
        case safari = "Safari"
        case chrome = "Google Chrome"
        case recentItems = "Recent Items Lists"
        case wifiNetworks = "Wi-Fi Networks"

        public var id: String { rawValue }

        public var icon: String {
            switch self {
            case .safari: return "safari.fill"
            case .chrome: return "globe.americas.fill"
            case .recentItems: return "clock.arrow.circlepath"
            case .wifiNetworks: return "wifi.circle.fill"
            }
        }
    }
}
