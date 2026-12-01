import AppKit
import ClarifyDomain
import ClarifyTestSupport
import Foundation
import SwiftUI
import Testing

@testable import ClarifyPresentation

/// Security's audit mapping, its lists' filters, its files-scanned text and its deep scan's reports, as the screen
/// had them on 2026-10-28.
@Suite("Protection rules")
@MainActor
struct SecurityRulesTests {
    /// The audit's counts give a row each, in the managers' order, ticked when Clarify removes them: Chrome's cookies
    /// and downloads history, ticked by default, and Recent Items (spec 021, R3; spec 30-015, R3.f).
    @Test func theAuditGivesARowForEachCount() {
        let traces = SecurityScreen.privacyTraces(from: SecurityFixtures.snapshot)
        let rows = traces.map { "\($0.source.rawValue)|\($0.title)|\($0.itemCount)|\($0.isSelected)" }

        #expect(
            rows == [
                "Google Chrome|Autofill Values|1|false", "Google Chrome|Browsing History|2|false",
                "Google Chrome|Cookies|3|true", "Google Chrome|Downloads History|4|true",
                "Recent Items Lists|Recently Accessed Servers|5|true",
                "Recent Items Lists|Recently Launched Applications|6|true",
                "Recent Items Lists|Recently Opened Documents|7|true", "Safari|Browsing History|8|false",
                "Wi-Fi Networks|Open Wi-Fi Networks|10|false", "Wi-Fi Networks|Secure Wi-Fi Networks|11|false",
            ])
        #expect(Set(traces.map(\.id)).count == 10)
    }

    /// Each app is asked about once per permission, in the permissions' order, and only those still on the disk stay.
    @Test func thePermissionsListTheAppsStillOnDisk() {
        var asked: [String] = []
        let entries = SecurityScreen.permissionEntries(from: SecurityFixtures.snapshot) { path in
            asked.append(path)
            return SecurityFixtures.existing.contains(path)
        }
        let kinds: [SecurityScreen.PermissionKind] = [.camera, .microphone]
        let camera = SecurityFixtures.cameraApp
        let gone = SecurityFixtures.goneApp

        #expect(asked == [camera, gone, camera])
        #expect(entries.map(\.kind) == kinds)
        #expect(entries.map(\.appName) == ["Camera.app", "Camera.app"])
        #expect(entries.map(\.appPath) == [camera, camera])
    }

    @Test func theFilesScannedReadAsBefore() {
        #expect(SecurityScreen.scannedFilesText(343_800) == "343.8K files scanned")
        #expect(SecurityScreen.scannedFilesText(400_000) == "400.0K files scanned")
        #expect(SecurityScreen.scannedFilesText(1_234_567) == "1234.6K files scanned")
        #expect(SecurityScreen.scannedFilesText(0) == "0.0K files scanned")
    }

    /// The lists show the rows of their source or permission whose name contains the search, sorted by count, each
    /// with its place in the whole list.
    @Test func theListsShowOnlyTheMatchingRowsInOrder() {
        let traces = SecurityScreen.privacyTraces(from: SecurityFixtures.snapshot)
        func traceRows(_ source: SecurityScreen.PrivacySource, _ search: String) -> [Int] {
            let visible = SecurityScreen.visiblePrivacyTraces(
                traces, source: source, searchText: search, sortOrder: "Items Count")
            #expect(visible.allSatisfy { traces[$0.index].id == $0.element.id })
            return visible.map(\.index)
        }
        let entries = SecurityScreen.permissionEntries(from: SecurityFixtures.snapshot) {
            SecurityFixtures.existing.contains($0)
        }
        func entryRows(_ kind: SecurityScreen.PermissionKind, _ search: String) -> [Int] {
            let visible = SecurityScreen.visiblePermissionEntries(
                entries, kind: kind, searchText: search, sortOrder: "Items Count")
            #expect(visible.allSatisfy { entries[$0.index].id == $0.element.id })
            return visible.map(\.index)
        }

        #expect(traceRows(.chrome, "") == [3, 2, 1, 0])
        #expect(traceRows(.safari, "") == [7])
        #expect(traceRows(.chrome, "COOK") == [2])
        #expect(traceRows(.recentItems, "docu") == [6])
        #expect(traceRows(.wifiNetworks, "cookies") == [])
        #expect(entryRows(.camera, "") == [0])
        #expect(entryRows(.microphone, "CAM") == [1])
        #expect(entryRows(.camera, "help") == [])
    }

    /// The card showed the reports one after the other, so of the reports waiting together the newest is shown, even
    /// when it counts fewer files.
    @Test func theNewestDeepScanReportReplacesTheOneWaiting() async {
        var shown: [SecurityDeepScanReport] = []
        let coalescer = ProgressCoalescer<SecurityDeepScanReport> { shown.append($0) }
        coalescer.report(SecurityDeepScanReport(inspectedText: "...a", fileCount: 700))
        coalescer.report(SecurityDeepScanReport(inspectedText: "...b", fileCount: 350))
        for _ in 0..<20 where shown.isEmpty {
            await Task.yield()
        }
        #expect(shown == [SecurityDeepScanReport(inspectedText: "...b", fileCount: 350)])
    }

    /// A thousand reports from the scanner's queue end with the last, shown in the order they were sent.
    @Test func reportsFromTheScannersQueueEndWithTheLast() async {
        var shown: [SecurityDeepScanReport] = []
        let coalescer = ProgressCoalescer<SecurityDeepScanReport> { shown.append($0) }
        await SecurityFixtures.sendReports(
            { coalescer.report(SecurityDeepScanReport(inspectedText: $0, fileCount: $1)) }, count: 1_000)
        coalescer.flush()
        #expect(shown.last == SecurityDeepScanReport(inspectedText: "...file1000", fileCount: 350_000))
        #expect(zip(shown, shown.dropFirst()).allSatisfy { $0.fileCount < $1.fileCount })
    }

    /// Removing privacy traces clears a Recent Items list the scanner emptied and counts the items it held before, not
    /// the count the trace showed; a list the scanner did not empty stays with why, and a trace Clarify does not remove,
    /// Chrome's browsing history, stays with no removal note, keeping its source's note (spec 012, R2, R4; spec 021,
    /// R5; spec 30-015, R3).
    @Test func aPrivacyRemovalClearsOnlyTheListsTheScannerEmptied() {
        let traces = SecurityScreen.privacyTraces(from: SecurityFixtures.snapshot)
        let history = traces.first { $0.source == .chrome && $0.title == "Browsing History" }
        let servers = traces.first { $0.recentList == .servers }
        let apps = traces.first { $0.recentList == .applications }
        let ticked = [history, servers, apps].compactMap { $0 }

        let result = SecurityScreen.privacyResult(ticked, cleared: [.servers: 3])

        #expect(ticked.count == 3)
        #expect(result.clearedIDs == Set([servers?.id].compactMap { $0 }))
        #expect(result.clearedCount == 3)
        #expect(
            result.notes
                == Dictionary(
                    uniqueKeysWithValues: [apps?.id].compactMap { $0 }.map {
                        ($0, "macOS did not let Clarify clear this list.")
                    }))
        #expect(traces.filter { $0.source == .recentItems }.map(\.recentList) == [.servers, .applications, .documents])
    }

    /// The completion of a privacy Remove counts only what was cleared and says how many stayed; with nothing left it
    /// says nothing more (spec 012, R4).
    @Test func thePrivacyCompletionSaysHowManyStayed() {
        func line(_ kind: SecurityScreen.CompletedKind) -> String {
            let details = SecurityScreen.completionCardDetails(for: kind)
            return "\(details.countTitle)|\(details.notRemoved ?? "-")"
        }

        #expect(
            line(.privacy(count: 5, source: "Recent Items Lists", notRemoved: 1))
                == "5 privacy items|One item could not be removed")
        #expect(line(.privacy(count: 12, source: "Recent Items Lists", notRemoved: 0)) == "12 privacy items|-")
    }

    /// A removal's outcomes decide what stays: only the removed threats leave, the others keep their reason in place
    /// of their description, and the log lists every threat in the list's order, with the file Remove moved or meant
    /// to move (a launch agent's plist, not its program), and its reason when it stayed.
    @Test func aRemovalsOutcomesDecideWhatStays() {
        let agent = PersistenceItem(
            name: "agent", location: .userLaunchAgent, executablePath: "/t/program", isSuspicious: true, reason: "x",
            removalPath: "/t/agent.plist")
        let threats = SecurityFixtures.threats + [agent]
        let outcomes = [
            ThreatRemovalOutcome(threatID: threats[0].id, status: .removed),
            ThreatRemovalOutcome(threatID: threats[1].id, status: .refused(.application)),
            ThreatRemovalOutcome(threatID: threats[2].id, status: .failed(.noPermission)),
            ThreatRemovalOutcome(threatID: agent.id, status: .removed),
        ]

        let result = SecurityScreen.removalResult(of: threats, outcomes: outcomes)

        #expect(result.removedIDs == [threats[0].id, agent.id])
        #expect(
            result.notes == [
                threats[1].id: "Part of an app. Uninstall the app in Apps.",
                threats[2].id: "macOS did not let Clarify move it. Move it to the Trash in Finder.",
            ])
        #expect(
            result.logItems.map { "\($0.name)|\($0.path)|\($0.note ?? "-")" } == [
                "one|/t/1|-", "two|second|Part of an app. Uninstall the app in Apps.",
                "three|/t/3|macOS did not let Clarify move it. Move it to the Trash in Finder.",
                "agent|/t/agent.plist|-",
            ])
    }

    /// Each way a threat can stay has its own words; a threat the scanner gave no outcome for stays as one that could
    /// not be moved.
    @Test func eachReasonAThreatStaysHasItsWords() {
        let threat = SecurityFixtures.threats[0]
        let statuses: [ThreatRemovalOutcome.Status] = [
            .removed, .refused(.noFile), .refused(.application), .refused(.editByHand), .refused(.protectedLocation),
            .failed(.noPermission), .failed(.other),
        ]
        let notes = statuses.map {
            SecurityScreen.removalResult(
                of: [threat], outcomes: [ThreatRemovalOutcome(threatID: threat.id, status: $0)]
            )
            .notes[threat.id] ?? "-"
        }
        let unanswered = SecurityScreen.removalResult(of: [threat], outcomes: []).notes[threat.id]

        #expect(
            notes == [
                "-", "No file was found for this threat.", "Part of an app. Uninstall the app in Apps.",
                "A system file. Remove the line from it by hand.", "Clarify never removes files from this location.",
                "macOS did not let Clarify move it. Move it to the Trash in Finder.",
                "It could not be moved to the Trash.",
            ])
        #expect(unanswered == "It could not be moved to the Trash.")
    }

    /// The completion says how many threats stayed, and says nothing when the removal removed them all.
    @Test func theCompletionSaysHowManyThreatsStayed() {
        #expect(
            [0, 1, 2].map { SecurityScreen.notRemovedLine(count: $0) ?? "-" } == [
                "-", "One item could not be removed", "2 items could not be removed",
            ])
    }

    /// A threat's row says what Clarify's check found, or why a removal left it; never a type Clarify did not tell
    /// (spec 020, R6).
    @Test func aThreatsRowSaysWhatTheCheckFound() {
        let threat = SecurityFixtures.threats[0]
        let note = "No file was found for this threat."

        #expect(SecurityScreen.threatDetail(threat, note: nil) == "first")
        #expect(SecurityScreen.threatDetail(threat, note: note) == note)
    }

    /// Protection names no engine: Clarify runs its own checks alone (ADR-CLARIFY-2026-10-29-005, spec 020, R3).
    @Test func protectionNamesNoEngine() throws {
        let folder = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/ClarifyPresentation/Features/Security")
        let files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "swift" }
        let naming = try files.filter { try String(contentsOf: $0, encoding: .utf8).contains("Guard Engine") }

        #expect(files.count >= 5)
        #expect(naming.map(\.lastPathComponent).isEmpty, "\(naming.map(\.lastPathComponent))")
    }

    /// No code of Domain or Presentation says "Clarify Guard", which Clarify does not have (ADR-CLARIFY-2026-10-30-001,
    /// spec 30-005, R1.a). A comment may, as it shows nowhere.
    @Test func nothingSaysClarifyGuard() throws {
        let sources = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources")
        var scanned = 0
        var saying: [String] = []
        for module in ["ClarifyDomain", "ClarifyPresentation"] {
            let found = FileManager.default.enumerator(
                at: sources.appendingPathComponent(module), includingPropertiesForKeys: nil)
            while let file = found?.nextObject() as? URL {
                guard file.pathExtension == "swift" else { continue }
                scanned += 1
                let lines = try String(contentsOf: file, encoding: .utf8).components(separatedBy: "\n")
                for (index, line) in lines.enumerated()
                where (line.components(separatedBy: "//").first ?? "").contains("Clarify Guard") {
                    saying.append("\(file.lastPathComponent):\(index + 1)")
                }
            }
        }

        #expect(scanned > 100, "the scan found no code at \(sources.path)")
        #expect(saying.isEmpty, "\(saying)")
    }

    /// The headline says what the scan knows: running, the threats found, none found once it ended, or, when Stop ended
    /// it before any threat, that it stopped, with no result (spec 30-011, R1).
    @Test func theHeadlineSaysWhatTheScanKnows() {
        #expect(
            SecurityScreen.headline(isRunning: true, isStopped: false, threatCount: 0) == "Looking for threats...")
        #expect(SecurityScreen.headline(isRunning: false, isStopped: false, threatCount: 0) == "No threats found.")
        #expect(SecurityScreen.headline(isRunning: false, isStopped: false, threatCount: 1) == "1 threat found!")
        #expect(SecurityScreen.headline(isRunning: false, isStopped: true, threatCount: 0) == "Scan stopped.")
        #expect(SecurityScreen.headline(isRunning: false, isStopped: true, threatCount: 2) == "2 threats found!")
    }

    /// The safe card says what Protection checks, not that this scan checked it: a scan stopped partway shows the same
    /// card (spec 30-005, R1; review note F1).
    @Test func theSafeCardSaysWhatProtectionChecks() {
        #expect(SecurityScreen.safeCardNote == "Security checks launch items, app signatures and scripts.")
    }

    // MARK: - Spec 021

    /// Only the counts Clarify read make rows: an audit with Chrome's cookies alone gives that one row, and an empty
    /// audit none (spec 021, R3).
    @Test func onlyWhatWasCountedMakesARow() {
        let cookies = SecurityScreen.privacyTraces(from: ProtectionAuditSnapshot(chromeCookiesCount: 3))
        let none = SecurityScreen.privacyTraces(from: ProtectionAuditSnapshot())

        #expect(cookies.map { "\($0.source.rawValue)|\($0.title)|\($0.itemCount)" } == ["Google Chrome|Cookies|3"])
        #expect(none.isEmpty)
    }

    /// The rows Clarify leaves, Chrome's autofill and browsing history, Safari's and the Wi-Fi networks, are never
    /// ticked nor removable, and say where to clear them; the rows Clarify removes say nothing of the kind (spec 021,
    /// R5.a; spec 30-015, R3.f).
    @Test func rowsClarifyCannotClearSayWhereToClearThem() {
        let traces = SecurityScreen.privacyTraces(from: SecurityFixtures.snapshot)
        let left = traces.filter { !$0.canRemove }
        let notes = left.map { SecurityScreen.rowNote(for: $0) ?? "-" }

        #expect(
            left.map(\.title) == [
                "Autofill Values", "Browsing History", "Browsing History", "Open Wi-Fi Networks",
                "Secure Wi-Fi Networks",
            ])
        #expect(left.allSatisfy { !$0.isSelected })
        #expect(traces.filter { $0.canRemove }.allSatisfy { SecurityScreen.rowNote(for: $0) == nil })
        #expect(
            notes == [
                "Clear it in Chrome’s settings.", "Clear it in Chrome’s settings.",
                "Clear it in Safari › History › Clear History.", "Forget networks in System Settings › Wi-Fi.",
                "Forget networks in System Settings › Wi-Fi.",
            ])
    }

    /// Chrome's Remove takes its cookies and downloads history, however its other rows came to be ticked: its autofill
    /// and browsing history are never removed (spec 30-015, R3.f).
    @Test func chromeRemovesItsCookiesAndDownloadsAlone() {
        var traces = SecurityScreen.privacyTraces(from: SecurityFixtures.snapshot)
        for index in traces.indices {
            traces[index].isSelected = true
        }

        #expect(
            SecurityScreen.removableTicked(traces, source: .chrome).map(\.chromeTrace) == [
                .cookies, .downloadsHistory,
            ])
        #expect(
            SecurityScreen.removableTicked(traces, source: .recentItems).map(\.recentList) == [
                .servers, .applications, .documents,
            ])
        #expect(SecurityScreen.chromeCardTitle(count: 7) == "7 Google Chrome\nPrivacy Items Found")
    }

    /// The Chrome card counts the items its Remove takes, those ticked: cookies 3 and downloads 4,
    /// not the autofill entry or the visits; unticking the cookies leaves the downloads (spec 30-015, R3.f).
    @Test func theChromeCardCountsWhatItsRemoveTakes() {
        var traces = SecurityScreen.privacyTraces(from: SecurityFixtures.snapshot)
        let all = SecurityScreen.chromeCardCount(traces)
        if let cookies = traces.firstIndex(where: { $0.chromeTrace == .cookies }) {
            traces[cookies].isSelected = false
        }

        #expect(all == 7)
        #expect(SecurityScreen.chromeCardCount(traces) == 4)
    }

    /// What removing Chrome's ticked traces did: removed, with the items each held; left while Chrome was open, with
    /// why; or left for another reason (spec 30-015, R3.a).
    @Test func chromesRemovalSaysWhatStayedAndWhy() {
        let ticked = SecurityScreen.removableTicked(
            SecurityScreen.privacyTraces(from: SecurityFixtures.snapshot), source: .chrome)
        let open = SecurityScreen.privacyResult(ticked, cleared: [:], removed: [:], chromeIsOpen: true)
        let partly = SecurityScreen.privacyResult(ticked, cleared: [:], removed: [.cookies: 3], chromeIsOpen: false)

        #expect(open.clearedCount == 0)
        #expect(
            ticked.map { open.notes[$0.id] ?? "-" } == [
                "Google Chrome is open. Quit it, then remove this again.",
                "Google Chrome is open. Quit it, then remove this again.",
            ])
        #expect(partly.clearedCount == 3)
        #expect(ticked.map { partly.notes[$0.id] ?? "-" } == ["-", "Clarify could not remove this."])
    }

    /// The permissions are the camera's and the microphone's alone, listing the apps that can ask for them, and the card
    /// says so (spec 021, R2.b, R2.c).
    @Test func thePermissionsAreTheCameraAndTheMicrophone() {
        #expect(SecurityScreen.PermissionKind.allCases == [.camera, .microphone])
        #expect(SecurityScreen.cameraMicTitle(count: 2, allowed: false) == "2 Apps Can Ask for Your Mic and Camera")
    }

    /// When Clarify read which apps macOS allows, the permission lists are those apps, whether or not their Info.plist
    /// says why they would ask, and the card and the managers say they access the camera and the microphone (spec
    /// 30-015, R4.a).
    @Test func thePermissionsListTheAppsMacOSAllows() {
        let snapshot = ProtectionAuditSnapshot(
            cameraAppPaths: [SecurityFixtures.cameraApp], microphoneAppPaths: [SecurityFixtures.cameraApp],
            cameraAllowedAppPaths: [SecurityFixtures.allowedApp, SecurityFixtures.goneApp],
            microphoneAllowedAppPaths: [])
        let entries = SecurityScreen.permissionEntries(from: snapshot) {
            [SecurityFixtures.cameraApp, SecurityFixtures.allowedApp].contains($0)
        }

        #expect(SecurityScreen.listsAllowedApps(snapshot))
        #expect(entries.map { "\($0.kind.rawValue)|\($0.appName)" } == ["Camera|Allowed.app"])
        #expect(SecurityScreen.cameraMicTitle(count: 1, allowed: true) == "1 App Accesses Your Mic and Camera")
        #expect(SecurityScreen.cameraMicTitle(count: 5, allowed: true) == "5 Apps Access Your Mic and Camera")
        #expect(
            SecurityScreen.PermissionKind.allCases.map { $0.description(allowed: true) } == [
                "Apps macOS allows to use your Mac’s camera. You can turn them off in Privacy & Security.",
                "Apps macOS allows to use your Mac’s microphone. You can turn them off in Privacy & Security.",
            ])
    }

    /// Without macOS's answer, as when Clarify could not read its privacy database, the lists stay the apps that can
    /// ask, and so do the card and the managers (spec 30-015, R4.b).
    @Test func withoutMacOSsAnswerThePermissionsListTheAppsThatCanAsk() {
        let entries = SecurityScreen.permissionEntries(from: SecurityFixtures.snapshot) {
            SecurityFixtures.existing.contains($0)
        }

        #expect(!SecurityScreen.listsAllowedApps(SecurityFixtures.snapshot))
        #expect(entries.map { "\($0.kind.rawValue)|\($0.appName)" } == ["Camera|Camera.app", "Microphone|Camera.app"])
        #expect(SecurityScreen.cameraMicTitle(count: 1, allowed: false) == "1 App Can Ask for Your Mic and Camera")
        #expect(
            SecurityScreen.PermissionKind.camera.description(allowed: false)
                == "Apps that can ask to use your Mac’s camera. You choose which ones may in Privacy & Security.")
    }

    /// The scan's readout starts empty; its files line is "—" while the deep scan runs without a count, absent once it
    /// stopped without one, and the count once reported (spec 021, R4.a–d).
    @Test func theFilesLineShowsOnlyWhatTheDeepScanCounted() {
        var reported = SecurityScanReadout.empty
        reported.filesScanned = 400_000

        #expect(SecurityScanReadout.empty == SecurityScanReadout(scanPath: "", inspected: "", filesScanned: nil))
        #expect(SecurityScanReadout.empty.filesScannedLine(running: true) == "—")
        #expect(SecurityScanReadout.empty.filesScannedLine(running: false) == nil)
        #expect(reported.filesScannedLine(running: false) == "400.0K files scanned")
    }

    /// A completion's title says what happened: everything removed, part of it, or nothing (spec 021, R7).
    @Test func theCompletionTitleSaysWhatWasDone() {
        func malware(removed: Int, left: Int) -> String {
            let items =
                (0..<removed).map { _ in SecurityScreen.RemovedThreatLogItem(name: "x", path: "/x") }
                + (0..<left).map { _ in SecurityScreen.RemovedThreatLogItem(name: "y", path: "/y", note: "n") }
            let details = SecurityScreen.completionCardDetails(for: .threatCheck(count: removed, items: items))
            return "\(details.title)|\(details.notRemoved ?? "-")"
        }
        let privacy = SecurityScreen.completionCardDetails(
            for: .privacy(count: 12, source: "Recent Items Lists", notRemoved: 0))

        #expect(malware(removed: 1, left: 2) == "Removal Partly Done|2 items could not be removed")
        #expect(malware(removed: 0, left: 2) == "Nothing Was Removed|2 items could not be removed")
        #expect(malware(removed: 3, left: 0) == "Removal Complete!|-")
        #expect(privacy.title == "Removal Complete!")
    }

    /// The line under a completion's count claims success only when something was removed: with nothing removed it
    /// says "removed", under a count of 0 (spec 021, R7).
    @Test func theCompletionClaimsNoSuccessForNothing() {
        let left = SecurityScreen.RemovedThreatLogItem(name: "y", path: "/y", note: "n")
        let noThreat = SecurityScreen.completionCardDetails(for: .threatCheck(count: 0, items: [left]))
        let noTrace = SecurityScreen.completionCardDetails(
            for: .privacy(count: 0, source: "Recent Items Lists", notRemoved: 1))
        let someThreats = SecurityScreen.completionCardDetails(for: .threatCheck(count: 2, items: []))

        #expect(noThreat.actionSubtitle == "removed")
        #expect(noTrace.actionSubtitle == "removed")
        #expect(someThreats.actionSubtitle == "successfully removed")
    }

    /// Every list sorts as its Sort says and finds what its rows show: traces by count or by shown name, threats by name
    /// with the search applied (spec 021, R9.a–c).
    @Test func everyListSortsAndSearchesWhatItShows() {
        let traces = SecurityScreen.privacyTraces(
            from: ProtectionAuditSnapshot(chromeCookiesCount: 1, chromeHistoryCount: 3, chromeAutofillCount: 2))
        func titles(_ sort: String, _ search: String = "", shown: (String) -> String = { $0 }) -> [String] {
            SecurityScreen.visiblePrivacyTraces(
                traces, source: .chrome, searchText: search, sortOrder: sort, shown: shown
            ).map(\.element.title)
        }
        let threats = SecurityScreen.visibleThreats(SecurityFixtures.threats, searchText: "t", sortOrder: "Name")

        #expect(titles("Items Count") == ["Browsing History", "Autofill Values", "Cookies"])
        #expect(titles("Name") == ["Autofill Values", "Browsing History", "Cookies"])
        #expect(titles("Name", "bánh", shown: { $0 == "Cookies" ? "Bánh quy" : $0 }) == ["Cookies"])
        #expect(threats.map(\.name) == ["three", "two"])
    }

    /// Remove, the count and Select All take only the ticked threats and traces the search shows: a ticked row the
    /// search hides is never removed (SPEC-CLARIFY-2026-11-30-001, R5).
    @Test func removeTakesOnlyTheTickedRowsTheSearchShows() throws {
        let threats = SecurityFixtures.threats
        let ticked = Set(threats.map(\.id))
        let traces = SecurityScreen.privacyTraces(
            from: ProtectionAuditSnapshot(recentServersCount: 1, recentAppsCount: 2, recentDocsCount: 3)
        )
        .map { trace -> SecurityScreen.PrivacyTraceItem in
            var trace = trace
            trace.isSelected = true
            return trace
        }

        let shownThreats = SecurityScreen.shownTickedThreats(threats, selected: ticked, searchText: "two")
        let allThreats = SecurityScreen.shownTickedThreats(threats, selected: ticked, searchText: "")
        let shownTraces = SecurityScreen.shownRemovableTicked(
            traces, source: .recentItems, searchText: "Documents", shown: { $0 })

        let managers = try String(
            contentsOf: URL(fileURLWithPath: #filePath)
                .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
                .appendingPathComponent("Sources/ClarifyPresentation/Features/Security")
                .appendingPathComponent("SecurityScreen+Managers.swift"),
            encoding: .utf8)
        let selectAll = try #require(managers.range(of: "selectedThreatIDs.formUnion("))

        #expect(shownThreats.map(\.name) == ["two"])
        #expect(allThreats.map(\.name) == threats.map(\.name))
        #expect(shownTraces.map(\.title) == ["Recently Opened Documents"])
        // The manager's Remove and count take those threats, and its Select All ticks the threats the search shows (T11
        // review F8).
        #expect(managers.contains("removeThreats(shownTicked)"))
        #expect(managers.contains("let selCount = shownTicked.count"))
        #expect(managers[selectAll.upperBound...].drop(while: \.isWhitespace).hasPrefix("Self.visibleThreats("))
        // The traces' Remove, count and Select All take the traces the search shows (T11 review).
        let columns = try String(
            contentsOf: URL(fileURLWithPath: #filePath)
                .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
                .appendingPathComponent(
                    "Sources/ClarifyPresentation/Features/Security/SecurityScreen+DetailColumns.swift"),
            encoding: .utf8)
        let protection = try String(
            contentsOf: URL(fileURLWithPath: #filePath)
                .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
                .appendingPathComponent("Sources/ClarifyPresentation/Features/Security/SecurityScreen.swift"),
            encoding: .utf8)
        let selectAllTraces = try #require(protection.range(of: "func selectAllTraces("))
        let shownCount = try #require(protection.range(of: "func shownSelectedItemsCount("))
        #expect(columns.contains("removeSelectedPrivacyTraces(for: source, searchText: searchText)"))
        #expect(columns.contains("let selCount = shownSelectedItemsCount(for: source)"))
        #expect(columns.contains("selectAllTraces(for: source, selected: true)"))
        #expect(protection[selectAllTraces.upperBound...].prefix(300).contains("Self.visiblePrivacyTraces("))
        #expect(protection[shownCount.upperBound...].prefix(300).contains("Self.visiblePrivacyTraces("))
    }
}

extension HostedViewTests {
    /// Security's scan through the screen, with a scanner that holds its deep malware scan until the test ends it
    /// and cleans nothing.
    @Suite("Protection scan")
    @MainActor
    struct SecurityScan {
        /// What the screen told the shell, each time it said whether it shows its results.
        private final class ResultStates {
            var states: [Bool] = []

            func record(_ showsResults: Bool) {
                states.append(showsResults)
            }
        }

        /// A screen whose deep scan ended with the three fixture threats, the bento showing them.
        private static func threatened(_ scanner: GatedPersistenceScanner, results: ResultStates) async throws
            -> HostedView
        {
            let screen = SecurityScreen(
                scanner: scanner, fileSystem: FakeFileSystem(existing: SecurityFixtures.existing),
                appQuitter: FakeAppQuitter(), onResultsStateChanged: results.record)
            let window = HostedView(screen, size: SecurityFixtures.size)
            try await window.startProtectionScan(with: scanner)
            let running = try await window.settledPixels()
            scanner.finishDeepScan(scannedFilesCount: 400_000, threats: SecurityFixtures.threats)
            _ = try await window.settledPixels(after: running)
            return window
        }

        /// The bento's Remove asks the scanner once to remove every threat, in the list's order, the threat without a
        /// program too, cleans no path, then shows the completion.
        @Test func theBentoRemovesEveryThreatInOrder() async throws {
            try await preservingDefaults {
                let scanner = GatedPersistenceScanner(snapshot: SecurityFixtures.snapshot)
                let results = ResultStates()
                let window = try await Self.threatened(scanner, results: results)
                defer { window.close() }

                window.click(at: SecurityFixtures.malwareRemove)
                try await window.wait { results.states.count == 4 }

                #expect(scanner.removedThreatNames == [["one", "two", "three"]])
                #expect(scanner.clearedLists.isEmpty)
                #expect(results.states == [false, false, true, true])
            }
        }

        /// A threat the scanner did not remove stays listed: after the completion's Done, the bento's Remove asks again
        /// for that threat alone.
        @Test func aThreatThatWasNotRemovedStaysListed() async throws {
            try await preservingDefaults {
                let scanner = GatedPersistenceScanner(
                    snapshot: SecurityFixtures.snapshot, statuses: ["two": .refused(.noFile)])
                let results = ResultStates()
                let window = try await Self.threatened(scanner, results: results)
                defer { window.close() }

                window.click(at: SecurityFixtures.malwareRemove)
                try await window.wait { results.states.count == 4 }
                let completion = try await window.settledPixels()
                window.click(at: SecurityFixtures.completionDone)
                _ = try await window.settledPixels(after: completion)
                window.click(at: SecurityFixtures.malwareRemove)
                try await window.wait { scanner.removedThreatNames.count == 2 }

                #expect(scanner.removedThreatNames == [["one", "two", "three"], ["two"]])
            }
        }

        /// The malware card's Remove takes only the ticked threats: with the third unticked in the manager, the
        /// scanner is asked for the first two (spec 011, R1.a).
        @Test func theBentoRemovesOnlyTheTickedThreats() async throws {
            try await preservingDefaults {
                let scanner = GatedPersistenceScanner(snapshot: SecurityFixtures.snapshot)
                let results = ResultStates()
                let window = try await Self.threatened(scanner, results: results)
                defer { window.close() }

                // The manager, untick the third threat, Back, then the card's Remove.
                window.click(at: SecurityFixtures.malwareReview)
                try await window.wait { results.states.count == 4 }
                let manager = try await window.settledPixels()
                window.click(at: SecurityFixtures.thirdThreatCheckbox)
                let unticked = try await window.settledPixels(after: manager)
                window.click(at: NSPoint(x: 57, y: 720 - 33))
                _ = try await window.settledPixels(after: unticked)
                window.click(at: SecurityFixtures.malwareRemove)
                try await window.wait { !scanner.removedThreatNames.isEmpty }

                #expect(scanner.removedThreatNames == [["one", "two"]])
            }
        }

        /// With no threat ticked, the malware card's Remove asks the scanner for nothing (spec 011, R1.b).
        @Test func theBentoRemovesNothingWhenNoThreatIsTicked() async throws {
            try await preservingDefaults {
                let scanner = GatedPersistenceScanner(snapshot: SecurityFixtures.snapshot)
                let results = ResultStates()
                let window = try await Self.threatened(scanner, results: results)
                defer { window.close() }

                // The manager, untick the three threats, Back, then the card's Remove.
                window.click(at: SecurityFixtures.malwareReview)
                try await window.wait { results.states.count == 4 }
                var shown = try await window.settledPixels()
                for row in [
                    NSPoint(x: 40, y: 720 - 219.5), NSPoint(x: 40, y: 720 - 279.5),
                    SecurityFixtures.thirdThreatCheckbox,
                ] {
                    window.click(at: row)
                    shown = try await window.settledPixels(after: shown)
                }
                window.click(at: NSPoint(x: 57, y: 720 - 33))
                _ = try await window.settledPixels(after: shown)
                window.click(at: SecurityFixtures.malwareRemove)
                try await window.wait { !scanner.removedThreatNames.isEmpty }

                #expect(scanner.removedThreatNames.isEmpty)
            }
        }

        /// While a removal runs, the bento's Remove does nothing more: the scanner is asked once.
        @Test func aSecondRemoveWhileOneRunsDoesNothing() async throws {
            try await preservingDefaults {
                let scanner = GatedPersistenceScanner(snapshot: SecurityFixtures.snapshot, holdsRemovals: true)
                let results = ResultStates()
                let window = try await Self.threatened(scanner, results: results)
                defer { window.close() }

                window.click(at: SecurityFixtures.malwareRemove)
                try await window.wait { scanner.isHoldingRemoval }
                window.click(at: SecurityFixtures.malwareRemove)
                await window.settle()
                scanner.finishRemoval()
                try await window.wait { results.states.count == 4 }

                #expect(scanner.removedThreatNames == [["one", "two", "three"]])
            }
        }

        /// A scanned bento with `snapshot`, no threat found.
        private static func scannedBento(
            _ scanner: GatedPersistenceScanner, results: ResultStates? = nil
        ) async throws -> HostedView {
            let window = HostedView(
                SecurityScreen(
                    scanner: scanner, fileSystem: FakeFileSystem(existing: SecurityFixtures.existing),
                    appQuitter: FakeAppQuitter(), onResultsStateChanged: results?.record),
                size: SecurityFixtures.size)
            try await window.startProtectionScan(with: scanner)
            let running = try await window.settledPixels()
            scanner.finishDeepScan(scannedFilesCount: 400_000)
            _ = try await window.settledPixels(after: running)
            return window
        }

        /// The Recent Items card's Remove clears only the ticked lists, the one with no item left unticked; a list the
        /// scanner could not empty stays ticked, so Remove again asks for it alone (spec 012, R2).
        @Test func theRecentItemsCardClearsOnlyTheTickedLists() async throws {
            try await preservingDefaults {
                let snapshot = ProtectionAuditSnapshot(recentServersCount: 5, recentAppsCount: 0, recentDocsCount: 7)
                let scanner = GatedPersistenceScanner(snapshot: snapshot, listsLeft: [.documents])
                let results = ResultStates()
                let window = try await Self.scannedBento(scanner, results: results)
                defer { window.close() }
                let recentItemsRemove = NSPoint(x: 844.5, y: 720 - 642)

                window.click(at: recentItemsRemove)
                try await window.wait { results.states.count == 4 }
                let completion = try await window.settledPixels()
                window.click(at: SecurityFixtures.completionDone)
                _ = try await window.settledPixels(after: completion)
                window.click(at: recentItemsRemove)
                try await window.wait { scanner.clearedLists.count == 2 }

                #expect(scanner.clearedLists == [[.servers, .documents], [.documents]])
            }
        }

        /// What `openPane` was asked to open, in order.
        private final class OpenedPanes {
            var urls: [String] = []

            func open(_ url: String) {
                urls.append(url)
            }
        }

        /// Open Privacy & Security opens the camera's pane of Privacy & Security and leaves the manager where it is:
        /// Clarify takes back no permission and shows no completion (spec 021, R6.a).
        @Test func openPrivacyAndSecurityOpensTheCamerasPane() async throws {
            try await preservingDefaults {
                // A Recent Items count keeps the bento's bottom row, so the camera card's Review sits where it always does.
                let snapshot = ProtectionAuditSnapshot(
                    recentServersCount: 1, cameraAppPaths: [SecurityFixtures.cameraApp])
                let scanner = GatedPersistenceScanner(snapshot: snapshot)
                let results = ResultStates()
                let opened = OpenedPanes()
                let window = HostedView(
                    SecurityScreen(
                        scanner: scanner, fileSystem: FakeFileSystem(existing: SecurityFixtures.existing),
                        appQuitter: FakeAppQuitter(), icons: FileIconCache(), openPane: opened.open,
                        onResultsStateChanged: results.record),
                    size: SecurityFixtures.size)
                defer { window.close() }
                try await window.startProtectionScan(with: scanner)
                let running = try await window.settledPixels()
                scanner.finishDeepScan(scannedFilesCount: 400_000)
                _ = try await window.settledPixels(after: running)

                window.click(at: SecurityFixtures.cameraMicReview)
                try await window.wait { results.states.count == 4 }
                _ = try await window.settledPixels()
                window.click(at: SecurityFixtures.managerAction)
                try await window.wait { !opened.urls.isEmpty }

                #expect(opened.urls == ["x-apple.systempreferences:com.apple.preference.security?Privacy_Camera"])
                #expect(results.states == [false, false, true, true], "a completion showed")
                #expect(scanner.removedThreatNames.isEmpty && scanner.clearedLists.isEmpty)
            }
        }

        /// The malware manager's Remove asks to remove only the selected threats, in the list's order, then shows the
        /// completion.
        @Test func theManagerRemovesTheSelectedThreats() async throws {
            try await preservingDefaults {
                let scanner = GatedPersistenceScanner(snapshot: SecurityFixtures.snapshot)
                let results = ResultStates()
                let window = try await Self.threatened(scanner, results: results)
                defer { window.close() }

                window.click(at: SecurityFixtures.malwareReview)
                try await window.wait { results.states.count == 4 }
                let manager = try await window.settledPixels()
                window.click(at: SecurityFixtures.thirdThreatCheckbox)
                _ = try await window.settledPixels(after: manager)
                window.click(at: SecurityFixtures.managerAction)
                try await window.wait { results.states.count == 5 }

                #expect(scanner.removedThreatNames == [["one", "two"]])
                #expect(results.states == [false, false, true, true, true])
            }
        }

        private static func window(_ scanner: GatedPersistenceScanner, icons: FileIconCache? = nil) -> HostedView {
            let fileSystem = FakeFileSystem(existing: SecurityFixtures.existing)
            let screen =
                icons.map {
                    SecurityScreen(scanner: scanner, fileSystem: fileSystem, appQuitter: FakeAppQuitter(), icons: $0)
                } ?? SecurityScreen(scanner: scanner, fileSystem: fileSystem, appQuitter: FakeAppQuitter())
            return HostedView(screen, size: SecurityFixtures.size)
        }

        /// The background scan's card shows the last file and count reported, then the count the scan ended with; a
        /// report that comes after the end changes nothing, and nothing is cleaned.
        @Test func theCardShowsTheLatestReportThenTheEnd() async throws {
            try await preservingDefaults {
                let scanner = GatedPersistenceScanner(snapshot: SecurityFixtures.snapshot)
                let window = Self.window(scanner)
                defer { window.close() }
                defer { scanner.finishDeepScan(scannedFilesCount: 0) }
                try await window.startProtectionScan(with: scanner)
                let inspected = try #require(scanner.onFileInspected)
                let started = try await window.settledPixels()

                await SecurityFixtures.sendReports(inspected, count: 1_000)
                let reported = try await window.settledPixels(after: started)
                inspected("...file1000", 350_000)
                let reportedAgain = try await window.settledPixels()
                #expect(reportedAgain == reported, "the card did not show the last report")

                scanner.finishDeepScan(scannedFilesCount: 400_000)
                let ended = try await window.settledPixels(after: reported)
                inspected("...file1001", 350_350)
                let late = try await window.settledPixels()
                #expect(ended != reported)
                #expect(late == ended, "a report after the scan ended changed the card")
                #expect(
                    scanner.log.calls.filter { $0.hasPrefix("clearRecentItems") || $0.hasPrefix("removeThreats") }
                        .isEmpty)
            }
        }

        /// A deep scan stopped before its end, with no threat found, says it was stopped: its card is not the card of
        /// a scan that ended with no threat and the same count, "No Threats Found" (spec 30-007, R1.a).
        @Test func aStoppedScanDoesNotSayNoThreatsWereFound() async throws {
            try await preservingDefaults {
                let stopped = try await Self.bentoAfterDeepScan(stopping: true)
                let safe = try await Self.bentoAfterDeepScan(stopping: false)

                #expect(stopped != safe, "a scan stopped partway says the Mac is safe")
            }
        }

        /// After Stop with no threat found, the headline above the cards says the scan stopped: its rows are not those
        /// of a scan that ended with no threat and the same count, "No threats found." (spec 30-011, R1.a).
        @Test func aStoppedScansHeadlineSaysItStopped() async throws {
            try await preservingDefaults {
                // The headline's rows: the top of the window, above the cards.
                let stopped = try await Self.bentoAfterDeepScan(stopping: true)
                let ended = try await Self.bentoAfterDeepScan(stopping: false)

                #expect(
                    stopped.prefix(stopped.count * 3 / 10) != ended.prefix(ended.count * 3 / 10),
                    "a stopped scan's headline says no threats were found")
            }
        }

        /// The bento's pixels once a deep scan that reported 350 files was stopped from the card, or ended with 350 files
        /// and no threat.
        private static func bentoAfterDeepScan(stopping: Bool) async throws -> Data {
            let scanner = GatedPersistenceScanner(snapshot: SecurityFixtures.snapshot)
            let window = Self.window(scanner)
            defer { window.close() }
            defer { scanner.finishDeepScan(scannedFilesCount: 350) }
            try await window.startProtectionScan(with: scanner)
            let inspected = try #require(scanner.onFileInspected)
            inspected("...file1", 350)
            let running = try await window.settledPixels()
            if stopping {
                window.click(at: SecurityFixtures.stop)
            } else {
                scanner.finishDeepScan(scannedFilesCount: 350)
            }
            return try await window.settledPixels(after: running)
        }

        /// A scan after a stopped one starts afresh: when it ends with no threat, its card is the safe card a first scan
        /// shows, not "Scan Stopped" (spec 30-007, R1.b).
        @Test func aScanAfterAStoppedOneCanSayNoThreatsWereFound() async throws {
            try await preservingDefaults {
                // A first scan that ended with no threat.
                let fresh = GatedPersistenceScanner(snapshot: SecurityFixtures.snapshot)
                let reference = Self.window(fresh)
                defer { reference.close() }
                try await reference.startProtectionScan(with: fresh)
                let freshInspected = try #require(fresh.onFileInspected)
                freshInspected("...file1", 350)
                let referenceRunning = try await reference.settledPixels()
                fresh.finishDeepScan(scannedFilesCount: 350)
                let safe = try await reference.settledPixels(after: referenceRunning)

                // A scan stopped from the card, Start Over, then a scan that ends with no threat.
                let scanner = GatedPersistenceScanner(snapshot: SecurityFixtures.snapshot)
                let window = Self.window(scanner)
                defer { window.close() }
                defer { scanner.finishDeepScan(scannedFilesCount: 350) }
                try await window.startProtectionScan(with: scanner)
                let running = try await window.settledPixels()
                window.click(at: SecurityFixtures.stop)
                _ = try await window.settledPixels(after: running)
                scanner.finishDeepScan(scannedFilesCount: 0)
                window.click(at: SecurityFixtures.startOver)
                try await window.wait { window.scanButtons.contains { $0.mode == .action(title: "Scan") } }
                let scan = try #require(window.scanButtons.first { $0.mode == .action(title: "Scan") }?.action)
                scan()
                // The second deep scan, which may start late while other hosted tests share the main actor.
                let deepScans = { scanner.log.calls.filter { $0.hasPrefix("scanDeepMalwareFiles") }.count }
                for _ in 0..<300 where deepScans() < 2 {
                    try await Task.sleep(for: .milliseconds(20))
                }
                try #require(deepScans() == 2, "the second scan's deep scan did not start")
                let inspected = try #require(scanner.onFileInspected)
                inspected("...file1", 350)
                let again = try await window.settledPixels()
                scanner.finishDeepScan(scannedFilesCount: 350)
                let ended = try await window.settledPixels(after: again)

                #expect(ended == safe, "a scan after a stopped one still says it was stopped")
            }
        }

        /// Stop leaves the card as it is: a report after it changes nothing.
        @Test func stopLeavesTheCardAsItIs() async throws {
            try await preservingDefaults {
                let scanner = GatedPersistenceScanner(snapshot: SecurityFixtures.snapshot)
                let window = Self.window(scanner)
                defer { window.close() }
                defer { scanner.finishDeepScan(scannedFilesCount: 0) }
                try await window.startProtectionScan(with: scanner)
                let inspected = try #require(scanner.onFileInspected)
                let running = try await window.settledPixels()

                window.click(at: SecurityFixtures.stop)
                let stopped = try await window.settledPixels(after: running)
                inspected("...file1", 350)
                let late = try await window.settledPixels()
                #expect(stopped != running, "Stop was not pressed")
                #expect(late == stopped, "a report after Stop changed the card")
            }
        }

        /// A scan lets go of the icons fetched for the last one, so an icon changed on disk shows from the next scan
        /// on, and the bento fetches its Chrome icon once however often it draws.
        @Test func aScanLetsGoOfTheLastScansIcons() async throws {
            try await preservingDefaults {
                var fetched: [String] = []
                let icons = FileIconCache(fetch: { path in
                    fetched.append(path)
                    return NSImage(size: NSSize(width: 16, height: 16))
                })
                let chrome = "/Applications/Google Chrome.app"
                _ = icons.icon(forFile: chrome)
                let scanner = GatedPersistenceScanner(snapshot: SecurityFixtures.snapshot)
                let window = Self.window(scanner, icons: icons)
                defer { window.close() }
                defer { scanner.finishDeepScan(scannedFilesCount: 0) }
                try await window.startProtectionScan(with: scanner)
                let inspected = try #require(scanner.onFileInspected)
                let started = try await window.settledPixels()
                await SecurityFixtures.sendReports(inspected, count: 20)
                _ = try await window.settledPixels(after: started)

                #expect(fetched == [chrome, chrome])
            }
        }
    }
}

extension HostedViewTests {
    /// The Privacy screen, which lists what it counted and clears nothing.
    @Suite("Privacy screen")
    @MainActor
    struct PrivacyScreenFlow {
        /// The Privacy screen lists what it counted with nothing to press: no Remove and no completion, as Clarify
        /// clears none of those traces there (spec 021, R8.b).
        @Test func privacyResultsHaveNoAction() async throws {
            try await preservingDefaults {
                let items = [
                    PrivacyItem(
                        source: .safari, name: "Browsing History", subtitle: "/s", path: URL(fileURLWithPath: "/s"),
                        itemCount: 8)
                ]
                let window = HostedView(
                    PrivacyScreen(engine: FakePrivacyScanner(items: items)), size: SecurityFixtures.size)
                defer { window.close() }
                await window.settle()
                let scan = try #require(window.scanButtons.first?.action)
                scan()
                try await window.wait { window.scanButtons.isEmpty }

                #expect(window.scanButtons.isEmpty, "the results show an action")
            }
        }

        /// A threat the deep scan adds comes ticked while the user has left the ticks alone, and unticked once they
        /// changed them, so Remove never takes a threat they did not tick (UF8).
        @Test func aDeepScanThreatComesUntickedOnceTheUserChangedTheTicks() {
            let first = SecurityFixtures.threats[0]
            let added = SecurityFixtures.threats[2]

            let untouched = SecurityScreen.addingDeepScanThreats(
                [added, first], to: [first], selected: [first.id], userChangedTicks: false)
            let edited = SecurityScreen.addingDeepScanThreats(
                [added], to: [first], selected: [], userChangedTicks: true)

            #expect(untouched.threats.map(\.name) == ["one", "three"])
            #expect(untouched.selected == [first.id, added.id])
            #expect(edited.threats.map(\.name) == ["one", "three"])
            #expect(edited.selected.isEmpty)
        }

        /// Review on the Recent Items card only opens the lists: a list the user unticked stays unticked when Review
        /// opens them again, and Remove clears only the lists still ticked (UF9).
        @Test func reviewingRecentItemsAgainKeepsTheUsersTicks() async throws {
            try await preservingDefaults {
                let scanner = GatedPersistenceScanner(snapshot: SecurityFixtures.snapshot)
                let window = HostedView(
                    SecurityScreen(
                        scanner: scanner, fileSystem: FakeFileSystem(existing: SecurityFixtures.existing),
                        appQuitter: FakeAppQuitter()),
                    size: SecurityFixtures.size)
                defer { window.close() }
                try await window.startProtectionScan(with: scanner)
                let running = try await window.settledPixels()
                scanner.finishDeepScan(scannedFilesCount: 400_000)
                var shown = try await window.settledPixels(after: running)

                window.click(at: SecurityFixtures.recentItemsReview)
                shown = try await window.settledPixels(after: shown)
                // The first list, Recently Opened Documents, the longest.
                window.click(at: NSPoint(x: 309.5, y: 720 - 213.5))
                shown = try await window.settledPixels(after: shown)
                window.click(at: NSPoint(x: 57, y: 720 - 33))
                shown = try await window.settledPixels(after: shown)
                window.click(at: SecurityFixtures.recentItemsReview)
                _ = try await window.settledPixels(after: shown)
                window.click(at: SecurityFixtures.managerAction)
                try await window.wait { !scanner.clearedLists.isEmpty }

                #expect(scanner.clearedLists == [[.servers, .applications]])
            }
        }

        /// While no threat is listed, the malware card and its manager say "No Threats Found" only after a finished
        /// scan: while the scan looks, and once it was stopped, they say so instead (UF2).
        @Test func onlyAFinishedScanSaysNoThreatsWereFound() {
            #expect(SecurityScreen.malwareEmptyState(running: true, stopped: false) == .looking)
            #expect(SecurityScreen.malwareEmptyState(running: false, stopped: true) == .stopped)
            #expect(SecurityScreen.malwareEmptyState(running: false, stopped: false) == .safe)
        }

        /// The completion's hero shows the check only when everything ticked was removed (UF4).
        @Test func theCompletionHeroShowsTheCheckOnlyWhenEverythingWasRemoved() {
            #expect(SecurityScreen.completionHeroSymbol(done: 3, failed: 0) == "checkmark.shield.fill")
            #expect(SecurityScreen.completionHeroSymbol(done: 2, failed: 1) == "shield.lefthalf.filled")
            #expect(SecurityScreen.completionHeroSymbol(done: 0, failed: 2) == "exclamationmark.shield.fill")
        }
    }
}
