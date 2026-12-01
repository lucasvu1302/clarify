import ClarifyDomain
import Foundation
import Testing

/// How a leftover group names itself and splits its files into subcategories (spec 019).
@Suite("LeftoverGroup")
struct LeftoverGroupTests {
    private static let root = "/tmp/clarify-tests-apps"

    /// No app has a case of its own: AutoClicker's group is named and split as any other's (R3.a).
    @Test func noAppHasACaseOfItsOwn() {
        let group = LeftoverGroup(
            expectedBundleID: "com.autoclicker",
            serviceFiles: [URL(fileURLWithPath: Self.root + "/Containers/com.autoclicker")], totalSizeBytes: 40_000)
        let sizes: [Int64] = [40_000]

        #expect(group.displayName == "autoclicker")
        #expect(group.subcategories.map(\.title) == ["Container"])
        #expect(group.subcategories.map(\.sizeBytes) == sizes)
    }

    /// Measured subcategories add up their own files' sizes, with no floor (R2).
    @Test func measuredSubcategoriesAddUpTheirOwnFiles() {
        let files = [
            URL(fileURLWithPath: Self.root + "/Containers/x/Data"),
            URL(fileURLWithPath: Self.root + "/Preferences/x.plist"),
            URL(fileURLWithPath: Self.root + "/Caches/x/cache.db"),
        ]
        let sizes: [Int64] = [8_192, 12_288, 0]

        let subcategories = LeftoverGroup.subcategories(of: files, sizes: [12_288, 0, 8_192])

        #expect(subcategories.map(\.title) == ["Caches", "Container", "Preferences"])
        #expect(subcategories.map(\.sizeBytes) == sizes)
    }
}
