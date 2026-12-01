import Foundation

/// Holds the calls that pass it while it is shut, until `open()`; a gate made open lets every call through. A test
/// shuts a fake's gate to keep an action running while it presses the action's button again.
public final class CallGate: @unchecked Sendable {
    private let lock = NSLock()
    private var isShut: Bool
    private var held: [CheckedContinuation<Void, Never>] = []
    private var cancelled = 0

    public init(shut: Bool = false) {
        isShut = shut
    }

    /// How many calls wait at the gate.
    public var heldCount: Int {
        lock.withLock { held.count }
    }

    /// How many calls went on past the gate in a task cancelled by then.
    public var cancelledCount: Int {
        lock.withLock { cancelled }
    }

    /// Waits while the gate is shut; goes on at once when it is open.
    public func pass() async {
        await withCheckedContinuation { continuation in
            let passes = lock.withLock {
                guard isShut else { return true }
                held.append(continuation)
                return false
            }
            if passes { continuation.resume() }
        }
        if Task.isCancelled {
            lock.withLock { cancelled += 1 }
        }
    }

    /// Lets the call that has waited longest go on; the gate stays shut for the others.
    public func releaseOldest() {
        let waiting = lock.withLock { held.isEmpty ? nil : held.removeFirst() }
        waiting?.resume()
    }

    /// Opens the gate for good: the calls that wait go on, and later ones pass at once.
    public func open() {
        let waiting = lock.withLock {
            isShut = false
            defer { held = [] }
            return held
        }
        waiting.forEach { $0.resume() }
    }
}
