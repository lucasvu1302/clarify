import AppKit
import ClarifyDomain
import SwiftUI

// MARK: - Clarify Optical Icon Catalog & Squircle Tile Badge (ADR-CLARIFY-2026-11-26-002)

public enum IconCatalog {
    public static func sectionSymbol(_ section: NavigationSection) -> String {
        switch section {
        case .checkup: return "sparkles"
        case .junkSweep: return "cylinder.split.1x2.fill"
        case .security: return "checkmark.shield.fill"
        case .upkeep: return "gauge.with.dots.needle.67percent"
        case .apps: return "square.stack.3d.up.fill"
        case .fileReview: return "doc.on.doc.fill"
        case .storageMap: return "scope"
        case .cloudFiles: return "icloud.and.arrow.down.fill"
        case .quickTools: return "slider.horizontal.2.square"
        case .liveMonitor: return "waveform.path.ecg.rectangle.fill"
        }
    }

    public static func settingsTabSymbol(_ tab: SettingsTab) -> String {
        switch tab {
        case .general: return "gearshape"
        case .scanning: return "sparkles"
        case .menu: return "menubar.rectangle"
        case .permissions: return "checkmark.shield"
        case .ignoreList: return "minus.circle"
        }
    }

    public static func scanningModuleSymbol(_ item: SettingsScreen.ScanningModuleItem) -> String {
        switch item {
        case .junkSweep: return sectionSymbol(.junkSweep)
        case .security: return sectionSymbol(.security)
        case .upkeep: return sectionSymbol(.upkeep)
        case .apps: return sectionSymbol(.apps)
        case .fileReview: return sectionSymbol(.fileReview)
        }
    }

    public static func ignoreCategorySymbol(_ category: SettingsScreen.IgnoreListCategory) -> String {
        switch category {
        case .junkFiles: return "cylinder.split.1x2.fill"
        case .threatCheck: return "checkmark.shield.fill"
        case .uninstaller: return "xmark.bin.fill"
        case .updater: return "arrow.down.to.line"
        case .downloads: return "arrow.down.doc.fill"
        case .lookalikePhotos: return "photo.stack.fill"
        case .duplicates: return "doc.on.doc.fill"
        case .aiFiles: return "sparkles"
        }
    }

    /// The onboarding's Full Disk Access emblem: a drive with a check once granted, a lock and shield before.
    public static func onboardingFullDiskAccessSymbol(granted: Bool) -> String {
        granted ? "externaldrive.fill.badge.checkmark" : "lock.shield.fill"
    }

    public static var allSymbols: [String] {
        var unique: [String] = []
        var seen: Set<String> = []
        let candidates =
            NavigationSection.allCases.map(sectionSymbol)
            + SettingsTab.allCases.map(settingsTabSymbol)
            + SettingsScreen.ScanningModuleItem.allCases.map(scanningModuleSymbol)
            + SettingsScreen.IgnoreListCategory.allCases.map(ignoreCategorySymbol)
            + SettingsScreen.PolicyKind.allCases.map(\.fallbackSymbol)
            + QuickToolsScreen.tools.map(\.fallbackSymbol)
            + [true, false].map(onboardingFullDiskAccessSymbol)
        for sym in candidates where seen.insert(sym).inserted {
            unique.append(sym)
        }
        return unique
    }

    /// Crisp 18x18 macOS menu bar template icon drawing Clarify's optical aperture ring, 4-point star and orbital dot.
    public static func menuGlyphImage(size: CGFloat = 18) -> NSImage {
        let img = NSImage(size: NSSize(width: size, height: size), flipped: false) { _ in
            let s = size / 18.0
            let center = NSPoint(x: 9.0 * s, y: 9.0 * s)

            NSColor.black.setStroke()
            NSColor.black.setFill()

            // Outer optical aperture arc leaving a subtle notch near the top-right orbital dot
            let ring = NSBezierPath()
            ring.appendArc(
                withCenter: center,
                radius: 6.1 * s,
                startAngle: 64,
                endAngle: 26,
                clockwise: false
            )
            ring.lineWidth = 1.65 * s
            ring.lineCapStyle = .round
            ring.stroke()

            // Central 4-point optical sparkle star
            let star = fourPointStarPath(center: center, tipRadius: 3.75 * s, waistRadius: 1.05 * s)
            star.fill()

            // Top-right orbital satellite dot
            let dotCenter = NSPoint(x: 13.55 * s, y: 13.55 * s)
            let dotR = 1.35 * s
            let dotRect = NSRect(x: dotCenter.x - dotR, y: dotCenter.y - dotR, width: dotR * 2, height: dotR * 2)
            NSBezierPath(ovalIn: dotRect).fill()
            return true
        }
        img.isTemplate = true
        return img
    }

    /// Full-color Clarify brand mark matching `web/public/icon.svg` (obsidian squircle, sapphire ring, 4-point star and orbital dot).
    public static func appBrandImage(size: CGFloat = 128) -> NSImage {
        NSImage(size: NSSize(width: size, height: size), flipped: false) { _ in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            let s = size / 128.0
            let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()

            // 1. Obsidian squircle base (#141926 -> #232C40)
            let baseRect = CGRect(x: 8 * s, y: 8 * s, width: 112 * s, height: 112 * s)
            let basePath = CGPath(
                roundedRect: baseRect,
                cornerWidth: 27 * s,
                cornerHeight: 27 * s,
                transform: nil
            )
            ctx.saveGState()
            ctx.addPath(basePath)
            ctx.clip()
            if let bgGrad = CGGradient(
                colorsSpace: colorSpace,
                colors: [
                    CGColor(srgbRed: 0.14, green: 0.17, blue: 0.25, alpha: 1.0),
                    CGColor(srgbRed: 0.08, green: 0.10, blue: 0.15, alpha: 1.0),
                ] as CFArray,
                locations: [0.0, 1.0]
            ) {
                ctx.drawLinearGradient(
                    bgGrad,
                    start: CGPoint(x: 64 * s, y: 120 * s),
                    end: CGPoint(x: 64 * s, y: 8 * s),
                    options: []
                )
            }
            ctx.restoreGState()

            // 2. Subtle inner rim highlight
            let insetRect = CGRect(x: 9 * s, y: 9 * s, width: 110 * s, height: 110 * s)
            let rimPath = CGPath(
                roundedRect: insetRect,
                cornerWidth: 26 * s,
                cornerHeight: 26 * s,
                transform: nil
            )
            ctx.saveGState()
            ctx.addPath(rimPath)
            ctx.setStrokeColor(CGColor(srgbRed: 1.0, green: 1.0, blue: 1.0, alpha: 0.18))
            ctx.setLineWidth(2.0 * s)
            ctx.strokePath()
            ctx.restoreGState()

            // 3. Sapphire optical aperture ring (#3898FF -> #0071E3) at r = 34 * s
            let ringPath = CGMutablePath()
            ringPath.addArc(
                center: CGPoint(x: 64 * s, y: 64 * s),
                radius: 34 * s,
                startAngle: 0,
                endAngle: .pi * 2,
                clockwise: false
            )
            let strokedRing = ringPath.copy(
                strokingWithWidth: 8.5 * s,
                lineCap: .round,
                lineJoin: .round,
                miterLimit: 4
            )
            ctx.saveGState()
            ctx.addPath(strokedRing)
            ctx.clip()
            if let ringGrad = CGGradient(
                colorsSpace: colorSpace,
                colors: [
                    CGColor(srgbRed: 0.22, green: 0.60, blue: 1.00, alpha: 1.0),
                    CGColor(srgbRed: 0.00, green: 0.44, blue: 0.89, alpha: 1.0),
                ] as CFArray,
                locations: [0.0, 1.0]
            ) {
                ctx.drawLinearGradient(
                    ringGrad,
                    start: CGPoint(x: 28 * s, y: 100 * s),
                    end: CGPoint(x: 100 * s, y: 28 * s),
                    options: []
                )
            }
            ctx.restoreGState()

            // 4. Central 4-point sparkle star (#FFFFFF)
            NSColor.white.setFill()
            let star = fourPointStarPath(
                center: NSPoint(x: 64 * s, y: 64 * s),
                tipRadius: 22 * s,
                waistRadius: 4.8 * s
            )
            star.fill()

            // 5. Top-right orbital dot (#3898FF at x=91, y=91 in unflipped coordinates)
            let dotR = 5.2 * s
            let dotRect = CGRect(x: 91 * s - dotR, y: 91 * s - dotR, width: dotR * 2, height: dotR * 2)
            ctx.setFillColor(CGColor(srgbRed: 0.22, green: 0.60, blue: 1.00, alpha: 1.0))
            ctx.fillEllipse(in: dotRect)

            return true
        }
    }

    private static func fourPointStarPath(center: NSPoint, tipRadius: CGFloat, waistRadius: CGFloat) -> NSBezierPath {
        let path = NSBezierPath()
        path.move(to: NSPoint(x: center.x, y: center.y + tipRadius))
        path.line(to: NSPoint(x: center.x + waistRadius, y: center.y + waistRadius))
        path.line(to: NSPoint(x: center.x + tipRadius, y: center.y))
        path.line(to: NSPoint(x: center.x + waistRadius, y: center.y - waistRadius))
        path.line(to: NSPoint(x: center.x, y: center.y - tipRadius))
        path.line(to: NSPoint(x: center.x - waistRadius, y: center.y - waistRadius))
        path.line(to: NSPoint(x: center.x - tipRadius, y: center.y))
        path.line(to: NSPoint(x: center.x - waistRadius, y: center.y + waistRadius))
        path.close()
        return path
    }
}

public struct IconTileBadge: View {
    public let symbol: String
    public let primary: Color
    public let secondary: Color
    public let size: CGFloat

    public init(symbol: String, primary: Color, secondary: Color? = nil, size: CGFloat = 32) {
        self.symbol = symbol
        self.primary = primary
        self.secondary = secondary ?? primary.opacity(0.75)
        self.size = size
    }

    public var body: some View {
        let radius = size * 0.26
        ZStack {
            RoundedRectangle(cornerRadius: radius, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [primary, secondary],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                .frame(width: size, height: size)
                .overlay(
                    RoundedRectangle(cornerRadius: radius, style: .continuous)
                        .strokeBorder(
                            LinearGradient(
                                colors: [Color.white.opacity(0.38), Color.white.opacity(0.10)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            ),
                            lineWidth: 1.0
                        )
                )

            Image(systemName: symbol)
                .font(.system(size: size * 0.48, weight: .semibold))
                .foregroundColor(.white)
        }
        .frame(width: size, height: size)
    }
}
