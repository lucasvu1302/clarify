import AppKit
import ClarifyDomain
import ClarifyTestSupport
import Foundation
import SwiftUI
import Testing

@testable import ClarifyPresentation

/// The folders a node lives in, under `/tmp/clarify-tests-storage-map`, named as the tests read them.
private enum StorageMapTree {
    static let root = URL(fileURLWithPath: "/tmp/clarify-tests-storage-map")
    static let projects = root.appendingPathComponent("Projects")

    static func file(_ name: String, in folder: URL = root, bytes: Int64) -> StorageMapNode {
        StorageMapNode(
            url: folder.appendingPathComponent(name), isDirectory: false, sizeBytes: bytes, subtitleKind: "File")
    }
}

/// How a removal and a load change the sizes and item counts of the folders above them (spec 017).
@Suite("Storage Map tree changes")
struct StorageMapTreeChangeTests {
    /// A removal takes the moved nodes' bytes and items off the folder and every folder above it (R1).
    @Test func aRemovalTakesItsBytesAndItemsOffEveryFolderAbove() {
        let archive = StorageMapTree.file("a.zip", in: StorageMapTree.projects, bytes: 3_000_000)
        let projects = StorageMapNode(
            url: StorageMapTree.projects, isDirectory: true, sizeBytes: 5_000_000, itemCount: 2,
            children: [archive, StorageMapTree.file("b.zip", in: StorageMapTree.projects, bytes: 2_000_000)])
        let root = StorageMapNode(
            url: StorageMapTree.root, isDirectory: true, sizeBytes: 8_000_000, itemCount: 3,
            children: [projects, StorageMapTree.file("c.dmg", bytes: 3_000_000)])

        _ = StorageMapScreen.applyRemoval(
            of: [archive], outcomes: [RemovalOutcome(url: archive.url, status: .moved(bytes: 3_000_000))],
            to: projects, under: [root])

        #expect(projects.children.map(\.name) == ["b.zip"])
        #expect(root.sizeBytes == 5_000_000)
        #expect(projects.sizeBytes == 2_000_000)
        #expect(root.itemCount == 2)
        #expect(projects.itemCount == 1)
    }

    /// A removal that moved nothing changes no folder (R1.b).
    @Test func aRefusedRemovalChangesNoFolder() {
        let archive = StorageMapTree.file("a.zip", in: StorageMapTree.projects, bytes: 3_000_000)
        let projects = StorageMapNode(
            url: StorageMapTree.projects, isDirectory: true, sizeBytes: 3_000_000, itemCount: 1, children: [archive])
        let root = StorageMapNode(
            url: StorageMapTree.root, isDirectory: true, sizeBytes: 3_000_000, itemCount: 1, children: [projects])

        _ = StorageMapScreen.applyRemoval(
            of: [archive], outcomes: [RemovalOutcome(url: archive.url, status: .refused(.protectedLocation))],
            to: projects, under: [root])

        #expect(projects.children.count == 1)
        #expect(root.sizeBytes == 3_000_000)
        #expect(projects.sizeBytes == 3_000_000)
        #expect(root.itemCount == 1)
        #expect(projects.itemCount == 1)
    }

    /// Loaded children heavier than their folder measured grow the folder and every folder above it by the difference
    /// (R2).
    @Test func heavierLoadedChildrenGrowEveryFolderAbove() {
        let projects = StorageMapNode(url: StorageMapTree.projects, isDirectory: true, sizeBytes: 1_000_000)
        let root = StorageMapNode(
            url: StorageMapTree.root, isDirectory: true, sizeBytes: 4_000_000, itemCount: 2,
            children: [StorageMapTree.file("c.dmg", bytes: 3_000_000), projects])

        StorageMapScreen.applyLoaded(
            [
                StorageMapTree.file("x.mov", in: StorageMapTree.projects, bytes: 2_500_000),
                StorageMapTree.file("y.mov", in: StorageMapTree.projects, bytes: 1_500_000),
            ], to: projects, under: [root])

        #expect(projects.children.count == 2)
        #expect(root.sizeBytes == 7_000_000)
        #expect(projects.sizeBytes == 4_000_000)
        #expect(root.itemCount == 3)
        #expect(projects.itemCount == 2)
    }
}

extension HostedViewTests {
    /// The folders above a removal or a load, seen again after Back, through the screen (spec 017).
    @Suite("Storage Map tree changes on screen")
    @MainActor
    struct StorageMapTreeChangesOnScreen {
        private static let size = NSSize(width: 947, height: 720)
        /// The breadcrumb bar's Back, in the 947 x 720 window's points from the bottom left.
        private static let back = NSPoint(x: 37, y: 720 - 55)

        /// The window's pixels once a screen showing `stack`, with `forward` to go Forward to, has settled.
        private static func pixels(root: StorageMapNode, forward: [StorageMapNode]) async throws -> Data {
            let window = HostedView(
                StorageMapScreen(
                    engine: FakeStorageMapScanner(), initialStage: .map, rootNode: root, layoutSeed: 7,
                    initialStack: [root], initialForward: forward),
                size: size)
            defer { window.close() }
            await window.settle()
            return try await window.settledPixels()
        }

        /// A file removed inside Projects comes off the root too: Back shows the root as a tree without it (R1.a).
        @Test func aRemovalInAFolderShowsOnTheRoot() async throws {
            try await preservingDefaults {
                @MainActor func tree(withArchive: Bool) -> (root: StorageMapNode, projects: StorageMapNode) {
                    let kept = StorageMapTree.file("b.zip", in: StorageMapTree.projects, bytes: 2_000_000)
                    let projects = StorageMapNode(
                        url: StorageMapTree.projects, isDirectory: true, sizeBytes: withArchive ? 5_000_000 : 2_000_000,
                        itemCount: withArchive ? 2 : 1,
                        children: (withArchive
                            ? [StorageMapTree.file("a.zip", in: StorageMapTree.projects, bytes: 3_000_000)] : [])
                            + [kept])
                    let root = StorageMapNode(
                        url: StorageMapTree.root, isDirectory: true, sizeBytes: withArchive ? 8_000_000 : 5_000_000,
                        itemCount: withArchive ? 3 : 2,
                        children: [projects, StorageMapTree.file("c.dmg", bytes: 3_000_000)])
                    return (root, projects)
                }
                let log = PortCallLog()
                let (root, projects) = tree(withArchive: true)
                let window = HostedView(
                    StorageMapScreen(
                        engine: FakeStorageMapScanner(log: log), initialStage: .map, rootNode: root, layoutSeed: 7,
                        initialStack: [root, projects]),
                    size: Self.size)
                defer { window.close() }
                await window.settle()

                // a.zip's box, Review and Remove, Done, then Back.
                window.click(at: NSPoint(x: 43.5, y: 720 - 191.5))
                await window.settle()
                window.click(at: NSPoint(x: 848.5, y: 720 - 686))
                try await window.wait { log.calls.contains("removeItems(at:)") }
                let completion = try await window.settledPixels()
                window.click(at: NSPoint(x: 473.5, y: 720 - 669))
                let map = try await window.settledPixels(after: completion)
                window.click(at: Self.back)
                let shown = try await window.settledPixels(after: map)

                let expected = tree(withArchive: false)
                #expect(shown == (try await Self.pixels(root: expected.root, forward: [expected.projects])))
            }
        }

        /// Projects' children, loaded heavier than it measured, grow the root: Back shows the root as a tree that
        /// weighs that much (R2.a).
        @Test func aHeavierLoadShowsOnTheRoot() async throws {
            try await preservingDefaults {
                @MainActor func loaded() -> [StorageMapNode] {
                    [
                        StorageMapTree.file("x.mov", in: StorageMapTree.projects, bytes: 2_500_000),
                        StorageMapTree.file("y.mov", in: StorageMapTree.projects, bytes: 1_500_000),
                    ]
                }
                let projects = StorageMapNode(url: StorageMapTree.projects, isDirectory: true, sizeBytes: 1_000_000)
                let root = StorageMapNode(
                    url: StorageMapTree.root, isDirectory: true, sizeBytes: 4_000_000, itemCount: 2,
                    children: [StorageMapTree.file("c.dmg", bytes: 3_000_000), projects])
                let window = HostedView(
                    StorageMapScreen(
                        engine: FakeStorageMapScanner(loaded: [StorageMapTree.projects.path: loaded()]),
                        initialStage: .map, rootNode: root, layoutSeed: 7),
                    size: Self.size)
                defer { window.close() }
                await window.settle()
                let atRoot = try await window.settledPixels()

                // Projects' row, then Back.
                window.click(at: NSPoint(x: 150, y: 720 - 227.5))
                let inProjects = try await window.settledPixels(after: atRoot)
                window.click(at: Self.back)
                let shown = try await window.settledPixels(after: inProjects)

                let grown = StorageMapNode(
                    url: StorageMapTree.projects, isDirectory: true, sizeBytes: 4_000_000, itemCount: 2,
                    children: loaded())
                let expected = StorageMapNode(
                    url: StorageMapTree.root, isDirectory: true, sizeBytes: 7_000_000, itemCount: 3,
                    children: [StorageMapTree.file("c.dmg", bytes: 3_000_000), grown])
                #expect(shown == (try await Self.pixels(root: expected, forward: [grown])))
            }
        }
    }
}
