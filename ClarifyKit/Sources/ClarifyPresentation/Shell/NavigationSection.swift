import AppKit
import ClarifyDomain
import SwiftUI

public enum NavigationSection: String, CaseIterable, Identifiable, Sendable {
    case checkup = "Checkup"
    case junkSweep = "Junk Sweep"
    case security = "Security"
    case upkeep = "Upkeep"
    case apps = "Apps"
    case fileReview = "File Review"
    case storageMap = "Storage Map"
    case cloudFiles = "Cloud Files"
    case quickTools = "Quick Tools"
    case liveMonitor = "Live Monitor"

    public var id: String { rawValue }

    public static var topSections: [NavigationSection] {
        [.checkup, .junkSweep, .security, .upkeep, .apps, .fileReview, .storageMap, .cloudFiles]
    }

    public static var bottomSections: [NavigationSection] {
        [.quickTools, .liveMonitor]
    }

    public var icon: String {
        IconCatalog.sectionSymbol(self)
    }

    /// Whether the scan action bar hides on this section: on its results except Checkup's, and always on Quick Tools
    /// and Live Monitor.
    func hidesScanOrb(inResults: Bool) -> Bool {
        (inResults && self != .checkup) || self == .quickTools || self == .liveMonitor
    }

    public var theme: ModuleTheme {
        switch self {
        case .checkup: return .checkup
        case .junkSweep: return .junkSweep
        case .security: return .security
        case .upkeep: return .upkeep
        case .apps: return .apps
        case .fileReview: return .fileReview
        case .storageMap: return .storageMap
        case .cloudFiles: return .cloudFiles
        case .quickTools: return .quickTools
        case .liveMonitor: return .liveMonitor
        }
    }
}
