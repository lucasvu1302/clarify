import Foundation

/// Builds Checkup's report from what its five steps found: the totals and every pillar's review items, with their
/// texts as the use case wrote them. A pillar turned off has no number and no item (ADR-CLARIFY-2026-10-29-004).
struct CheckupReportBuilder {
    let junkSweepEnabled: Bool
    let securityEnabled: Bool
    let upkeepEnabled: Bool
    let fileReviewEnabled: Bool
    let nonIgnoredJunkItems: [JunkItem]
    let junkBytes: Int64
    let filteredProtIssues: [PersistenceItem]
    let perfRes: PerformanceAuditSummary
    /// The apps with an update, one per bundle id, by name; nil when Applications is off.
    let appsWithUpdates: [InstalledAppInfo]?
    let filteredReviewFiles: [FileReviewItem]
    let fileReviewBytes: Int64

    /// The report, stamped `timestamp`.
    func report(at timestamp: Date) -> CheckupReport {
        let junkReviewItems: [CheckupReviewItem] = nonIgnoredJunkItems.map { item in
            CheckupReviewItem(
                name: item.category.rawValue.translated,
                subtitle: item.url.path,
                sizeBytes: item.sizeBytes,
                icon: "trash.fill",
                isSelected: item.isSafeToAutoSelect,
                junkItem: item
            )
        }

        // The threats found, and no row when there is none.
        let protReviewItems: [CheckupReviewItem] = filteredProtIssues.map { issue in
            CheckupReviewItem(
                name: issue.name,
                subtitle: "\(issue.reason) — \(issue.path.path)",
                sizeBytes: 0,
                icon: "exclamationmark.shield.fill"
            )
        }

        let perfReviewItems: [CheckupReviewItem] =
            upkeepEnabled
            ? perfRes.tasks.map { task in
                CheckupReviewItem(
                    name: task.kind.rawValue.translated,
                    subtitle: task.description.translated,
                    sizeBytes: 0,
                    icon: "speedometer"
                )
            }
            : []

        // Each app with an update, with the version installed and the new one when known, and the update's size when
        // known.
        let appReviewItems: [CheckupReviewItem] = (appsWithUpdates ?? []).map { app in
            CheckupReviewItem(
                name: app.displayName,
                subtitle: app.updateNewVersion.map { "\(app.version) > \($0)" } ?? app.version,
                sizeBytes: app.updateSizeBytes ?? 0,
                icon: "app.badge.checkmark.fill"
            )
        }

        let fileReviewChecks: [CheckupReviewItem] = filteredReviewFiles.map { file in
            CheckupReviewItem(
                name: file.url.lastPathComponent,
                subtitle: file.url.deletingLastPathComponent().path,
                sizeBytes: file.sizeBytes,
                icon: "archivebox.fill"
            )
        }

        return CheckupReport(
            junkBytesReclaimable: junkSweepEnabled ? junkBytes : nil,
            fileReviewBytesFound: fileReviewEnabled ? fileReviewBytes : nil,
            threatsDetectedCount: securityEnabled ? filteredProtIssues.count : nil,
            optimizationTasksCount: upkeepEnabled ? perfRes.availableTaskCount : nil,
            appUpdatesCount: appsWithUpdates?.count,
            junkItems: junkReviewItems,
            protectionItems: protReviewItems,
            performanceItems: perfReviewItems,
            applicationItems: appReviewItems,
            fileReviewItems: fileReviewChecks,
            timestamp: timestamp
        )
    }
}
