import ClarifyDomain
import Foundation

/// Removes the threats the Protection screen asks `PersistenceScanner` to: each threat's file, which it moves to the
/// Trash unless `policy` refuses it.
struct ThreatRemover: Sendable {
    let trash: TrashMover
    let policy: ThreatRemovalPolicy

    /// Moves each threat's file to the Trash, in order, and says what happened to each; nothing is deleted. A threat
    /// whose file went with an earlier one, such as a drop path reached through a link or a second version of one
    /// Chrome extension, counts as removed. Every verdict and entry is worked out before anything moves, as a move can
    /// take a folder a later threat's path goes through.
    func remove(_ threats: [PersistenceItem]) -> [ThreatRemovalOutcome] {
        let plans = threats.map(plan)
        var moved: [MovedEntry] = []
        return zip(threats, plans).map { threat, plan in
            ThreatRemovalOutcome(threatID: threat.id, status: status(of: plan, moved: &moved))
        }
    }

    /// What removing a threat will do, worked out before any move: refuse it, or move `url`, whose entry is `entry`.
    private enum Plan {
        case refuse(ThreatRemovalOutcome.Refusal)
        case move(url: URL, entry: String)
    }

    private func plan(_ threat: PersistenceItem) -> Plan {
        let realPath = threat.removalPath.flatMap(RemovalGuard.realPath(of:))
        switch policy.verdict(for: threat.removalPath, realPath: realPath) {
        case .refuse(let refusal): return .refuse(refusal)
        case .move(let url): return .move(url: url, entry: Self.entryPath(of: url))
        }
    }

    /// An entry a removal moved: where it was, its folder's links resolved, and whether it was a link, whose target
    /// stayed where it was.
    private struct MovedEntry {
        let path: String
        let isLink: Bool
    }

    /// What carrying out `plan` does, `moved` holding the entries this removal has moved so far.
    private func status(of plan: Plan, moved: inout [MovedEntry]) -> ThreatRemovalOutcome.Status {
        switch plan {
        case .refuse(let refusal):
            return .refused(refusal)
        case .move(let url, let entry):
            if moved.contains(where: { entry == $0.path || (!$0.isLink && entry.hasPrefix($0.path + "/")) }) {
                return .removed
            }
            guard FileManager.default.fileExists(atPath: url.path) else { return .refused(.noFile) }
            let isLink = TrashMover.isSymbolicLink(url)
            do {
                try trash.move(url)
                moved.append(MovedEntry(path: entry, isLink: isLink))
                return .removed
            } catch {
                return .failed(Self.failure(error))
            }
        }
    }

    /// Where the entry at `url` is, the links in its folders resolved but not the entry itself: what a move to the
    /// Trash takes, a link rather than its target.
    static func entryPath(of url: URL) -> String {
        let folder = url.deletingLastPathComponent()
        let base = RemovalGuard.realPath(of: folder.path) ?? folder.path
        return URL(fileURLWithPath: base).appendingPathComponent(url.lastPathComponent).path
    }

    /// `urls`, each followed by its real path when that differs, so the policy finds a folder whichever way a path
    /// names it.
    static func withRealPaths(_ urls: [URL]) -> [URL] {
        urls.flatMap { url in
            let real = RemovalGuard.realPath(of: url.standardized.path).map { URL(fileURLWithPath: $0) }
            return real.map { $0.standardized.path == url.standardized.path ? [url] : [url, $0] } ?? [url]
        }
    }

    /// Why a move to the Trash failed: no permission, or something else.
    static func failure(_ error: Error) -> ThreatRemovalOutcome.Failure {
        TrashMover.isPermissionDenied(error) ? .noPermission : .other
    }
}
