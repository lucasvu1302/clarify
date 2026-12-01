import AppKit
import ClarifyDomain
@preconcurrency import Darwin
import Foundation
import IOKit
import IOKit.ps

/// Hardware and system performance telemetry monitor backed by Darwin/Mach and IOKit APIs.
public final class SystemTelemetryReader: @unchecked Sendable {
    /// The readings the CPU load and the network speeds are measured from. More than one thread can sample one reader,
    /// so each is read and replaced under `lock`.
    private let lock = NSLock()
    private var previousCPULoad: host_cpu_load_info?
    private var networkBaseline = NetworkBaseline(bytesIn: 0, bytesOut: 0, time: Date())
    /// Each process's counters at the last sample, and when they were read, which its CPU is measured from.
    private var previousProcesses: [Int32: ProcessCounters] = [:]
    private var previousProcessesTime: UInt64?

    /// The Mac's model never changes, and the shell makes a reader on every body: it is read once per process, on the
    /// first sample.
    private static let deviceModelName = readDeviceModelName()

    /// The host port the CPU and memory statistics come from. Each `mach_host_self()` call adds a reference to the port
    /// that nothing gives back, so the reader asks once per process.
    private static let host = mach_host_self()

    public init() {}

    public func sampleCurrentTelemetry() -> SystemTelemetry {
        let cpu = readCPULoad()
        let mem = readMemoryStatistics()
        let (diskFree, diskTotal) = readDiskCapacity()
        let net = sampleNetworkThroughput()
        let battery = readBatteryMetrics()
        let uptime = ProcessInfo.processInfo.systemUptime
        let modelName = Self.deviceModelName
        let consumers = sampleTopConsumers()

        return SystemTelemetry(
            cpuUsagePercent: cpu.total,
            memoryUsedBytes: mem.used,
            memoryTotalBytes: mem.total,
            diskFreeBytes: diskFree,
            diskTotalBytes: diskTotal,
            batteryLevelPercent: battery.percent,
            isCharging: battery.isCharging,
            downloadSpeedKBps: net.downKBps,
            uploadSpeedKBps: net.upKBps,
            cpuSystemPercent: cpu.system,
            cpuUserPercent: cpu.user,
            memoryActiveBytes: mem.active,
            memoryWiredBytes: mem.wired,
            memoryCompressedBytes: mem.compressed,
            swapUsedBytes: mem.swapUsed,
            memoryPressure: Self.readMemoryPressure(),
            isPluggedIn: battery.isPluggedIn,
            batteryCycleCount: battery.cycleCount,
            batteryHealthPercent: battery.healthPercent,
            batteryTemperatureCelsius: battery.temperatureCelsius,
            totalDownloadedBytes: net.totalIn.map { Int64(bitPattern: $0) },
            totalUploadedBytes: net.totalOut.map { Int64(bitPattern: $0) },
            uptimeSeconds: uptime,
            deviceModelName: modelName,
            topMemoryConsumers: consumers.byMemory,
            topCPUConsumers: consumers.byCPU
        )
    }

    private func readCPULoad() -> (total: Double, system: Double, user: Double) {
        var cpuLoadInfo = host_cpu_load_info()
        var count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info>.size / MemoryLayout<integer_t>.size)

        let result = withUnsafeMutablePointer(to: &cpuLoadInfo) { ptr in
            ptr.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { intPtr in
                host_statistics(Self.host, HOST_CPU_LOAD_INFO, intPtr, &count)
            }
        }

        guard result == KERN_SUCCESS else { return (0, 0, 0) }

        let previous = lock.withLock {
            defer { previousCPULoad = cpuLoadInfo }
            return previousCPULoad
        }
        return Self.cpuPercents(current: cpuLoadInfo, previous: previous)
    }

    /// The CPU's total, system and user load in percent between two readings of its tick counters, or since the Mac
    /// started without an earlier reading.
    static func cpuPercents(
        current: host_cpu_load_info, previous: host_cpu_load_info?
    ) -> (total: Double, system: Double, user: Double) {
        let userTicks: Double
        let sysTicks: Double
        let idleTicks: Double
        let niceTicks: Double

        if let prev = previous {
            userTicks = Double(current.cpu_ticks.0 &- prev.cpu_ticks.0)
            sysTicks = Double(current.cpu_ticks.1 &- prev.cpu_ticks.1)
            idleTicks = Double(current.cpu_ticks.2 &- prev.cpu_ticks.2)
            niceTicks = Double(current.cpu_ticks.3 &- prev.cpu_ticks.3)
        } else {
            userTicks = Double(current.cpu_ticks.0)
            sysTicks = Double(current.cpu_ticks.1)
            idleTicks = Double(current.cpu_ticks.2)
            niceTicks = Double(current.cpu_ticks.3)
        }

        let total = userTicks + sysTicks + idleTicks + niceTicks
        guard total > 0 else { return (0, 0, 0) }
        let userPct = ((userTicks + niceTicks) / total) * 100.0
        let sysPct = (sysTicks / total) * 100.0
        // The busy ticks over all of them in one step: adding the two shares can come out a hair over 100%.
        let busyPct = ((userTicks + niceTicks + sysTicks) / total) * 100.0
        return (busyPct, sysPct, userPct)
    }

    private func readMemoryStatistics() -> (
        used: Int64, total: Int64, active: Int64, wired: Int64, compressed: Int64, swapUsed: Int64
    ) {
        var vmStats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.size / MemoryLayout<integer_t>.size)

        let result = withUnsafeMutablePointer(to: &vmStats) { ptr in
            ptr.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { intPtr in
                host_statistics64(Self.host, HOST_VM_INFO64, intPtr, &count)
            }
        }

        let totalRam = Int64(ProcessInfo.processInfo.physicalMemory)
        guard result == KERN_SUCCESS else {
            return (0, totalRam, 0, 0, 0, 0)
        }

        let pageSize = Int64(vm_kernel_page_size)
        let active = Int64(vmStats.active_count) * pageSize
        let wired = Int64(vmStats.wire_count) * pageSize
        let compressed = Int64(vmStats.compressor_page_count) * pageSize
        let used = active + wired + compressed

        var swapUsage = xsw_usage()
        var swapSize = MemoryLayout<xsw_usage>.size
        let swapUsed: Int64
        if sysctlbyname("vm.swapusage", &swapUsage, &swapSize, nil, 0) == 0 {
            swapUsed = Int64(swapUsage.xsu_used)
        } else {
            swapUsed = 0
        }

        return (used, totalRam, active, wired, compressed, swapUsed)
    }

    /// The memory pressure macOS reports, which any process may read; nil when it cannot be read.
    private static func readMemoryPressure() -> MemoryPressure? {
        var level: Int32 = 0
        var size = MemoryLayout<Int32>.size
        guard sysctlbyname("kern.memorystatus_vm_pressure_level", &level, &size, nil, 0) == 0 else { return nil }
        return memoryPressure(fromLevel: level)
    }

    /// The memory pressure for a level of `kern.memorystatus_vm_pressure_level`: 1 normal, 2 warning, 4 critical.
    static func memoryPressure(fromLevel level: Int32) -> MemoryPressure? {
        switch level {
        case 1: return .normal
        case 2: return .warning
        case 4: return .critical
        default: return nil
        }
    }

    private func readDiskCapacity() -> (free: Int64, total: Int64) {
        if let values = try? URL(fileURLWithPath: "/").resourceValues(forKeys: [
            .volumeAvailableCapacityForImportantUsageKey,
            .volumeAvailableCapacityKey,
            .volumeTotalCapacityKey,
        ]),
            let total = values.volumeTotalCapacity
        {
            return Self.diskCapacity(
                free: values.volumeAvailableCapacityForImportantUsage ?? values.volumeAvailableCapacity.map(Int64.init),
                total: total)
        }
        var stat = statvfs()
        guard statvfs("/", &stat) == 0 else { return (0, 0) }
        let blockSize = Int64(stat.f_frsize)
        let total = Int64(stat.f_blocks) * blockSize
        let free = Int64(stat.f_bavail) * blockSize
        return (free, total)
    }

    /// The startup volume's free and total space, or (0, 0), read as not measured, when either is missing: never a
    /// free space of 0 that would show the disk full.
    static func diskCapacity(free: Int64?, total: Int) -> (free: Int64, total: Int64) {
        guard let free else { return (0, 0) }
        return (free, Int64(total))
    }

    private func sampleNetworkThroughput() -> (
        downKBps: Double?, upKBps: Double?, totalIn: UInt64?, totalOut: UInt64?
    ) {
        var ifap: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifap) == 0, let first = ifap else { return (nil, nil, nil, nil) }
        defer { freeifaddrs(ifap) }

        var totalIn: UInt64 = 0
        var totalOut: UInt64 = 0

        var current: UnsafeMutablePointer<ifaddrs>? = first
        while let ptr = current {
            let flags = Int32(ptr.pointee.ifa_flags)
            if (flags & IFF_UP) != 0 && (flags & IFF_LOOPBACK) == 0 {
                let name = String(cString: ptr.pointee.ifa_name)
                if name.hasPrefix("en") {
                    if let data = ptr.pointee.ifa_data {
                        let networkData = data.assumingMemoryBound(to: if_data.self)
                        totalIn &+= UInt64(networkData.pointee.ifi_ibytes)
                        totalOut &+= UInt64(networkData.pointee.ifi_obytes)
                    }
                }
            }
            current = ptr.pointee.ifa_next
        }

        let now = Date()
        let speeds = lock.withLock {
            Self.throughput(totalIn: totalIn, totalOut: totalOut, at: now, since: &networkBaseline)
        }
        return (speeds.downKBps, speeds.upKBps, totalIn, totalOut)
    }

    /// The byte counters of the last network sample, and when it was taken.
    struct NetworkBaseline: Equatable {
        var bytesIn: UInt64
        var bytesOut: UInt64
        var time: Date
    }

    /// Download and upload speeds in KB/s since `baseline`, which then moves to this sample. The first sample, or one
    /// taken 0.1 s or less after the last, measures neither; a counter that went down, as when an interface resets,
    /// measures nothing in its direction.
    static func throughput(
        totalIn: UInt64, totalOut: UInt64, at now: Date, since baseline: inout NetworkBaseline
    ) -> (downKBps: Double?, upKBps: Double?) {
        let interval = now.timeIntervalSince(baseline.time)
        let measured = interval > 0.1 && baseline.bytesIn > 0
        let deltaIn: UInt64? = totalIn >= baseline.bytesIn ? totalIn - baseline.bytesIn : nil
        let deltaOut: UInt64? = totalOut >= baseline.bytesOut ? totalOut - baseline.bytesOut : nil
        baseline = NetworkBaseline(bytesIn: totalIn, bytesOut: totalOut, time: now)
        guard measured else { return (nil, nil) }
        return (deltaIn.map { (Double($0) / 1024.0) / interval }, deltaOut.map { (Double($0) / 1024.0) / interval })
    }

    private func readBatteryMetrics() -> (
        percent: Int?,
        isCharging: Bool?,
        isPluggedIn: Bool?,
        cycleCount: Int?,
        healthPercent: Int?,
        temperatureCelsius: Int?
    ) {
        var percent: Int?
        var isCharging: Bool?
        var isPluggedIn: Bool?

        if let blob = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
            let sources = IOPSCopyPowerSourcesList(blob)?.takeRetainedValue() as? [CFTypeRef]
        {
            for source in sources {
                if let desc = IOPSGetPowerSourceDescription(blob, source)?.takeUnretainedValue() as? [String: Any] {
                    if let cur = desc[kIOPSCurrentCapacityKey as String] as? Int,
                        let maxCap = desc[kIOPSMaxCapacityKey as String] as? Int,
                        maxCap > 0
                    {
                        percent = Int(round((Double(cur) / Double(maxCap)) * 100.0))
                    }
                    if let charging = desc[kIOPSIsChargingKey as String] as? Bool {
                        isCharging = charging
                    }
                    if let powerState = desc[kIOPSPowerSourceStateKey as String] as? String {
                        isPluggedIn = (powerState == kIOPSACPowerValue)
                    }
                    break
                }
            }
        }

        let extras = Self.batteryExtras(from: Self.readSmartBatteryProperties())
        return (percent, isCharging, isPluggedIn, extras.cycleCount, extras.healthPercent, extras.temperatureCelsius)
    }

    /// The AppleSmartBattery properties the reader uses.
    static let smartBatteryKeys = [
        "CycleCount", "Temperature", "DesignCapacity", "NominalChargeCapacity", "AppleRawMaxCapacity",
    ]

    /// Those properties of the AppleSmartBattery service, read one at a time rather than copying all of them; none on a
    /// Mac without a battery.
    static func readSmartBatteryProperties() -> [String: Any] {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
        guard service != IO_OBJECT_NULL else { return [:] }
        defer { IOObjectRelease(service) }
        var properties: [String: Any] = [:]
        for key in smartBatteryKeys {
            if let value = IORegistryEntryCreateCFProperty(service, key as CFString, kCFAllocatorDefault, 0)?
                .takeRetainedValue()
            {
                properties[key] = value
            }
        }
        return properties
    }

    /// The cycle count, health and temperature in AppleSmartBattery's properties.
    static func batteryExtras(
        from props: [String: Any]
    ) -> (cycleCount: Int?, healthPercent: Int?, temperatureCelsius: Int?) {
        let cycleCount = props["CycleCount"] as? Int
        var healthPercent: Int?
        var temperatureCelsius: Int?
        if let tempRaw = props["Temperature"] as? Int, tempRaw > 0 {
            // AppleSmartBattery reports temperature in centi-Kelvin or deci-Celsius depending on platform
            if tempRaw > 2000 {
                temperatureCelsius = Int(round((Double(tempRaw) / 10.0) - 273.15))
            } else {
                temperatureCelsius = tempRaw / 100
            }
        }
        if let designCap = props["DesignCapacity"] as? Int, designCap > 0 {
            let nominalCap =
                (props["NominalChargeCapacity"] as? Int)
                ?? (props["AppleRawMaxCapacity"] as? Int)
            // At most 100%, as macOS shows a battery's maximum capacity; no floor.
            if let nominalCap, nominalCap > 0 {
                healthPercent = min(100, Int(round((Double(nominalCap) / Double(designCap)) * 100.0)))
            }
        }
        return (cycleCount, healthPercent, temperatureCelsius)
    }

    private static func readDeviceModelName() -> String {
        var size: Int = 0
        guard sysctlbyname("hw.model", nil, &size, nil, 0) == 0, size > 1 else {
            return "Mac"
        }
        var buffer = [UInt8](repeating: 0, count: size)
        guard sysctlbyname("hw.model", &buffer, &size, nil, 0) == 0 else {
            return "Mac"
        }
        return modelName(forHWModel: String(decoding: buffer.prefix { $0 != 0 }, as: UTF8.self))
    }

    /// The family name for a `hw.model` identifier such as MacBookAir10,1, and Mac for one it does not know, such as
    /// the Mac16,8 that every Mac since 2022 has whatever its family.
    static func modelName(forHWModel raw: String) -> String {
        if raw.hasPrefix("MacBookPro") { return "MacBook Pro" }
        if raw.hasPrefix("MacBookAir") { return "MacBook Air" }
        if raw.hasPrefix("Macmini") { return "Mac mini" }
        if raw.hasPrefix("iMac") { return "iMac" }
        if raw.hasPrefix("MacPro") { return "Mac Pro" }
        if raw.hasPrefix("MacStudio") { return "Mac Studio" }
        return "Mac"
    }

    /// One process's counters as libproc reports them: when it started and the CPU time it used, both in nanoseconds,
    /// and its memory footprint.
    struct ProcessCounters: Equatable {
        let pid: Int32
        let startTime: UInt64
        let cpuTimeNs: UInt64
        let footprintBytes: UInt64
    }

    /// What one process uses: its memory footprint and its share of one CPU core, nil when it was not measured.
    struct ProcessUsage: Equatable {
        let pid: Int32
        let footprintBytes: UInt64
        let cpuPercent: Double?
    }

    /// The `limit` processes with the largest memory footprint, and the `limit` that used the most CPU in the
    /// `elapsedNs` since `previous` was read, each the most first.
    /// A process's CPU is the CPU time it used since `previous` over `elapsedNs`; a process not in `previous`, or whose
    /// ID a process that started later now has, has none measured and stays out of the CPU list.
    static func topConsumers(
        _ processes: [ProcessCounters], previous: [Int32: ProcessCounters], elapsedNs: UInt64?, limit: Int = 5
    ) -> (byMemory: [ProcessUsage], byCPU: [ProcessUsage]) {
        let usages = processes.map { process in
            var cpuPercent: Double?
            if let elapsedNs, elapsedNs > 0, let before = previous[process.pid], before.startTime == process.startTime,
                process.cpuTimeNs >= before.cpuTimeNs
            {
                cpuPercent = Double(process.cpuTimeNs - before.cpuTimeNs) * 100 / Double(elapsedNs)
            }
            return ProcessUsage(pid: process.pid, footprintBytes: process.footprintBytes, cpuPercent: cpuPercent)
        }
        // The lower process ID first among equals, so the order does not change from one sample to the next.
        let byMemory = usages.sorted { ($0.footprintBytes, $1.pid) > ($1.footprintBytes, $0.pid) }
        let byCPU = usages.filter { $0.cpuPercent != nil }
            .sorted { ($0.cpuPercent ?? 0, $1.pid) > ($1.cpuPercent ?? 0, $0.pid) }
        return (Array(byMemory.prefix(limit)), Array(byCPU.prefix(limit)))
    }

    /// The Mach clock's ticks, which libproc counts CPU and start times in, to nanoseconds.
    private static let timebase: mach_timebase_info_data_t = {
        var info = mach_timebase_info_data_t()
        mach_timebase_info(&info)
        return info
    }()

    private static func nanoseconds(_ ticks: UInt64) -> UInt64 {
        let numer = UInt64(timebase.numer)
        let denom = UInt64(max(timebase.denom, 1))
        return ticks / denom * numer + (ticks % denom) * numer / denom
    }

    /// The counters of every process libproc lists and gives this user the usage of; the others are left out.
    static func readProcessCounters() -> [ProcessCounters] {
        let size = proc_listpids(UInt32(PROC_ALL_PIDS), 0, nil, 0)
        guard size > 0 else { return [] }
        var pids = [pid_t](repeating: 0, count: Int(size) / MemoryLayout<pid_t>.stride + 32)
        let filled = pids.withUnsafeMutableBytes { buffer in
            proc_listpids(UInt32(PROC_ALL_PIDS), 0, buffer.baseAddress, Int32(buffer.count))
        }
        guard filled > 0 else { return [] }
        var counters: [ProcessCounters] = []
        counters.reserveCapacity(pids.count)
        for pid in pids.prefix(min(pids.count, Int(filled) / MemoryLayout<pid_t>.stride)) where pid > 0 {
            var usage = rusage_info_v4()
            let result = withUnsafeMutablePointer(to: &usage) { pointer in
                pointer.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { rusagePointer in
                    proc_pid_rusage(pid, RUSAGE_INFO_V4, rusagePointer)
                }
            }
            guard result == 0 else { continue }
            counters.append(
                ProcessCounters(
                    pid: pid, startTime: nanoseconds(usage.ri_proc_start_abstime),
                    cpuTimeNs: nanoseconds(usage.ri_user_time &+ usage.ri_system_time),
                    footprintBytes: usage.ri_phys_footprint))
        }
        return counters
    }

    /// The path of the program `pid` runs, nil when libproc does not give it.
    private static func programPath(of pid: Int32) -> String? {
        var buffer = [UInt8](repeating: 0, count: 4 * Int(MAXPATHLEN))
        let length = proc_pidpath(pid, &buffer, UInt32(buffer.count))
        guard length > 0 else { return nil }
        return String(decoding: buffer.prefix(Int(length)), as: UTF8.self)
    }

    /// A consumer row: an app with its name and bundle, which Clarify can ask to quit, or another process with its
    /// program's name and path.
    private static func consumer(
        _ usage: ProcessUsage, apps: [Int32: (name: String, bundlePath: String?)]
    ) -> TelemetryProcessConsumer {
        let memoryMB = Double(usage.footprintBytes) / (1024.0 * 1024.0)
        let path = programPath(of: usage.pid)
        if let app = apps[usage.pid] {
            return TelemetryProcessConsumer(
                id: usage.pid, name: app.name, bundlePath: app.bundlePath ?? path ?? "", memoryMB: memoryMB,
                cpuPercent: usage.cpuPercent, isApp: true)
        }
        let name = path.map { URL(fileURLWithPath: $0).lastPathComponent } ?? String(usage.pid)
        return TelemetryProcessConsumer(
            id: usage.pid, name: name, bundlePath: path ?? "", memoryMB: memoryMB, cpuPercent: usage.cpuPercent,
            isApp: false)
    }

    /// The processes using the most memory, and those that used the most CPU since the last sample, at most five of
    /// each. The baseline moves to this sample under `lock`, so one reader can be sampled from more than one thread.
    private func sampleTopConsumers() -> (byMemory: [TelemetryProcessConsumer], byCPU: [TelemetryProcessConsumer]) {
        let processes = Self.readProcessCounters()
        let now = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
        let top = lock.withLock {
            defer {
                previousProcesses = Dictionary(processes.map { ($0.pid, $0) }, uniquingKeysWith: { first, _ in first })
                previousProcessesTime = now
            }
            let elapsed = previousProcessesTime.map { now > $0 ? now - $0 : 0 }
            return Self.topConsumers(processes, previous: previousProcesses, elapsedNs: elapsed)
        }
        var apps: [Int32: (name: String, bundlePath: String?)] = [:]
        for app in NSWorkspace.shared.runningApplications
        where app.activationPolicy == .regular || app.activationPolicy == .accessory {
            if let name = app.localizedName, !name.isEmpty {
                apps[app.processIdentifier] = (name, app.bundleURL?.path)
            }
        }
        return (
            top.byMemory.map { Self.consumer($0, apps: apps) }, top.byCPU.map { Self.consumer($0, apps: apps) }
        )
    }
}
