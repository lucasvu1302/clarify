import ClarifyDomain
import Foundation
import Testing

@testable import ClarifyData

/// The menu bar panel's sampler takes one sample at a time, off the main thread.
@Suite("Serial telemetry sampler")
struct SerialTelemetrySamplerTests {
    /// Counts the samples in progress at once, each taking a few milliseconds.
    private final class SlowReader: TelemetrySampling, @unchecked Sendable {
        private let lock = NSLock()
        private var inProgress = 0
        private var mostAtOnce = 0
        private var onMainThread: [Bool] = []

        var largestOverlap: Int { lock.withLock { mostAtOnce } }
        var samplesOnMainThread: [Bool] { lock.withLock { onMainThread } }

        func sampleCurrentTelemetry() -> SystemTelemetry {
            let main = Thread.isMainThread
            lock.withLock {
                inProgress += 1
                mostAtOnce = max(mostAtOnce, inProgress)
                onMainThread.append(main)
            }
            usleep(2_000)
            lock.withLock { inProgress -= 1 }
            return SystemTelemetry(
                cpuUsagePercent: 1, memoryUsedBytes: 1, memoryTotalBytes: 2, diskFreeBytes: 1, diskTotalBytes: 2,
                batteryLevelPercent: nil, isCharging: nil, downloadSpeedKBps: 0, uploadSpeedKBps: 0)
        }
    }

    @Test func samplesAskedForAtOnceAreTakenOneAfterAnother() async {
        let reader = SlowReader()
        let sampler = SerialTelemetrySampler(reader)
        await withTaskGroup(of: Void.self) { group in
            for _ in 0..<50 {
                group.addTask { _ = await sampler.sample() }
            }
        }
        #expect(reader.samplesOnMainThread.count == 50)
        #expect(reader.largestOverlap == 1)
    }

    @Test @MainActor func aSampleAskedForOnTheMainActorIsTakenOffIt() async {
        let reader = SlowReader()
        let sampler = SerialTelemetrySampler(reader)
        _ = await sampler.sample()
        _ = sampler.sampleCurrentTelemetry()
        #expect(reader.samplesOnMainThread == [false, true])
    }

    /// Fifty samples of the real reader asked for at once all finish.
    @Test func manySamplesOfTheRealReaderFinish() async {
        let sampler = SerialTelemetrySampler(SystemTelemetryReader())
        let totals = await withTaskGroup(of: Int64.self) { group in
            for _ in 0..<50 {
                group.addTask { await sampler.sample().memoryTotalBytes }
            }
            return await group.reduce(into: [Int64]()) { $0.append($1) }
        }
        #expect(totals.count == 50)
        #expect(totals.allSatisfy { $0 > 0 })
    }
}
