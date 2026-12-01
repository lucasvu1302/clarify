import AppKit
import ClarifyDomain
import SwiftUI

// MARK: - Clarify Custom File & Brand Icons for File Review

struct FileReviewPinkCheckbox: View {
    let isChecked: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            ZStack {
                RoundedRectangle(cornerRadius: 3.5, style: .continuous)
                    .fill(isChecked ? FileReviewScreen.managerPink : Color.clear)
                    .frame(width: 15, height: 15)
                    .overlay(
                        RoundedRectangle(cornerRadius: 3.5, style: .continuous)
                            .strokeBorder(FileReviewScreen.managerPink.opacity(isChecked ? 1.0 : 0.72), lineWidth: 1.2)
                    )

                if isChecked {
                    Image(systemName: "checkmark")
                        .font(.system(size: 9.5, weight: .bold))
                        .foregroundColor(.white)
                }
            }
        }
        .buttonStyle(.plain)
    }
}

struct FileReviewRarIconView: View {
    let width: CGFloat
    let height: CGFloat

    var body: some View {
        ZStack(alignment: .bottom) {
            RoundedRectangle(cornerRadius: width * 0.12, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [Color(red: 0.74, green: 0.18, blue: 0.90), Color(red: 0.56, green: 0.10, blue: 0.74)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                .frame(width: width, height: height)
                .shadow(color: Color.black.opacity(0.22), radius: 3, x: 0, y: 2)

            // Zipper stripe
            VStack(spacing: 2) {
                ForEach(0..<4, id: \.self) { _ in
                    Rectangle()
                        .fill(Color.white.opacity(0.45))
                        .frame(width: width * 0.18, height: 2)
                }
                Spacer()
            }
            .padding(.top, 5)

            Text("RAR")
                .font(.system(size: max(width * 0.24, 8), weight: .bold))
                .foregroundColor(Color.white.opacity(0.92))
                .padding(.bottom, 5)
        }
        .frame(width: width, height: height)
    }
}

struct FileReviewDocumentIconView: View {
    let badge: String?
    let width: CGFloat
    let height: CGFloat

    var body: some View {
        ZStack(alignment: .bottom) {
            RoundedRectangle(cornerRadius: width * 0.12, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [Color.white, Color(white: 0.92)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
                .frame(width: width, height: height)
                .overlay(
                    RoundedRectangle(cornerRadius: width * 0.12, style: .continuous)
                        .strokeBorder(Color.black.opacity(0.10), lineWidth: 0.8)
                )

            if let badge = badge {
                VStack(spacing: 2) {
                    Image(systemName: badge == "DMG" ? "internaldrive" : "doc.zipper")
                        .font(.system(size: width * 0.34, weight: .regular))
                        .foregroundColor(Color(white: 0.55))
                    Text(badge)
                        .font(.system(size: max(width * 0.20, 6.5), weight: .bold))
                        .foregroundColor(Color(white: 0.52))
                }
                .padding(.bottom, height * 0.16)
            }
        }
        .frame(width: width, height: height)
    }
}

struct FileReviewChromeIconView: View {
    let size: CGFloat

    var body: some View {
        ZStack {
            Circle()
                .fill(Color.white)
                .frame(width: size, height: size)
                .shadow(color: Color.black.opacity(0.25), radius: 5, x: 0, y: 3)

            // 3 Outer Segments (Red, Yellow, Green)
            Circle()
                .trim(from: 0.0, to: 0.33)
                .stroke(Color(red: 0.92, green: 0.26, blue: 0.21), lineWidth: size * 0.22)
                .frame(width: size * 0.72, height: size * 0.72)
                .rotationEffect(.degrees(-120))

            Circle()
                .trim(from: 0.0, to: 0.34)
                .stroke(Color(red: 0.98, green: 0.74, blue: 0.02), lineWidth: size * 0.22)
                .frame(width: size * 0.72, height: size * 0.72)
                .rotationEffect(.degrees(0))

            Circle()
                .trim(from: 0.0, to: 0.33)
                .stroke(Color(red: 0.20, green: 0.66, blue: 0.33), lineWidth: size * 0.22)
                .frame(width: size * 0.72, height: size * 0.72)
                .rotationEffect(.degrees(120))

            // Center Blue Core
            Circle()
                .fill(Color.white)
                .frame(width: size * 0.44, height: size * 0.44)

            Circle()
                .fill(Color(red: 0.26, green: 0.52, blue: 0.96))
                .frame(width: size * 0.35, height: size * 0.35)
        }
        .frame(width: size, height: size)
    }
}

struct FileReviewItemIconView: View {
    let iconType: FileReviewItem.IconBadgeType
    var fileURL: URL? = nil
    let size: CGFloat
    let images: FileReviewImageCache

    var body: some View {
        switch iconType {
        case .rar:
            FileReviewRarIconView(width: size * 0.78, height: size * 0.96)
        case .zip:
            FileReviewDocumentIconView(badge: "ZIP", width: size * 0.78, height: size * 0.96)
        case .gz:
            FileReviewDocumentIconView(badge: "GZ", width: size * 0.78, height: size * 0.96)
        case .dmg:
            FileReviewDocumentIconView(badge: "DMG", width: size * 0.78, height: size * 0.96)
        case .sql:
            FileReviewDocumentIconView(badge: "SQL", width: size * 0.78, height: size * 0.96)
        case .csv:
            FileReviewDocumentIconView(badge: "CSV", width: size * 0.78, height: size * 0.96)
        case .app:
            if let fileURL {
                Image(nsImage: images.icon(forFile: fileURL.path))
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
                    .frame(width: size, height: size)
            } else {
                RoundedRectangle(cornerRadius: size * 0.22, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [
                                Color(red: 0.45, green: 0.35, blue: 0.95),
                                Color(red: 0.20, green: 0.14, blue: 0.58),
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .frame(width: size * 0.88, height: size * 0.88)
                    .overlay(
                        HStack(spacing: 2.5) {
                            Capsule().fill(Color.white.opacity(0.85)).frame(width: 3, height: 10)
                            Capsule().fill(Color.white).frame(width: 3, height: 16)
                            Capsule().fill(Color.cyan).frame(width: 3, height: 10)
                        }
                    )
            }
        case .video:
            RoundedRectangle(cornerRadius: 4, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [Color(red: 0.08, green: 0.20, blue: 0.36), Color.black], startPoint: .top,
                        endPoint: .bottom)
                )
                .frame(width: size, height: size * 0.62)
                .overlay(
                    Circle()
                        .fill(Color.cyan.opacity(0.75))
                        .frame(width: 10, height: 7)
                        .blur(radius: 1.5)
                )
        case .image:
            if let fileURL, let nsImage = images.photo(at: fileURL) {
                Image(nsImage: nsImage)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fill)
                    .frame(width: size, height: size * 0.74)
                    .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .strokeBorder(Color.black.opacity(0.10), lineWidth: 0.7)
                    )
            } else {
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [Color.purple.opacity(0.75), Color.blue.opacity(0.75)], startPoint: .topLeading,
                            endPoint: .bottomTrailing)
                    )
                    .frame(width: size * 0.88, height: size * 0.88)
                    .overlay(
                        Image(systemName: "photo.fill")
                            .font(.system(size: size * 0.42))
                            .foregroundColor(.white)
                    )
            }
        case .genericDoc:
            FileReviewDocumentIconView(badge: nil, width: size * 0.78, height: size * 0.96)
        }
    }
}

/// The mark of downloads found in the Downloads folder rather than in Chrome's history: a white disc with a blue
/// download arrow, the size of Chrome's mark.
struct FileReviewDownloadsFolderIconView: View {
    let size: CGFloat

    var body: some View {
        ZStack {
            Circle()
                .fill(Color.white)
                .frame(width: size, height: size)
            Image(systemName: "arrow.down.circle.fill")
                .font(.system(size: size * 0.62, weight: .semibold))
                .foregroundColor(Color(red: 0.16, green: 0.47, blue: 0.96))
        }
        .frame(width: size, height: size)
    }
}
