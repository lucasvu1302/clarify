import Foundation

/// How hard macOS finds it to keep memory free, as it reports the pressure level.
public enum MemoryPressure: Sendable, Equatable {
    case normal
    case warning
    case critical
}

public struct TelemetryProcessConsumer: Sendable, Identifiable, Equatable {
    public let id: Int32
    public let name: String
    /// The app's bundle, or the program's file for a process that is no app: what the row's icon is drawn from.
    public let bundlePath: String
    public let memoryMB: Double
    /// The share of one CPU core the process used since the last sample, nil for a process seen for the first time.
    public let cpuPercent: Double?
    /// Whether the process is an app, which Clarify can ask to quit.
    public let isApp: Bool

    public init(
        id: Int32, name: String, bundlePath: String, memoryMB: Double, cpuPercent: Double?, isApp: Bool = true
    ) {
        self.id = id
        self.name = name
        self.bundlePath = bundlePath
        self.memoryMB = memoryMB
        self.cpuPercent = cpuPercent
        self.isApp = isApp
    }
}

public struct SystemTelemetry: Sendable {
    public let cpuUsagePercent: Double
    public let cpuSystemPercent: Double
    public let cpuUserPercent: Double
    public let memoryUsedBytes: Int64
    public let memoryTotalBytes: Int64
    public let memoryActiveBytes: Int64
    public let memoryWiredBytes: Int64
    public let memoryCompressedBytes: Int64
    public let swapUsedBytes: Int64
    /// The memory pressure macOS reports, nil when it could not be read.
    public let memoryPressure: MemoryPressure?
    public let diskFreeBytes: Int64
    public let diskTotalBytes: Int64
    public let batteryLevelPercent: Int?
    public let isCharging: Bool?
    public let isPluggedIn: Bool?
    public let batteryCycleCount: Int?
    public let batteryHealthPercent: Int?
    public let batteryTemperatureCelsius: Int?
    /// The network's speeds since the last sample, nil for the first sample or one taken too soon after it.
    public let downloadSpeedKBps: Double?
    public let uploadSpeedKBps: Double?
    /// The bytes received and sent since the Mac started, nil when the network's counters could not be read.
    public let totalDownloadedBytes: Int64?
    public let totalUploadedBytes: Int64?
    public let uptimeSeconds: TimeInterval
    public let deviceModelName: String
    /// The processes using the most memory, the most first.
    public let topMemoryConsumers: [TelemetryProcessConsumer]
    /// The processes that used the most CPU since the last sample, the most first.
    public let topCPUConsumers: [TelemetryProcessConsumer]

    public init(
        cpuUsagePercent: Double,
        memoryUsedBytes: Int64,
        memoryTotalBytes: Int64,
        diskFreeBytes: Int64,
        diskTotalBytes: Int64,
        batteryLevelPercent: Int?,
        isCharging: Bool?,
        downloadSpeedKBps: Double?,
        uploadSpeedKBps: Double?,
        cpuSystemPercent: Double = 0,
        cpuUserPercent: Double = 0,
        memoryActiveBytes: Int64 = 0,
        memoryWiredBytes: Int64 = 0,
        memoryCompressedBytes: Int64 = 0,
        swapUsedBytes: Int64 = 0,
        memoryPressure: MemoryPressure? = nil,
        isPluggedIn: Bool? = nil,
        batteryCycleCount: Int? = nil,
        batteryHealthPercent: Int? = nil,
        batteryTemperatureCelsius: Int? = nil,
        totalDownloadedBytes: Int64? = 0,
        totalUploadedBytes: Int64? = 0,
        uptimeSeconds: TimeInterval = 0,
        deviceModelName: String = "Mac",
        topMemoryConsumers: [TelemetryProcessConsumer] = [],
        topCPUConsumers: [TelemetryProcessConsumer] = []
    ) {
        self.cpuUsagePercent = cpuUsagePercent
        self.cpuSystemPercent = cpuSystemPercent
        self.cpuUserPercent = cpuUserPercent
        self.memoryUsedBytes = memoryUsedBytes
        self.memoryTotalBytes = memoryTotalBytes
        self.memoryActiveBytes = memoryActiveBytes
        self.memoryWiredBytes = memoryWiredBytes
        self.memoryCompressedBytes = memoryCompressedBytes
        self.swapUsedBytes = swapUsedBytes
        self.memoryPressure = memoryPressure
        self.diskFreeBytes = diskFreeBytes
        self.diskTotalBytes = diskTotalBytes
        self.batteryLevelPercent = batteryLevelPercent
        self.isCharging = isCharging
        self.isPluggedIn = isPluggedIn
        self.batteryCycleCount = batteryCycleCount
        self.batteryHealthPercent = batteryHealthPercent
        self.batteryTemperatureCelsius = batteryTemperatureCelsius
        self.downloadSpeedKBps = downloadSpeedKBps
        self.uploadSpeedKBps = uploadSpeedKBps
        self.totalDownloadedBytes = totalDownloadedBytes
        self.totalUploadedBytes = totalUploadedBytes
        self.uptimeSeconds = uptimeSeconds
        self.deviceModelName = deviceModelName
        self.topMemoryConsumers = topMemoryConsumers
        self.topCPUConsumers = topCPUConsumers
    }

    public var memoryUsedPercent: Double {
        guard memoryTotalBytes > 0 else { return 0 }
        return (Double(memoryUsedBytes) / Double(memoryTotalBytes)) * 100.0
    }

    public var diskUsedPercent: Double {
        guard diskTotalBytes > 0 else { return 0 }
        let used = diskTotalBytes - diskFreeBytes
        return (Double(used) / Double(diskTotalBytes)) * 100.0
    }

    public var formattedUptime: String {
        let totalMinutes = Int(uptimeSeconds / 60)
        let days = totalMinutes / (60 * 24)
        let hours = (totalMinutes % (60 * 24)) / 60
        let minutes = totalMinutes % 60
        if days > 0 {
            return String(localized: "\(days)d \(hours)h")
        } else if hours > 0 {
            return String(localized: "\(hours)h \(minutes)m")
        } else {
            return String(localized: "\(minutes)m")
        }
    }
}
