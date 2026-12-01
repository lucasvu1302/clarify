import AppKit
import ClarifyDomain
import ClarifyTestSupport
import Foundation
import Testing

@testable import ClarifyPresentation

/// An audit with a different count in each of its fields and apps for both permissions, one of them gone from the
/// disk; and the points to click on Security's bento, in its 947 × 720 window from the bottom left.
nonisolated enum SecurityFixtures {
    static let cameraApp = "/tmp/clarify-tests-protection/Camera.app"
    static let goneApp = "/tmp/clarify-tests-protection/Gone.app"
    /// An app macOS allows to use the camera that does not say why it would ask.
    static let allowedApp = "/tmp/clarify-tests-protection/Allowed.app"

    static let snapshot = ProtectionAuditSnapshot(
        chromeCookiesCount: 3, chromeHistoryCount: 2, chromeAutofillCount: 1, chromeDownloadsCount: 4,
        recentServersCount: 5, recentAppsCount: 6, recentDocsCount: 7, safariHistoryCount: 8, openWifiCount: 10,
        secureWifiCount: 11, cameraAppPaths: [cameraApp, goneApp], microphoneAppPaths: [cameraApp])

    /// The apps of `snapshot` still on the disk.
    static let existing: Set<String> = [cameraApp]

    /// Three threats the deep scan finds, the second with no program path and the third with a reason longer than its
    /// row.
    static let threats = [
        PersistenceItem(
            name: "one", location: .userLaunchAgent, executablePath: "/t/1", isSuspicious: true, reason: "first"),
        PersistenceItem(
            name: "two", location: .systemLaunchAgent, executablePath: nil, isSuspicious: true, reason: "second"),
        PersistenceItem(
            name: "three", location: .systemLaunchDaemon, executablePath: "/t/3", isSuspicious: true,
            reason: "Suspicious DYLD_INSERT_LIBRARIES dylib injection (/Users/Shared/.cache/libinject-helper.dylib)"),
    ]

    static let size = NSSize(width: 947, height: 720)
    static let stop = NSPoint(x: 307, y: 720 - 642)
    /// The bento's Start Over, at the top left.
    static let startOver = NSPoint(x: 60, y: 720 - 18)
    /// The Chrome card's Review and Remove, at its bottom right as on the Recent Items card (spec 30-015, R3).
    static let chromeReview = NSPoint(x: 489, y: 720 - 642)
    static let chromeRemove = NSPoint(x: 571, y: 720 - 642)
    static let recentItemsReview = NSPoint(x: 762.5, y: 720 - 642)
    static let cameraMicReview = NSPoint(x: 847, y: 720 - 454)
    static let malwareReview = NSPoint(x: 215, y: 720 - 642)
    static let malwareRemove = NSPoint(x: 297, y: 720 - 642)
    /// The completion's Done.
    static let completionDone = NSPoint(x: 796, y: 720 - 546)
    static let headlineButton = NSPoint(x: 473.5, y: 720 - 207)
    /// In the managers: the third threat's checkbox, the footer's action, the search button and Application
    /// Permissions in the full manager's first column.
    static let thirdThreatCheckbox = NSPoint(x: 40, y: 720 - 339)
    static let managerAction = NSPoint(x: 875, y: 720 - 684)
    static let managerSearch = NSPoint(x: 725, y: 720 - 33)
    static let permissionsCategory = NSPoint(x: 102, y: 720 - 177)

    /// How many of `window`'s pixels are near white, and how many red. A wide-gamut display draws sRGB's pure red as
    /// about (0.90, 0.19, 0.12), so red allows some green and blue.
    @MainActor
    static func whiteAndRedPixels(_ window: HostedView) throws -> (white: Int, red: Int) {
        window.host.layoutSubtreeIfNeeded()
        let rep = try #require(window.host.bitmapImageRepForCachingDisplay(in: window.host.bounds))
        window.host.cacheDisplay(in: window.host.bounds, to: rep)
        var white = 0
        var red = 0
        for y in 0..<rep.pixelsHigh {
            for x in 0..<rep.pixelsWide {
                guard let color = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { continue }
                let (r, g, b) = (color.redComponent, color.greenComponent, color.blueComponent)
                if r > 0.8 && g > 0.8 && b > 0.8 { white += 1 }
                if r > 0.7 && g < 0.35 && b < 0.35 { red += 1 }
            }
        }
        return (white, red)
    }

    /// Sends `count` reports to the deep scan's callback from a background queue, as the scanner does, the `n`th for
    /// file `...file<n>` and `350 × n` files, and returns once all are sent.
    static func sendReports(_ inspected: @escaping @Sendable (String, Int) -> Void, count: Int) async {
        await withCheckedContinuation { (sent: CheckedContinuation<Void, Never>) in
            DispatchQueue.global().async {
                for index in 1...count {
                    inspected("...file\(index)", 350 * index)
                }
                sent.resume()
            }
        }
    }
}

extension HostedView {
    /// Presses Security's Scan and waits until the deep malware scan waits on `scanner`, the bento showing.
    func startProtectionScan(with scanner: GatedPersistenceScanner) async throws {
        await settle()
        let scan = try #require(scanButtons.first?.action)
        scan()
        try await wait { scanner.onFileInspected != nil }
        #expect(scanner.onFileInspected != nil, "the deep scan did not start")
    }

    /// Waits until the window draws something other than `pixels`, then until its drawing settles.
    func settledPixels(after pixels: Data) async throws -> Data {
        try await wait { (try? self.pixels()) != pixels }
        return try await settledPixels()
    }
}
