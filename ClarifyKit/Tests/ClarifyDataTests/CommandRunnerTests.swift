import Foundation
import Testing

@testable import ClarifyData

/// `CommandRunner` with harmless commands only.
@Suite("CommandRunner")
struct CommandRunnerTests {
    /// An output larger than the pipe's 64 KB buffer comes back whole: the output is read while the command runs.
    @Test func aLargeOutputComesBackWhole() async throws {
        let result = try #require(
            await CommandRunner().output(of: URL(fileURLWithPath: "/usr/bin/seq"), arguments: ["1", "30000"]))
        let lines = String(decoding: result.output, as: UTF8.self).split(separator: "\n")
        #expect(result.status == 0)
        #expect(result.output.count > 65_536)
        #expect(lines.count == 30_000)
        #expect(lines.last == "30000")
    }

    /// The command's exit status comes back as it is.
    @Test func theExitStatusComesBack() async throws {
        let result = try #require(
            await CommandRunner().output(of: URL(fileURLWithPath: "/usr/bin/false"), arguments: []))
        #expect(result.status == 1)
        #expect(result.output.isEmpty)
    }

    /// A command run for its effect returns its exit status once it has ended, and nothing when it cannot start.
    @Test func aCommandRunForItsEffectReturnsItsStatus() async {
        let runner = CommandRunner()
        let statuses = [
            await runner.run(URL(fileURLWithPath: "/usr/bin/true"), arguments: []),
            await runner.run(URL(fileURLWithPath: "/usr/bin/false"), arguments: []),
            await runner.run(URL(fileURLWithPath: "/usr/bin/no-such-command-for-clarify"), arguments: []),
        ]
        #expect(statuses == [0, 1, nil])
    }

    /// A 300 KB file comes back whole within five seconds, and arguments come back as given.
    @Test func outputsComeBackWhole() async throws {
        let folder = try TemporaryFolder()
        let file = try folder.file("big.bin", bytes: 300_000)
        let clock = ContinuousClock()
        let start = clock.now

        let cat = try #require(
            await CommandRunner().output(of: URL(fileURLWithPath: "/bin/cat"), arguments: [file.path]))
        let echo = try #require(
            await CommandRunner().output(of: URL(fileURLWithPath: "/bin/echo"), arguments: ["a", "b"]))

        #expect(cat.output.count == 300_000)
        #expect(clock.now - start < .seconds(5))
        #expect(String(decoding: echo.output, as: UTF8.self) == "a b\n")
    }

    /// A command that cannot start gives nothing.
    @Test func aCommandThatCannotStartGivesNothing() async {
        let result = await CommandRunner().output(
            of: URL(fileURLWithPath: "/usr/bin/no-such-command-for-clarify"), arguments: [])
        #expect(result == nil)
    }
}
