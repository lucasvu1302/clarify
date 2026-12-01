import AppKit
import ClarifyDomain
import Foundation
import SwiftUI
import Testing

@testable import ClarifyPresentation

extension HostedViewTests {
    /// The prompt a step shows while apps whose files it cleans are open, on its own: each button calls the step's
    /// action, none does while a request to quit runs, and the line under its title is the step's (spec 30-015, R1;
    /// ADR-CLARIFY-2026-11-30-003).
    @Suite("Quit apps prompt")
    @MainActor
    struct QuitAppsPromptFlows {
        private static let chrome = RunningApp(
            bundleID: "com.google.Chrome", name: "Google Chrome", path: "/Applications/Google Chrome.app")

        /// What the prompt's buttons asked for, in order.
        private final class Calls {
            var names: [String] = []
        }

        private static func prompt(_ calls: Calls, isQuitting: Bool = false) -> QuitAppsPrompt {
            QuitAppsPrompt(
                apps: [chrome], icon: { _ in NSImage() }, accent: .pink, isQuitting: isQuitting,
                onQuit: { calls.names.append("quit \($0.bundleID)") }, onQuitAll: { calls.names.append("quit all") },
                onIgnore: { calls.names.append("ignore") })
        }

        /// Clicks, from the prompt's bottom left, its last app's Quit (89 points up, 42 in from the right), then Quit All
        /// and Ignore (31 points up, 42 in from each side).
        private static func clickEveryButton(_ window: HostedView) async {
            await window.settle()
            let width = window.host.frame.width
            window.click(at: NSPoint(x: width - 42, y: 89))
            window.click(at: NSPoint(x: width - 42, y: 31))
            window.click(at: NSPoint(x: 42, y: 31))
            await window.settle()
        }

        /// The app's Quit, Quit All and Ignore each call their action once.
        @Test func eachButtonCallsItsAction() async throws {
            let calls = Calls()
            let window = HostedView(Self.prompt(calls))
            defer { window.close() }

            await Self.clickEveryButton(window)

            #expect(calls.names == ["quit com.google.Chrome", "quit all", "ignore"])
        }

        /// How far in from the prompt's right edge Cancel's middle is, 31 points up.
        static let cancelInset: CGFloat = 150

        /// A step that offers Cancel gets it beside Quit All: its click calls Cancel alone, and Quit All and the step's
        /// Continue stay where they were (lane B, UA2, UA3).
        @Test func cancelCallsOnlyItsAction() async throws {
            let calls = Calls()
            let window = HostedView(
                QuitAppsPrompt(
                    apps: [Self.chrome], ignoreTitle: Text(verbatim: "Continue"), icon: { _ in NSImage() },
                    accent: .pink, isQuitting: false, onQuit: { calls.names.append("quit \($0.bundleID)") },
                    onQuitAll: { calls.names.append("quit all") }, onIgnore: { calls.names.append("ignore") },
                    onCancel: { calls.names.append("cancel") }))
            defer { window.close() }
            await window.settle()
            let width = window.host.frame.width

            window.click(at: NSPoint(x: width - Self.cancelInset, y: 31))
            window.click(at: NSPoint(x: width - 42, y: 31))
            window.click(at: NSPoint(x: 42, y: 31))
            await window.settle()

            #expect(calls.names == ["cancel", "quit all", "ignore"])
        }

        /// The scrim a step shows behind its prompt takes every click, so nothing behind it, a tick or a button,
        /// changes while the prompt waits (SPEC-CLARIFY-2026-11-30-001, R5; T11 review applications#2).
        @Test func theScrimTakesEveryClickBehindThePrompt() async throws {
            let calls = Calls()
            let window = HostedView(
                ZStack {
                    Button {
                        calls.names.append("behind")
                    } label: {
                        Color.white.frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                    .buttonStyle(.plain)
                    QuitAppsPromptScrim()
                },
                size: NSSize(width: 400, height: 300))
            defer { window.close() }
            await window.settle()

            for point in [NSPoint(x: 20, y: 20), NSPoint(x: 200, y: 150), NSPoint(x: 380, y: 280)] {
                window.click(at: point)
            }
            await window.settle()

            #expect(calls.names.isEmpty)
        }

        /// Applications and Performance put their quit prompt over that scrim: the scrim comes right before the prompt in
        /// the stack, so it lies under the prompt and over the screen (T11 review F8).
        @Test func applicationsAndPerformanceShowTheScrim() throws {
            let features = URL(fileURLWithPath: #filePath)
                .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
                .appendingPathComponent("Sources/ClarifyPresentation/Features")
            for screen in ["Apps/AppsScreen.swift", "Upkeep/UpkeepScreen.swift"] {
                let text = try String(contentsOf: features.appendingPathComponent(screen), encoding: .utf8)
                let scrim = try #require(text.range(of: "QuitAppsPromptScrim()"), "\(screen)")
                #expect(text[scrim.upperBound...].drop(while: \.isWhitespace).hasPrefix("QuitAppsPrompt("), "\(screen)")
            }
        }

        /// A step that offers no Cancel, as Security's, shows none: the place Cancel would take does nothing.
        @Test func aPromptWithoutCancelHasNone() async throws {
            let calls = Calls()
            let window = HostedView(Self.prompt(calls))
            defer { window.close() }
            await window.settle()

            window.click(at: NSPoint(x: window.host.frame.width - Self.cancelInset, y: 31))
            await window.settle()

            #expect(calls.names.isEmpty)
        }

        /// While a request to quit runs, no button does anything.
        @Test func noButtonActsWhileAQuitRuns() async throws {
            let calls = Calls()
            let window = HostedView(Self.prompt(calls, isQuitting: true))
            defer { window.close() }

            await Self.clickEveryButton(window)

            #expect(calls.names.isEmpty)
        }

        /// The label a step gives Ignore is the one drawn: a long label makes the button reach a place that "Ignore"
        /// leaves empty, and a click there ignores (spec 30-015, R1.d).
        @Test func ignoreShowsTheStepsOwnLabel() async throws {
            let calls = Calls()
            let wide = HostedView(
                QuitAppsPrompt(
                    apps: [Self.chrome], ignoreTitle: Text(verbatim: String(repeating: "Skip ", count: 8)),
                    icon: { _ in NSImage() }, accent: .pink, isQuitting: false, onQuit: { _ in }, onQuitAll: {},
                    onIgnore: { calls.names.append("wide ignore") }))
            defer { wide.close() }
            let narrow = HostedView(
                QuitAppsPrompt(
                    apps: [Self.chrome], icon: { _ in NSImage() }, accent: .pink, isQuitting: false, onQuit: { _ in },
                    onQuitAll: {}, onIgnore: { calls.names.append("narrow ignore") }))
            defer { narrow.close() }
            await wide.settle()
            await narrow.settle()

            wide.click(at: NSPoint(x: 200, y: 31))
            narrow.click(at: NSPoint(x: 200, y: 31))
            await wide.settle()
            await narrow.settle()

            #expect(calls.names == ["wide ignore"])
        }

        /// A step that says why it asks in its own words gets that line under the title, and one that passes no line
        /// gets none: the prompt is shorter by it (spec 30-015, R1.d).
        @Test func theLineUnderTheTitleIsTheStepsOwn() {
            func height(_ message: Text?) -> CGFloat {
                NSHostingView(
                    rootView: QuitAppsPrompt(
                        apps: [Self.chrome], message: message, ignoreTitle: Text(verbatim: "Skip"),
                        icon: { _ in NSImage() }, accent: .pink, isQuitting: false, onQuit: { _ in }, onQuitAll: {},
                        onIgnore: {})
                ).fittingSize.height
            }
            let protection = NSHostingView(
                rootView: QuitAppsPrompt(
                    apps: [Self.chrome], icon: { _ in NSImage() }, accent: .pink, isQuitting: false,
                    onQuit: { _ in }, onQuitAll: {}, onIgnore: {})
            ).fittingSize.height
            let long = String(repeating: "Clarify compacts Mail's index only while Mail is closed. ", count: 4)

            #expect(height(nil) < protection)
            #expect(height(Text(verbatim: long)) > protection)
        }
    }
}
