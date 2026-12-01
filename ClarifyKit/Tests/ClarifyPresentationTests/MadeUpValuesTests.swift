import Foundation
import Testing

/// The menu bar panel, Live Monitor, Settings and the windows about the app show only what Clarify measured and does
/// (ADR-CLARIFY-2026-10-29-004, ADR-CLARIFY-2026-10-30-001). Their sources once held numbers, names and states nobody
/// measured, controls that only changed what was shown, options nothing read and promises of work Clarify does not
/// do; none of them may come back.
@Suite("Made-up values")
struct MadeUpValuesTests {
    private static var packageFolder: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    }

    private static var sourcesFolder: URL {
        packageFolder.appendingPathComponent("Sources/ClarifyPresentation")
    }

    /// The code of each line at `url`, one file or the Swift files of a folder, without the comment that may end it.
    private static func codeLines(at url: URL) throws -> [(String, Int, String)] {
        var files: [URL] = []
        if (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) != true {
            files = [url]
        } else {
            let found = FileManager.default.enumerator(at: url, includingPropertiesForKeys: nil)
            while let file = found?.nextObject() as? URL {
                if file.pathExtension == "swift" { files.append(file) }
            }
        }
        var result: [(String, Int, String)] = []
        for file in files {
            let text = try String(contentsOf: file, encoding: .utf8)
            for (index, line) in text.components(separatedBy: "\n").enumerated() {
                let code = line.components(separatedBy: "//").first ?? ""
                result.append((file.lastPathComponent, index + 1, code))
            }
        }
        return result
    }

    /// The lines of `folder` that hold one of `values`, as "file:line value".
    private static func hits(of values: [String], in folder: String) throws -> [String] {
        try hits(of: values, at: sourcesFolder.appendingPathComponent(folder), atLeast: 200)
    }

    /// The lines at `url`, a folder or one file, that hold one of `values`, as "file:line value". The scan must find
    /// more than `minimum` lines, so a path that moved fails rather than finding nothing.
    private static func hits(of values: [String], at url: URL, atLeast minimum: Int) throws -> [String] {
        let lines = try codeLines(at: url)
        #expect(lines.count > minimum, "the scan found no code at \(url.path)")
        return lines.flatMap { file, line, code in
            values.filter { code.contains($0) }.map { "\(file):\(line) \($0)" }
        }
    }

    /// Onboarding's Full Disk Access step says what the permission lets Clarify read, with no number nobody measured.
    @Test func onboardingSaysOnlyWhatFullDiskAccessGives() throws {
        let values = ["27,5%", "Get full protection", "Manage all your files", "better Mac performance"]
        #expect(try Self.hits(of: values, in: "Onboarding") == [])
    }

    @Test func theMenuBarPanelShowsNothingMadeUp() throws {
        let values = [
            // Seeds and floors of its numbers.
            "132.79", "8.42", "3.18", "\"1d 0h\"", "\"MacBook Pro\"", "cpuTempCelsius", "memoryPressurePercent",
            "max(0.05,", "max(8,", "120.0", "480.0",
            // Names, sizes and states written into its views.
            "\"Fair\"", "The Second", "5 GHz", "22.64 GB", "1.93 GB", "1.14 GB", "\"8 KB\"", "335.93 GB", "\"98%\"",
            "\"36°C\"", "of 2 GB", "/ 1000", "\"Strong\"", "WPA2", "4h 42m", "Good for", "24.10.2026", "\"Today\"",
            "Fully Protected", "Real-time malware monitor", "Looking for threats", "No devices connected",
            // Controls that changed only what the panel showed, or opened Clarify under another name.
            "Free Up", "1.45", "6.27", "Check now", "Learn More", "Run Checkup",
        ]
        let found = try Self.hits(of: values, in: "MenuBar")
        #expect(found.isEmpty, "\(found)")
    }

    @Test func liveMonitorShowsNothingMadeUp() throws {
        let values = [
            "513.61", "178.7", "205.17", "303.57", "4.87", "13d 15h", "1d 7h", "8d 10h", "5d 3h", "\"+ 50m\"",
            "\"+ 33m\"", "2M items", "41,731", "From December 27, 2025", "\"Fair\"", "return 390", "return 494",
            ", 0.15)", "\"MacBook Pro\"", "count freed GBs", "been a while since your last cleanup",
            "Updates are ready to be installed", "You are low on disk space", "used several applications",
        ]
        let found = try Self.hits(of: values, in: "Features/LiveMonitor")
        #expect(found.isEmpty, "\(found)")
    }

    /// Quick Tools has no TouchLock or Browser Care, whose buttons only closed their sheet, no folder picker whose choice
    /// nothing read, and no Scan button that only opens a screen.
    @Test func quickToolsOffersNothingItCannotDo() throws {
        let values = [
            "TouchLock", "Browser Care", "Install for Chrome", "Choose Folder", "NSOpenPanel", "actionTitle: \"Scan\"",
            // Work the tools' screens do not do (ADR-CLARIFY-2026-10-29-004).
            "Empty all", "Trim unneeded", "Remove browsing history", "Manage how apps access", "Control which apps",
            "simulator runtimes", "Mail Attachments", "your browsers",
        ]
        let found = try Self.hits(of: values, in: "Features/QuickTools")
        #expect(found.isEmpty, "\(found)")
    }

    /// Settings sends no alert it does not send, calls the per-install ID what it is, and Screen Cleaning promises no
    /// paused keyboard or darkened display; Live Monitor opens that same window.
    @Test func settingsAndScreenCleaningSayWhatTheyDo() throws {
        let values = [
            "Send Test Alert", "Health Alert Verified", "Machine ID", "Hardware ID", "Host.current()", "are paused",
            "is darkened",
        ]
        let found = try Self.hits(of: values, in: "Settings") + Self.hits(of: values, in: "Features/LiveMonitor")
        #expect(found.isEmpty, "\(found)")
    }

    /// Settings has no option that nothing reads, nor the status of one, and describes only work Clarify does
    /// (ADR-CLARIFY-2026-10-30-001).
    @Test func settingsOffersAndSaysOnlyWhatClarifyDoes() throws {
        let values = [
            // Options nothing read, and the status one of them showed.
            "Monitor Active", "Enable Analytics", "Reduce Motion", "Enable Finder integration",
            "Enable recommendations",
            "Clean up junk automatically on ejection",
            // Work Clarify does not do.
            "Clarify Guard", "real-time", "malware alerts", "TCC databases", "Application TCC", "flush DNS cache",
            "hung applications", "Finder extensions", "early warning system", "detailed scan results",
            "Live Monitor & Menu",
        ]
        let found = try Self.hits(of: values, in: "Settings")
        #expect(found.isEmpty, "\(found)")
    }

    /// The menu bar has no speed test, which waited and read the speeds the panel already showed: its speeds come
    /// with each sample.
    @Test func theMenuBarHasNoSpeedTest() throws {
        let values = [
            "Test Speed", "Test speed", "Testing...", "Test Your Connection", "runQuickSpeedTest", "showSpeedTest",
            "keepingSpeeds",
        ]
        let found = try Self.hits(of: values, in: "MenuBar")
        #expect(found.isEmpty, "\(found)")
    }

    /// Clarify has no license, activation or update check, in its screens, its menus or its snapshots.
    @Test func thereIsNoLicenseOrUpdateCheck() throws {
        let values = [
            "LicenseManager", "LicenseModalView", "UpdateCheckModalView", "Update License", "Activation Info",
            "Activate License", "Check for Updates", "(Up to date)",
        ]
        let app = Self.packageFolder.deletingLastPathComponent().appendingPathComponent("Clarify")
        let snapshots = Self.packageFolder.appendingPathComponent("Sources/ClarifySnapshots")
        let found =
            try Self.hits(of: values, at: Self.sourcesFolder, atLeast: 200)
            + Self.hits(of: values, at: app, atLeast: 50) + Self.hits(of: values, at: snapshots, atLeast: 50)
        #expect(found.isEmpty, "\(found)")
    }

    /// About, What's New, the legal text and the menu bar's Protection card mention no real-time protection, Clarify
    /// Guard, malware definitions, license key or analytics, and write in no version.
    @Test func theAboutWindowsAndTheMenuBarSayOnlyWhatClarifyDoes() throws {
        let values = [
            "Clarify Guard", "Protection by", "real-time", "definitions", "license key", "License Manager",
            "Enable Analytics", "1.0.0", "hoverable",
        ]
        let found = try Self.hits(of: values, in: "Settings/Modals") + Self.hits(of: values, in: "MenuBar")
        #expect(found.isEmpty, "\(found)")
    }

    /// The shell has no Notification Center: nothing ever posted to it, and it showed two notifications written in.
    @Test func thereIsNoNotificationCenter() throws {
        let values = [
            "NotificationCenterOverlay", "isShowingNotificationCenter", "showsBell", "topRightNotificationBellButton",
        ]
        let found = try Self.hits(of: values, in: "Shell")
        #expect(found.isEmpty, "\(found)")
    }

    /// No snapshot or capture draws a window or a state Clarify no longer has.
    @Test func noSceneDrawsARemovedWindow() throws {
        let values = ["modal-activation", "modal-update-license", "modal-updates", "menu-bar-network-testing"]
        let scenes = Self.packageFolder.appendingPathComponent("Sources/ClarifySnapshots/SnapshotScenes.swift")
        let captures = Self.packageFolder.appendingPathComponent(
            "Tests/ClarifyPresentationTests/ScreenBitmapCapture.swift")
        let found =
            try Self.hits(of: values, at: scenes, atLeast: 50) + Self.hits(of: values, at: captures, atLeast: 200)
        #expect(found.isEmpty, "\(found)")
    }

    /// Clarify checks and asks for no permission that no feature uses: Accessibility, notifications and the privileged
    /// helper are gone, with the administrator password the helper asked for (ADR-CLARIFY-2026-10-30-002). The one place
    /// that asks for an administrator's password is the administrator's shell, which a Clean uses only for what root
    /// alone may change, and which installs nothing (ADR-CLARIFY-2026-10-30-004).
    @Test func clarifyAsksOnlyForThePermissionsItUses() throws {
        let values = [
            "requestAccessibilityTrust", "isAccessibilityTrusted", "AXIsProcessTrusted", "UNUserNotificationCenter",
            "fetchNotificationsGranted", "requestNotificationAuthorization", "installPlaceholderHelper",
            "checkHelperDaemonInstalled", "helperPath", "administrator privileges",
            "NSSystemAdministrationUsageDescription",
        ]
        let app = Self.packageFolder.deletingLastPathComponent().appendingPathComponent("Clarify")
        let found =
            try Self.hits(of: values, at: Self.packageFolder.appendingPathComponent("Sources"), atLeast: 1_000)
            + Self.hits(of: values, at: app, atLeast: 50)
            + Self.hits(of: values, at: app.appendingPathComponent("Info.plist"), atLeast: 20)
        let shell = found.filter { $0.hasPrefix("AdministratorShell.swift:") }
        #expect(found.filter { !$0.hasPrefix("AdministratorShell.swift:") }.isEmpty, "\(found)")
        #expect(shell.map { $0.split(separator: " ", maxSplits: 1).last ?? "" } == ["administrator privileges"])
    }

    /// The Scanning tab has the five module switches Checkup reads, and none of the sub-items no scan read.
    @Test func theScanningTabHasOnlyModuleSwitches() throws {
        let found = try Self.hits(of: ["children:", "togglingTarget", "expandedScanningNodes"], in: "Settings")
        #expect(found.isEmpty, "\(found)")
    }

    /// The Automation prompt says what Clarify asks System Events for, the paths of the login items, and nothing else:
    /// no Finder, nothing to manage and no one screen, as Performance and Checkup's scan both ask, in English or in
    /// Vietnamese.
    @Test func theAutomationPromptSaysWhatClarifyAsks() throws {
        let app = Self.packageFolder.deletingLastPathComponent().appendingPathComponent("Clarify")
        let info = try #require(
            try PropertyListSerialization.propertyList(
                from: Data(contentsOf: app.appendingPathComponent("Info.plist")), format: nil) as? [String: Any])
        #expect(
            info["NSAppleEventsUsageDescription"] as? String
                == "Clarify asks System Events for the paths of your login items, to find what opens when you log in.")
        let catalog = try #require(
            try JSONSerialization.jsonObject(
                with: Data(contentsOf: app.appendingPathComponent("InfoPlist.xcstrings"))) as? [String: Any])
        let strings = try #require(catalog["strings"] as? [String: Any])
        let entry = try #require(strings["NSAppleEventsUsageDescription"] as? [String: Any])
        let localizations = try #require(entry["localizations"] as? [String: Any])
        let vi = try #require(
            ((localizations["vi"] as? [String: Any])?["stringUnit"] as? [String: Any])?["value"] as? String)
        #expect(!vi.contains("Finder") && !vi.contains("quản lý") && !vi.contains("Hiệu năng"), "\(vi)")
    }
}
