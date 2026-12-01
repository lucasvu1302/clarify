import AppKit
import ClarifyDomain
import SwiftUI

// The Macintosh HD and Battery details, shown beside the main panel.

extension MenuBarPanelView {
    // 1. Macintosh HD Detail Panel
    struct StorageDetailView: View {
        let telemetry: MenuBarTelemetryModel
        let openCheckup: () -> Void
        let openTrash: () -> Void

        var body: some View {
            VStack(alignment: .leading, spacing: 14) {
                Text("Macintosh HD")
                    .font(.system(size: 20, weight: .bold))
                    .foregroundColor(.white)

                // Ring of the space in use (186x186) + its legend
                HStack(spacing: 24) {
                    ZStack {
                        Circle()
                            .fill(Color.white.opacity(0.05))
                            .frame(width: 152, height: 152)

                        Circle()
                            .stroke(Color.white.opacity(0.10), lineWidth: 22)

                        if let used = telemetry.storageUsedShare {
                            Circle()
                                .trim(from: 0, to: used)
                                .stroke(Color(white: 0.94), style: StrokeStyle(lineWidth: 22, lineCap: .butt))
                                .rotationEffect(.degrees(-90))
                        }

                        Button {
                            openCheckup()
                        } label: {
                            VStack(spacing: 6) {
                                Image(systemName: "sparkles")
                                    .font(.system(size: 15, weight: .semibold))
                                    .foregroundColor(.white)
                                Text("Open Checkup")
                                    .font(.system(size: 13, weight: .bold))
                                    .foregroundColor(.white)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                    .frame(width: 184, height: 184)
                    .padding(.leading, 8)

                    // The disk's space is read as the panel opens; a read that failed is left out.
                    VStack(alignment: .leading, spacing: 8) {
                        if let used = Self.usedGB(telemetry), let available = telemetry.availableStorageGB {
                            LegendRowView(
                                color: Color(white: 0.94), name: "Used", size: MenuBarTelemetryModel.gigabytes(used))
                            LegendRowView(
                                color: Color.white.opacity(0.22), name: "Available",
                                size: MenuBarTelemetryModel.gigabytes(available))
                        }
                    }
                    Spacer()
                }
                .padding(.vertical, 8)

                Text("Components")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundColor(Color.white.opacity(0.95))
                    .padding(.top, 4)

                // Trash Component Card: its size, and Open Trash, as Clarify never empties it
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 8) {
                        Image(systemName: "trash.fill")
                            .font(.system(size: 14))
                            .foregroundColor(Color.white.opacity(0.80))
                        Text("Trash")
                            .font(.system(size: 14, weight: .bold))
                            .foregroundColor(.white)
                    }

                    // A Trash the panel cannot read is left out, rather than shown as empty or still measuring.
                    if !telemetry.trashUnreadable {
                        Text("Used: \(MenuBarTelemetryModel.gigabytes(telemetry.trashUsedGB))")
                            .font(.system(size: 11.5))
                            .foregroundColor(Color.white.opacity(0.76))
                    }

                    HStack {
                        Spacer()
                        Button {
                            openTrash()
                        } label: {
                            Text("Open Trash")
                                .font(.system(size: 13, weight: .bold))
                                .foregroundColor(Color(red: 0.34, green: 0.80, blue: 1.0))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(14)
                .frame(width: 198)
                .background(menuCardBackground(isSelected: false))

                Spacer(minLength: 0)
            }
            .padding(20)
            .background(menuPanelWindowBackground)
        }

        /// The gigabytes in use on the startup disk, nil until its space has been read.
        static func usedGB(_ telemetry: MenuBarTelemetryModel) -> Double? {
            guard let total = telemetry.totalStorageGB, let available = telemetry.availableStorageGB else { return nil }
            return max(0, total - available)
        }
    }

    // 2. Battery Detail Panel
    struct BatteryDetailView: View {
        let telemetry: MenuBarTelemetryModel

        var body: some View {
            VStack(alignment: .leading, spacing: 14) {
                Text("Battery")
                    .font(.system(size: 20, weight: .bold))
                    .foregroundColor(.white)

                // Crisp Radial Wedge Gauge (188x188) + Charge Cycles Status Column
                HStack(spacing: 22) {
                    ZStack {
                        Circle()
                            .fill(Color.white.opacity(0.05))

                        // 46 Crisp Radial Wedge Sectors matching Clarify BatteryChartViewController
                        Canvas { context, size in
                            let center = CGPoint(x: size.width * 0.5, y: size.height * 0.5)
                            let innerR: CGFloat = 55
                            let outerR: CGFloat = 84
                            let totalSegments = 46
                            let activeSegments = Int(
                                round(Double(telemetry.batteryPercent ?? 0) / 100.0 * Double(totalSegments)))
                            let stepDeg = 360.0 / Double(totalSegments)
                            let gapDeg = 2.4

                            for i in 0..<activeSegments {
                                let startDeg = -90.0 + Double(i) * stepDeg + gapDeg * 0.5
                                let endDeg = startDeg + stepDeg - gapDeg
                                let startRad = startDeg * .pi / 180.0
                                let endRad = endDeg * .pi / 180.0

                                var wedge = Path()
                                wedge.addArc(
                                    center: center, radius: outerR, startAngle: .radians(startRad),
                                    endAngle: .radians(endRad), clockwise: false)
                                wedge.addArc(
                                    center: center, radius: innerR, startAngle: .radians(endRad),
                                    endAngle: .radians(startRad), clockwise: true)
                                wedge.closeSubpath()

                                context.fill(wedge, with: .color(Color(red: 1.0, green: 0.40, blue: 0.34)))
                            }
                        }

                        HStack(alignment: .firstTextBaseline, spacing: 2) {
                            if let percent = telemetry.batteryPercent {
                                Text(verbatim: "\(percent)")
                                    .font(.system(size: 35, weight: .bold))
                                    .foregroundColor(.white)
                                Text(verbatim: "%")
                                    .font(.system(size: 20, weight: .bold))
                                    .foregroundColor(.white)
                            } else {
                                Text(verbatim: MenuBarTelemetryModel.notMeasured)
                                    .font(.system(size: 35, weight: .bold))
                                    .foregroundColor(.white)
                            }
                        }
                    }
                    .frame(width: 188, height: 188)
                    .padding(.leading, 6)

                    VStack(alignment: .leading, spacing: 14) {
                        if let charging = telemetry.isChargingBattery {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(charging ? "Charging" : "Not Charging")
                                    .font(.system(size: 14.5, weight: .bold))
                                    .foregroundColor(.white)
                                    .fixedSize(horizontal: true, vertical: false)
                                if let pluggedIn = telemetry.isPluggedInPower {
                                    Text(
                                        pluggedIn
                                            ? "You're running from a\npower adapter"
                                            : "Running on internal\nbattery power"
                                    )
                                    .font(.system(size: 12))
                                    .foregroundColor(Color.white.opacity(0.76))
                                    .lineLimit(2)
                                    .fixedSize(horizontal: false, vertical: true)
                                }
                            }
                        }

                        if let cycles = telemetry.batteryCycleCount {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(verbatim: "\(cycles)")
                                    .font(.system(size: 14.5, weight: .bold))
                                    .foregroundColor(.white)
                                    .fixedSize(horizontal: true, vertical: false)
                                Text("charge cycles")
                                    .font(.system(size: 12))
                                    .foregroundColor(Color.white.opacity(0.76))
                                    .fixedSize(horizontal: true, vertical: false)
                            }
                        }
                    }
                    Spacer(minLength: 0)
                }
                .padding(.vertical, 6)

                // Health & Temperature 2-Column Cards, each shown when the battery reports it
                HStack(spacing: 12) {
                    if let health = telemetry.batteryHealthPercent {
                        DetailInfoCardView(
                            sfSymbol: "heart.fill",
                            title: "Health",
                            value: "\(health)%",
                            bodyText: "The charge the battery holds now, against the charge it held when new."
                        )
                    }

                    if let temperature = telemetry.batteryTempCelsius {
                        DetailInfoCardView(
                            sfSymbol: "thermometer.medium",
                            title: "Temperature",
                            value: "\(temperature)°C",
                            bodyText: "The temperature the battery reports."
                        )
                    }
                }

                Spacer(minLength: 0)
            }
            .padding(20)
            .background(menuPanelWindowBackground)
        }
    }
}
