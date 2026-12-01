import ClarifyDomain
import Foundation
import Testing

@testable import ClarifyData

/// The language setting writes only a suite in a temporary folder, and the relaunch runs `touch` in place of
/// `open`, after harmless processes end; nothing here quits or opens an app.
@Suite("Interface language")
struct InterfaceLanguageTests {
    @Test("the choice is kept as AppleLanguages in the app's own domain, and following macOS removes it")
    func store() throws {
        let folder = try TemporaryFolder()
        // A suite named by an absolute path is a plist at that path, so the test writes nothing to ~/Library/Preferences.
        let suite = folder.url.appending(path: "language").path(percentEncoded: false)
        let defaults = try #require(UserDefaults(suiteName: suite))
        let store = AppLanguageStore(suite: suite, available: ["en", "vi"], systemLanguage: "vi")

        #expect(store.systemLanguage == "vi")
        #expect(store.chosen() == nil)
        store.choose("vi")
        #expect(store.chosen() == "vi")
        #expect(defaults.persistentDomain(forName: suite)?["AppleLanguages"] as? [String] == ["vi"])
        store.choose(nil)
        #expect(store.chosen() == nil)
        #expect(defaults.persistentDomain(forName: suite)?["AppleLanguages"] == nil)
    }

    @Test("the app opens again only after its process has ended")
    func waitsForExit() async throws {
        let folder = try TemporaryFolder()
        let opened = folder.url.appending(path: "opened")
        let app = Process()
        app.executableURL = URL(filePath: "/bin/sleep")
        app.arguments = ["1"]
        // waitUntilExit() waits on the run loop of the thread it is called on, and after an await that may not be the
        // thread that started the process, so it could wait for ever; the termination handler needs no run loop.
        let ended = ExitFlag()
        app.terminationHandler = { _ in ended.raise() }
        try app.run()

        try AppRelauncher(
            command: ["/usr/bin/touch", opened.path(percentEncoded: false)], processID: app.processIdentifier
        )
        .openAfterExit()
        try await Task.sleep(for: .milliseconds(400))
        #expect(!FileManager.default.fileExists(atPath: opened.path(percentEncoded: false)))

        #expect(try await appears(ended))
        #expect(try await appears(opened))
    }

    @Test("a path with spaces and quotes reaches the command whole")
    func pathIsOneArgument() async throws {
        let folder = try TemporaryFolder()
        let opened = folder.url.appending(path: #"My "Clarify"; touch x.app"#)
        let ended = Process()
        ended.executableURL = URL(filePath: "/usr/bin/true")
        try ended.run()
        ended.waitUntilExit()

        try AppRelauncher(
            command: ["/usr/bin/touch", opened.path(percentEncoded: false)], processID: ended.processIdentifier
        )
        .openAfterExit()

        #expect(try await appears(opened))
        let names = try FileManager.default.contentsOfDirectory(atPath: folder.url.path(percentEncoded: false))
        #expect(names == [#"My "Clarify"; touch x.app"#])
    }

    /// Waits up to three seconds for the shell to run its command.
    private func appears(_ file: URL) async throws -> Bool {
        for _ in 0..<30 {
            if FileManager.default.fileExists(atPath: file.path(percentEncoded: false)) { return true }
            try await Task.sleep(for: .milliseconds(100))
        }
        return false
    }

    /// Whether `flag` is raised within three seconds.
    private func appears(_ flag: ExitFlag) async throws -> Bool {
        for _ in 0..<30 {
            if flag.isRaised { return true }
            try await Task.sleep(for: .milliseconds(100))
        }
        return false
    }
}

/// Raised by a process's termination handler, from whichever thread runs it.
private final class ExitFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var raised = false

    var isRaised: Bool { lock.withLock { raised } }

    func raise() {
        lock.withLock { raised = true }
    }
}
