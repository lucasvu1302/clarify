import ClarifyDomain
import Foundation
import Observation
import SwiftUI

/// The numbers the menu bar panel shows, one model per panel. The panel writes each sample into it; each of its parts
/// reads only the numbers it shows, so a refresh redraws the parts whose numbers changed rather than the whole panel.
/// It reads nothing itself and runs no timer: the panel does both.
///
/// It holds only what a sample measured (ADR-CLARIFY-2026-10-29-004): a number is nil until one has, and the panel
/// shows `notMeasured` in its place.
@Observable
final class MenuBarTelemetryModel {
    /// What the panel shows for a number not measured yet.
    static let notMeasured = "—"

    /// How many CPU loads the CPU detail's chart shows, the newest last.
    static let cpuHistoryLength = 12

    var availableStorageGB: Double?
    var totalStorageGB: Double?
    var trashUsedGB: Double?
    /// Whether the Trash could not be read, as macOS keeps it from an app without Full Disk Access: its size is then
    /// left out rather than shown as not measured yet.
    var trashUnreadable = false
    var memoryPressure: MemoryPressure?
    var memoryActiveGB: Double?
    var memoryWiredGB: Double?
    var memoryCompressedGB: Double?
    var memoryAvailableGB: Double?
    var memoryTotalGB: Int?
    var swapFileGB: Double?
    var batteryPercent: Int?
    var isChargingBattery: Bool?
    var isPluggedInPower: Bool?
    var batteryCycleCount: Int?
    var batteryHealthPercent: Int?
    var batteryTempCelsius: Int?
    var cpuLoadPercent: Int?
    var cpuSystemPercent: Int?
    var cpuUserPercent: Int?
    var cpuHistoryPoints: [CGFloat] = []
    var uptimeText: String?
    var deviceModelName: String?
    var uploadSpeedText: String?
    var downloadSpeedText: String?
    var totalUploadedText: String?
    var totalDownloadedText: String?
    /// The processes using the most memory, and those that used the most CPU, as the last sample measured them.
    var memoryConsumers: [MenuBarPanelView.ConsumerProcess] = []
    var cpuConsumers: [MenuBarPanelView.ConsumerProcess] = []
    /// Whether a sample has been shown: before one, the panel cannot tell a Mac without a battery from one not yet
    /// read.
    var hasSample = false

    /// Shows `sample`, every number in one step on the main actor.
    func show(_ sample: SystemTelemetry) {
        self.cpuLoadPercent = min(100, Int(round(sample.cpuUsagePercent)))
        self.cpuSystemPercent = Int(round(sample.cpuSystemPercent))
        self.cpuUserPercent = Int(round(sample.cpuUserPercent))
        var history = self.cpuHistoryPoints
        history.append(CGFloat(min(1.0, max(0, sample.cpuUsagePercent / 100.0))))
        self.cpuHistoryPoints = Array(history.suffix(Self.cpuHistoryLength))

        self.uptimeText = sample.formattedUptime
        self.deviceModelName = sample.deviceModelName

        let gbDivisor = 1_073_741_824.0
        self.memoryTotalGB = Int(round(Double(sample.memoryTotalBytes) / gbDivisor))
        self.memoryActiveGB = Double(sample.memoryActiveBytes) / gbDivisor
        self.memoryWiredGB = Double(sample.memoryWiredBytes) / gbDivisor
        self.memoryCompressedGB = Double(sample.memoryCompressedBytes) / gbDivisor
        let availBytes = max(0, sample.memoryTotalBytes - sample.memoryUsedBytes)
        self.memoryAvailableGB = Double(availBytes) / gbDivisor
        self.swapFileGB = Double(sample.swapUsedBytes) / gbDivisor
        self.memoryPressure = sample.memoryPressure

        // A Mac without a battery has none of these; the panel then leaves the battery out.
        self.batteryPercent = sample.batteryLevelPercent
        self.isChargingBattery = sample.isCharging
        self.isPluggedInPower = sample.isPluggedIn
        self.batteryCycleCount = sample.batteryCycleCount
        self.batteryHealthPercent = sample.batteryHealthPercent
        self.batteryTempCelsius = sample.batteryTemperatureCelsius

        self.uploadSpeedText = sample.uploadSpeedKBps.map(Self.formatSpeed)
        self.downloadSpeedText = sample.downloadSpeedKBps.map(Self.formatSpeed)
        self.totalUploadedText = sample.totalUploadedBytes.map {
            String(format: "Uploaded: %.2f GB".translated, locale: .current, Double(max(0, $0)) / 1_000_000_000.0)
        }
        self.totalDownloadedText = sample.totalDownloadedBytes.map {
            String(format: "Downloaded: %.2f GB".translated, locale: .current, Double(max(0, $0)) / 1_000_000_000.0)
        }

        // A sample with no rows for a list keeps the rows the panel has.
        if !sample.topMemoryConsumers.isEmpty {
            self.memoryConsumers = sample.topMemoryConsumers.map(Self.consumer)
        }
        if !sample.topCPUConsumers.isEmpty {
            self.cpuConsumers = sample.topCPUConsumers.map(Self.consumer)
        }
        self.hasSample = true
    }

    /// The share of the startup disk in use, nil until its space has been read.
    var storageUsedShare: Double? {
        guard let total = totalStorageGB, let available = availableStorageGB, total > 0 else { return nil }
        return min(1, max(0, (total - available) / total))
    }

    private static func consumer(_ item: TelemetryProcessConsumer) -> MenuBarPanelView.ConsumerProcess {
        MenuBarPanelView.ConsumerProcess(
            pid: item.id, name: item.name, bundlePath: item.bundlePath, cpuPercent: item.cpuPercent,
            memoryMB: item.memoryMB, isApp: item.isApp)
    }

    static func formatSpeed(kbps: Double) -> String {
        if kbps >= 1024.0 {
            let megabytes = String(format: "%.1f", locale: .current, kbps / 1024.0)
            return String(localized: "\(megabytes) MB/sec")
        }
        let kilobytes = max(0, Int(round(kbps)))
        return String(localized: "\(kilobytes) KB/sec")
    }

    /// `gigabytes` as "12.34 GB", or `notMeasured`.
    static func gigabytes(_ gigabytes: Double?) -> String {
        gigabytes.map { String(format: "%.2f GB", locale: .current, $0) } ?? notMeasured
    }

    /// `percent` as "12%", or `notMeasured`.
    static func percent(_ percent: Int?) -> String {
        percent.map { "\($0)%" } ?? notMeasured
    }

    /// The memory pressure's name, or `notMeasured`.
    static func pressure(_ pressure: MemoryPressure?) -> String {
        switch pressure {
        case .normal: return String(localized: "Normal")
        case .warning: return String(localized: "Warning")
        case .critical: return String(localized: "Critical")
        case nil: return notMeasured
        }
    }
}
