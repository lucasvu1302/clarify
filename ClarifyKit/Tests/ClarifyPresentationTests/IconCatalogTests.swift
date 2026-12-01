import AppKit
import ClarifyDomain
import ClarifyTestSupport
import Foundation
import SwiftUI
import Testing

@testable import ClarifyPresentation

extension HostedViewTests {
    @Suite("Icon catalog and optical identity")
    @MainActor
    struct IconCatalogTests {
        private static var packageRoot: URL {
            URL(fileURLWithPath: #filePath)
                .deletingLastPathComponent()
                .deletingLastPathComponent()
                .deletingLastPathComponent()
        }

        private static var appRepoRoot: URL {
            packageRoot.deletingLastPathComponent()
        }

        @Test func everyCatalogSymbolExistsAndReplacesPrototypeIcons() {
            #expect(!IconCatalog.allSymbols.isEmpty)
            for symbol in IconCatalog.allSymbols {
                #expect(
                    NSImage(systemSymbolName: symbol, accessibilityDescription: nil) != nil,
                    "Missing SF Symbol on macOS: \(symbol)"
                )
            }

            for section in NavigationSection.allCases {
                let sym = IconCatalog.sectionSymbol(section)
                #expect(section.icon == sym)
                #expect(NSImage(systemSymbolName: sym, accessibilityDescription: nil) != nil, "\(section)")
            }

            // Retired prototype symbols: iMac display on Checkup, CD-ROM opticaldisc on Cleanup, raised hand on Protection
            #expect(NavigationSection.checkup.icon != "display")
            #expect(NavigationSection.junkSweep.icon != "opticaldisc.fill")
            #expect(NavigationSection.security.icon != "hand.raised.fill")

            let expectedPillarSections: [(CheckupScreen.PillarKind, NavigationSection)] = [
                (.junkSweep, .junkSweep),
                (.security, .security),
                (.upkeep, .upkeep),
                (.apps, .apps),
                (.fileReview, .fileReview),
            ]
            for (pillar, section) in expectedPillarSections {
                #expect(pillar.icon == IconCatalog.sectionSymbol(section), "\(pillar)")
            }

            let activityRecs = LiveMonitorScreen(service: FakeTelemetry()).recommendations
            for section in [
                NavigationSection.checkup, .junkSweep, .security, .upkeep, .apps, .fileReview,
                .storageMap,
            ] {
                #expect(
                    activityRecs.contains {
                        $0.targetSection == section && $0.fallbackSymbol == IconCatalog.sectionSymbol(section)
                    },
                    "Expected LiveMonitor recommendation for \(section) to use IconCatalog symbol"
                )
            }
            #expect(
                !activityRecs.contains {
                    $0.fallbackSymbol == "desktopcomputer" || $0.fallbackSymbol == "hand.raised.fill"
                }
            )

            for item in SettingsScreen.ScanningModuleItem.allCases {
                let sym = IconCatalog.scanningModuleSymbol(item)
                #expect(!sym.isEmpty, "\(item)")
                #expect(NSImage(systemSymbolName: sym, accessibilityDescription: nil) != nil, "\(item): \(sym)")
            }

            for cat in SettingsScreen.IgnoreListCategory.allCases {
                let sym = IconCatalog.ignoreCategorySymbol(cat)
                #expect(!sym.isEmpty, "\(cat)")
                #expect(NSImage(systemSymbolName: sym, accessibilityDescription: nil) != nil, "\(cat): \(sym)")
            }
        }

        @Test func menuBarGlyphDrawsOpticalRingAndStarWithoutMonitorStand() throws {
            let icon = IconCatalog.menuGlyphImage(size: 18)
            #expect(icon.isTemplate)
            #expect(icon.size == NSSize(width: 18, height: 18))

            let rep = try Self.rasterize(icon, pixelsWide: 36, pixelsHigh: 36)
            // Center of 4-point star at (18, 18) in 36x36 2x bitmap is opaque
            #expect(Self.alpha(in: rep, x: 18, y: 18) > 180)
            // Old iMac stand base endpoints near bottom corners (x=9, y=31 in top-down bitmap) stay transparent
            #expect(Self.alpha(in: rep, x: 9, y: 32) == 0)
            #expect(Self.alpha(in: rep, x: 27, y: 32) == 0)
        }

        @Test func appBrandImageAndShippedAppIconUseSapphireOpticalGeometry() throws {
            let brand = IconCatalog.appBrandImage(size: 128)
            let brandRep = try Self.rasterize(brand, pixelsWide: 128, pixelsHigh: 128)
            // Center 4-point star is bright white
            let center = Self.rgba(in: brandRep, x: 64, y: 64)
            #expect(center.r > 220 && center.g > 220 && center.b > 220 && center.a > 220)

            // Optical ring at (64, 30) is sapphire-cyan (blue > red * 2), never magenta
            let ringTop = Self.rgba(in: brandRep, x: 64, y: 30)
            #expect(ringTop.b > 180)
            #expect(ringTop.b > ringTop.r * 2)

            // AppIcon.appiconset Contents.json and PNGs exist alongside refreshed AppIcon.icns
            let appiconset = Self.appRepoRoot.appendingPathComponent("Clarify/Assets.xcassets/AppIcon.appiconset")
            let contentsURL = appiconset.appendingPathComponent("Contents.json")
            #expect(FileManager.default.fileExists(atPath: contentsURL.path))

            let icnsURL = Self.appRepoRoot.appendingPathComponent("Clarify/Resources/AppIcon.icns")
            let icnsImage = try #require(NSImage(contentsOf: icnsURL))
            let icnsRep = try Self.rasterize(icnsImage, pixelsWide: 128, pixelsHigh: 128)
            let icnsCenter = Self.rgba(in: icnsRep, x: 64, y: 64)
            let icnsRing = Self.rgba(in: icnsRep, x: 64, y: 30)
            #expect(icnsCenter.r > 210 && icnsCenter.g > 210 && icnsCenter.b > 210)
            #expect(icnsRing.b > icnsRing.r * 2)
        }

        @Test func iconTileBadgeDrawsMultiColorOpticalSquircle() {
            let hosted = HostedView(
                IconTileBadge(
                    symbol: "sparkles", primary: Palette.hex(0x3898FF), secondary: Palette.hex(0x0066CC), size: 40
                )
                .padding(8)
                .background(Color.black),
                size: NSSize(width: 56, height: 56)
            )
            defer { hosted.close() }
            #expect(hosted.drawnColorCount() > 12)
        }

        @Test func presentationAndAppSourcesContainNoDeadPrototypeLookupsOrLegacyReferences() throws {
            let roots = [
                Self.appRepoRoot.appendingPathComponent("Clarify"),
                Self.packageRoot.appendingPathComponent("Sources/ClarifyPresentation"),
            ]
            let forbiddenTokens = [
                "Clarify_Menu.app",
                "ClarifyGuard",
                "ClarifyAssistant",
                "CleanMyMac",
                "SettingsArtworkGlyphView",
                "ApplicationsSidebarIconView",
                "AssetLoader.shared.settingsImage(",
                "AssetLoader.shared.introFlowImage(",
                "AssetLoader.shared.image(named:",
                "assets.image(named:",
                "intro-category-",
                "_category_big",
                "clarifyAssetName",
                "ClarifyCleanup",
                "ClarifyProtection",
                "ClarifyPerformance",
                "ClarifyApplications",
                "ClarifyClutter",
                "ClarifyCloudStorage",
                "SharedResources",
                "no-malwares",
                "opticaldisc.fill",
                "hand.raised.fill",
                "clutterManagerWhiteSheet",
                "0xFF42B5",
            ]
            var violations: [String] = []
            var scannedFiles = 0

            for root in roots {
                let enumerator = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil)
                while let url = enumerator?.nextObject() as? URL {
                    guard url.pathExtension == "swift" else { continue }
                    scannedFiles += 1
                    let text = try String(contentsOf: url, encoding: .utf8)
                    for (idx, line) in text.components(separatedBy: "\n").enumerated() {
                        for token in forbiddenTokens where line.contains(token) {
                            violations.append("\(url.lastPathComponent):\(idx + 1) [\(token)]")
                        }
                        if line.range(of: #"media_\d+"#, options: .regularExpression) != nil {
                            violations.append("\(url.lastPathComponent):\(idx + 1) [media_*]")
                        }
                    }
                }
            }

            #expect(scannedFiles > 50)
            #expect(violations.isEmpty, "Legacy tokens remaining: \(violations.prefix(20))")
        }

        private static func rasterize(_ image: NSImage, pixelsWide: Int, pixelsHigh: Int) throws -> NSBitmapImageRep {
            let rep = try #require(
                NSBitmapImageRep(
                    bitmapDataPlanes: nil,
                    pixelsWide: pixelsWide,
                    pixelsHigh: pixelsHigh,
                    bitsPerSample: 8,
                    samplesPerPixel: 4,
                    hasAlpha: true,
                    isPlanar: false,
                    colorSpaceName: .deviceRGB,
                    bytesPerRow: 0,
                    bitsPerPixel: 0
                )
            )
            rep.size = image.size
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
            image.draw(
                in: NSRect(origin: .zero, size: image.size),
                from: .zero,
                operation: .copy,
                fraction: 1.0
            )
            NSGraphicsContext.restoreGraphicsState()
            return rep
        }

        private static func alpha(in rep: NSBitmapImageRep, x: Int, y: Int) -> Int {
            rgba(in: rep, x: x, y: y).a
        }

        private static func rgba(in rep: NSBitmapImageRep, x: Int, y: Int) -> (r: Int, g: Int, b: Int, a: Int) {
            var pixel = [Int](repeating: 0, count: 4)
            rep.getPixel(&pixel, atX: x, y: y)
            return (pixel[0], pixel[1], pixel[2], pixel[3])
        }
    }
}
