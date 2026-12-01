import AppKit
import ClarifyDomain
import SwiftUI

// The Memory, CPU and Network details, shown beside the main panel.

extension MenuBarPanelView {
    // 3. Memory Detail Panel
    struct MemoryDetailView: View {
        let telemetry: MenuBarTelemetryModel
        let consumerIcons: FileIconCache
        let openUpkeep: () -> Void
        let quit: (ConsumerProcess) -> Void

        var body: some View {
            VStack(alignment: .leading, spacing: 14) {
                Text("Memory")
                    .font(.system(size: 20, weight: .bold))
                    .foregroundColor(.white)

                HStack(spacing: 24) {
                    ZStack {
                        Circle()
                            .fill(Color.white.opacity(0.05))
                            .frame(width: 152, height: 152)

                        Circle()
                            .stroke(Color.white.opacity(0.10), lineWidth: 22)

                        // Active, wired and compressed memory, each its share of the whole
                        ForEach(Array(Self.arcs(telemetry).enumerated()), id: \.offset) { _, arc in
                            Circle()
                                .trim(from: arc.from, to: arc.to)
                                .stroke(arc.color, style: StrokeStyle(lineWidth: 22, lineCap: .butt))
                                .rotationEffect(.degrees(-90))
                        }

                        VStack(spacing: 3) {
                            Text(verbatim: MenuBarTelemetryModel.gigabytes(telemetry.memoryAvailableGB))
                                .font(.system(size: 20, weight: .bold))
                                .foregroundColor(.white)
                            if let total = telemetry.memoryTotalGB {
                                Text(verbatim: String(localized: "of \(total) GB available"))
                                    .font(.system(size: 11))
                                    .foregroundColor(Color.white.opacity(0.70))
                            }
                            Button {
                                openUpkeep()
                            } label: {
                                Text("Open Upkeep")
                                    .font(.system(size: 12.5, weight: .bold))
                                    .foregroundColor(Color(red: 0.34, green: 0.80, blue: 1.0))
                                    .padding(.top, 3)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .frame(width: 184, height: 184)
                    .padding(.leading, 8)

                    VStack(alignment: .leading, spacing: 10) {
                        LegendRowView(
                            color: Self.activeColor, name: "Active",
                            size: MenuBarTelemetryModel.gigabytes(telemetry.memoryActiveGB))
                        LegendRowView(
                            color: Self.wiredColor, name: "Wired",
                            size: MenuBarTelemetryModel.gigabytes(telemetry.memoryWiredGB))
                        LegendRowView(
                            color: Self.compressedColor, name: "Compressed",
                            size: MenuBarTelemetryModel.gigabytes(telemetry.memoryCompressedGB))
                        LegendRowView(
                            color: Color(white: 0.94), name: "Available",
                            size: MenuBarTelemetryModel.gigabytes(telemetry.memoryAvailableGB))
                    }
                    Spacer()
                }
                .padding(.vertical, 6)

                // Pressure & Swap File 2-Column Cards
                HStack(spacing: 12) {
                    DetailInfoCardView(
                        sfSymbol: "gauge.with.dots.needle.33percent",
                        title: "Pressure",
                        value: MenuBarTelemetryModel.pressure(telemetry.memoryPressure),
                        bodyText: "How hard macOS works to keep memory free, as it reports it."
                    )

                    DetailInfoCardView(
                        sfSymbol: "memorychip",
                        title: "Swap File",
                        value: MenuBarTelemetryModel.gigabytes(telemetry.swapFileGB),
                        bodyText: "Disk space macOS uses as memory when RAM runs short."
                    )
                }

                // Top Consumers: the processes using the most memory
                TopConsumersView(
                    consumers: telemetry.memoryConsumers, usage: .memory, consumerIcons: consumerIcons, quit: quit)

                Spacer(minLength: 0)
            }
            .padding(20)
            .background(menuPanelWindowBackground)
        }

        static let activeColor = Color(red: 0.22, green: 0.88, blue: 0.78)
        static let wiredColor = Color(red: 0.44, green: 0.52, blue: 1.0)
        static let compressedColor = Color(red: 0.88, green: 0.42, blue: 0.94)

        /// The ring's arcs: active, wired and compressed memory one after the other, each its share of the memory;
        /// none until a sample has measured them.
        static func arcs(_ telemetry: MenuBarTelemetryModel) -> [(from: CGFloat, to: CGFloat, color: Color)] {
            guard let total = telemetry.memoryTotalGB, total > 0, let active = telemetry.memoryActiveGB,
                let wired = telemetry.memoryWiredGB, let compressed = telemetry.memoryCompressedGB
            else { return [] }
            var arcs: [(from: CGFloat, to: CGFloat, color: Color)] = []
            var start: CGFloat = 0
            for (gigabytes, color) in [(active, activeColor), (wired, wiredColor), (compressed, compressedColor)] {
                let end = min(1, start + CGFloat(gigabytes / Double(total)))
                arcs.append((start, end, color))
                start = end
            }
            return arcs
        }
    }

    // 4. CPU Detail Panel
    struct CPUDetailView: View {
        let telemetry: MenuBarTelemetryModel
        let consumerIcons: FileIconCache
        let quit: (ConsumerProcess) -> Void

        var body: some View {
            // Read here rather than while the chart draws, so a new point always redraws the view.
            let cpuHistoryPoints = telemetry.cpuHistoryPoints
            VStack(alignment: .leading, spacing: 14) {
                Text("CPU")
                    .font(.system(size: 20, weight: .bold))
                    .foregroundColor(.white)

                // Live CPU Waveform Chart + 3 Load Groups (System / User / Available)
                VStack(spacing: 12) {
                    ZStack(alignment: .bottom) {
                        Canvas { context, size in
                            let step: CGFloat = 16
                            var grid = Path()
                            var x: CGFloat = 0
                            while x <= size.width {
                                grid.move(to: CGPoint(x: x, y: 0))
                                grid.addLine(to: CGPoint(x: x, y: size.height))
                                x += step
                            }
                            var y: CGFloat = 0
                            while y <= size.height {
                                grid.move(to: CGPoint(x: 0, y: y))
                                grid.addLine(to: CGPoint(x: size.width, y: y))
                                y += step
                            }
                            context.stroke(grid, with: .color(Color.white.opacity(0.07)), lineWidth: 0.6)

                            // The loads measured so far, the newest at the right edge, one step apart.
                            let pts = cpuHistoryPoints
                            guard pts.count >= 2 else { return }
                            let stepX = size.width / CGFloat(MenuBarTelemetryModel.cpuHistoryLength - 1)
                            let firstX = size.width - CGFloat(pts.count - 1) * stepX
                            var area = Path()
                            var strokePath = Path()
                            for i in 0..<pts.count {
                                let px = firstX + CGFloat(i) * stepX
                                let py = size.height * (1.0 - pts[i] * 0.85)
                                if i == 0 {
                                    area.move(to: CGPoint(x: px, y: size.height))
                                    area.addLine(to: CGPoint(x: px, y: py))
                                    strokePath.move(to: CGPoint(x: px, y: py))
                                } else {
                                    area.addLine(to: CGPoint(x: px, y: py))
                                    strokePath.addLine(to: CGPoint(x: px, y: py))
                                }
                            }
                            area.addLine(to: CGPoint(x: size.width, y: size.height))
                            area.closeSubpath()

                            context.fill(
                                area,
                                with: .linearGradient(
                                    Gradient(colors: [
                                        Color(red: 0.98, green: 0.48, blue: 0.42).opacity(0.42), Color.clear,
                                    ]
                                    ),
                                    startPoint: CGPoint(x: 0, y: 0),
                                    endPoint: CGPoint(x: 0, y: size.height)
                                )
                            )
                            context.stroke(
                                strokePath, with: .color(Color(red: 1.0, green: 0.46, blue: 0.40)), lineWidth: 2.0)
                        }
                        .frame(height: 122)
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .strokeBorder(Color.white.opacity(0.12), lineWidth: 1)
                        )
                    }

                    HStack(spacing: 12) {
                        CPULoadPillView(
                            color: Color(red: 1.0, green: 0.42, blue: 0.40), title: "System",
                            value: MenuBarTelemetryModel.percent(telemetry.cpuSystemPercent))
                        CPULoadPillView(
                            color: Color(red: 0.44, green: 0.52, blue: 1.0), title: "User",
                            value: MenuBarTelemetryModel.percent(telemetry.cpuUserPercent))
                        CPULoadPillView(
                            color: Color(white: 0.92), title: "Available",
                            value: MenuBarTelemetryModel.percent(telemetry.cpuLoadPercent.map { max(0, 100 - $0) }))
                    }
                }

                // Uptime Card
                HStack(spacing: 12) {
                    DetailInfoCardView(
                        sfSymbol: "clock.fill",
                        title: "Uptime",
                        value: telemetry.uptimeText ?? MenuBarTelemetryModel.notMeasured,
                        bodyText: "The time since this Mac last started."
                    )
                }

                // Top Consumers: the processes that used the most CPU since the last refresh
                TopConsumersView(
                    consumers: telemetry.cpuConsumers, usage: .cpu, consumerIcons: consumerIcons, quit: quit)

                Spacer(minLength: 0)
            }
            .padding(20)
            .background(menuPanelWindowBackground)
        }
    }

    // 5. Network Detail Panel
    struct NetworkDetailView: View {
        let telemetry: MenuBarTelemetryModel

        var body: some View {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 12) {
                    Image(systemName: "network")
                        .font(.system(size: 28))
                        .foregroundColor(Color(red: 0.34, green: 0.80, blue: 1.0))

                    Text("Network")
                        .font(.system(size: 19, weight: .bold))
                        .foregroundColor(.white)
                    Spacer()
                }

                HStack(spacing: 12) {
                    ThroughputCardView(
                        fallbackSymbol: "arrow.up.circle.fill",
                        title: "Upload",
                        speedText: telemetry.uploadSpeedText ?? MenuBarTelemetryModel.notMeasured,
                        totalVolumeText: telemetry.totalUploadedText,
                        accentColor: Color(red: 0.44, green: 0.78, blue: 1.0)
                    )

                    ThroughputCardView(
                        fallbackSymbol: "arrow.down.circle.fill",
                        title: "Download",
                        speedText: telemetry.downloadSpeedText ?? MenuBarTelemetryModel.notMeasured,
                        totalVolumeText: telemetry.totalDownloadedText,
                        accentColor: Color(red: 0.36, green: 0.92, blue: 0.68)
                    )
                }

                Spacer(minLength: 0)
            }
            .padding(20)
            .background(menuPanelWindowBackground)
        }
    }
}
