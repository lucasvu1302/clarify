import Foundation

/// The paths the owner keeps out of scan results, list by list, and the rule that decides whether a path is one of
/// them: the path itself, or anything inside it.
public struct IgnoreList: Sendable {
    private let pathsByCategory: [String: [String]]
    private let allPaths: [String]

    /// The list that keeps an app out of the Updater, under the key Settings › Ignore List saves it with.
    public static let updaterCategory = "Updater"

    public init(_ pathsByCategory: [String: [String]]) {
        self.pathsByCategory = pathsByCategory
        self.allPaths = pathsByCategory.values.flatMap { $0 }
    }

    /// Whether `path` is an ignored path or lies inside one: in `category`'s list when one is given, where a list that
    /// does not exist ignores nothing, or in any list otherwise.
    public func contains(_ path: String, category: String? = nil) -> Bool {
        let paths = category.map { pathsByCategory[$0] ?? [] } ?? allPaths
        return paths.contains { path == $0 || path.hasPrefix($0 + "/") }
    }
}
