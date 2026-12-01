import ClarifyDomain
import Foundation

/// Keeps the language choice in memory, like the app's preferences, and touches no defaults domain.
public final class FakeInterfaceLanguages: InterfaceLanguageStoring, @unchecked Sendable {
    private let lock = NSLock()
    private var stored: String?
    public let available: [String]
    public let systemLanguage: String?

    public init(available: [String] = ["en", "vi"], chosen: String? = nil, systemLanguage: String? = nil) {
        self.available = available
        stored = chosen
        self.systemLanguage = systemLanguage
    }

    public func chosen() -> String? {
        lock.withLock { stored }
    }

    public func choose(_ language: String?) {
        lock.withLock { stored = language }
    }
}

/// Counts relaunches instead of quitting, and can fail like a shell that does not start.
public final class FakeRelauncher: AppRelaunching, @unchecked Sendable {
    public struct Refused: Error {}
    private let lock = NSLock()
    private var fails = false
    private var count = 0

    public init() {}

    public var relaunches: Int {
        lock.withLock { count }
    }

    public func fail() {
        lock.withLock { fails = true }
    }

    public func relaunch() throws {
        try lock.withLock {
            if fails { throw Refused() }
            count += 1
        }
    }
}
