import ClarifyDomain
import Foundation

/// The menu bar panel's telemetry reader, sampled one sample at a time off the main thread: the panel's refresh and
/// its Storage detail can ask at the same moment, and each sample still follows the last.
public actor SerialTelemetrySampler: TelemetrySampling {
    private let reader: any TelemetrySampling

    public init(_ reader: any TelemetrySampling) {
        self.reader = reader
    }

    /// A sample taken at once on the caller's thread, for the panel's first sample as it opens; the reader keeps its
    /// own state under a lock.
    public nonisolated func sampleCurrentTelemetry() -> SystemTelemetry {
        reader.sampleCurrentTelemetry()
    }

    public func sample() async -> SystemTelemetry {
        reader.sampleCurrentTelemetry()
    }
}
