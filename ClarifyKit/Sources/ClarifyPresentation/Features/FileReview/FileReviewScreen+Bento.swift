import AppKit
import ClarifyDomain
import SwiftUI

extension FileReviewScreen {
    // MARK: - Stage 3: Bento Summary Dashboard

    var bentoSummaryDashboard: some View {
        ZStack {
            // Deep Clarify Dark Teal atmospheric wash so cards have exact dark-teal contrast
            LinearGradient(
                colors: [
                    Color(red: 0.01, green: 0.22, blue: 0.24).opacity(0.68),
                    Color(red: 0.02, green: 0.33, blue: 0.36).opacity(0.56),
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            .ignoresSafeArea()

            VStack(spacing: 0) {
                // Top Header: "↺ Start Over" on left, "File Review" centered (inline with traffic lights at y=10pt)
                StartOverHeader(title: "File Review") {
                    guard !isRemoving else { return }
                    withAnimation(.easeInOut(duration: 0.22)) {
                        stage = .intro
                    }
                }

                Spacer(minLength: 28)

                // Center Headline + "Show All Files" Button (verbatim so 2864 has no comma)
                VStack(spacing: 5) {
                    Text(
                        verbatim: String(
                            localized: "\(String(scanResult.totalSortableFileCount)) files to review")
                    )
                    .font(.system(size: 24, weight: .bold))
                    .foregroundColor(.white)

                    Text("Start from a card below, or go through every file.")
                        .font(.system(size: 19, weight: .bold))
                        .foregroundColor(Color.white.opacity(0.94))

                    Button {
                        openManager(mode: .allFiles)
                    } label: {
                        Text("Show All Files")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundColor(.white)
                            .padding(.horizontal, 16)
                            .frame(height: 32)
                            .background(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .fill(Color.white.opacity(0.14))
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .strokeBorder(Color.white.opacity(0.22), lineWidth: 1)
                            )
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .padding(.top, 12)
                }

                Spacer(minLength: 24)

                // Bento Grid of 4 Recommendation Cards
                HStack(spacing: 12) {
                    // Card 1 (Left Tall Card): "N Duplicates Found"
                    bentoDuplicatesCard
                        .frame(width: 316, height: 364)

                    // Right Column (Top Wide Card + Bottom 2 Half Cards)
                    VStack(spacing: 12) {
                        // Card 2 (Top Wide): "N Look-alike Photos Found"
                        bentoLookalikePhotosCard
                            .frame(maxWidth: .infinity)
                            .frame(height: 176)

                        // Bottom Row: Card 3 ("Large Unopened Files") + Card 4 ("Google Chrome Downloads")
                        HStack(spacing: 12) {
                            bentoLargeFilesCard
                                .frame(maxWidth: .infinity)
                                .frame(height: 176)

                            bentoChromeDownloadsCard
                                .frame(maxWidth: .infinity)
                                .frame(height: 176)
                        }
                    }
                }
                .frame(maxWidth: 960)
                .padding(.horizontal, 42)
                .padding(.bottom, 42)
            }
        }
    }

    // Card 1: Duplicates Found (the count on a single line + 2 white document icons & 1 dark landscape thumbnail)
    var bentoDuplicatesCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(verbatim: String(localized: "\(String(scanResult.newDuplicateCount)) Duplicates Found"))
                .font(.system(size: 17, weight: .bold))
                .foregroundColor(.white)
                .lineLimit(1)

            Text(
                "\(ThemeStyle.formatBytes(scanResult.newDuplicateBytes)) in duplicate copies."
            )
            .font(.system(size: 12.5, weight: .regular))
            .foregroundColor(Color.white.opacity(0.76))
            .lineSpacing(1.5)
            .fixedSize(horizontal: false, vertical: true)

            Spacer()

            // 3 Preview Icons
            HStack(alignment: .center, spacing: 26) {
                Spacer(minLength: 0)

                // Left: Small curled-corner macOS white document icon
                FileReviewDocumentIconView(badge: nil, width: 38, height: 48)
                    .shadow(color: Color.black.opacity(0.28), radius: 6, x: 0, y: 4)

                // Center: Large curled-corner macOS white document icon
                FileReviewDocumentIconView(badge: nil, width: 68, height: 84)
                    .shadow(color: Color.black.opacity(0.32), radius: 8, x: 0, y: 5)

                // Right: Medium curled-corner macOS white document icon
                FileReviewDocumentIconView(badge: nil, width: 44, height: 56)
                    .shadow(color: Color.black.opacity(0.30), radius: 6, x: 0, y: 4)

                Spacer(minLength: 0)
            }

            Spacer()

            HStack {
                Spacer()
                BentoReviewButton {
                    openManager(mode: .duplicatesFocused)
                }
            }
        }
        .padding(22)
        .background(BentoCardBackground())
    }

    // Card 2: Look-alike Photos Found
    var bentoLookalikePhotosCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 14) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(
                        verbatim: String(
                            localized: "\(String(scanResult.lookalikePhotoCount)) Look-alike Photos Found"
                        )
                    )
                    .font(.system(size: 17, weight: .bold))
                    .foregroundColor(.white)

                    Text(
                        verbatim: String(
                            localized:
                                "\(ThemeStyle.formatBytes(scanResult.lookalikePhotoBytes)) in look-alike photos."
                        )
                    )
                    .font(.system(size: 12.5, weight: .regular))
                    .foregroundColor(Color.white.opacity(0.76))
                    .lineSpacing(1.5)
                    .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: 10)

                // 3 Photo Thumbnails on Top-Right
                HStack(spacing: 8) {
                    SimilarThumbnailPreview(style: 0, url: model.similarPreviewURLs[0], images: images)
                    SimilarThumbnailPreview(style: 1, url: model.similarPreviewURLs[1], images: images)
                    SimilarThumbnailPreview(style: 2, url: model.similarPreviewURLs[2], images: images)
                }
            }

            Spacer()

            HStack {
                Spacer()
                BentoReviewButton {
                    openManager(mode: .lookalikePhotosFocused)
                }
            }
        }
        .padding(22)
        .background(BentoCardBackground())
    }

    // Card 3: Large Unopened Files Found
    var bentoLargeFilesCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 10) {
                Text(
                    verbatim: String(
                        localized:
                            "\(ThemeStyle.formatBytes(scanResult.largeUnopenedBytes)) of Large Unopened\nFiles Found"
                    )
                )
                .font(.system(size: 17, weight: .bold))
                .foregroundColor(.white)
                .lineSpacing(2)

                Spacer()

                FileReviewRarIconView(width: 42, height: 52)
            }

            Spacer()

            HStack {
                Spacer()
                BentoReviewButton {
                    openManager(mode: .largeUnopenedFocused)
                }
            }
        }
        .padding(22)
        .background(BentoCardBackground())
    }

    // Card 4: Google Chrome Downloads Found
    var bentoChromeDownloadsCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 10) {
                Text(
                    verbatim: Self.downloadsComeFromChrome(scanResult.downloadItems)
                        ? String(
                            localized:
                                "\(ThemeStyle.formatBytes(scanResult.downloadsBytes)) of Google\nChrome Downloads\nFound"
                        )
                        : String(localized: "\(ThemeStyle.formatBytes(scanResult.downloadsBytes)) of Downloads\nFound")
                )
                .font(.system(size: 17, weight: .bold))
                .foregroundColor(.white)
                .lineSpacing(2)

                Spacer()

                if Self.downloadsComeFromChrome(scanResult.downloadItems) {
                    FileReviewChromeIconView(size: 44)
                } else {
                    FileReviewDownloadsFolderIconView(size: 44)
                }
            }

            Spacer()

            HStack {
                Spacer()
                BentoReviewButton {
                    openManager(mode: .downloadsFocused)
                }
            }
        }
        .padding(22)
        .background(BentoCardBackground())
    }
}
