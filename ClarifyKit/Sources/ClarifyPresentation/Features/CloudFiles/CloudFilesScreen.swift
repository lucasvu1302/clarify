import AppKit
import ClarifyDomain
import SwiftUI

// MARK: - Cloud Files View

public struct CloudFilesScreen: View {
    public enum Stage {
        case intro
        case scanning
        case results
        case completed
    }

    @State private var stage: Stage = .intro
    @State private var scanProgress: Double = 0.0
    @State private var entries: [CloudFileEntry] = []
    @State private var cleanedBytes: Int64 = 0
    /// Counts the scans started; a scan's results show only while it is still the latest and the screen still scans,
    /// and an Unsync's outcome only while the results it was pressed on still show.
    @State private var scanGeneration = 0
    @State private var isUnsyncing = false
    /// Why each file an Unsync left stayed, shown under its path.
    @State private var unsyncNotes: [UUID: String] = [:]
    /// What the last Unsync freed and how many files stayed, when some did.
    @State private var unsyncSummary: String?

    private let theme: ModuleTheme = .cloudFiles
    private let cloudFiles: any CloudFileScanning

    public init(cloudFiles: any CloudFileScanning) {
        self.cloudFiles = cloudFiles
    }

    public var body: some View {
        VStack(spacing: 0) {
            switch stage {
            case .intro:
                StandardIntroView(
                    theme: theme,
                    title: "Cloud Files",
                    subtitle: "Find cloud files kept on this Mac and free the space their local copies take.",
                    categories: [
                        IntroCategoryItem(
                            fallbackSymbol: "icloud.fill",
                            title: "iCloud Drive"
                        ),
                        IntroCategoryItem(
                            fallbackSymbol: "externaldrive.badge.icloud",
                            title: "Google Drive"
                        ),
                        IntroCategoryItem(
                            fallbackSymbol: "shippingbox.fill",
                            title: "Dropbox & OneDrive"
                        ),
                    ],
                    fallbackHeroSymbol: IconCatalog.sectionSymbol(.cloudFiles),
                    buttonTitle: "Scan",
                    onScan: startScan
                )

            case .scanning:
                StandardScanningView(
                    theme: theme,
                    title: "Scanning cloud storage…",
                    subtitle: "Looking for the largest cloud files kept on this Mac...",
                    progress: scanProgress,
                    fallbackSymbol: IconCatalog.sectionSymbol(.cloudFiles)
                ) {
                    scanGeneration += 1
                    withAnimation { stage = .intro }
                }

            case .results:
                resultsView

            case .completed:
                JunkSweepCompleteView(
                    title: "Unsyncing complete!",
                    cleanedMetric: ThemeStyle.formatBytes(cleanedBytes),
                    subtitle: "successfully unsynced from local storage",
                    accentColor: theme.primaryAccent
                ) {
                    withAnimation { stage = .intro }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var resultsView: some View {
        let selectedBytes = entries.filter(\.isSelected).reduce(Int64(0)) { $0 + $1.sizeBytes }
        return VStack(spacing: 0) {
            ModuleHeader(
                title: String(
                    localized:
                        "\(ThemeStyle.formatBytes(entries.reduce(0) { $0 + $1.sizeBytes })) of Locally Synced Files Found"
                ),
                subtitle:
                    "The largest cloud files kept on this Mac. Unsync removes the local copy; the file stays in the cloud.",
                backTitle: "Start Over",
                onBack: { withAnimation { stage = .intro } }
            )

            if let unsyncSummary {
                Text(verbatim: unsyncSummary)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundColor(Palette.white72)
                    .padding(.top, 8)
            }

            ScrollView {
                VStack(spacing: 10) {
                    ForEach($entries) { $entry in
                        HStack(spacing: 14) {
                            Checkbox(isChecked: $entry.isSelected, accentColor: theme.primaryAccent)
                            Image(systemName: "icloud.and.arrow.down.fill")
                                .font(.system(size: 18))
                                .foregroundColor(theme.primaryAccent)
                                .frame(width: 32, height: 32)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(entry.name)
                                    .font(.system(size: 13.5, weight: .semibold))
                                    .foregroundColor(.white)
                                PathControlView(path: entry.path)
                                if let note = unsyncNotes[entry.id] {
                                    Text(verbatim: note)
                                        .font(.system(size: 11))
                                        .foregroundColor(Palette.white72)
                                }
                            }
                            Spacer()
                            Text(entry.provider)
                                .font(.system(size: 11, weight: .medium))
                                .foregroundColor(Palette.white72)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(Capsule().fill(Palette.white10))
                            Text(ThemeStyle.formatBytes(entry.sizeBytes))
                                .font(.system(size: 13, weight: .bold, design: .rounded))
                                .foregroundColor(.white)
                        }
                        .clarifyCardStyle(cornerRadius: 12, padding: 12)
                    }
                }
                .padding(.horizontal, 36)
                .padding(.top, 20)
            }

            UbiquitousButton(
                mode: .action(title: "Unsync", subtitleBadge: ThemeStyle.formatBytes(selectedBytes)),
                theme: theme,
                isEnabled: selectedBytes > 0
            ) {
                unsyncSelectedEntries()
            }
        }
    }

    /// What an Unsync left: the rows that leave, the bytes freed and the reasons the others stayed.
    struct UnsyncResult {
        let evictedIDs: Set<UUID>
        let freedBytes: Int64
        let notes: [UUID: String]
    }

    /// Unsyncs the ticked files unless an Unsync is still running: only the evicted rows leave, the others keep their
    /// reason, and the completion, or the summary when some stayed, shows the bytes the evicted files took. An Unsync
    /// that ends once Start Over or a new scan has left its results leaves the screen as it is then.
    private func unsyncSelectedEntries() {
        guard !isUnsyncing else { return }
        isUnsyncing = true
        let generation = scanGeneration
        let toUnsync = entries.filter(\.isSelected)
        Task {
            let outcomes = await cloudFiles.unsyncEntries(toUnsync)
            let result = Self.unsyncResult(of: toUnsync, outcomes: outcomes)
            await MainActor.run {
                isUnsyncing = false
                guard generation == scanGeneration, stage == .results else { return }
                entries.removeAll { result.evictedIDs.contains($0.id) }
                unsyncNotes = result.notes
                if result.notes.isEmpty {
                    cleanedBytes = result.freedBytes
                    unsyncSummary = nil
                    withAnimation { stage = .completed }
                } else {
                    unsyncSummary = Self.summaryLine(freedBytes: result.freedBytes, failedCount: result.notes.count)
                }
            }
        }
    }

    /// What unsyncing `entries` left, from the scanner's `outcomes`: the bytes the evicted files took, and nothing for
    /// the others; an entry with no outcome stays, as one that could not be evicted.
    static func unsyncResult(of entries: [CloudFileEntry], outcomes: [CloudUnsyncOutcome]) -> UnsyncResult {
        let statuses = Dictionary(outcomes.map { ($0.entryID, $0.status) }) { first, _ in first }
        var evictedIDs = Set<UUID>()
        var freedBytes: Int64 = 0
        var notes: [UUID: String] = [:]
        for entry in entries {
            switch statuses[entry.id] ?? .failed(.notEvicted) {
            case .evicted(let bytes):
                evictedIDs.insert(entry.id)
                freedBytes += bytes
            case .failed(let failure):
                notes[entry.id] = note(for: failure)
            }
        }
        return UnsyncResult(evictedIDs: evictedIDs, freedBytes: freedBytes, notes: notes)
    }

    /// Why a file's copy stayed on this Mac, in the words its row shows.
    static func note(for failure: CloudUnsyncOutcome.Failure) -> String {
        switch failure {
        case .protectedLocation: String(localized: "Clarify does not unsync files from this location.")
        case .gone: String(localized: "This file is no longer on this Mac.")
        case .notEvicted:
            String(localized: "macOS did not remove this file's copy from this Mac. It may not be synced to the cloud.")
        }
    }

    /// The line shown when some files could not be unsynced: what was freed, and how many stayed.
    static func summaryLine(freedBytes: Int64, failedCount: Int) -> String {
        let freed = ThemeStyle.formatBytes(freedBytes)
        return failedCount == 1
            ? String(localized: "Freed \(freed). One file could not be unsynced.")
            : String(localized: "Freed \(freed). \(failedCount) files could not be unsynced.")
    }

    /// Scans off the main thread; the results show only while this scan is the latest and the screen still scans, so
    /// Stop, which goes back to the intro, drops them.
    private func startScan() {
        scanGeneration += 1
        let generation = scanGeneration
        unsyncNotes = [:]
        unsyncSummary = nil
        withAnimation {
            stage = .scanning
            scanProgress = 0.25
        }
        Task {
            let discovered = await cloudFiles.collectCloudEntries()
            await MainActor.run {
                guard generation == scanGeneration, stage == .scanning else { return }
                self.scanProgress = 1.0
                self.entries = discovered
                withAnimation { self.stage = .results }
            }
        }
    }
}
