import AppKit
import ClarifyDomain
import ClarifyTestSupport
import CoreGraphics
import Foundation
import SwiftUI
import Testing

@testable import ClarifyPresentation

extension HostedViewTests {
    @Suite("Optical aperture hero, action capsule bar, dark manager and concentric arcs")
    @MainActor
    struct OpticalHeroCapsuleAndManagerTests {
        @Test func heroApertureCacheSeparatesThemesSharingASymbolAndAlignsSidebarWidth() throws {
            // The open sidebar's width until the shell says otherwise (DS11).
            #expect(Hero3DTurntableNSView(frame: .zero).sidebarWidth == 252.0)
            #expect(EnvironmentValues().shellSidebarWidth == 252.0)

            let sapphire = HeroArtworkView.bakedAssets(
                symbol: "sparkles",
                primaryColor: ModuleTheme.checkup.primaryAccent,
                secondaryColor: ModuleTheme.checkup.secondaryAccent
            )
            let jade = HeroArtworkView.bakedAssets(
                symbol: "sparkles",
                primaryColor: ModuleTheme.junkSweep.primaryAccent,
                secondaryColor: ModuleTheme.junkSweep.secondaryAccent
            )

            let sapphireCenter = try #require(sapphire.centerpiece)
            let jadeCenter = try #require(jade.centerpiece)
            #expect(sapphireCenter !== jadeCenter)

            let sapphireBytes = try Self.rgbaBytes(of: sapphireCenter)
            let jadeBytes = try Self.rgbaBytes(of: jadeCenter)
            #expect(sapphireBytes != jadeBytes)

            // R3.a (F2): Reusing the same Hero3DTurntableNSView with the same symbol ("sparkles") must update
            // CALayer.contents when primaryColor/secondaryColor change to another module theme.
            let host = NSHostingView(
                rootView: HeroArtworkView(
                    symbol: "sparkles",
                    primaryColor: ModuleTheme.checkup.primaryAccent,
                    secondaryColor: ModuleTheme.checkup.secondaryAccent
                )
                .frame(width: 280, height: 280)
            )
            host.frame = NSRect(x: 0, y: 0, width: 280, height: 280)
            host.layoutSubtreeIfNeeded()
            let hero = try #require(Self.findHero(in: host))
            let initialContents = try #require(hero.tiltContainerLayer.sublayers?.last?.contents)
            #expect(ObjectIdentifier(initialContents as AnyObject) == ObjectIdentifier(sapphireCenter))

            host.rootView = HeroArtworkView(
                symbol: "sparkles",
                primaryColor: ModuleTheme.junkSweep.primaryAccent,
                secondaryColor: ModuleTheme.junkSweep.secondaryAccent
            )
            .frame(width: 280, height: 280)
            host.layoutSubtreeIfNeeded()
            let updatedHero = try #require(Self.findHero(in: host))
            #expect(ObjectIdentifier(updatedHero) == ObjectIdentifier(hero))
            let updatedContents = try #require(updatedHero.tiltContainerLayer.sublayers?.last?.contents)
            #expect(ObjectIdentifier(updatedContents as AnyObject) == ObjectIdentifier(jadeCenter))
        }

        @Test func actionCapsuleBarStaysInsideWindowWithoutChildWindowsAndHonorsShortcutAndEnabledState() throws {
            let coordinator = UbiquitousWindowCoordinator.shared
            var triggerCount = 0

            let frame = NSRect(x: -20_000, y: -20_000, width: 520, height: 220)
            let window = NSWindow(contentRect: frame, styleMask: [.titled], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false

            let enabledHost = NSHostingView(
                rootView: UbiquitousButton(
                    mode: .action(title: "Scan", subtitleBadge: "1.4 GB"),
                    theme: .junkSweep,
                    isEnabled: true,
                    action: { triggerCount += 1 }
                )
                .frame(width: 520, height: 220)
            )
            window.contentView = enabledHost
            enabledHost.layoutSubtreeIfNeeded()
            coordinator.setActiveTheme(.junkSweep, isHidden: false)
            defer {
                window.contentView = nil
                coordinator.setActiveTheme(.checkup, isHidden: false)
            }

            // R4.a: Zero protruding child NSWindows attached to the parent window
            #expect((window.childWindows ?? []).isEmpty)

            let anchor = try #require(Self.findAnchor(in: enabledHost))
            #expect(anchor.bounds.width >= 260)

            let cmdReturn = try #require(
                NSEvent.keyEvent(
                    with: .keyDown,
                    location: .zero,
                    modifierFlags: [.command],
                    timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: window.windowNumber,
                    context: nil,
                    characters: "\r",
                    charactersIgnoringModifiers: "\r",
                    isARepeat: false,
                    keyCode: 36
                )
            )
            #expect(anchor.performKeyEquivalent(with: cmdReturn))
            #expect(triggerCount == 1)

            // R4.b (neg): Disabled ActionCapsuleBar ignores both click and ⌘⏎
            let disabledHost = NSHostingView(
                rootView: UbiquitousButton(
                    mode: .action(title: "Clean", subtitleBadge: "0 KB"),
                    theme: .junkSweep,
                    isEnabled: false,
                    action: { triggerCount += 1 }
                )
                .frame(width: 520, height: 220)
            )
            window.contentView = disabledHost
            disabledHost.layoutSubtreeIfNeeded()

            let disabledAnchor = try #require(Self.findAnchor(in: disabledHost))
            let disabledCapsule = try #require(disabledAnchor.inlineCapsuleView)
            let pillCenter = NSPoint(x: disabledCapsule.actionPillBounds.midX, y: disabledCapsule.actionPillBounds.midY)
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                let click = try #require(
                    NSEvent.mouseEvent(
                        with: type, location: disabledCapsule.convert(pillCenter, to: nil), modifierFlags: [],
                        timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                        context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
                if type == .leftMouseDown {
                    disabledCapsule.mouseDown(with: click)
                } else {
                    disabledCapsule.mouseUp(with: click)
                }
            }
            #expect(!disabledAnchor.performKeyEquivalent(with: cmdReturn))
            #expect(triggerCount == 1)

            // MainShellView (1200x720) must render ActionCapsuleBar seamlessly over LiveBackgroundView with no corner punch-out
            let deps = ClarifyDependencies(
                makeCheckup: {
                    CheckupUseCase(
                        junkScanner: FakeJunkScanner(), performanceEngine: FakePerformanceMaintainer(),
                        fileReviewEngine: FakeFileReviewScanner(), protectionScanner: FakePersistenceScanner(),
                        applicationsEngine: FakeApplicationsManager(), settings: FakeSettings(enabledNodes: []),
                        sounds: RecordingSoundFeedback())
                },
                makeJunkScanner: { FakeJunkScanner() },
                makePersistenceScanner: { FakePersistenceScanner() },
                makePerformanceMaintainer: { FakePerformanceMaintainer() },
                makePrivilegedRunner: { FakeCommandRunner() },
                makeApplicationsManager: { FakeApplicationsManager() },
                makeFileReviewScanner: { FakeFileReviewScanner() },
                makeStorageMapScanner: { FakeStorageMapScanner() },
                makePrivacyScanner: { FakePrivacyScanner() },
                makeTelemetry: { FakeTelemetry() },
                cloudFiles: FakeCloudFiles(),
                fileSystem: FakeFileSystem(),
                appQuitter: FakeAppQuitter(),
                settings: FakeSettings(enabledNodes: []),
                permissions: FakePermissionProbe(),
                languages: FakeInterfaceLanguages(),
                relauncher: FakeRelauncher()
            )
            let snapWindow = NSWindow(
                contentRect: NSRect(x: -20_000, y: -20_000, width: 1200, height: 720),
                styleMask: [.borderless],
                backing: .buffered,
                defer: false
            )
            snapWindow.isReleasedWhenClosed = false
            let snapHost = NSHostingView(
                rootView: MainShellView(dependencies: deps).frame(width: 1200, height: 720)
            )
            snapWindow.contentView = snapHost
            snapWindow.orderFrontRegardless()
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.25))
            defer {
                snapWindow.orderOut(nil)
                snapWindow.contentView = nil
            }
            snapHost.layoutSubtreeIfNeeded()
            let rep = try #require(snapHost.bitmapImageRepForCachingDisplay(in: snapHost.bounds))
            snapHost.cacheDisplay(in: snapHost.bounds, to: rep)
            let scale = CGFloat(rep.pixelsWide) / snapHost.bounds.width
            // (x=576, y=670 from top) is the exact top-left corner of ActionCapsuleHost in 1200x720 shell.png
            let cornerSample = try #require(
                rep.colorAt(x: Int(576 * scale), y: Int(670 * scale))?.usingColorSpace(.sRGB)
            )
            #expect(
                cornerSample.alphaComponent > 0.98 && cornerSample.redComponent < 0.25,
                "MainShellView capsule corner must preserve dark sapphire backdrop, got rgba=(\(cornerSample.redComponent), \(cornerSample.greenComponent), \(cornerSample.blueComponent), \(cornerSample.alphaComponent))"
            )
        }

        @Test func stageFourManagerChromeUsesDarkFrostedGlassOverModuleBackdrop() async throws {
            let hosted = HostedView(
                VStack(spacing: 0) {
                    ManagerTopBar(
                        title: "Junk Sweep Manager",
                        accent: ModuleTheme.junkSweep.primaryAccent,
                        showingSearch: .constant(false),
                        searchText: nil,
                        sortOrder: "Size",
                        onBack: {},
                        sortItems: { Button("Size") {} }
                    )
                    ManagerFooter {
                        Text("2 Items Selected")
                            .foregroundColor(.white)
                    } action: {
                        ManagerActionButton(
                            title: "Clean",
                            isEnabled: true,
                            accent: ModuleTheme.junkSweep.primaryAccent,
                            disabledFill: Color.white.opacity(0.14),
                            action: {}
                        )
                    }
                }
                .background(Palette.hex(ModuleTheme.junkSweep.backgroundHex)),
                size: NSSize(width: 720, height: 120)
            )
            defer { hosted.close() }
            await hosted.settle()
            _ = try await hosted.settledPixels()

            let rep = try #require(hosted.host.bitmapImageRepForCachingDisplay(in: hosted.host.bounds))
            hosted.host.cacheDisplay(in: hosted.host.bounds, to: rep)
            let scale = CGFloat(rep.pixelsWide) / hosted.host.bounds.width

            // Sample footer background left of center (x=120, y=90 from top): must stay dark frosted (< 0.28), never #F5F5F7 (> 0.90)
            let footerSample = try #require(
                rep.colorAt(x: Int(120 * scale), y: Int(90 * scale))?.usingColorSpace(.sRGB))
            let footerLuma =
                0.2126 * footerSample.redComponent + 0.7152 * footerSample.greenComponent
                + 0.0722 * footerSample.blueComponent
            #expect(footerLuma < 0.28, "Expected dark frosted footer, got luminance \(footerLuma)")

            // R5.a (F1): Selected row in Protection Stage-4 manager must use dark-frosted hover/selected fill (< 0.28),
            // never light-mode #F5F2FC (> 0.90) behind white ManagerSurface.primaryText.
            let protectionScreen = SecurityScreen(
                scanner: FakePersistenceScanner(),
                fileSystem: FakeFileSystem(),
                appQuitter: FakeAppQuitter()
            )
            let selectedTrace = SecurityScreen.PrivacyTraceItem(
                source: .chrome,
                title: "Cookies",
                itemCount: 5,
                isSelected: true,
                infoDescription: "Cookies",
                chromeTrace: .cookies
            )
            let rowHosted = HostedView(
                protectionScreen.privacyTraceRow(trace: .constant(selectedTrace))
                    .frame(width: 720, height: 52)
                    .background(Palette.hex(ModuleTheme.security.backgroundHex)),
                size: NSSize(width: 720, height: 52)
            )
            defer { rowHosted.close() }
            await rowHosted.settle()
            _ = try await rowHosted.settledPixels()

            let rowRep = try #require(rowHosted.host.bitmapImageRepForCachingDisplay(in: rowHosted.host.bounds))
            rowHosted.host.cacheDisplay(in: rowHosted.host.bounds, to: rowRep)
            let rowScale = CGFloat(rowRep.pixelsWide) / rowHosted.host.bounds.width
            let rowSample = try #require(
                rowRep.colorAt(x: Int(420 * rowScale), y: Int(26 * rowScale))?.usingColorSpace(.sRGB)
            )
            let rowLuma =
                0.2126 * rowSample.redComponent + 0.7152 * rowSample.greenComponent
                + 0.0722 * rowSample.blueComponent
            #expect(rowLuma < 0.28, "Expected dark-frosted Protection selected row, got luminance \(rowLuma)")
        }

        @Test func liveMonitorConcentricArcGaugeReflectsMeasuredFractionsAndStandsStillWhenUnmeasuredOrHidden() throws {
            // R5.b (neg): Before first telemetry sample, all 3 concentric arcs stay at 0 (no fabricated values)
            let unmeasured = HostedView(
                MacStatusWaveRingView(
                    diameter: 248,
                    isCompact: false,
                    cpuFraction: nil,
                    memoryFraction: nil,
                    diskFraction: nil
                )
                .environment(\.isScreenActive, false),
                size: NSSize(width: 335, height: 335)
            )
            defer { unmeasured.close() }
            let emptyGauge = try #require(Self.findGauge(in: unmeasured.host))
            #expect(!emptyGauge.isMoving)
            #expect(emptyGauge.arcStrokeEnds == [0, 0, 0])

            // R5.a: Measured CPU, Memory and Disk fractions drive the 3 concentric CAShapeLayer arcs
            let measured = HostedView(
                MacStatusWaveRingView(
                    diameter: 248,
                    isCompact: false,
                    cpuFraction: 0.42,
                    memoryFraction: 0.68,
                    diskFraction: 0.55
                )
                .environment(\.isScreenActive, false),
                size: NSSize(width: 335, height: 335)
            )
            defer { measured.close() }
            let activeGauge = try #require(Self.findGauge(in: measured.host))
            try #require(activeGauge.arcStrokeEnds.count == 3)
            #expect(abs(activeGauge.arcStrokeEnds[0] - 0.42) < 0.001)
            #expect(abs(activeGauge.arcStrokeEnds[1] - 0.68) < 0.001)
            #expect(abs(activeGauge.arcStrokeEnds[2] - 0.55) < 0.001)
        }

        private static func rgbaBytes(of image: CGImage) throws -> [UInt8] {
            let w = 64
            let h = 64
            var buf = [UInt8](repeating: 0, count: w * h * 4)
            let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
            let ok = buf.withUnsafeMutableBytes { raw -> Bool in
                guard
                    let ctx = CGContext(
                        data: raw.baseAddress,
                        width: w,
                        height: h,
                        bitsPerComponent: 8,
                        bytesPerRow: w * 4,
                        space: space,
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                    )
                else { return false }
                ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
                return true
            }
            #expect(ok)
            return buf
        }

        private static func findAnchor(in view: NSView) -> UbiquitousAnchorNSView? {
            if let anchor = view as? UbiquitousAnchorNSView { return anchor }
            return view.subviews.lazy.compactMap(findAnchor(in:)).first
        }

        private static func findGauge(in view: NSView) -> MacStatusWaveNSView? {
            if let gauge = view as? MacStatusWaveNSView { return gauge }
            return view.subviews.lazy.compactMap(findGauge(in:)).first
        }

        private static func findHero(in view: NSView) -> Hero3DTurntableNSView? {
            if let hero = view as? Hero3DTurntableNSView { return hero }
            return view.subviews.lazy.compactMap(findHero(in:)).first
        }
    }
}
