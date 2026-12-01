import ClarifyDomain
import Combine
import Foundation

/// What the Trash prompt shows and what the user ticked: the trashed apps with the leftovers they left in the home
/// folder, every one ticked at first; then the move to the Trash while it runs; then what moved and what stayed, and
/// why. The prompt's view draws it and `TrashWatchController` acts on the choices it reports.
@MainActor
final class TrashPromptModel: ObservableObject {
    enum Phase: Equatable {
        case review
        case moving
        case result(TrashPromptResult)
    }

    @Published private(set) var candidates: [TrashedAppCandidate]
    @Published private(set) var selected: Set<URL>
    @Published private(set) var phase: Phase = .review
    /// Told each choice the user makes; the controller sets it.
    var onChoice: ((TrashPromptPanel.Choice) -> Void)?

    init(candidates: [TrashedAppCandidate]) {
        self.candidates = candidates
        self.selected = Set(candidates.flatMap(\.leftoverURLs))
    }

    /// Every leftover listed, app by app.
    var leftovers: [TrashedLeftover] { candidates.flatMap(\.leftovers) }

    /// The space the ticked leftovers take.
    var selectedBytes: Int64 {
        leftovers.filter { selected.contains($0.url) }.reduce(Int64(0)) { $0 + $1.sizeBytes }
    }

    /// Whether Move to Trash can run: while the list shows and something is ticked.
    var canMove: Bool { phase == .review && !selected.isEmpty }

    /// Whether Don't Ask Again is offered: for a single app, while the list shows.
    var offersDontAskAgain: Bool { phase == .review && candidates.count == 1 }

    func isSelected(_ url: URL) -> Bool {
        selected.contains(url)
    }

    /// Ticks or unticks a listed leftover; anything else, or a click once the move started, changes nothing.
    func toggle(_ url: URL) {
        guard phase == .review, leftovers.contains(where: { $0.url == url }) else { return }
        if selected.contains(url) {
            selected.remove(url)
        } else {
            selected.insert(url)
        }
    }

    /// Asks to move the ticked leftovers, once.
    func moveSelected() {
        guard canMove else { return }
        phase = .moving
        onChoice?(.moveToTrash(selected))
    }

    func keep() {
        guard phase == .review else { return }
        onChoice?(.keepFiles)
    }

    func dontAskAgain() {
        guard offersDontAskAgain, let only = candidates.first else { return }
        onChoice?(.ignoreApp(bundleID: only.bundleIdentifier))
    }

    func done() {
        guard case .result = phase else { return }
        onChoice?(.done)
    }

    /// Lists `newCandidates` instead: a leftover new to the list comes ticked, one still listed keeps its tick, and
    /// one no longer listed leaves with its tick. Only while the list shows.
    func update(candidates newCandidates: [TrashedAppCandidate]) {
        guard phase == .review else { return }
        let before = Set(leftovers.map(\.url))
        let after = Set(newCandidates.flatMap(\.leftoverURLs))
        candidates = newCandidates
        selected = selected.intersection(after).union(after.subtracting(before))
    }

    /// Shows what the move did with each ticked leftover.
    func showResult(_ outcomes: [RemovalOutcome]) {
        phase = .result(TrashPromptResult(outcomes: outcomes))
    }
}

/// What a move from the Trash prompt did: how many leftovers moved and the space they freed, and each one that
/// stayed with the reason its row shows (ADR-CLARIFY-2026-10-29-001).
struct TrashPromptResult: Equatable {
    struct Stayed: Equatable {
        let url: URL
        let note: String
    }

    let movedCount: Int
    let movedBytes: Int64
    let stayed: [Stayed]

    init(outcomes: [RemovalOutcome]) {
        movedCount =
            outcomes.filter {
                if case .moved = $0.status { true } else { false }
            }.count
        movedBytes = outcomes.reduce(Int64(0)) { $0 + $1.movedBytes }
        stayed = outcomes.compactMap { outcome in
            RemovalNotes.note(for: outcome.status).map { Stayed(url: outcome.url, note: $0) }
        }
    }

    /// Whether every ticked leftover moved.
    var allMoved: Bool { stayed.isEmpty && movedCount > 0 }
}
