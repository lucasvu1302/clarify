import ClarifyDomain
import Foundation
import Testing

@testable import ClarifyData

/// `ApplicationsService.resetApplication` on temporary folders: what it moves goes through the reset policy, whether
/// the screen names the files or not, and a protected app refuses each file (lane B, UL5, UL16, UL30, UA8;
/// SPEC-CLARIFY-2026-11-30-004 R5).
@Suite("Applications reset")
struct ApplicationsResetTests {
    private struct Fixture {
        let folder: TemporaryFolder
        let service: ApplicationsService
        let trash: URL

        init() throws {
            folder = try TemporaryFolder()
            trash = folder.url.appendingPathComponent("Trash", isDirectory: true)
            try FileManager.default.createDirectory(at: trash, withIntermediateDirectories: true)
            let trash = self.trash
            let mover = TrashMover { item in
                try FileManager.default.moveItem(
                    at: item, to: trash.appendingPathComponent("\(UUID().uuidString)-\(item.lastPathComponent)"))
            }
            service = ApplicationsService(
                roots: .init(
                    home: folder.url, applications: folder.url.appendingPathComponent("Applications"),
                    systemApplications: folder.url.appendingPathComponent("SystemApps"),
                    library: folder.url.appendingPathComponent("SystemLibrary")),
                fetch: { _ in throw URLError(.notConnectedToInternet) }, selfBundleID: nil, spotlight: { _ in [] },
                lastUsed: { _ in nil }, installedApps: { [] }, runningBundleIDs: { [] }, trashMover: mover)
        }

        func item(_ path: String, folder isFolder: Bool = true) throws -> URL {
            let file = try folder.file(path + (isFolder ? "/data" : ""), bytes: 64)
            return isFolder ? file.deletingLastPathComponent() : file
        }

        func app(id: String, _ files: [ServiceFile]) -> InstalledAppInfo {
            let bundle = folder.url.appendingPathComponent("Applications/App.app")
            return InstalledAppInfo(
                bundleURL: bundle, bundleIdentifier: id, displayName: "App", version: "1.0", vendor: "Test",
                totalSizeBytes: 1, serviceFiles: files.map(\.url),
                detailedServiceFiles: [ServiceFile(url: bundle, kind: .bundle, size: 1)] + files)
        }
    }

    private static func exists(_ url: URL) -> Bool { FileManager.default.fileExists(atPath: url.path) }

    /// A launch daemon and what a package installed stay, with no bootout; only the cache moves (R5.a).
    @Test func aResetNeverTouchesLaunchItemsOrPackagePayload() async throws {
        let fixture = try Fixture()
        let cache = try fixture.item("Library/Caches/com.vendor.vpn")
        let daemon = try fixture.item("SystemLibrary/LaunchDaemons/com.vendor.vpn.helper.plist", folder: false)
        let driver = try fixture.item("SystemLibrary/Audio/Plug-Ins/HAL/VPN.driver")
        let app = fixture.app(
            id: "com.vendor.vpn",
            [
                ServiceFile(url: cache, kind: .caches, size: 64),
                ServiceFile(url: daemon, kind: .launchItem, size: 64),
                ServiceFile(url: driver, kind: .applicationSupport, size: 64, isFromReceipt: true),
            ])

        let outcomes = await fixture.service.resetApplication(app, urls: nil, keepPreferences: false)

        #expect(outcomes.map(\.url) == [cache])
        #expect(!Self.exists(cache))
        #expect(Self.exists(daemon))
        #expect(Self.exists(driver))
    }

    /// URLs handed to the reset go through the same policy: with preferences kept, a group container and a
    /// preference file are refused and stay (R5.c).
    @Test func handedURLsGoThroughThePolicy() async throws {
        let fixture = try Fixture()
        let group = try fixture.item("Library/Group Containers/group.com.test.app")
        let prefs = try fixture.item("Library/Preferences/com.test.app.plist", folder: false)
        let app = fixture.app(
            id: "com.test.app",
            [
                ServiceFile(url: group, kind: .groupContainer, size: 64, selectedByDefault: false, isShared: true),
                ServiceFile(url: prefs, kind: .preferences, size: 64),
            ])

        let outcomes = await fixture.service.resetApplication(app, urls: [group, prefs], keepPreferences: true)

        #expect(outcomes.map(\.status) == [.refused(.protectedLocation), .refused(.protectedLocation)])
        #expect(Self.exists(group))
        #expect(Self.exists(prefs))
    }

    /// With preferences kept, a sandboxed app's container stays (R5.b).
    @Test func keepingPreferencesKeepsTheContainer() async throws {
        let fixture = try Fixture()
        let container = try fixture.item("Library/Containers/com.vendor.notes")
        let cache = try fixture.item("Library/Caches/com.vendor.notes")
        let app = fixture.app(
            id: "com.vendor.notes",
            [ServiceFile(url: container, kind: .container, size: 64), ServiceFile(url: cache, kind: .caches, size: 64)])

        _ = await fixture.service.resetApplication(app, urls: nil, keepPreferences: true)

        #expect(Self.exists(container))
        #expect(!Self.exists(cache))
    }

    /// A protected app's reset refuses each file with the protected note, not one refusal for its bundle (R5.d).
    @Test func aProtectedAppsResetRefusesEachFile() async throws {
        let fixture = try Fixture()
        let cache = try fixture.item("Library/Caches/at.obdev.littlesnitch")
        let support = try fixture.item("Library/Application Support/Little Snitch")
        let app = fixture.app(
            id: "at.obdev.littlesnitch",
            [
                ServiceFile(url: cache, kind: .caches, size: 64),
                ServiceFile(url: support, kind: .applicationSupport, size: 64),
            ])

        let outcomes = await fixture.service.resetApplication(app, urls: nil, keepPreferences: false)

        #expect(outcomes.map(\.url) == [cache, support])
        #expect(outcomes.allSatisfy { $0.status == .refused(.protectedLocation) })
        #expect(Self.exists(cache))
    }
}
