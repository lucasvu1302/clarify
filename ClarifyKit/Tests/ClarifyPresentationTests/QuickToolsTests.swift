import AppKit
import ClarifyDomain
import Foundation
import SwiftUI
import Testing

@testable import ClarifyPresentation

/// Quick Tools' tools, where each one's button goes, and how the screen splits them into favorites and the rest. TouchLock
/// and Browser Care are gone, as their buttons only closed their sheet, and so is Time Machine Snapshot, whose screen has
/// no such task (ADR-CLARIFY-2026-10-29-004), and Universal Binaries, which Cleanup no longer lists
/// (ADR-CLARIFY-2026-10-30-003).
@Suite("Quick Tools rules")
@MainActor
struct QuickToolsRulesTests {
    static let ids = [
        "ai_files", "app_leftovers", "app_updater", "app_permissions", "background_items", "downloads",
        "duplicates", "large_unopened_files", "login_items", "maintenance_tasks", "malware_finder",
        "privacy_items", "lookalike_photos", "junk_files", "trash_folders", "uninstaller", "xcode_data",
    ]

    @Test func theToolsAreTheOnesClarifyBacks() {
        #expect(QuickToolsScreen.tools.map(\.id) == Self.ids)
    }

    /// Each tool's button only opens a screen, and says which.
    @Test func eachToolsButtonSaysWhichScreenItOpens() {
        let titles: [NavigationSection: String] = [
            .junkSweep: "Open Junk Sweep", .apps: "Open Apps", .security: "Open Security",
            .upkeep: "Open Upkeep", .fileReview: "Open File Review",
        ]
        for tool in QuickToolsScreen.tools {
            guard case .open(let section) = QuickToolsScreen.action(for: tool) else {
                Issue.record("\(tool.id) does not open a screen")
                continue
            }
            #expect(tool.actionTitle == titles[section], "\(tool.id)")
        }
    }

    @Test func eachToolsButtonGoesWhereItWent() {
        let routes: [String: QuickToolsScreen.ToolAction] = [
            "ai_files": .open(.junkSweep),
            "app_leftovers": .open(.apps), "app_updater": .open(.apps),
            "app_permissions": .open(.security), "background_items": .open(.upkeep),
            "downloads": .open(.fileReview), "duplicates": .open(.fileReview),
            "large_unopened_files": .open(.fileReview),
            "login_items": .open(.upkeep),
            "maintenance_tasks": .open(.upkeep), "malware_finder": .open(.security),
            "privacy_items": .open(.security), "lookalike_photos": .open(.fileReview), "junk_files": .open(.junkSweep),
            "trash_folders": .open(.junkSweep),
            "uninstaller": .open(.apps), "xcode_data": .open(.junkSweep),
        ]
        for tool in QuickToolsScreen.tools {
            #expect(QuickToolsScreen.action(for: tool) == routes[tool.id], "\(tool.id)")
        }
        #expect(QuickToolsScreen.tools.count == routes.count)
    }

    /// The tiles whose texts promised what their screen does not do say what it does, and Mail Attachments, which no
    /// scan fills, is gone (ADR-CLARIFY-2026-10-29-004).
    @Test func eachToolSaysWhatItsScreenDoes() {
        let descriptions = Dictionary(uniqueKeysWithValues: QuickToolsScreen.tools.map { ($0.id, $0.description) })
        let expected = [
            "trash_folders": "See how much space the Trash takes, and open it in Finder to empty it.",
            "privacy_items": "Count Safari's and Chrome's traces, and clear the Recent Items lists.",
            "app_permissions":
                "See which apps can ask for the camera or the microphone, and choose in Privacy & Security.",
            "login_items": "See which apps open when you log in, and change them in System Settings.",
            "xcode_data": "Clean up DerivedData, archives, simulator caches and other caches Xcode leaves behind.",
        ]
        for (id, text) in expected {
            #expect(descriptions[id] == text, "\(id)")
        }
    }

    @Test func favoritesComeFirstInTheToolsOrder() {
        let split = QuickToolsScreen.sections(favorites: ["trash_folders", "ai_files"], searchText: "")
        #expect(split.favorites.map(\.id) == ["ai_files", "trash_folders"])
        #expect(split.others.map(\.id) == Self.ids.filter { $0 != "ai_files" && $0 != "trash_folders" })
    }

    @Test func withoutFavoritesEveryToolIsInTheRest() {
        let split = QuickToolsScreen.sections(favorites: [], searchText: "")
        #expect(split.favorites.isEmpty)
        #expect(split.others.map(\.id) == Self.ids)
    }

    /// The search keeps the tools whose title or description, as shown, has it, whatever the case.
    @Test func theSearchKeepsTheToolsThatMentionIt() {
        let favorite = QuickToolsScreen.sections(favorites: ["xcode_data"], searchText: "xcode")
        #expect(favorite.favorites.map(\.id) == ["xcode_data"])
        #expect(favorite.others.isEmpty)
        #expect(
            QuickToolsScreen.sections(favorites: [], searchText: "JUNK").others.map(\.id) == ["junk_files"])
        #expect(QuickToolsScreen.sections(favorites: [], searchText: "DerivedData").others.map(\.id) == ["xcode_data"])
        #expect(QuickToolsScreen.sections(favorites: ["xcode_data"], searchText: "nothing like it").favorites.isEmpty)
    }

    /// The search matches the text the screen shows, which is translated: in Vietnamese, "rác" finds Junk Files and
    /// its English name no longer does.
    @Test func theSearchMatchesTheTranslatedText() {
        let vietnamese = [
            "Junk Files": "Tệp rác",
            "Find caches, logs and other junk that macOS and your apps leave behind.":
                "Xoá tệp thừa chiếm chỗ trên ổ đĩa.",
        ]
        let translate = { (text: String) in vietnamese[text] ?? text }
        #expect(
            QuickToolsScreen.sections(favorites: [], searchText: "rác", translate: translate).others.map(\.id)
                == ["junk_files"])
        #expect(
            !QuickToolsScreen.sections(favorites: [], searchText: "junk files", translate: translate).others.map(\.id)
                .contains("junk_files"))
    }
}

extension HostedViewTests {
    /// Quick Tools' buttons, clicked as the owner would.
    @Suite("Quick Tools buttons")
    @MainActor
    struct QuickToolsButtons {
        /// The Open buttons of App Updater and Downloads, the third tool of the first two rows, in the 947 × 720
        /// window from its bottom left.
        static let appUpdaterOpen = NSPoint(x: 872, y: 720 - 228)
        static let downloadsOpen = NSPoint(x: 872, y: 720 - 448)

        /// A tool's button opens the module the tool belongs to.
        @Test func aToolsButtonOpensItsModule() async throws {
            try await preservingDefaults {
                var selected: [NavigationSection] = []
                let window = HostedView(QuickToolsScreen { selected.append($0) }, size: NSSize(width: 947, height: 720))
                defer { window.close() }
                await window.settle()

                window.click(at: Self.appUpdaterOpen)
                window.click(at: Self.downloadsOpen)
                try await window.wait { selected.count == 2 }
                #expect(selected == [.apps, .fileReview])
            }
        }
    }
}
