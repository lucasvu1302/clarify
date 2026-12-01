import AppKit
import SwiftUI
import Testing

@testable import ClarifyPresentation

extension HostedViewTests {
    /// The managers' Sort menu shows "Sort by:", then the sort in the accent color and a chevron in the accent color,
    /// as the design does, whether "Sort by:" sits in the menu's label or before the menu (SPEC-CLARIFY-2026-10-30-012,
    /// R10).
    @Suite("Manager top bar")
    @MainActor
    struct ManagerTopBarFlows {
        private static let accent = Color(red: 0.85, green: 0.11, blue: 0.61)
        private static let size = NSSize(width: 947, height: 60)

        /// The runs of columns, in points from the bar's left, that draw the accent (red and blue high, green low) in
        /// its rightmost `width` points, where the bar's 20-point right padding puts the sort's value and chevron.
        /// Columns less than 3 points apart join one run, so a word's letters make one run and the chevron, 4 points
        /// after the word, another.
        private static func accentRuns(_ window: HostedView, rightmost width: CGFloat) throws -> [ClosedRange<Int>] {
            window.host.layoutSubtreeIfNeeded()
            let rep = try #require(window.host.bitmapImageRepForCachingDisplay(in: window.host.bounds))
            window.host.cacheDisplay(in: window.host.bounds, to: rep)
            let scale = CGFloat(rep.pixelsWide) / window.host.bounds.width
            var columns = Set<Int>()
            for x in Int((window.host.bounds.width - width) * scale)..<rep.pixelsWide {
                for y in 0..<rep.pixelsHigh {
                    guard let color = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { continue }
                    if color.redComponent > 0.6 && color.greenComponent < 0.4 && color.blueComponent > 0.4 {
                        columns.insert(Int(CGFloat(x) / scale))
                    }
                }
            }
            var runs: [ClosedRange<Int>] = []
            for column in columns.sorted() {
                if let last = runs.last, column - last.upperBound < 3 {
                    runs[runs.count - 1] = last.lowerBound...column
                } else {
                    runs.append(column...column)
                }
            }
            return runs
        }

        private static func bar(_ sortTitle: ManagerTopBar<Button<Text>>.SortTitle) -> HostedView {
            HostedView(
                ManagerTopBar(
                    title: "Junk Sweep Manager", accent: accent, sortTitle: sortTitle, showingSearch: .constant(false),
                    searchText: nil, sortOrder: "Size", onBack: {},
                    sortItems: { Button("Size") {} }
                )
                .background(Color.white),
                size: size)
        }

        /// The sort's value and then its chevron are drawn in the accent color right of "Sort by:", in both forms of
        /// the bar: two runs of the accent, the word and the chevron after it. The borderless menu style drew no
        /// value in the first form and no chevron in the second.
        @Test func theSortShowsItsValueAndChevronInTheAccent() async throws {
            for sortTitle in [ManagerTopBar<Button<Text>>.SortTitle.inMenu, .beforeMenu(valueSpacing: 4)] {
                let window = Self.bar(sortTitle)
                defer { window.close() }
                await window.settle()
                _ = try await window.settledPixels()
                let runs = try Self.accentRuns(window, rightmost: 70)

                #expect(runs.count == 2, "\(sortTitle): \(runs)")
                #expect(runs.allSatisfy { $0.count >= 5 }, "\(sortTitle): \(runs)")
            }
        }
    }
}

/// A menu in the borderless button style shows only its label's first part: Junk Sweep's and Upkeep's "Select:"
/// stood alone, and the other managers' menus lost their chevrons. Every menu whose label has a text and a chevron
/// draws itself with `plainMenuStyle()` (SPEC-CLARIFY-2026-10-30-012, R10).
@Suite("Menu styles")
struct MenuStyleTests {
    private static var sourcesFolder: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/ClarifyPresentation")
    }

    /// Each of Presentation's Swift files with its lines of code, comments left out.
    private static func codeFiles() throws -> [(name: String, code: [String])] {
        var result: [(name: String, code: [String])] = []
        let files = FileManager.default.enumerator(at: sourcesFolder, includingPropertiesForKeys: nil)
        while let url = files?.nextObject() as? URL {
            guard url.pathExtension == "swift" else { continue }
            let code = try String(contentsOf: url, encoding: .utf8).components(separatedBy: "\n")
                .map { $0.components(separatedBy: "//").first ?? "" }
            result.append((url.lastPathComponent, code))
        }
        return result
    }

    /// The names of Presentation's files that give a menu the borderless button style.
    private static func borderlessMenuFiles() throws -> [String] {
        try codeFiles().filter { file in file.code.contains { $0.contains(".menuStyle(.borderlessButton)") } }
            .map(\.name).sorted()
    }

    /// For each of Presentation's files that opens more menus than it draws with `plainMenuStyle()`, how many more.
    private static func menusOutsideThePlainStyle() throws -> [String: Int] {
        var result: [String: Int] = [:]
        for file in try codeFiles() {
            let menus = file.code.filter { line in
                let code = line.trimmingCharacters(in: .whitespaces)
                return code.hasPrefix("Menu {") || code.hasPrefix("Menu(")
            }.count
            let plain = file.code.filter { $0.contains(".plainMenuStyle()") }.count
            if menus > plain {
                result[file.name] = menus - plain
            }
        }
        return result
    }

    /// Only Settings' Ignore List keeps the borderless style: its menu's label is one symbol, which AppKit draws whole.
    /// Every other menu, the managers' Sort and Select menus, draws its label with `plainMenuStyle()`.
    @Test func onlyAMenuLabelledByOneSymbolKeepsTheBorderlessStyle() throws {
        #expect(try Self.borderlessMenuFiles() == ["SettingsScreen+IgnoreList.swift"])
        #expect(try Self.menusOutsideThePlainStyle() == ["SettingsScreen+IgnoreList.swift": 1])
    }
}

/// The managers' magnifier: closing the field clears its text, so a closed field never keeps filtering the rows, the
/// counts or what an action takes (T11 review).
@Suite("Manager search")
@MainActor
struct ManagerSearchTests {
    @Test func closingTheSearchClearsItsText() throws {
        let closed = ManagerSearch.toggled(showing: true, text: "zzz")
        let opened = ManagerSearch.toggled(showing: false, text: "")
        let chrome = try String(
            contentsOf: URL(fileURLWithPath: #filePath)
                .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
                .appendingPathComponent("Sources/ClarifyPresentation/Components/ManagerChrome.swift"),
            encoding: .utf8)

        #expect(!closed.showing)
        #expect(closed.text.isEmpty)
        #expect(opened.showing)
        #expect(
            chrome.contains("ManagerSearch.toggled(showing: showingSearch, text: searchText?.wrappedValue ?? \"\")"))
        #expect(chrome.contains("searchText?.wrappedValue = next.text"))
    }
}
