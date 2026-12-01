import Foundation

package enum ShowcaseLaunchModeError: Error, Equatable {
    case missingOutputDirectory
}

package enum ShowcaseLaunchMode: Equatable, Sendable {
    case snapshots(outputDir: String)
    case showcaseVideos(outputDir: String)

    /// Whether `ClarifySnapshots` is rendering: set once `parse(arguments:)` reads its mode. The screens' showcase
    /// hooks (Quick Tools' and Live Monitor's poses) do nothing otherwise, so the shipped app never reacts to them (SN13).
    @MainActor package static var isActive = false

    @MainActor
    package static func parse(arguments: [String]) throws -> ShowcaseLaunchMode {
        let mode = try mode(of: arguments)
        isActive = true
        return mode
    }

    private static func mode(of arguments: [String]) throws -> ShowcaseLaunchMode {
        guard arguments.count >= 2 else {
            throw ShowcaseLaunchModeError.missingOutputDirectory
        }
        if arguments[1] == "--showcase-videos" {
            guard arguments.count >= 3 else {
                throw ShowcaseLaunchModeError.missingOutputDirectory
            }
            let dir = arguments[2].trimmingCharacters(in: .whitespacesAndNewlines)
            guard !dir.isEmpty, !dir.hasPrefix("-") else {
                throw ShowcaseLaunchModeError.missingOutputDirectory
            }
            return .showcaseVideos(outputDir: dir)
        }
        let dir = arguments[1].trimmingCharacters(in: .whitespacesAndNewlines)
        guard !dir.isEmpty, !dir.hasPrefix("-") else {
            throw ShowcaseLaunchModeError.missingOutputDirectory
        }
        return .snapshots(outputDir: dir)
    }
}
