import ClarifyDomain
import Foundation

/// The words the screens show for what a removal left: a note under each item that stayed, and a line for how many
/// stayed (ADR-CLARIFY-2026-10-29-001).
enum RemovalNotes {
    /// Why an item stayed, in the words its row shows; nil for an item that was moved.
    static func note(for status: RemovalOutcome.Status) -> String? {
        switch status {
        case .moved: nil
        case .refused(.inTrash): String(localized: "Already in the Trash. Empty the Trash in Finder to free its space.")
        case .refused(.inApplications): String(localized: "Part of an app. Uninstall the app in Apps.")
        case .refused(.protectedLocation): String(localized: "Clarify never removes files from this location.")
        case .refused(.link): String(localized: "A link. Clarify leaves links where they are.")
        case .refused(.gone): String(localized: "This item is no longer here.")
        case .refused(.loginItem): String(localized: "A login item. Turn it off in System Settings.")
        case .refused(.forAllUsers):
            String(localized: "Outside the LaunchAgents and LaunchDaemons folders, so Clarify leaves it.")
        case .refused(.appRunning): String(localized: "This app is open. Quit it, then clean it again.")
        case .refused(.signatureWouldBreak):
            String(
                localized:
                    "Cutting its code for other processors would break the app's signature, so it stays as it was.")
        case .refused(.installedForAllUsers):
            String(localized: "Installed for all users, so Clarify leaves it as it is.")
        case .refused(.administratorDeclined):
            String(localized: "Only an administrator can change this. Clean it again and enter your password.")
        case .failed(.noPermission):
            String(localized: "macOS did not let Clarify move it. Move it to the Trash in Finder.")
        case .failed(.other): String(localized: "It could not be moved to the Trash.")
        case .failed(.cutNotAllowed):
            String(
                localized:
                    "macOS did not let Clarify change this app. Allow Clarify under App Management in Privacy & Security, then clean again."
            )
        case .failed(.cutFailed): String(localized: "Clarify could not cut this app, so it stays as it was.")
        case .failed(.leftInTrash):
            String(
                localized: "The app is in the Trash, as its cut copy could not take its place. Use Put Back in Finder.")
        case .failed(.leftInStaging(let place)):
            String(
                localized:
                    "It could not be moved to the Trash and is now in \(place.path(percentEncoded: false)). Move it to the Trash in Finder."
            )
        case .failed(.leftAsRoot(let place)):
            String(
                localized:
                    "It could not be handed back to you and waits in \(place.path(percentEncoded: false)), which only an administrator can open."
            )
        }
    }

    /// Where an item that left its folder but not for the Trash now waits, for its row's Show in Finder; nil for any
    /// other outcome, an item only an administrator can reach included, as Finder could not open its folder.
    static func location(for status: RemovalOutcome.Status) -> URL? {
        if case .failed(.leftInStaging(let place)) = status { place } else { nil }
    }

    /// Whether `status` says the item left its folder but not for the Trash, so a completion names where it waits:
    /// in a staging folder of the user's, or in one only an administrator can open (T11 review F5).
    static func waits(_ status: RemovalOutcome.Status) -> Bool {
        switch status {
        case .failed(.leftInStaging), .failed(.leftAsRoot): true
        default: false
        }
    }

    /// The line for the items a removal left; nil when it moved them all.
    static func notRemovedLine(count: Int) -> String? {
        switch count {
        case ...0: nil
        case 1: String(localized: "One item could not be removed")
        default: String(localized: "\(count) items could not be removed")
        }
    }

    /// A completion's line for the items a removal left, with the space they take; none when it moved them all.
    static func notRemovedDetail(count: Int, keptBytes: Int64) -> [(String, String)] {
        notRemovedLine(count: count).map { [($0, ThemeStyle.formatBytes(keptBytes))] } ?? []
    }
}

/// What a removal did to the entries a screen lists, from its outcomes matched to each entry by the URL the removal was
/// handed for it: the entries it moved, the bytes it freed, why each other entry stayed, an entry it says nothing about
/// as failed, and the bytes the entries that stayed take as listed. An entry listed twice counts once.
struct RemovalResult<ID: Hashable> {
    private(set) var movedIDs: Set<ID> = []
    let freedBytes: Int64
    private(set) var notes: [ID: String] = [:]
    /// Where each entry that left its folder but not for the Trash waits, for its row's Show in Finder.
    private(set) var locations: [ID: URL] = [:]
    /// The outcome of each entry that left its folder but not for the Trash, for the completion's list of where they
    /// wait.
    private(set) var waiting: [ID: RemovalOutcome.Status] = [:]
    private(set) var keptBytes: Int64 = 0

    /// `entries` gives each entry's ID, the URL the removal was handed for it, nil when it had none, and its bytes.
    init(entries: [(id: ID, url: URL?, bytes: Int64)], outcomes: [RemovalOutcome]) {
        let statuses = Dictionary(outcomes.map { ($0.url, $0.status) }, uniquingKeysWith: { first, _ in first })
        freedBytes = outcomes.reduce(Int64(0)) { $0 + $1.movedBytes }
        for entry in entries where !movedIDs.contains(entry.id) && notes[entry.id] == nil {
            let status = entry.url.flatMap { statuses[$0] } ?? .failed(.other)
            if case .moved = status {
                movedIDs.insert(entry.id)
            } else {
                notes[entry.id] = RemovalNotes.note(for: status)
                locations[entry.id] = RemovalNotes.location(for: status)
                if RemovalNotes.waits(status) {
                    waiting[entry.id] = status
                }
                keptBytes += entry.bytes
            }
        }
    }
}
