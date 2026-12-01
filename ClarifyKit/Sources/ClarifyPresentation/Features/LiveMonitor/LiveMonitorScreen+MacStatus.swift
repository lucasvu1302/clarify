import ClarifyDomain
import SwiftUI

extension LiveMonitorScreen {
    // MARK: - 1. Top-Left Card: This Mac & 3-Ring Concentric Telemetry Gauge

    /// The startup disk's used and total gigabytes in `telemetry`, and the share of the bar the used part fills; nil
    /// before the first sample or when the disk could not be read (ADR-CLARIFY-2026-10-29-004).
    static func diskUsage(from telemetry: SystemTelemetry?) -> (usedGB: Int, totalGB: Int, fill: CGFloat)? {
        guard let stats = telemetry, stats.diskTotalBytes > 0 else { return nil }
        let used = max(stats.diskTotalBytes - stats.diskFreeBytes, 0)
        let fill = min(1, CGFloat(Double(used) / Double(stats.diskTotalBytes)))
        return (Int(Double(used) / 1_000_000_000.0), Int(Double(stats.diskTotalBytes) / 1_000_000_000.0), fill)
    }

    /// The CPU share the ring and its pill show: the load a second sample measured, never a reader's first sample,
    /// which covers the time since the Mac started (SH2).
    static func cpuFraction(from telemetry: SystemTelemetry?, isCurrent: Bool) -> CGFloat? {
        guard isCurrent, let telemetry else { return nil }
        return min(max(CGFloat(telemetry.cpuUsagePercent / 100.0), 0), 1)
    }

    /// The gauge's diameter and center in a card `width` points wide: the outer ring, its stroke and the pulse halo
    /// stay inside the card, whose corners clip what passes them (SH9).
    static func gaugeGeometry(cardWidth width: CGFloat, isCompact: Bool) -> (
        diameter: CGFloat, centerX: CGFloat, centerY: CGFloat
    ) {
        isCompact ? (116, width - 68, 76) : (200, width - 98, 114)
    }

    var macStatusCard: some View {
        let usage = Self.diskUsage(from: telemetry)
        let cpuFrac = Self.cpuFraction(from: telemetry, isCurrent: cpuIsCurrent)
        let memFrac = telemetry.flatMap { stats -> CGFloat? in
            guard stats.memoryTotalBytes > 0 else { return nil }
            return min(max(CGFloat(Double(stats.memoryUsedBytes) / Double(stats.memoryTotalBytes)), 0), 1)
        }
        let cardHeight: CGFloat = isExpandedRecommendations ? 152 : 294

        return ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [
                            Color(red: 0.07, green: 0.14, blue: 0.19).opacity(0.92),
                            Color(red: 0.05, green: 0.10, blue: 0.15).opacity(0.92),
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )

            GeometryReader { geo in
                let gauge = Self.gaugeGeometry(cardWidth: geo.size.width, isCompact: isExpandedRecommendations)
                let ringDiameter = gauge.diameter
                let ringCenterX = gauge.centerX
                let ringCenterY = gauge.centerY
                let badgeSize: CGFloat = isExpandedRecommendations ? 32 : 44

                ZStack {
                    RadialGradient(
                        colors: [
                            ModuleTheme.liveMonitor.primaryAccent.opacity(0.22),
                            Color.clear,
                        ],
                        center: .center,
                        startRadius: 6,
                        endRadius: ringDiameter * 0.68
                    )
                    .frame(width: ringDiameter * 1.35, height: ringDiameter * 1.35)
                    .position(x: ringCenterX, y: ringCenterY)

                    MacStatusWaveRingView(
                        diameter: ringDiameter,
                        isCompact: isExpandedRecommendations,
                        cpuFraction: cpuFrac,
                        memoryFraction: memFrac,
                        diskFraction: usage?.fill
                    )
                    .frame(width: ringDiameter * 1.35, height: ringDiameter * 1.35)
                    .position(x: ringCenterX, y: ringCenterY)

                    IconTileBadge(
                        symbol: "laptopcomputer",
                        primary: ModuleTheme.liveMonitor.primaryAccent,
                        secondary: ModuleTheme.liveMonitor.secondaryAccent,
                        size: badgeSize
                    )
                    .position(x: ringCenterX, y: ringCenterY)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))

            VStack(alignment: .leading, spacing: 0) {
                Text("This Mac")
                    .font(.system(size: 12.5, weight: .regular))
                    .foregroundColor(Color.white.opacity(0.68))

                Text(verbatim: telemetry?.deviceModelName ?? MenuBarTelemetryModel.notMeasured)
                    .font(.system(size: 21, weight: .semibold))
                    .foregroundColor(ModuleTheme.liveMonitor.primaryAccent)
                    .padding(.top, 4)

                if !isExpandedRecommendations {
                    VStack(alignment: .leading, spacing: 5) {
                        arcLegendPill(
                            color: Palette.hex(0x2DD4BF),
                            label: "CPU",
                            value: cpuFrac.map { "\(Int(round($0 * 100)))%" } ?? MenuBarTelemetryModel.notMeasured
                        )
                        arcLegendPill(
                            color: Palette.hex(0x3898FF),
                            label: "RAM",
                            value: memFrac.map { "\(Int(round($0 * 100)))%" } ?? MenuBarTelemetryModel.notMeasured
                        )
                    }
                    .padding(.top, 14)
                }

                Spacer()

                if !isExpandedRecommendations {
                    HStack(alignment: .firstTextBaseline) {
                        Text("Macintosh HD")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundColor(.white)

                        Spacer()

                        if let usage {
                            HStack(spacing: 0) {
                                Text("\(usage.usedGB) GB")
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundColor(Color.white.opacity(0.86))
                                Text(" of \(usage.totalGB) GB used")
                                    .font(.system(size: 12, weight: .regular))
                                    .foregroundColor(Color.white.opacity(0.56))
                            }
                        } else {
                            Text(verbatim: MenuBarTelemetryModel.notMeasured)
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundColor(Color.white.opacity(0.86))
                        }
                    }
                    .padding(.bottom, 10)
                    .transition(.opacity)

                    GeometryReader { barGeo in
                        ZStack(alignment: .leading) {
                            Capsule()
                                .fill(Color.white.opacity(0.14))
                                .frame(height: 6)

                            Capsule()
                                .fill(Palette.hex(0x8B64FF))
                                .frame(width: barGeo.size.width * (usage?.fill ?? 0), height: 6)
                        }
                    }
                    .frame(height: 6)
                    .transition(.opacity)
                }
            }
            .padding(20)
        }
        .frame(width: 304, height: cardHeight)
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Color.white.opacity(0.12), lineWidth: 1)
        )
    }

    private func arcLegendPill(color: Color, label: String, value: String) -> some View {
        HStack(spacing: 6) {
            Circle()
                .fill(color)
                .frame(width: 7, height: 7)
            Text(verbatim: label)
                .font(.system(size: 11, weight: .semibold))
                .foregroundColor(Color.white.opacity(0.68))
            Text(verbatim: value)
                .font(.system(size: 11, weight: .bold, design: .rounded))
                .foregroundColor(.white)
        }
    }
}
