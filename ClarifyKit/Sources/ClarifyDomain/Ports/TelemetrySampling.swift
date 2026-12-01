import Foundation

/// Samples CPU, memory, disk and network for the Live Monitor screen and the menu bar panel.
public protocol TelemetrySampling: Sendable {
    func sampleCurrentTelemetry() -> SystemTelemetry

    /// A sample taken off the caller's actor.
    func sample() async -> SystemTelemetry
}

extension TelemetrySampling {
    @concurrent
    public func sample() async -> SystemTelemetry {
        sampleCurrentTelemetry()
    }
}
