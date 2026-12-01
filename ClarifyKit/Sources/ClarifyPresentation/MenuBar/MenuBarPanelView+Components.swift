import AppKit
import ClarifyDomain
import SwiftUI

// Shared menu bar panel chrome, header emblem and reusable metric cards.

extension MenuBarPanelView {
    // MARK: - Shared Menu Bar Components

    static var macBook3DHeaderArt: some View {
        ZStack {
            Circle()
                .fill(
                    RadialGradient(
                        colors: [
                            Palette.hex(0x3898FF).opacity(0.32),
                            Color.clear,
                        ],
                        center: .center,
                        startRadius: 2,
                        endRadius: 30
                    )
                )
                .frame(width: 60, height: 46)

            IconTileBadge(
                symbol: "laptopcomputer",
                primary: Palette.hex(0x3898FF),
                secondary: Palette.hex(0x0066CC),
                size: 38
            )
        }
        .frame(width: 72, height: 46)
    }

    static var menuPanelWindowBackground: some View {
        RoundedRectangle(cornerRadius: 16, style: .continuous)
            .fill(
                LinearGradient(
                    colors: [
                        Palette.hex(0x0B1933),
                        Palette.hex(0x060F20),
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            )
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.16), lineWidth: 1)
            )
            .shadow(color: Color.black.opacity(0.48), radius: 18, x: 0, y: 10)
    }

    static func menuCardBackground(isSelected: Bool) -> some View {
        RoundedRectangle(cornerRadius: 11, style: .continuous)
            .fill(Color.white.opacity(isSelected ? 0.13 : 0.08))
            .overlay(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .strokeBorder(
                        isSelected ? Palette.hex(0x3898FF) : Color.white.opacity(0.08),
                        lineWidth: isSelected ? 2.0 : 1.0
                    )
            )
    }

    /// A detail's Top Consumers: each process's icon, name and usage, and a Quit button for those that are apps.
    struct TopConsumersView: View {
        enum Usage {
            case memory
            case cpu
        }

        let consumers: [ConsumerProcess]
        let usage: Usage
        let consumerIcons: FileIconCache
        let quit: (ConsumerProcess) -> Void

        var body: some View {
            VStack(alignment: .leading, spacing: 8) {
                Text("Top Consumers")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundColor(Color.white.opacity(0.95))
                    .padding(.top, 2)

                HStack {
                    Text("Process name")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundColor(Color.white.opacity(0.58))
                    Spacer()
                    Text("Usage")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundColor(Color.white.opacity(0.58))
                        .padding(.trailing, 46)
                }

                VStack(spacing: 8) {
                    ForEach(consumers) { proc in
                        HStack(spacing: 10) {
                            Image(nsImage: consumerIcons.icon(forFile: proc.bundlePath))
                                .resizable()
                                .interpolation(.high)
                                .frame(width: 20, height: 20)

                            Text(proc.name)
                                .font(.system(size: 12.5, weight: .semibold))
                                .foregroundColor(.white)
                                .lineLimit(1)

                            Spacer()

                            Text(verbatim: Self.usageText(of: proc, by: usage))
                                .font(.system(size: 12.5, weight: .medium, design: .rounded))
                                .foregroundColor(Color.white.opacity(0.88))
                                .fixedSize(horizontal: true, vertical: false)
                                .frame(minWidth: 54, alignment: .trailing)

                            Button {
                                quit(proc)
                            } label: {
                                // One line in every language: "Thoát" wrapped in a fixed 36 points (P2-3).
                                Text("Quit")
                                    .font(.system(size: 12.5, weight: .bold))
                                    .foregroundColor(Color(red: 0.34, green: 0.80, blue: 1.0))
                                    .lineLimit(1)
                                    .fixedSize(horizontal: true, vertical: false)
                                    .frame(minWidth: 36, alignment: .trailing)
                            }
                            .buttonStyle(.plain)
                            .opacity(proc.isApp ? 1 : 0)
                            .disabled(!proc.isApp)
                        }
                    }
                }
            }
        }

        static func usageText(of proc: ConsumerProcess, by usage: Usage) -> String {
            switch usage {
            case .memory:
                return "\(Int(round(proc.memoryMB))) MB"
            case .cpu:
                return proc.cpuPercent.map { String(format: "%.1f%%", locale: .current, $0) }
                    ?? MenuBarTelemetryModel.notMeasured
            }
        }
    }

    struct CPULoadPillView: View {
        let color: Color
        let title: String
        let value: String

        var body: some View {
            // Tight enough that "Người dùng" and "Còn trống" fit beside their value (P2-3).
            HStack(spacing: 5) {
                Circle()
                    .fill(color)
                    .frame(width: 8, height: 8)
                Text(title.translated)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(Color.white.opacity(0.78))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .layoutPriority(1)
                Spacer(minLength: 2)
                Text(verbatim: value)
                    .font(.system(size: 12.5, weight: .bold))
                    .foregroundColor(.white)
                    .fixedSize(horizontal: true, vertical: false)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity)
            .background(menuCardBackground(isSelected: false))
        }
    }

    struct ThroughputCardView: View {
        let fallbackSymbol: String
        let title: String
        let speedText: String
        let totalVolumeText: String?
        let accentColor: Color

        var body: some View {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 7) {
                    Image(systemName: fallbackSymbol)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(accentColor)
                    Text(title.translated)
                        .font(.system(size: 13.5, weight: .bold))
                        .foregroundColor(.white)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                    Spacer()
                }

                Divider().background(Color.white.opacity(0.12))

                Text(speedText)
                    .font(.system(size: 19, weight: .bold, design: .rounded))
                    .foregroundColor(.white)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)

                if let totalVolumeText {
                    Text(verbatim: totalVolumeText)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundColor(Color.white.opacity(0.68))
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .background(menuCardBackground(isSelected: false))
        }
    }

    struct DetailInfoCardView: View {
        let sfSymbol: String?
        let title: LocalizedStringKey
        let value: String
        let bodyText: LocalizedStringKey

        var body: some View {
            VStack(alignment: .leading, spacing: 9) {
                HStack(spacing: 6) {
                    if let ic = sfSymbol {
                        Image(systemName: ic)
                            .font(.system(size: 13))
                            .foregroundColor(Color.white.opacity(0.85))
                    }
                    Text(title)
                        .font(.system(size: 13.5, weight: .bold))
                        .foregroundColor(.white)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                    Spacer(minLength: 4)
                    Text(verbatim: value)
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundColor(.white)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                }

                Divider().background(Color.white.opacity(0.12))

                Text(bodyText)
                    .font(.system(size: 11.5))
                    .foregroundColor(Color.white.opacity(0.76))
                    .lineSpacing(1.5)
                    .lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)

                Spacer(minLength: 0)
            }
            .padding(13)
            .frame(maxWidth: .infinity, minHeight: 104, maxHeight: 104, alignment: .topLeading)
            .background(menuCardBackground(isSelected: false))
        }
    }

    struct LegendRowView: View {
        let color: Color
        let name: String
        let size: String

        var body: some View {
            HStack(alignment: .top, spacing: 8) {
                Circle()
                    .fill(color)
                    .frame(width: 9, height: 9)
                    .padding(.top, 3)
                VStack(alignment: .leading, spacing: 2) {
                    Text(name.translated)
                        .font(.system(size: 12, weight: .regular))
                        .foregroundColor(Color.white.opacity(0.82))
                        .fixedSize(horizontal: true, vertical: false)
                    Text(size)
                        .font(.system(size: 12, weight: .bold))
                        .foregroundColor(.white)
                        .fixedSize(horizontal: true, vertical: false)
                }
            }
        }
    }
}
