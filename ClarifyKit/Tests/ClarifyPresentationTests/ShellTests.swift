import AppKit
import ClarifyDomain
import Foundation
import SwiftUI
import Testing

@testable import ClarifyPresentation

/// What a screen mounted with `shellScreen` saw and was given.
nonisolated private final class ShellProbeRecord: @unchecked Sendable {
    private let lock = NSLock()
    private var active: Bool?
    private var taps = 0

    var isActive: Bool? { lock.withLock { active } }
    var tapCount: Int { lock.withLock { taps } }

    func record(active value: Bool) {
        lock.withLock { active = value }
    }

    func tap() {
        lock.withLock { taps += 1 }
    }
}

/// A screen that records whether the shell marks it active and whether a click reaches it.
private struct ShellProbe: View {
    let record: ShellProbeRecord
    @Environment(\.isScreenActive) private var isScreenActive

    var body: some View {
        Button {
            record.tap()
        } label: {
            Color.red.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .buttonStyle(.plain)
        .onAppear { record.record(active: isScreenActive) }
    }
}

extension HostedViewTests {
    /// The shell's pieces: how it mounts a screen.
    @Suite("Shell")
    @MainActor
    struct ShellTests {
        private static let size = NSSize(width: 200, height: 200)

        /// The selected section's screen is marked active and takes clicks.
        @Test func theSelectedScreenIsActiveAndTakesClicks() async throws {
            let record = ShellProbeRecord()
            let window = HostedView(
                ShellProbe(record: record).shellScreen(.quickTools, selected: .quickTools), size: Self.size)
            defer { window.close() }
            await window.settle()

            window.click(at: NSPoint(x: 100, y: 100))
            try await window.wait { record.tapCount == 1 }

            #expect(record.isActive == true)
            #expect(record.tapCount == 1)
        }

        /// Another section's screen is marked inactive and lets clicks through.
        @Test func anotherScreenIsInactiveAndLetsClicksThrough() async throws {
            let record = ShellProbeRecord()
            let window = HostedView(
                ShellProbe(record: record).shellScreen(.quickTools, selected: .checkup), size: Self.size)
            defer { window.close() }
            await window.settle()

            window.click(at: NSPoint(x: 100, y: 100))
            await window.settle()

            #expect(record.isActive == false)
            #expect(record.tapCount == 0)
        }

        /// Each of the ten screens is mounted with its own section.
        @Test func everyScreenIsMountedWithItsOwnSection() throws {
            let shell = URL(fileURLWithPath: #filePath)
                .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
                .appendingPathComponent("Sources/ClarifyPresentation/Shell/MainShellView.swift")
            let code = try String(contentsOf: shell, encoding: .utf8)
            #expect(NavigationSection.allCases.count == 10)
            for section in NavigationSection.allCases {
                let mount = ".shellScreen(.\(section), selected: selectedSection)"
                #expect(code.components(separatedBy: mount).count == 2, "\(section)")
            }
        }
    }
}

/// When the scan orb hides, as the shell worked it out before `hidesScanOrb(inResults:)`.
@Suite("Scan orb by section")
struct NavigationSectionOrbTests {
    @Test(arguments: NavigationSection.allCases, [true, false])
    func theOrbHidesAsBefore(section: NavigationSection, inResults: Bool) {
        let before = (inResults && section != .checkup) || section == .quickTools || section == .liveMonitor
        #expect(section.hidesScanOrb(inResults: inResults) == before)
    }

    @Test func theOrbStaysOnCheckupsResultsAndLeavesQuickToolsAndLiveMonitor() {
        let answers = [
            NavigationSection.checkup.hidesScanOrb(inResults: true),
            NavigationSection.junkSweep.hidesScanOrb(inResults: true),
            NavigationSection.junkSweep.hidesScanOrb(inResults: false),
            NavigationSection.quickTools.hidesScanOrb(inResults: false),
            NavigationSection.liveMonitor.hidesScanOrb(inResults: false),
        ]
        #expect(answers == [false, true, false, true, true])
    }
}

/// The two switches Settings keeps for the shell, the sounds and the app.
@Suite("Interface preferences")
struct InterfacePreferenceKeyTests {
    @Test func theKeysAreTheOnesSettingsWrites() {
        #expect(InterfacePreferenceKey.enableMenu == "clarify.settings.enableMenu")
        #expect(InterfacePreferenceKey.playSounds == "clarify.settings.playSounds")
        #expect(InterfacePreferenceKey.showSuggestions == "clarify.settings.showSuggestions")
        #expect(InterfacePreferenceKey.watchTrash == "clarify.settings.watchTrash")
    }

    /// A switch is on unless a Bool turned it off, in a suite of its own in the temporary folder.
    @Test func aSwitchIsOnUnlessABoolTurnedItOff() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("clarify-tests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let suite = folder.appendingPathComponent("preferences").path
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        var answers: [Bool] = [InterfacePreferenceKey.isOn("switch", in: defaults)]

        for value: Any in [false, NSNumber(value: 0), "no", true] {
            defaults.set(value, forKey: "switch")
            answers.append(InterfacePreferenceKey.isOn("switch", in: defaults))
        }

        #expect(answers == [true, false, false, true, true])
    }
}

/// Hex colors, split once for the palette's colors and the background's layers.
@Suite("Palette components")
struct PaletteComponentsTests {
    @Test func aHexColorSplitsIntoItsComponents() {
        let rgb = Palette.components(hex: 0x330B7A)
        let color = Palette.nsColor(hex: 0x330B7A)

        let expected: [Double] = [51.0 / 255.0, 11.0 / 255.0, 122.0 / 255.0]
        let split: [Double] = [rgb.red, rgb.green, rgb.blue]
        let drawn: [Double] = [Double(color.redComponent), Double(color.greenComponent), Double(color.blueComponent)]

        #expect(split == expected)
        #expect(drawn == expected)
    }
}

/// A path bar's components, as `PathControlView` worked them out before it did so once a body.
@Suite("Path control")
struct PathControlComponentsTests {
    @Test func theComponentsReadAsBefore() {
        let home = NSHomeDirectory()
        let paths = [home + "/Documents/a.txt", "/x" + home + "/y", "/", "a", home]
        for path in paths {
            let before = path.replacingOccurrences(of: NSHomeDirectory(), with: "~").split(separator: "/")
                .map(String.init)
            #expect(PathControlView.components(of: path) == before, "\(path)")
        }
        #expect(PathControlView.components(of: home + "/Documents/a.txt") == ["~", "Documents", "a.txt"])
        #expect(PathControlView.components(of: "/x" + home + "/y") == ["x~", "y"])
        #expect(PathControlView.components(of: "/").isEmpty)
    }
}
