import ClarifyDomain
import Foundation
import Testing
import UniformTypeIdentifiers

@testable import ClarifyData

/// Switching a default app through a workspace that answers for LaunchServices, so no test changes this Mac's
/// defaults: the browser counts as changed once http is, choosing the current app asks nothing, and the apps are read
/// off the main thread (lane B, UR9, UR18; SPEC-CLARIFY-2026-11-30-004 R8, R10).
@Suite("Default apps", .serialized)
struct DefaultAppsTests {
    private final class Calls: @unchecked Sendable {
        let lock = NSLock()
        var sets: [String] = []
        var readsOnMain: [Bool] = []
    }

    private static let safari = URL(fileURLWithPath: "/Applications/Safari.app")
    private static let firefox = URL(fileURLWithPath: "/Applications/Firefox.app")

    private static func workspace(_ calls: Calls, current: URL, failing: Set<String> = [])
        -> WorkspaceDefaultApps.Workspace
    {
        WorkspaceDefaultApps.Workspace(
            appForURL: { _ in current }, appsForURL: { _ in [safari, firefox] }, appForType: { _ in current },
            appsForType: { _ in [safari, firefox] },
            setForScheme: { _, scheme in
                calls.lock.withLock { calls.sets.append(scheme) }
                if failing.contains(scheme) { throw URLError(.cancelled) }
            },
            setForType: { _, type in
                calls.lock.withLock { calls.sets.append(type.identifier) }
                if failing.contains(type.identifier) { throw URLError(.cancelled) }
            },
            info: { url in
                calls.lock.withLock { calls.readsOnMain.append(Thread.isMainThread) }
                return ["CFBundleIdentifier": "id." + url.lastPathComponent, "CFBundleName": url.lastPathComponent]
            })
    }

    /// The https request that macOS answers on its own after http took counts as changed (R8.a).
    @Test func aBrowserIsChangedOnceHTTPIs() async {
        let calls = Calls()
        let changed = await WorkspaceDefaultApps.setDefaultApplication(
            Self.firefox, for: .webBrowser, workspace: Self.workspace(calls, current: Self.safari, failing: ["https"]))

        #expect(changed)
        #expect(calls.lock.withLock { calls.sets } == ["http", "https"])
    }

    /// When http itself is refused, the change did not take (R8.a).
    @Test func aRefusedHTTPChangeIsReported() async {
        let calls = Calls()
        let changed = await WorkspaceDefaultApps.setDefaultApplication(
            Self.firefox, for: .webBrowser, workspace: Self.workspace(calls, current: Self.safari, failing: ["http"]))

        #expect(!changed)
        #expect(calls.lock.withLock { calls.sets } == ["http"])
    }

    /// Choosing the app that already is the default asks LaunchServices nothing (R8.b).
    @Test func choosingTheCurrentAppAsksNothing() async {
        let calls = Calls()
        let changed = await WorkspaceDefaultApps.setDefaultApplication(
            Self.firefox, for: .pdf, workspace: Self.workspace(calls, current: Self.firefox))

        #expect(changed)
        #expect(calls.lock.withLock { calls.sets }.isEmpty)
    }

    /// The apps' Info.plists are read off the main thread, even when the screen asks from it (R10; UR18).
    @MainActor
    @Test func theAppsAreReadOffTheMainThread() async {
        let calls = Calls()
        _ = await WorkspaceDefaultApps.loadBindings(workspace: Self.workspace(calls, current: Self.safari))

        let reads = calls.lock.withLock { calls.readsOnMain }
        #expect(!reads.isEmpty)
        #expect(reads.allSatisfy { !$0 })
    }
}
