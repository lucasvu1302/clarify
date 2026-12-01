import ClarifyDomain
import Foundation
import Testing

@testable import ClarifyPresentation

/// What a row says of an item that left its folder but not for the Trash, and where its Show in Finder leads (spec
/// 30-001 D13, spec 30-006 R4.a).
@Suite("Removal notes")
@MainActor
struct RemovalNotesTests {
    @Test func anItemLeftInStagingNamesWhereItWaits() {
        let place = URL(fileURLWithPath: "/private/var/tmp/clarify-stage.ab12/Foo.app")
        let status = RemovalOutcome.Status.failed(.leftInStaging(place))

        #expect(RemovalNotes.note(for: status)?.contains("/private/var/tmp/clarify-stage.ab12/Foo.app") == true)
        #expect(RemovalNotes.location(for: status) == place)
        #expect(RemovalNotes.location(for: .failed(.noPermission)) == nil)
        #expect(RemovalNotes.location(for: .moved(bytes: 1)) == nil)
    }

    /// An item whose hand-over failed waits in a staging folder only root may open: its note says only an
    /// administrator can remove it, and it offers no Show in Finder, which could not open that folder (T11 review,
    /// helper-staging#4).
    @Test func anItemLeftAsRootSaysOnlyAnAdministratorCanRemoveIt() {
        let place = URL(fileURLWithPath: "/private/var/tmp/clarify-stage.ab12/Foo.app")
        let status = RemovalOutcome.Status.failed(.leftAsRoot(place))

        #expect(RemovalNotes.note(for: status)?.contains("/private/var/tmp/clarify-stage.ab12/Foo.app") == true)
        #expect(RemovalNotes.note(for: status)?.contains("administrator") == true)
        #expect(RemovalNotes.location(for: status) == nil)
    }

    @Test func aRemovalResultKeepsWhereEachLeftItemWaits() {
        let staged = URL(fileURLWithPath: "/private/var/tmp/clarify-stage.ab12/Foo.app")
        let foo = URL(fileURLWithPath: "/Applications/Foo.app")
        let bar = URL(fileURLWithPath: "/Applications/Bar.app")

        let result = RemovalResult(
            entries: [(1, foo, 10), (2, bar, 20)],
            outcomes: [
                RemovalOutcome(url: foo, status: .failed(.leftInStaging(staged))),
                RemovalOutcome(url: bar, status: .failed(.noPermission)),
            ])

        #expect(result.locations == [1: staged])
        #expect(result.notes.count == 2)
        #expect(result.keptBytes == 30)
    }

    /// Both kinds of item left outside the Trash are kept for the completion's list of where they wait, each with its
    /// outcome; an item that stayed in its place is not (T11 review F5).
    @Test func aRemovalResultKeepsEveryItemThatWaitsOutsideTheTrash() {
        let staged = URL(fileURLWithPath: "/private/var/tmp/clarify-stage.ab12/Foo.app")
        let rootOnly = URL(fileURLWithPath: "/private/var/tmp/clarify-stage.cd34")
        let foo = URL(fileURLWithPath: "/Applications/Foo.app")
        let bar = URL(fileURLWithPath: "/Applications/Bar.app")
        let baz = URL(fileURLWithPath: "/Applications/Baz.app")

        let result = RemovalResult(
            entries: [(1, foo, 10), (2, bar, 20), (3, baz, 30)],
            outcomes: [
                RemovalOutcome(url: foo, status: .failed(.leftInStaging(staged))),
                RemovalOutcome(url: bar, status: .failed(.leftAsRoot(rootOnly))),
                RemovalOutcome(url: baz, status: .failed(.noPermission)),
            ])

        #expect(result.waiting == [1: .failed(.leftInStaging(staged)), 2: .failed(.leftAsRoot(rootOnly))])
        #expect(result.locations == [1: staged])
        #expect(RemovalNotes.waits(.failed(.leftAsRoot(rootOnly))))
        #expect(!RemovalNotes.waits(.failed(.noPermission)))
        #expect(!RemovalNotes.waits(.moved(bytes: 1)))
    }
}
