import ClarifyDomain
import Foundation
import Testing

@Suite("NestedSelection")
struct NestedSelectionTests {
    @Test func partialSubfolderSelectionKeepsUncheckedChildrenAndShowsMixedState() {
        let support = URL(fileURLWithPath: "/tmp/ProStudio/Support")
        let caches = URL(fileURLWithPath: "/tmp/ProStudio/Caches")
        let childA = support.appendingPathComponent("Alpha")
        let childB = support.appendingPathComponent("Beta")
        let childC = support.appendingPathComponent("Gamma")

        var selection = NestedSelection(checked: [support, caches])
        #expect(selection.state(support) == .on)
        selection.record([childA, childB, childC], in: support)
        selection.set(childB, false)

        #expect(selection.state(support) == .mixed)
        #expect(selection.isOn(childA))
        #expect(!selection.isOn(childB))
        #expect(selection.isOn(childC))
        #expect(selection.targets([support, caches]) == [childA, childC, caches])
    }

    @Test func bundleNeverOpensInExpertModeWhileMeasuredFolderDoes() {
        let bundle = ServiceFile(
            url: URL(fileURLWithPath: "/Applications/ProStudio.app"), kind: .bundle, size: 40_960,
            counts: ItemCounts(files: 10, folders: 3))
        let support = ServiceFile(
            url: URL(fileURLWithPath: "/Users/u/Library/Application Support/ProStudio"), kind: .applicationSupport,
            size: 12_288, counts: ItemCounts(files: 2, folders: 1))
        let symlink = ServiceFile(
            url: URL(fileURLWithPath: "/usr/local/bin/prostudio"), kind: .commandLineTool, size: 0,
            counts: ItemCounts(files: 1, folders: 0), isSymbolicLink: true)

        #expect(!bundle.opensInExpertMode)
        #expect(support.opensInExpertMode)
        #expect(!symlink.opensInExpertMode)
    }
}
