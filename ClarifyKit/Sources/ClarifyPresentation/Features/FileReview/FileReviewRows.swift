import AppKit
import ClarifyDomain
import SwiftUI

/// One file in the manager's lists, with why the last Remove left it, when it did, in place of where it is. It keeps
/// its own hover, so the pointer moving over the list redraws the rows it enters and leaves instead of the whole screen.
struct FileReviewRow: View {
    let item: FileReviewItem
    let isChecked: Bool
    let note: String?
    let images: FileReviewImageCache
    let onToggle: () -> Void
    @State private var isHovered = false

    var body: some View {
        HStack(spacing: 14) {
            FileReviewPinkCheckbox(isChecked: isChecked) {
                onToggle()
            }

            FileReviewItemIconView(iconType: item.iconType, fileURL: item.url, size: 32, images: images)

            VStack(alignment: .leading, spacing: 3) {
                Text(item.name)
                    .font(.system(size: 13, weight: .bold))
                    .foregroundColor(ManagerSurface.primaryText)
                    .lineLimit(1)

                HStack(spacing: 5) {
                    Text(note ?? item.breadcrumbPath)
                        .font(.system(size: 11.5, weight: .regular))
                        .foregroundColor(ManagerSurface.secondaryText)
                        .lineLimit(note == nil ? 1 : nil)
                        .fixedSize(horizontal: false, vertical: note != nil)

                    if isHovered {
                        Button {
                            NSWorkspace.shared.activateFileViewerSelecting([item.url])
                        } label: {
                            Image(systemName: "magnifyingglass.circle.fill")
                                .font(.system(size: 12))
                                .foregroundColor(ManagerSurface.secondaryText)
                        }
                        .buttonStyle(.plain)
                        .help("Reveal in Finder")
                    }
                }
            }

            Spacer(minLength: 10)

            Text(FileReviewScreen.rowDateText(item.lastAccessDate))
                .font(.system(size: 12, weight: .regular))
                .foregroundColor(ManagerSurface.mutedText)
                .frame(width: 86, alignment: .trailing)

            Text(ThemeStyle.formatBytes(item.sizeBytes))
                .font(.system(size: 12, weight: .medium))
                .foregroundColor(ManagerSurface.secondaryText)
                .frame(width: 68, alignment: .trailing)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .frame(minHeight: 54)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(
                    isHovered || isChecked
                        ? ManagerSurface.selectedRow
                        : Color.clear
                )
        )
        .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        .onHover { hovering in
            isHovered = hovering
        }
        .onTapGesture {
            onToggle()
        }
    }
}

/// One of the Look-alike Photos card's three previews: the photo `url` names, or the placeholder of its `style` while
/// there is none or it cannot be read.
struct SimilarThumbnailPreview: View {
    let style: Int
    let url: URL?
    let images: FileReviewImageCache

    var body: some View {
        let dimensions: (width: CGFloat, height: CGFloat) = (44, 34)

        Group {
            if let url, let nsImage = images.photo(at: url) {
                Image(nsImage: nsImage)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fill)
                    .frame(width: dimensions.width, height: dimensions.height)
                    .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .strokeBorder(Color.white, lineWidth: 1.8)
                    )
            } else if style == 0 {
                RoundedRectangle(cornerRadius: 4)
                    .fill(
                        LinearGradient(
                            colors: [
                                Color(red: 0.14, green: 0.36, blue: 0.38), Color(red: 0.22, green: 0.24, blue: 0.44),
                            ], startPoint: .topLeading, endPoint: .bottomTrailing)
                    )
                    .frame(width: 42, height: 42)
                    .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(Color.white.opacity(0.75), lineWidth: 1.5))
            } else if style == 1 {
                RoundedRectangle(cornerRadius: 4)
                    .fill(Color(red: 0.25, green: 0.14, blue: 0.42))
                    .frame(width: 42, height: 34)
                    .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(Color.white, lineWidth: 2))
            } else {
                RoundedRectangle(cornerRadius: 4)
                    .fill(
                        LinearGradient(
                            colors: [Color.orange.opacity(0.85), Color.brown], startPoint: .top, endPoint: .bottom)
                    )
                    .frame(width: 34, height: 44)
                    .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(Color.white, lineWidth: 2))
            }
        }
        .shadow(color: Color.black.opacity(0.28), radius: 4, x: 0, y: 2)
    }
}
