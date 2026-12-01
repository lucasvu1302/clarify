import ClarifyDomain
import Darwin
import Foundation
import IOKit
import Testing

@testable import ClarifyData

@Suite("SystemTelemetryReader")
struct SystemTelemetryReaderTests {
    @Test func readsPlausibleNumbers() {
        let reader = SystemTelemetryReader()
        let first = reader.sampleCurrentTelemetry()
        let second = reader.sampleCurrentTelemetry()

        #expect((0...100).contains(first.cpuUsagePercent))
        #expect((0...100).contains(second.cpuUsagePercent))
        #expect(second.memoryTotalBytes == Int64(ProcessInfo.processInfo.physicalMemory))
        #expect(second.memoryUsedBytes > 0)
        #expect(second.diskTotalBytes > second.diskFreeBytes)
        #expect(second.uptimeSeconds > 0)
        if let battery = second.batteryLevelPercent {
            #expect((0...100).contains(battery))
        }
    }

    /// The menu bar panel samples one reader every 2 seconds, and the samples can come from more than one thread.
    @Test func oneReaderCanBeSampledFromTwoThreadsAtOnce() async {
        let reader = SystemTelemetryReader()
        await withTaskGroup(of: Void.self) { group in
            for _ in 0..<2 {
                group.addTask {
                    for _ in 0..<50 { _ = reader.sampleCurrentTelemetry() }
                }
            }
        }
        #expect((0...100).contains(reader.sampleCurrentTelemetry().cpuUsagePercent))
    }

    @Test func theBatteryTemperatureIsReadInEitherUnit() {
        #expect(SystemTelemetryReader.batteryExtras(from: ["Temperature": 3031]).temperatureCelsius == 30)
        #expect(SystemTelemetryReader.batteryExtras(from: ["Temperature": 1850]).temperatureCelsius == 18)
        #expect(SystemTelemetryReader.batteryExtras(from: ["Temperature": 0]).temperatureCelsius == nil)
        #expect(SystemTelemetryReader.batteryExtras(from: [:]).temperatureCelsius == nil)
    }

    @Test func theBatteryHealthIsTheChargeCapacityOverTheDesignCapacity() {
        func health(_ props: [String: Any]) -> Int? {
            SystemTelemetryReader.batteryExtras(from: props).healthPercent
        }
        #expect(health(["DesignCapacity": 5_000, "NominalChargeCapacity": 4_500]) == 90)
        // No floor: a worn battery shows what it holds (ADR-CLARIFY-2026-10-29-004).
        #expect(health(["DesignCapacity": 5_000, "NominalChargeCapacity": 2_000]) == 40)
        #expect(health(["DesignCapacity": 5_000, "NominalChargeCapacity": 6_000]) == 100)
        #expect(health(["DesignCapacity": 5_000, "AppleRawMaxCapacity": 4_000]) == 80)
        // A nominal capacity of 0 does not fall back to the raw one.
        #expect(health(["DesignCapacity": 5_000, "NominalChargeCapacity": 0, "AppleRawMaxCapacity": 4_000]) == nil)
        #expect(health(["DesignCapacity": 0, "NominalChargeCapacity": 4_500]) == nil)
        #expect(SystemTelemetryReader.batteryExtras(from: ["CycleCount": 123]).cycleCount == 123)
    }

    /// The five keys read one at a time give what the whole property dictionary gave, on this Mac's battery.
    @Test(.enabled(if: hasSmartBattery)) func theBatteryKeysAgreeWithTheWholePropertyCopy() {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
        defer { IOObjectRelease(service) }
        var copied: Unmanaged<CFMutableDictionary>?
        let all =
            IORegistryEntryCreateCFProperties(service, &copied, kCFAllocatorDefault, 0) == KERN_SUCCESS
            ? (copied?.takeRetainedValue() as? [String: Any] ?? [:]) : [:]
        let fromAll = SystemTelemetryReader.batteryExtras(from: all)
        let fromKeys = SystemTelemetryReader.batteryExtras(from: SystemTelemetryReader.readSmartBatteryProperties())
        #expect(fromKeys.cycleCount == fromAll.cycleCount)
        #expect(fromKeys.healthPercent == fromAll.healthPercent)
        #expect(fromKeys.temperatureCelsius == fromAll.temperatureCelsius)
        #expect(fromKeys.cycleCount != nil)
    }

    /// A model the reader does not know, such as the Mac16,8 of the Macs since 2022, is a Mac: never a MacBook Pro it
    /// may not be.
    @Test func theModelNameIsTheFamilyOfTheHardwareModel() {
        let names = [
            "MacBookPro18,3": "MacBook Pro", "MacBookAir10,1": "MacBook Air", "Macmini9,1": "Mac mini",
            "iMac21,1": "iMac", "MacPro7,1": "Mac Pro", "MacStudio1,1": "Mac Studio", "Mac14,2": "Mac",
            "Mac16,8": "Mac", "": "Mac",
        ]
        for (model, name) in names {
            #expect(SystemTelemetryReader.modelName(forHWModel: model) == name, "\(model)")
        }
    }

    @Test func theCPULoadComesFromTheTicksSinceTheLastReading() {
        var previous = host_cpu_load_info()
        previous.cpu_ticks = (100, 50, 200, 0)
        var current = host_cpu_load_info()
        current.cpu_ticks = (130, 60, 260, 0)
        let load = SystemTelemetryReader.cpuPercents(current: current, previous: previous)
        #expect(load.total == 40 && load.system == 10 && load.user == 30)

        // Without an earlier reading, the ticks since the Mac started.
        var sinceStart = host_cpu_load_info()
        sinceStart.cpu_ticks = (30, 10, 60, 0)
        let first = SystemTelemetryReader.cpuPercents(current: sinceStart, previous: nil)
        #expect(first.total == 40 && first.system == 10 && first.user == 30)

        let idle = SystemTelemetryReader.cpuPercents(current: previous, previous: previous)
        #expect(idle.total == 0 && idle.system == 0 && idle.user == 0)
    }

    /// A CPU busy for every tick between two readings, as while a build runs, is 100% busy: never a hair over, which
    /// adding the user and system shares one by one gave for 1 user and 23 system ticks.
    @Test func aCPUBusyForEveryTickIsAtMostFullyLoaded() {
        var previous = host_cpu_load_info()
        previous.cpu_ticks = (100, 50, 200, 0)
        var current = host_cpu_load_info()
        current.cpu_ticks = (101, 73, 200, 0)
        let load = SystemTelemetryReader.cpuPercents(current: current, previous: previous)
        #expect(load.total == 100)
        #expect(load.system + load.user <= 100.000_000_000_1)
    }

    @Test func theNetworkSpeedsComeFromTheBytesSinceTheLastSample() {
        let start = Date(timeIntervalSinceReferenceDate: 800_000_000)
        var baseline = SystemTelemetryReader.NetworkBaseline(bytesIn: 0, bytesOut: 0, time: start)

        // The first sample has nothing to measure from: no speed, rather than 0 KB/s.
        var speed = SystemTelemetryReader.throughput(totalIn: 1_000, totalOut: 500, at: start, since: &baseline)
        #expect(speed.downKBps == nil && speed.upKBps == nil)

        speed = SystemTelemetryReader.throughput(
            totalIn: 3_048, totalOut: 1_524, at: start.addingTimeInterval(2), since: &baseline)
        #expect(speed.downKBps == 1.0 && speed.upKBps == 0.5)

        // Within 0.1 s of the last sample: no speed, but the baseline moves.
        speed = SystemTelemetryReader.throughput(
            totalIn: 4_000, totalOut: 2_000, at: start.addingTimeInterval(2.05), since: &baseline)
        #expect(speed.downKBps == nil && speed.upKBps == nil)
        #expect(
            baseline
                == SystemTelemetryReader.NetworkBaseline(
                    bytesIn: 4_000, bytesOut: 2_000, time: start.addingTimeInterval(2.05)))

        // A counter that went down, as when an interface resets, measures nothing in its direction.
        speed = SystemTelemetryReader.throughput(
            totalIn: 3_000, totalOut: 3_024, at: start.addingTimeInterval(4.05), since: &baseline)
        #expect(speed.downKBps == nil)
        #expect(speed.upKBps == 0.5)
    }

    /// A volume whose free space cannot be read is not measured at all: never free space of 0, which would show the
    /// disk full.
    @Test func aVolumeWithoutItsFreeSpaceIsNotMeasured() {
        #expect(SystemTelemetryReader.diskCapacity(free: nil, total: 500) == (0, 0))
        #expect(SystemTelemetryReader.diskCapacity(free: 100, total: 500) == (100, 500))
    }

    /// The pressure is the level macOS reports in `kern.memorystatus_vm_pressure_level`, not a share of the memory used.
    @Test func theMemoryPressureIsTheLevelMacOSReports() {
        #expect(SystemTelemetryReader.memoryPressure(fromLevel: 1) == .normal)
        #expect(SystemTelemetryReader.memoryPressure(fromLevel: 2) == .warning)
        #expect(SystemTelemetryReader.memoryPressure(fromLevel: 4) == .critical)
        #expect(SystemTelemetryReader.memoryPressure(fromLevel: 0) == nil)
        #expect(SystemTelemetryReader.memoryPressure(fromLevel: 3) == nil)
    }

    /// Each process's CPU is the CPU time it used between two readings over the time between them; the CPU list is
    /// sorted by it and the memory list by footprint. A process read once, or a process ID that a new process took
    /// meanwhile, has no CPU measured and stays out of the CPU list.
    @Test func eachProcesssCPUComesFromItsCPUTimeSinceTheLastReading() {
        typealias Counters = SystemTelemetryReader.ProcessCounters
        let second: UInt64 = 1_000_000_000
        let previous: [Int32: Counters] = [
            10: Counters(pid: 10, startTime: 5, cpuTimeNs: 4 * second, footprintBytes: 100),
            11: Counters(pid: 11, startTime: 5, cpuTimeNs: 2 * second, footprintBytes: 900),
            12: Counters(pid: 12, startTime: 5, cpuTimeNs: 7 * second, footprintBytes: 500),
            13: Counters(pid: 13, startTime: 5, cpuTimeNs: 1 * second, footprintBytes: 300),
        ]
        let current = [
            Counters(pid: 10, startTime: 5, cpuTimeNs: 4 * second + second / 2, footprintBytes: 100),
            Counters(pid: 11, startTime: 5, cpuTimeNs: 2 * second + second / 10, footprintBytes: 900),
            Counters(pid: 12, startTime: 5, cpuTimeNs: 7 * second, footprintBytes: 500),
            // Pid 13 now belongs to a process that started later.
            Counters(pid: 13, startTime: 9, cpuTimeNs: second / 100, footprintBytes: 300),
            // Pid 14 was not there at the last reading.
            Counters(pid: 14, startTime: 6, cpuTimeNs: 3 * second, footprintBytes: 700),
        ]

        let top = SystemTelemetryReader.topConsumers(current, previous: previous, elapsedNs: second, limit: 3)

        #expect(top.byCPU.map(\.pid) == [10, 11, 12])
        #expect(top.byCPU.map(\.cpuPercent) == [50, 10, 0])
        #expect(top.byMemory.map(\.pid) == [11, 14, 12])
        #expect(top.byMemory.map(\.cpuPercent) == [10, nil, 0])
    }

    /// Without an earlier reading, no process has its CPU measured.
    @Test func noProcessHasItsCPUMeasuredOnTheFirstReading() {
        let current = [SystemTelemetryReader.ProcessCounters(pid: 10, startTime: 5, cpuTimeNs: 9, footprintBytes: 100)]
        let top = SystemTelemetryReader.topConsumers(current, previous: [:], elapsedNs: nil)
        #expect(top.byCPU.isEmpty)
        #expect(top.byMemory.map(\.cpuPercent) == [nil])
    }

    /// The reader lists processes whatever their kind, measures each one's CPU from the second sample on, and never
    /// gives one a share of the memory as its CPU.
    @Test func theSecondSampleMeasuresTheProcessesCPU() async throws {
        let reader = SystemTelemetryReader()
        let first = reader.sampleCurrentTelemetry()
        #expect(first.topCPUConsumers.isEmpty)
        #expect(!first.topMemoryConsumers.isEmpty)
        try await Task.sleep(for: .milliseconds(300))
        let second = reader.sampleCurrentTelemetry()
        #expect(!second.topCPUConsumers.isEmpty)
        #expect(second.topCPUConsumers.allSatisfy { $0.cpuPercent != nil })
        let cpu = second.topCPUConsumers.compactMap(\.cpuPercent)
        #expect(cpu == cpu.sorted(by: >))
    }
}

/// Whether this Mac has a battery the reader can read.
private let hasSmartBattery: Bool = {
    let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
    defer { if service != IO_OBJECT_NULL { IOObjectRelease(service) } }
    return service != IO_OBJECT_NULL
}()
