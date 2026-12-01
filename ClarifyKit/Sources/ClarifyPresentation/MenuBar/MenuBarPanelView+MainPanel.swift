import AppKit
import ClarifyDomain
import SwiftUI

// The main panel's parts: its header, a card for each detail and its footer bar, laid out by MenuBarPanelView.

extension MenuBarPanelView {
    struct HeaderView: View {
        let telemetry: MenuBarTelemetryModel

        var body: some View {
            HStack(alignment: .top) {
                Text(verbatim: telemetry.deviceModelName ?? MenuBarTelemetryModel.notMeasured)
                    .font(.system(size: 19.5, weight: .bold))
                    .foregroundColor(.white)
                    .lineLimit(1)
                    .padding(.top, 2)

                Spacer()

                macBook3DHeaderArt
            }
            .padding(.horizontal, 4)
            .padding(.bottom, 2)
        }
    }

    struct SecurityCardView: View {
        let open: () -> Void

        var body: some View {
            Button {
                open()
            } label: {
                VStack(alignment: .leading, spacing: 7) {
                    HStack(spacing: 6) {
                        Image(systemName: "checkmark.shield.fill")
                            .font(.system(size: 18))
                            .foregroundColor(Palette.hex(0x22C78E))

                        Text("Security")
                            .font(.system(size: 13.5, weight: .bold))
                            .foregroundColor(.white)

                        Spacer()
                    }

                    Text("Scan your Mac for malware and privacy traces.")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundColor(Color.white.opacity(0.80))
                        .padding(.top, 2)

                    HStack {
                        Spacer()
                        Text("Open Security")
                            .font(.system(size: 12.5, weight: .bold))
                            .foregroundColor(Color(red: 0.34, green: 0.80, blue: 1.0))
                    }
                }
                .padding(13)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(menuCardBackground(isSelected: false))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }

    struct StorageCardView: View {
        let telemetry: MenuBarTelemetryModel
        let isSelected: Bool
        let toggleDetail: () -> Void
        let openJunkSweep: () -> Void

        var body: some View {
            Button {
                toggleDetail()
            } label: {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: "internaldrive.fill")
                            .font(.system(size: 20))
                            .foregroundColor(Color.white.opacity(0.85))
                            .frame(width: 24, height: 24)

                        VStack(alignment: .leading, spacing: 2) {
                            Text("Macintosh HD")
                                .font(.system(size: 13.5, weight: .bold))
                                .foregroundColor(.white)
                                .lineLimit(1)
                            if let available = telemetry.availableStorageGB {
                                Text("Available: \(MenuBarTelemetryModel.gigabytes(available))")
                                    .font(.system(size: 11.5, weight: .medium))
                                    .foregroundColor(Color(red: 0.98, green: 0.65, blue: 0.16))
                                    .lineLimit(1)
                                    .fixedSize(horizontal: true, vertical: false)
                            }
                        }
                    }

                    Spacer(minLength: 0)

                    HStack {
                        Spacer()
                        Button {
                            openJunkSweep()
                        } label: {
                            Text("Open Junk Sweep")
                                .font(.system(size: 12.5, weight: .bold))
                                .foregroundColor(Color(red: 0.34, green: 0.80, blue: 1.0))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(11)
                .frame(maxWidth: .infinity, minHeight: 80, maxHeight: 80, alignment: .topLeading)
                .background(menuCardBackground(isSelected: isSelected))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }

    struct MemoryCardView: View {
        let telemetry: MenuBarTelemetryModel
        let isSelected: Bool
        let toggleDetail: () -> Void
        let openUpkeep: () -> Void

        var body: some View {
            Button {
                toggleDetail()
            } label: {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: "memorychip")
                            .font(.system(size: 20))
                            .foregroundColor(Color.white.opacity(0.85))
                            .frame(width: 24, height: 24)

                        VStack(alignment: .leading, spacing: 2) {
                            Text("Memory")
                                .font(.system(size: 13.5, weight: .bold))
                                .foregroundColor(.white)
                            Text("Pressure: \(MenuBarTelemetryModel.pressure(telemetry.memoryPressure))")
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundColor(Color.white.opacity(0.76))
                        }
                    }

                    Spacer(minLength: 0)

                    HStack {
                        Spacer()
                        Button {
                            openUpkeep()
                        } label: {
                            Text("Open Upkeep")
                                .font(.system(size: 12.5, weight: .bold))
                                .foregroundColor(Color(red: 0.34, green: 0.80, blue: 1.0))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(11)
                .frame(maxWidth: .infinity, minHeight: 80, maxHeight: 80, alignment: .topLeading)
                .background(menuCardBackground(isSelected: isSelected))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }

    struct BatteryCardView: View {
        let telemetry: MenuBarTelemetryModel
        let isSelected: Bool
        let toggleDetail: () -> Void

        var body: some View {
            Button {
                toggleDetail()
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: "battery.75percent")
                        .font(.system(size: 18))
                        .foregroundColor(Color.white.opacity(0.82))
                        .frame(width: 24, height: 24)

                    VStack(alignment: .leading, spacing: 3) {
                        HStack {
                            Text("Battery")
                                .font(.system(size: 13.5, weight: .bold))
                                .foregroundColor(.white)
                            Spacer()
                            Text(verbatim: MenuBarTelemetryModel.percent(telemetry.batteryPercent))
                                .font(.system(size: 12, weight: .bold))
                                .foregroundColor(
                                    (telemetry.batteryPercent ?? 100) <= 20
                                        ? Color(red: 1.0, green: 0.34, blue: 0.32)
                                        : Color(red: 0.36, green: 0.92, blue: 0.56)
                                )
                        }
                        if let source = Self.powerSource(
                            charging: telemetry.isChargingBattery, pluggedIn: telemetry.isPluggedInPower)
                        {
                            Text(source)
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundColor(Color.white.opacity(0.74))
                        }
                    }
                }
                .padding(11)
                .frame(maxWidth: .infinity, minHeight: 62, maxHeight: 62, alignment: .leading)
                .background(menuCardBackground(isSelected: isSelected))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }

        static func powerSource(charging: Bool?, pluggedIn: Bool?) -> LocalizedStringKey? {
            if charging == true { return "Charging" }
            guard let pluggedIn else { return nil }
            return pluggedIn ? "Power adapter" : "On battery"
        }
    }

    struct CPUCardView: View {
        let telemetry: MenuBarTelemetryModel
        let isSelected: Bool
        let toggleDetail: () -> Void

        var body: some View {
            Button {
                toggleDetail()
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: "cpu")
                        .font(.system(size: 19))
                        .foregroundColor(Color.white.opacity(0.82))
                        .frame(width: 24, height: 24)

                    VStack(alignment: .leading, spacing: 3) {
                        Text("CPU")
                            .font(.system(size: 13.5, weight: .bold))
                            .foregroundColor(.white)
                        Text("Load: \(MenuBarTelemetryModel.percent(telemetry.cpuLoadPercent))")
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundColor(Color.white.opacity(0.74))
                    }
                    Spacer(minLength: 0)
                }
                .padding(11)
                .frame(maxWidth: .infinity, minHeight: 62, maxHeight: 62, alignment: .leading)
                .background(menuCardBackground(isSelected: isSelected))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }

    struct NetworkCardView: View {
        let telemetry: MenuBarTelemetryModel
        let isSelected: Bool
        let toggleDetail: () -> Void

        var body: some View {
            Button {
                toggleDetail()
            } label: {
                VStack(alignment: .leading, spacing: 7) {
                    HStack(spacing: 8) {
                        Image(systemName: "network")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundColor(Color.white.opacity(0.90))
                        Text("Network")
                            .font(.system(size: 13.5, weight: .bold))
                            .foregroundColor(.white)
                            .lineLimit(1)
                    }

                    VStack(alignment: .leading, spacing: 5) {
                        HStack(spacing: 6) {
                            Image(systemName: "arrow.up")
                                .font(.system(size: 11, weight: .bold))
                                .foregroundColor(Color.white.opacity(0.85))
                            Text(verbatim: telemetry.uploadSpeedText ?? MenuBarTelemetryModel.notMeasured)
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundColor(.white)
                        }
                        HStack(spacing: 6) {
                            Image(systemName: "arrow.down")
                                .font(.system(size: 11, weight: .bold))
                                .foregroundColor(Color.white.opacity(0.85))
                            Text(verbatim: telemetry.downloadSpeedText ?? MenuBarTelemetryModel.notMeasured)
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundColor(.white)
                        }
                    }
                    .padding(.top, 2)

                    Spacer(minLength: 0)
                }
                .padding(11)
                .frame(maxWidth: .infinity, minHeight: 118, maxHeight: 118, alignment: .topLeading)
                .background(menuCardBackground(isSelected: isSelected))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }

    struct FooterBarView: View {
        let onClose: () -> Void
        let actions: MenuBarPanelActions
        let openMainClarifyWindow: () -> Void

        var body: some View {
            HStack(spacing: 8) {
                Button {
                    openMainClarifyWindow()
                } label: {
                    ZStack {
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(Color.white.opacity(0.14))
                            .frame(width: 28, height: 26)
                        Image(nsImage: IconCatalog.appBrandImage(size: 36))
                            .resizable()
                            .interpolation(.high)
                            .scaledToFit()
                            .frame(width: 17, height: 17)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                Spacer()

                Button {
                    openMainClarifyWindow()
                } label: {
                    Text("Show Clarify")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundColor(Color.white.opacity(0.92))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                Spacer()

                Button {
                    onClose()
                    actions.showScreenCleaningMode()
                } label: {
                    ZStack {
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(Color.white.opacity(0.14))
                            .frame(width: 28, height: 26)
                        Image(systemName: "sparkles")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundColor(.white)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Screen Cleaning Mode")

                Button {
                    onClose()
                    actions.showMenuSettings()
                } label: {
                    ZStack {
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(Color.white.opacity(0.14))
                            .frame(width: 28, height: 26)
                        Image(systemName: "gearshape.fill")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundColor(.white)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Menu Settings")
            }
            .padding(.top, 2)
        }
    }
}
