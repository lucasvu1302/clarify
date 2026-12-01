import ClarifyDomain
import Foundation
import Testing

@Suite("AppcastAndVersionOrder")
struct AppcastAndVersionOrderTests {
    @Test func rejectsDTDExternalEntityPaddedAndUTF16Declarations() throws {
        let feedURL = URL(string: "https://updates.invalid/feed.xml")!
        let secret = FileManager.default.temporaryDirectory.appendingPathComponent(
            "clarify-xxe-\(UUID().uuidString).txt")
        try Data("top-secret-content".utf8).write(to: secret)
        defer { try? FileManager.default.removeItem(at: secret) }
        let xxe = """
            <?xml version="1.0"?>
            <!DOCTYPE rss [<!ENTITY xxe SYSTEM "\(secret.absoluteString)">]>
            <rss><channel><item><sparkle:version>200</sparkle:version><sparkle:shortVersionString>&xxe;</sparkle:shortVersionString></item></channel></rss>
            """
        #expect(throws: Appcast.Problem.notAnAppcast) {
            try Appcast.items(in: Data(xxe.utf8), feedURL: feedURL)
        }

        // >10 KiB of leading XML comments before <!DOCTYPE must still be rejected.
        let padding = "<!-- " + String(repeating: "x", count: 10_240) + " -->"
        let paddedDoctype = "<?xml version=\"1.0\"?>\(padding)<!DOCTYPE rss><rss><channel></channel></rss>"
        #expect(throws: Appcast.Problem.notAnAppcast) {
            try Appcast.items(in: Data(paddedDoctype.utf8), feedURL: feedURL)
        }

        // UTF-16 encoded <!DOCTYPE must also be rejected.
        let utf16Data = try #require(paddedDoctype.data(using: .utf16))
        #expect(throws: Appcast.Problem.notAnAppcast) {
            try Appcast.items(in: utf16Data, feedURL: feedURL)
        }
    }

    /// The offer is the newest item that fits this Mac's system and processor, and an older pre-release is never offered.
    /// Clarify reads no skip from the feed's app: its own skips are `InstalledAppInfo.isUpdateSkipped` (lane B, UR5,
    /// UR17, UR23).
    @Test func filtersOutFutureMacOSHardwareMismatchesAndOlderPreReleases() throws {
        let xml = """
            <rss xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle"><channel>
            <item><sparkle:minimumSystemVersion>99.0</sparkle:minimumSystemVersion><enclosure sparkle:version="400" sparkle:shortVersionString="4.0" length="4000"/></item>
            <item><sparkle:hardwareRequirements>arm64</sparkle:hardwareRequirements><enclosure sparkle:version="300" sparkle:shortVersionString="3.0" length="3000"/></item>
            <item><enclosure sparkle:version="200b1" sparkle:shortVersionString="2.0b1" length="2500"/></item>
            <item><enclosure sparkle:version="250" sparkle:shortVersionString="2.5" length="2000"/></item>
            </channel></rss>
            """
        let items = try Appcast.items(in: Data(xml.utf8), feedURL: URL(string: "https://updates.invalid/feed.xml")!)
        #expect(items.count == 4)

        let intelEnv = MacUpdateEnvironment(systemVersion: "26.0", isAppleSilicon: false)
        let intelOffer = Appcast.bestCompatibleOffer(
            from: items, localBuild: "200", localShortVersion: "2.0", environment: intelEnv)
        #expect(intelOffer?.displayVersion == "2.5")
        #expect(intelOffer?.enclosureLength == 2000)

        let armEnv = MacUpdateEnvironment(systemVersion: "26.0", isAppleSilicon: true)
        let armOffer = Appcast.bestCompatibleOffer(
            from: items, localBuild: "200", localShortVersion: "2.0", environment: armEnv)
        #expect(armOffer?.displayVersion == "3.0")

        // A newer release ("3.5", build "350") is the offer once the feed lists it.
        let newer = items + [AppcastItem(version: "350", displayVersion: "3.5")]
        #expect(
            Appcast.bestCompatibleOffer(
                from: newer, localBuild: "200", localShortVersion: "2.0", environment: armEnv)?.displayVersion == "3.5")

        let betaOnly = [items[2]]
        #expect(
            Appcast.bestCompatibleOffer(
                from: betaOnly, localBuild: "200", localShortVersion: "2.0", environment: armEnv) == nil)
    }

    private static let feedURL = URL(string: "https://updates.invalid/feed.xml")!
    private static let arm = MacUpdateEnvironment(systemVersion: "26.0", isAppleSilicon: true)

    /// An attribute whose name is only a colon, which libxml2 hands on after a recoverable namespace error, is skipped:
    /// the feed is read and Clarify does not stop (lane B, UR1).
    @Test(arguments: [":", "::"])
    func anAttributeNamedOnlyByColonsIsSkipped(_ name: String) throws {
        let xml =
            #"<rss><channel><item><enclosure \#(name)="x" sparkle:version="2" length="5"/></item></channel></rss>"#
        let items = try Appcast.items(in: Data(xml.utf8), feedURL: Self.feedURL)
        #expect(items.map(\.version) == ["2"])
    }

    /// A feed that binds the sparkle prefix to another URI, such as the https form, is still read as Sparkle's, as
    /// Sparkle itself reads it (lane B, UR11).
    @Test func aSparklePrefixBoundToAnotherURIIsStillSparkles() throws {
        let xml = """
            <rss xmlns:sparkle="https://www.andymatuschak.org/xml-namespaces/sparkle"><channel>
            <item><sparkle:version>210</sparkle:version><sparkle:shortVersionString>2.1</sparkle:shortVersionString>
            <enclosure url="https://updates.invalid/a.zip" length="10"/></item>
            <item><enclosure sparkle:version="220" sparkle:shortVersionString="2.2" length="20"/></item>
            </channel></rss>
            """
        let items = try Appcast.items(in: Data(xml.utf8), feedURL: Self.feedURL)
        #expect(items.map(\.version) == ["210", "220"])
        #expect(items.map(\.displayVersion) == ["2.1", "2.2"])
    }

    /// A feed whose items all carry no version is not an appcast Clarify can read, so the app is not checked rather
    /// than up to date (lane B, UR11; ADR-CLARIFY-2026-10-29-004).
    @Test func aFeedWhoseItemsCarryNoVersionIsNotAnAppcast() {
        let xml =
            #"<rss><channel><item><title>News</title><enclosure url="https://x.invalid/a.zip"/></item></channel></rss>"#
        #expect(throws: Appcast.Problem.notAnAppcast) {
            try Appcast.items(in: Data(xml.utf8), feedURL: Self.feedURL)
        }
    }

    /// An installed pre-release is offered its final release when the final's build is newer, though Sparkle's
    /// comparator cuts the "-beta.3" off (lane B, UR12).
    @Test func anInstalledPreReleaseIsOfferedItsFinal() {
        let final = AppcastItem(version: "200", displayVersion: "2.0")
        let offer = Appcast.bestCompatibleOffer(
            from: [final], localBuild: "195", localShortVersion: "2.0-beta.3", environment: Self.arm)
        #expect(offer?.displayVersion == "2.0")
        #expect(
            Appcast.bestCompatibleOffer(
                from: [final], localBuild: "200", localShortVersion: "2.0", environment: Self.arm) == nil)
    }

    /// A skipped release candidate does not hide the final release of the same number (lane B, UR12).
    @Test func aSkippedReleaseCandidateDoesNotHideTheFinal() {
        let app = InstalledAppInfo(
            bundleURL: URL(fileURLWithPath: "/Applications/Rc.app"), bundleIdentifier: "com.test.rc",
            displayName: "Rc", version: "1.0", vendor: "Test", totalSizeBytes: 0, serviceFiles: [],
            hasUpdateAvailable: true, updateNewVersion: "2.0")
        #expect(!app.isUpdateSkipped(in: ["com.test.rc": "2.0-rc1"]))
        #expect(app.isUpdateSkipped(in: ["com.test.rc": "2.0"]))
        #expect(app.isUpdateSkipped(in: ["com.test.rc": "2.1"]))
    }

    /// A DOCTYPE is refused wherever the prolog puts it: after a comment that holds "<rss", and in BOM-less UTF-16
    /// (lane B, UR15; ADR-CLARIFY-2026-11-25-002).
    @Test func aDoctypeAnywhereInThePrologIsRefused() throws {
        let behindComment = #"<?xml version="1.0"?><!--<rss--><!DOCTYPE rss><rss><channel></channel></rss>"#
        #expect(throws: Appcast.Problem.notAnAppcast) {
            try Appcast.items(in: Data(behindComment.utf8), feedURL: Self.feedURL)
        }
        let padded =
            "<?xml version=\"1.0\"?><!-- \(String(repeating: "x", count: 64)) --><!DOCTYPE rss><rss><channel></channel></rss>"
        for encoding in [String.Encoding.utf16LittleEndian, .utf16BigEndian] {
            let data = try #require(padded.data(using: encoding))
            #expect(throws: Appcast.Problem.notAnAppcast) {
                try Appcast.items(in: data, feedURL: Self.feedURL)
            }
        }
    }

    /// A DOCTYPE inside an item's release notes is the notes' own text, not the feed's, so the feed is read.
    @Test func aDoctypeInsideReleaseNotesIsRead() throws {
        let xml = """
            <rss><channel><item><description><![CDATA[<!DOCTYPE html><p>Notes</p>]]></description>
            <enclosure sparkle:version="300" length="1"/></item></channel></rss>
            """
        let items = try Appcast.items(in: Data(xml.utf8), feedURL: Self.feedURL)
        #expect(items.map(\.version) == ["300"])
    }

    /// A length that is not a positive number of bytes gives the update no size (lane B, UR21).
    @Test(arguments: ["-5000000000", "0", "+12", "12x"])
    func aLengthThatIsNotAPositiveNumberGivesNoSize(_ length: String) throws {
        let xml = #"<rss><channel><item><enclosure sparkle:version="300" length="\#(length)"/></item></channel></rss>"#
        let items = try Appcast.items(in: Data(xml.utf8), feedURL: Self.feedURL)
        #expect(items.count == 1)
        #expect(items.first?.enclosureLength == nil)
    }

    /// Sparkle's version order: equal versions however padded, pre-releases before their release, numbers by value,
    /// and everything after a dash cut off (lane B, UR17).
    @Test(arguments: [
        ("1.0", "1.0.0", ComparisonResult.orderedSame), ("2.0b1", "2.0", .orderedAscending),
        ("2.10", "2.2", .orderedDescending), ("10", "9", .orderedDescending), ("1.0.1", "1.0", .orderedDescending),
        ("2.0b2", "2.0b1", .orderedDescending), ("2.0rc1", "2.0b1", .orderedDescending),
        ("1.5.5-a1b2c3", "1.5.5", .orderedSame), ("1.0a", "1.0", .orderedAscending),
        ("3.0", "300", .orderedAscending), ("1.2.3", "1.2.3", .orderedSame), ("010", "10", .orderedSame),
    ])
    func versionsCompareAsSparklesDo(_ first: String, _ second: String, _ expected: ComparisonResult) {
        #expect(BundleVersionOrder.compare(first, second) == expected)
        let reversed: ComparisonResult =
            switch expected {
            case .orderedAscending: .orderedDescending
            case .orderedDescending: .orderedAscending
            case .orderedSame: .orderedSame
            }
        #expect(BundleVersionOrder.compare(second, first) == reversed)
    }

    /// Clarify offers what Sparkle offers on its default channel: a newer beta there is offered, and an item on a named
    /// channel never is (lane B, UR17).
    @Test func aNewerBetaOnTheDefaultChannelIsOfferedAndAChannelItemNeverIs() {
        let beta = AppcastItem(version: "210b1", displayVersion: "2.1b1")
        let nightly = AppcastItem(version: "300", displayVersion: "3.0", channel: "nightly")
        #expect(
            Appcast.bestCompatibleOffer(
                from: [beta, nightly], localBuild: "200", localShortVersion: "2.0", environment: Self.arm)?
                .displayVersion == "2.1b1")
    }
}
