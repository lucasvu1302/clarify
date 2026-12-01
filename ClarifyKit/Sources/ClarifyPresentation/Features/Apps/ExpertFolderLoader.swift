import ClarifyDomain
import Foundation
import Observation

/// The folders Expert Mode opened and the items loaded for each, shared by every app that lists the folder. A load runs
/// in a task of its own: closing its folder or a new scan cancels it, and what a cancelled or outdated load finds is
/// dropped.
@Observable
@MainActor
final class ExpertFolderLoader {
    private(set) var expanded: Set<URL> = []
    private(set) var loaded: [URL: [FolderItem]] = [:]
    @ObservationIgnored private var loads: [URL: Task<Void, Never>] = [:]
    @ObservationIgnored private var generation = 0

    func isExpanded(_ folder: URL) -> Bool {
        expanded.contains(folder)
    }

    /// Opens or closes `folder`: opening loads its items once through `engine`, and closing cancels a load that still
    /// runs.
    func toggle(_ folder: URL, engine: any ApplicationsManaging) {
        if expanded.contains(folder) {
            expanded.remove(folder)
            loads.removeValue(forKey: folder)?.cancel()
            return
        }
        expanded.insert(folder)
        guard loaded[folder] == nil, loads[folder] == nil else { return }
        let generation = self.generation
        loads[folder] = Task {
            let items = await engine.loadFolderItems(in: folder)
            guard !Task.isCancelled, generation == self.generation else { return }
            loaded[folder] = items
            loads[folder] = nil
        }
    }

    /// Forgets every folder and cancels every load that still runs, as a new scan does.
    func reset() {
        generation += 1
        for load in loads.values {
            load.cancel()
        }
        loads = [:]
        expanded = []
        loaded = [:]
    }
}
