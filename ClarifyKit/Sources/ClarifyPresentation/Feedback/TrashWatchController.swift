import ClarifyDomain
import Foundation

/// What shows the Trash prompt: `TrashPromptPanel` in the app, a recorder in the tests.
@MainActor
protocol TrashPromptPresenting: AnyObject {
    func show(_ model: TrashPromptModel)
    func dismiss()
}

/// Coordinates `TrashWatching`, `TrashEventDebouncer`, and the floating Trash prompt: it shows the leftovers a trashed
/// app left in the home folder, moves only the ticked ones, says what moved and what stayed, closes the prompt after
/// `promptLifetime` or once every bundle it lists has left the Trash, and stops every pending prompt when watching
/// stops.
@MainActor
public final class TrashWatchController {
    public static let shared = TrashWatchController()

    private var watcher: any TrashWatching = PassiveTrashWatcher()
    private var settings: (any SettingsRepository)?
    private let sounds: any SoundFeedback
    private var debouncer: TrashEventDebouncer
    private let presenter: any TrashPromptPresenting
    private let promptLifetime: Duration
    private let presenceInterval: Duration
    private var flushTask: Task<Void, Never>?
    private var flushNowTask: Task<Void, Never>?
    private var expiryTask: Task<Void, Never>?
    private var presenceTask: Task<Void, Never>?
    private var isWatching = false
    /// Bumped each time watching stops, so an inspection that began before never shows its prompt afterwards.
    private var watchGeneration = 0
    /// The prompt on screen, if any.
    private(set) var prompt: TrashPromptModel?
    /// Apps that arrived while a move ran, shown once its result closes.
    private(set) var waiting: [TrashedAppCandidate] = []

    public convenience init() {
        self.init(
            watcher: PassiveTrashWatcher(), settings: nil, sounds: SoundPlayerFeedback(),
            debouncer: TrashEventDebouncer(), presenter: TrashPromptPanel())
    }

    init(
        watcher: any TrashWatching,
        settings: (any SettingsRepository)?,
        sounds: any SoundFeedback,
        debouncer: TrashEventDebouncer = TrashEventDebouncer(),
        presenter: any TrashPromptPresenting,
        promptLifetime: Duration = .seconds(25),
        presenceInterval: Duration = .seconds(1)
    ) {
        self.watcher = watcher
        self.settings = settings
        self.sounds = sounds
        self.debouncer = debouncer
        self.presenter = presenter
        self.promptLifetime = promptLifetime
        self.presenceInterval = presenceInterval
    }

    public func configure(watcher: any TrashWatching, settings: any SettingsRepository) {
        self.watcher = watcher
        self.settings = settings
    }

    public func syncFromPreferences(in defaults: UserDefaults = .standard) {
        let enabled = InterfacePreferenceKey.isOn(InterfacePreferenceKey.watchTrash, in: defaults)
        syncEnabled(enabled)
    }

    public func syncEnabled(_ enabled: Bool) {
        if enabled {
            guard !isWatching else { return }
            isWatching = true
            watcher.start { [weak self] bundleURL in
                Task { @MainActor [weak self] in
                    self?.handleArrival(bundleURL, now: Date())
                }
            }
        } else {
            guard isWatching else { return }
            isWatching = false
            watchGeneration += 1
            flushTask?.cancel()
            flushTask = nil
            flushNowTask?.cancel()
            flushNowTask = nil
            debouncer = TrashEventDebouncer(
                quietPeriod: debouncer.quietPeriod, maximumWait: debouncer.maximumWait, memory: debouncer.memory)
            waiting = []
            closePrompt()
            watcher.stop()
        }
    }

    func handleArrival(_ bundleURL: URL, now: Date) {
        guard isWatching else { return }
        switch debouncer.receive(bundleURL, at: now) {
        case .ignore:
            return
        case .flushNow:
            flushTask?.cancel()
            flushTask = nil
            flushNowTask = Task { [weak self] in
                await self?.flushPendingBatch()
            }
        case .flush(let deadline):
            flushTask?.cancel()
            let delay = max(0.01, deadline.timeIntervalSince(now))
            flushTask = Task { [weak self] in
                try? await Task.sleep(for: .seconds(delay))
                guard !Task.isCancelled, let self else { return }
                // Past its quiet period the flush runs to its end: a later arrival waits for a flush of its own
                // instead of cancelling this one's inspection.
                self.flushTask = nil
                await self.flushPendingBatch()
            }
        }
    }

    func flushPendingBatch() async {
        guard isWatching else { return }
        let urls = debouncer.flush()
        guard !urls.isEmpty else { return }
        let generation = watchGeneration
        let ignored = settings?.loadIgnoredTrashPromptBundleIDs() ?? []
        let incoming = await watcher.inspectTrashedBundles(urls, ignoredBundleIDs: ignored)
        guard isWatching, generation == watchGeneration, !incoming.isEmpty else { return }

        guard let prompt else {
            present(TrashPromptModel(candidates: incoming))
            return
        }
        switch prompt.phase {
        case .review:
            prompt.update(candidates: Self.merging(incoming, into: prompt.candidates))
            restartExpiry(for: prompt)
        case .moving:
            waiting = Self.merging(incoming, into: waiting)
        case .result:
            // The apps that waited behind the move come along with the new ones.
            waiting = Self.merging(incoming, into: waiting)
            closePrompt()
        }
    }

    /// `incoming` added to `current`: a candidate of an app already listed takes its place.
    private static func merging(_ incoming: [TrashedAppCandidate], into current: [TrashedAppCandidate])
        -> [TrashedAppCandidate]
    {
        var merged = current
        for candidate in incoming {
            let folded = candidate.bundleIdentifier.lowercased()
            if let index = merged.firstIndex(where: { $0.bundleIdentifier.lowercased() == folded }) {
                merged[index] = candidate
            } else {
                merged.append(candidate)
            }
        }
        return merged
    }

    private func present(_ model: TrashPromptModel) {
        prompt = model
        model.onChoice = { [weak self, weak model] choice in
            guard let self, let model else { return }
            self.handle(choice, from: model)
        }
        presenter.show(model)
        restartExpiry(for: model)
        startPresenceChecks(for: model)
    }

    private func handle(_ choice: TrashPromptPanel.Choice, from model: TrashPromptModel) {
        guard model === prompt else { return }
        switch choice {
        case .moveToTrash(let selected):
            expiryTask?.cancel()
            presenceTask?.cancel()
            let candidates = model.candidates
            Task { [weak self] in
                guard let self else { return }
                let outcomes = await self.watcher.cleanTrashedAppLeftovers(candidates, selected: selected)
                self.finishMove(of: candidates, outcomes: outcomes, in: model)
            }
        case .keepFiles:
            for candidate in model.candidates {
                debouncer.forget(candidate.bundleURL)
            }
            closePrompt()
        case .ignoreApp(let bundleID):
            settings?.ignoreInTrashPrompt(bundleID: bundleID)
            closePrompt()
        case .done:
            closePrompt()
        }
    }

    /// Shows what the move did; an app whose ticked leftovers stayed may prompt again when it next lands in the
    /// Trash, and the completion sound plays only when every ticked leftover moved.
    private func finishMove(
        of candidates: [TrashedAppCandidate], outcomes: [RemovalOutcome], in model: TrashPromptModel
    ) {
        guard model === prompt else { return }
        model.showResult(outcomes)
        let stayed = Set(outcomes.filter { $0.movedBytes == 0 && !Self.isMoved($0) }.map(\.url))
        for candidate in candidates where candidate.leftoverURLs.contains(where: stayed.contains) {
            debouncer.forget(candidate.bundleURL)
        }
        if case .result(let result) = model.phase, result.allMoved {
            sounds.play(.cleanCompleted)
        }
        restartExpiry(for: model)
    }

    private static func isMoved(_ outcome: RemovalOutcome) -> Bool {
        if case .moved = outcome.status { true } else { false }
    }

    private func closePrompt() {
        expiryTask?.cancel()
        expiryTask = nil
        presenceTask?.cancel()
        presenceTask = nil
        if prompt != nil {
            prompt = nil
            presenter.dismiss()
        }
        if isWatching, !waiting.isEmpty {
            let next = waiting
            waiting = []
            present(TrashPromptModel(candidates: next))
        }
    }

    /// Closes `model`'s prompt once `promptLifetime` has passed, unless a move runs or another prompt took its place.
    private func restartExpiry(for model: TrashPromptModel) {
        expiryTask?.cancel()
        let lifetime = promptLifetime
        expiryTask = Task { [weak self] in
            try? await Task.sleep(for: lifetime)
            guard !Task.isCancelled, let self, model === self.prompt, model.phase != .moving else { return }
            self.closePrompt()
        }
    }

    /// While `model`'s list shows, drops each app whose bundle left the Trash, and closes the prompt when none is left.
    private func startPresenceChecks(for model: TrashPromptModel) {
        presenceTask?.cancel()
        let interval = presenceInterval
        presenceTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: interval)
                guard !Task.isCancelled, let self, model === self.prompt, model.phase == .review else { return }
                let checked = model.candidates
                let kept = await self.watcher.candidatesStillInTrash(checked)
                guard !Task.isCancelled, model === self.prompt, model.phase == .review else { return }
                // Drops only the apps found gone; an app that joined during the check stays.
                let gone = Set(checked.map(\.bundleURL)).subtracting(kept.map(\.bundleURL))
                guard !gone.isEmpty else { continue }
                let remaining = model.candidates.filter { !gone.contains($0.bundleURL) }
                if remaining.isEmpty {
                    self.closePrompt()
                    return
                }
                model.update(candidates: remaining)
            }
        }
    }
}
