import AppKit
import ClarifyDomain
import ImageIO
import SwiftUI

// MARK: - Clarify Per-Page Optical Gem Ambient Palette (ADR-CLARIFY-2026-11-26-002)

public enum ModuleTheme: String, CaseIterable, Identifiable, Sendable {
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
    case privacy = "Privacy"
    case suggestions = "Suggestions"

    public var id: String { rawValue }

    /// Deep atmospheric base hex unique to each module page.
    public var backgroundHex: UInt32 {
        switch self {
        case .checkup: return 0x050E24
        case .junkSweep: return 0x041F1A
        case .security, .privacy: return 0x260714
        case .upkeep: return 0x241004
        case .apps: return 0x071233
        case .fileReview: return 0x041E29
        case .storageMap: return 0x13092E
        case .cloudFiles: return 0x04182E
        case .quickTools: return 0x111622
        case .liveMonitor, .suggestions: return 0x061A21
        }
    }

    /// Three rotating radial gradient lobes for `LiveBackgroundView` per-page ambient light.
    public var gradientLayerHexes: [UInt32] {
        switch self {
        case .checkup: return [0x092252, 0x1D5ED8, 0x3898FF]
        case .junkSweep: return [0x063B31, 0x0D8A6A, 0x2AD49A]
        case .security, .privacy: return [0x4A0D24, 0xB81D4E, 0xF43F72]
        case .upkeep: return [0x4A2106, 0xC75B0C, 0xF59E0B]
        case .apps: return [0x0F2666, 0x2B54DB, 0x5B8DEF]
        case .fileReview: return [0x083D52, 0x0884A6, 0x22C5DB]
        case .storageMap: return [0x27125E, 0x5B34C9, 0x8B64FF]
        case .cloudFiles: return [0x08335E, 0x0277BD, 0x29B6F6]
        case .quickTools: return [0x1E293B, 0x3B4F6B, 0x64748B]
        case .liveMonitor, .suggestions: return [0x0C3542, 0x117882, 0x2DD4BF]
        }
    }

    /// Primary optical gem accent for badges, active controls and highlights on this page.
    public var primaryAccent: Color {
        switch self {
        case .checkup: return Palette.hex(0x3898FF)
        case .junkSweep: return Palette.hex(0x22C78E)
        case .security, .privacy: return Palette.hex(0xF43F72)
        case .upkeep: return Palette.hex(0xF59E0B)
        case .apps: return Palette.hex(0x4F83FF)
        case .fileReview: return Palette.hex(0x22C5DB)
        case .storageMap: return Palette.hex(0x8B64FF)
        case .cloudFiles: return Palette.hex(0x29B6F6)
        case .quickTools: return Palette.hex(0x7C93B0)
        case .liveMonitor, .suggestions: return Palette.hex(0x2DD4BF)
        }
    }

    /// Deeper secondary gem tone for squircle and action capsule gradients.
    public var secondaryAccent: Color {
        switch self {
        case .checkup: return Palette.hex(0x0066CC)
        case .junkSweep: return Palette.hex(0x0B7A58)
        case .security, .privacy: return Palette.hex(0x9E1640)
        case .upkeep: return Palette.hex(0xB45309)
        case .apps: return Palette.hex(0x1E40AF)
        case .fileReview: return Palette.hex(0x0E7490)
        case .storageMap: return Palette.hex(0x4C24B5)
        case .cloudFiles: return Palette.hex(0x026AA7)
        case .quickTools: return Palette.hex(0x475569)
        case .liveMonitor, .suggestions: return Palette.hex(0x0F766E)
        }
    }

    /// Specular halo tone for ambient glow layers.
    public var auroraGlowAccent: Color {
        switch self {
        case .checkup: return Palette.hex(0x64B5FF)
        case .junkSweep: return Palette.hex(0x5CE6B5)
        case .security, .privacy: return Palette.hex(0xFF7597)
        case .upkeep: return Palette.hex(0xFBBF24)
        case .apps: return Palette.hex(0x7AA7FF)
        case .fileReview: return Palette.hex(0x67E8F9)
        case .storageMap: return Palette.hex(0xB197FC)
        case .cloudFiles: return Palette.hex(0x7DD3FC)
        case .quickTools: return Palette.hex(0x94A3B8)
        case .liveMonitor, .suggestions: return Palette.hex(0x5EEAD4)
        }
    }
}
