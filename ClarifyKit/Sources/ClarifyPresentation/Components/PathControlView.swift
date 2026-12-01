import AppKit
import ClarifyDomain
import ImageIO
import SwiftUI

// MARK: - Clarify Path Control Bar (DetailsItemSubtitleConfig.PathControlConfig)

public struct PathControlView: View {
    public let path: String

    public init(path: String) {
        self.path = path
    }

    private var components: [String] { Self.components(of: path) }

    /// A path's components, the home folder written "~" wherever it appears in the path.
    static func components(of path: String) -> [String] {
        let shortened = path.replacingOccurrences(of: NSHomeDirectory(), with: "~")
        return shortened.split(separator: "/").map(String.init)
    }

    public var body: some View {
        let shown = Array(components.suffix(4))
        return HStack(spacing: 4) {
            ForEach(Array(shown.enumerated()), id: \.offset) { idx, comp in
                if idx > 0 {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 8, weight: .bold))
                        .foregroundColor(Palette.white40)
                }
                HStack(spacing: 3) {
                    Image(systemName: idx == shown.count - 1 ? "doc.fill" : "folder.fill")
                        .font(.system(size: 9))
                        .foregroundColor(Palette.white60)
                    Text(comp)
                        .font(.system(size: 11, weight: .regular))
                        .foregroundColor(Palette.white60)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 4)
            Button {
                NSWorkspace.shared.selectFile(path, inFileViewerRootedAtPath: "")
            } label: {
                Image(systemName: "magnifyingglass.circle.fill")
                    .font(.system(size: 13))
                    .foregroundColor(Palette.white60)
                    .help("Reveal in Finder")
            }
            .buttonStyle(.plain)
        }
    }
}
