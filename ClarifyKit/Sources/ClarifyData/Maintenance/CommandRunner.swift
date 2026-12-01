import Foundation

/// Runs a command without holding a thread while it runs: the command's end and the end of its output resume the
/// caller.
struct CommandRunner: Sendable {
    /// Runs `executable` with `arguments` and returns its exit status and all it wrote to standard output, which a
    /// thread of its own reads as it comes, so an output larger than the pipe's buffer never stalls the command.
    /// Standard error is discarded. Nil when the command cannot start.
    @concurrent func output(of executable: URL, arguments: [String]) async -> (status: Int32, output: Data)? {
        let process = Process()
        process.executableURL = executable
        process.arguments = arguments
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        let reader = pipe.fileHandleForReading
        let result = await withCheckedContinuation { continuation in
            let completion = CommandCompletion(continuation)
            process.terminationHandler = { process in completion.ended(with: process.terminationStatus) }
            do {
                try process.run()
            } catch {
                completion.failedToStart()
                return
            }
            DispatchQueue.global().async {
                completion.read(reader.readDataToEndOfFile())
            }
        }
        withExtendedLifetime((process, pipe)) {}
        return result
    }

    /// Runs `executable` with `arguments` and returns its exit status, all it wrote to standard output and all it wrote
    /// to standard error, each read by a thread of its own as it comes. Nil when the command cannot start.
    @concurrent func outputAndErrors(of executable: URL, arguments: [String]) async -> (
        status: Int32, output: Data, errors: Data
    )? {
        let process = Process()
        process.executableURL = executable
        process.arguments = arguments
        let outputPipe = Pipe()
        let errorPipe = Pipe()
        process.standardOutput = outputPipe
        process.standardError = errorPipe
        let errors = OutputBox()
        let result = await withCheckedContinuation { continuation in
            let completion = CommandCompletion(continuation)
            process.terminationHandler = { process in completion.ended(with: process.terminationStatus) }
            do {
                try process.run()
            } catch {
                completion.failedToStart()
                return
            }
            let group = DispatchGroup()
            DispatchQueue.global().async(group: group) {
                errors.data = errorPipe.fileHandleForReading.readDataToEndOfFile()
            }
            DispatchQueue.global().async {
                let output = outputPipe.fileHandleForReading.readDataToEndOfFile()
                group.wait()
                completion.read(output)
            }
        }
        withExtendedLifetime((process, outputPipe, errorPipe)) {}
        return result.map { ($0.status, $0.output, errors.data) }
    }

    /// Runs `executable` with `arguments`, its output and errors going where Clarify's go, and returns once it has
    /// ended, with its exit status; nil, at once, when it cannot start.
    @discardableResult
    @concurrent func run(_ executable: URL, arguments: [String]) async -> Int32? {
        let process = Process()
        process.executableURL = executable
        process.arguments = arguments
        let status = await withCheckedContinuation { (continuation: CheckedContinuation<Int32?, Never>) in
            process.terminationHandler = { process in continuation.resume(returning: process.terminationStatus) }
            do {
                try process.run()
            } catch {
                process.terminationHandler = nil
                continuation.resume(returning: nil)
            }
        }
        withExtendedLifetime(process) {}
        return status
    }
}

/// Resumes a command's caller once: when both its output and its exit status are in, or at once when it cannot start.
private final class CommandCompletion: @unchecked Sendable {
    typealias Continuation = CheckedContinuation<(status: Int32, output: Data)?, Never>

    private let lock = NSLock()
    private var output: Data?
    private var status: Int32?
    private var continuation: Continuation?

    init(_ continuation: Continuation) {
        self.continuation = continuation
    }

    func read(_ data: Data) {
        finish { output = data }
    }

    func ended(with status: Int32) {
        finish { self.status = status }
    }

    func failedToStart() {
        let continuation = lock.withLock { () -> Continuation? in
            defer { self.continuation = nil }
            return self.continuation
        }
        continuation?.resume(returning: nil)
    }

    private func finish(_ record: () -> Void) {
        let ready = lock.withLock { () -> (Continuation, (status: Int32, output: Data))? in
            record()
            guard let output, let status, let continuation else { return nil }
            self.continuation = nil
            return (continuation, (status, output))
        }
        if let (continuation, result) = ready {
            continuation.resume(returning: result)
        }
    }
}

/// What one reader thread read, for another to pick up once the reader is done.
private final class OutputBox: @unchecked Sendable {
    private let lock = NSLock()
    private var stored = Data()

    var data: Data {
        get { lock.withLock { stored } }
        set { lock.withLock { stored = newValue } }
    }
}
