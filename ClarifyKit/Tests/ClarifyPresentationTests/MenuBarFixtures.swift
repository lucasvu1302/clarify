import AppKit
import ClarifyDomain
import Foundation

/// A telemetry sample with fixed values: 42.4% CPU, 8 of 16 GiB of memory used, 1 GiB of swap, no battery, 2048 KB/s up
/// and 300 KB/s down, and three consumers whose processes do not exist, so no test can quit a real one: A uses the
/// most memory and B the most CPU.
nonisolated enum MenuBarFixtures {
    static let gibibyte: Int64 = 1_073_741_824
    static let consumerPath = "/System/Applications/Calculator.app"
    /// Where the Network detail's Test speed button was, in the 888 × 708 panel from its bottom left.
    static let formerSpeedTestButton = NSPoint(x: 99, y: 708 - 298)
    /// The footer's Screen Cleaning Mode and Menu Settings buttons, in the 432 × 708 panel from its bottom left.
    static let screenCleaningButton = NSPoint(x: 358, y: 708 - 515)
    static let menuSettingsButton = NSPoint(x: 394, y: 708 - 515)
    /// The first Top Consumers row's Quit button in the CPU detail, in the 888 × 708 panel from its bottom left.
    static let firstQuitButton = NSPoint(x: 420, y: 286)
    /// Macintosh HD's and Memory's Open buttons, in the 432 × 708 panel from its bottom left.
    static let storageOpenButton = NSPoint(x: 180, y: 464)
    static let memoryOpenButton = NSPoint(x: 380, y: 464)
    /// The Protection card, which opens Protection, in the 432 × 708 panel from its bottom left.
    static let protectionCard = NSPoint(x: 216, y: 708 - 126)
    /// The Storage detail's Open Checkup, in the middle of its ring, in the 888 × 708 panel from its bottom left.
    static let checkupOpenButton = NSPoint(x: 126, y: 530)
    /// The Memory detail's Open Performance and the Storage detail's Open Trash, in the 888 × 708 panel from its bottom
    /// left.
    static let memoryDetailOpenButton = NSPoint(x: 126, y: 522)
    static let trashOpenButton = NSPoint(x: 172, y: 320)

    static let sample = SystemTelemetry(
        cpuUsagePercent: 42.4, memoryUsedBytes: 8 * gibibyte, memoryTotalBytes: 16 * gibibyte, diskFreeBytes: 1,
        diskTotalBytes: 2, batteryLevelPercent: nil, isCharging: nil, downloadSpeedKBps: 300, uploadSpeedKBps: 2_048,
        cpuSystemPercent: 12, cpuUserPercent: 30, memoryActiveBytes: 5 * gibibyte, memoryWiredBytes: 2 * gibibyte,
        memoryCompressedBytes: gibibyte, swapUsedBytes: gibibyte, memoryPressure: .warning,
        totalDownloadedBytes: 3_000_000_000, totalUploadedBytes: 1_000_000_000, uptimeSeconds: 5 * 3_600 + 7 * 60,
        deviceModelName: "MacBook Pro",
        topMemoryConsumers: [consumerA, consumerB, consumerC], topCPUConsumers: [consumerB, consumerC, consumerA])

    static let consumerA = TelemetryProcessConsumer(
        id: 999_901, name: "A", bundlePath: consumerPath, memoryMB: 300, cpuPercent: 5)
    static let consumerB = TelemetryProcessConsumer(
        id: 999_902, name: "B", bundlePath: consumerPath, memoryMB: 200, cpuPercent: 40)
    static let consumerC = TelemetryProcessConsumer(
        id: 999_903, name: "C", bundlePath: consumerPath, memoryMB: 100, cpuPercent: 20)
}
