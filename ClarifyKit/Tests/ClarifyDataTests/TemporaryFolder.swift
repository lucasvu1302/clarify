import Foundation

/// A folder under the system's temporary directory, removed when the test ends. Tests never read the
/// user's real folders.
final class TemporaryFolder {
    let url: URL

    init() throws {
        url = FileManager.default.temporaryDirectory.appendingPathComponent("clarify-tests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }

    deinit {
        try? FileManager.default.removeItem(at: url)
    }

    @discardableResult
    func file(_ relativePath: String, bytes: Int) throws -> URL {
        let fileURL = url.appendingPathComponent(relativePath)
        try FileManager.default.createDirectory(
            at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(count: bytes).write(to: fileURL)
        return fileURL
    }

    /// A file whose size is `bytes` but which takes no disk space (a sparse file), for scanners that read
    /// sizes only, last modified at `modified` when given.
    @discardableResult
    func sparseFile(_ relativePath: String, bytes: Int64, modified: Date? = nil) throws -> URL {
        let fileURL = url.appendingPathComponent(relativePath)
        try FileManager.default.createDirectory(
            at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data().write(to: fileURL)
        let handle = try FileHandle(forWritingTo: fileURL)
        try handle.truncate(atOffset: UInt64(bytes))
        try handle.close()
        if let modified {
            try FileManager.default.setAttributes([.modificationDate: modified], ofItemAtPath: fileURL.path)
        }
        return fileURL
    }
}
