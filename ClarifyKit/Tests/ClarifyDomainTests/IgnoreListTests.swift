import ClarifyDomain
import Foundation
import Testing

/// The ignore rule: a path is ignored when it is an ignored path or lies inside one.
@Suite("IgnoreList")
struct IgnoreListTests {
    @Test func aPathIsIgnoredWhenItIsAnIgnoredPathOrInsideOne() {
        let ignored = IgnoreList(["cleanup": ["/Users/test/Library/Caches/keep"], "updater": ["/Applications/A.app"]])
        #expect(ignored.contains("/Users/test/Library/Caches/keep"))
        #expect(ignored.contains("/Users/test/Library/Caches/keep/inner/file"))
        #expect(!ignored.contains("/Users/test/Library/Caches/keeper"))
        #expect(ignored.contains("/Applications/A.app", category: "updater"))
        #expect(!ignored.contains("/Applications/A.app", category: "cleanup"))
    }

    @Test func anEmptyListIgnoresNothing() {
        let ignored = IgnoreList([:])
        #expect(!ignored.contains("/Applications/A.app"))
        #expect(!ignored.contains("/Applications/A.app", category: "updater"))
    }

    @Test func aListThatDoesNotExistIgnoresNothing() {
        let ignored = IgnoreList(["cleanup": ["/tmp/a"]])
        #expect(!ignored.contains("/tmp/a", category: "updater"))
        #expect(ignored.contains("/tmp/a", category: "cleanup"))
        #expect(ignored.contains("/tmp/a"))
    }

    /// The rule answers as the loop SettingsStore had did, for every path and list here, odd entries included: an
    /// empty path, which every absolute path lies inside, and a path ending in a slash, which only itself matches.
    @Test func theRuleAnswersAsTheOldLoopDid() {
        let map = ["cleanup": ["/tmp/a", "/tmp/a/", ""], "updater": ["/Applications/A.app"], "empty": []]
        func old(_ path: String, _ category: String?) -> Bool {
            let pathsToCheck: [String]
            if let cat = category {
                pathsToCheck = map[cat] ?? []
            } else {
                pathsToCheck = map.values.flatMap { $0 }
            }
            for ignored in pathsToCheck {
                if path == ignored || path.hasPrefix(ignored + "/") {
                    return true
                }
            }
            return false
        }
        let ignored = IgnoreList(map)
        let paths = [
            "", "/", "/tmp", "/tmp/a", "/tmp/a/", "/tmp/a//b", "/tmp/a/b", "/tmp/ab", "/Applications/A.app",
            "/Applications/A.app/Contents", "/Applications/A.apps", "relative/a",
        ]
        for path in paths {
            for category in [nil, "cleanup", "updater", "empty", "missing"] {
                #expect(
                    ignored.contains(path, category: category) == old(path, category), "\(path) in \(category ?? "any")"
                )
            }
        }
    }
}
