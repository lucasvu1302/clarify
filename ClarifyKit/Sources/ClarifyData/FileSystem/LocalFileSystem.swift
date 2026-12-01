import ClarifyDomain
import Foundation

/// File existence on this Mac, through `FileManager`.
public struct LocalFileSystem: FileExistenceChecking {
    public init() {}

    public func fileExists(atPath path: String) -> Bool {
        FileManager.default.fileExists(atPath: path)
    }
}
