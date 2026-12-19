import SharedKit
import SwiftUI

/// Compact live readout of Wi-Fi, battery, thermal state and monitored processes.
struct TelemetryBarView: View {
    let telemetry: SystemTelemetry
    let isSSIDTrusted: Bool
    let monitoredProcessCount: Int

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let columns = [GridItem(.flexible(), alignment: .leading), GridItem(.flexible(), alignment: .leading)]

    var body: some View {
        LazyVGrid(columns: columns, alignment: .leading, spacing: Theme.Spacing.small) {
            wifiItem
            batteryItem
            thermalItem
            processItem
        }
    }

    private var wifiItem: some View {
        HStack(spacing: Theme.Spacing.tight) {
            reading(symbol: telemetry.wifiEnabled ? "wifi" : "wifi.slash", text: wifiText, tint: Theme.Palette.textPrimary)
            if isSSIDTrusted {
                Text("Trusted")
                    .font(Theme.Fonts.caption)
                    .foregroundColor(Theme.Palette.background)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1)
                    .background(Theme.Palette.active)
                    .clipShape(Capsule())
                    .transition(.scale(scale: 0.85).combined(with: .opacity))
            }
        }
        .animation(
            Theme.Motion.animation(Theme.Motion.snappy, reduceMotion: reduceMotion),
            value: isSSIDTrusted
        )
    }

    private var batteryItem: some View {
        HStack(spacing: Theme.Spacing.tight) {
            reading(symbol: batterySymbol, text: batteryText, tint: batteryTint, isNumeric: true)
                .animation(
                    Theme.Motion.animation(Theme.Motion.smooth, reduceMotion: reduceMotion),
                    value: telemetry.batteryPercent
                )
                .animation(
                    Theme.Motion.animation(Theme.Motion.smooth, reduceMotion: reduceMotion),
                    value: batteryTint
                )
            if telemetry.batteryPercent != nil, telemetry.onACPower {
                Image(systemName: "bolt.fill")
                    .font(Theme.Fonts.caption)
                    .foregroundColor(Theme.Palette.active)
                    .transition(.scale(scale: 0.8).combined(with: .opacity))
            }
        }
        .animation(
            Theme.Motion.animation(Theme.Motion.snappy, reduceMotion: reduceMotion),
            value: telemetry.onACPower
        )
    }

    private var thermalItem: some View {
        reading(symbol: "thermometer.medium", text: telemetry.thermalState.rawValue.capitalized, tint: thermalTint)
            .animation(
                Theme.Motion.animation(Theme.Motion.smooth, reduceMotion: reduceMotion),
                value: telemetry.thermalState
            )
    }

    private var processItem: some View {
        reading(
            symbol: "app.badge.checkmark",
            text: monitoredProcessCount == 1 ? "1 process" : "\(monitoredProcessCount) processes",
            tint: Theme.Palette.textPrimary,
            isNumeric: true
        )
        .animation(
            Theme.Motion.animation(Theme.Motion.snappy, reduceMotion: reduceMotion),
            value: monitoredProcessCount
        )
    }

    private func reading(symbol: String, text: String, tint: Color, isNumeric: Bool = false) -> some View {
        HStack(spacing: Theme.Spacing.tight) {
            Image(systemName: symbol)
                .font(Theme.Fonts.caption)
                .foregroundColor(Theme.Palette.textSecondary)
                .frame(width: 14)
            Text(text)
                .font(Theme.Fonts.telemetry)
                .foregroundColor(tint)
                .lineLimit(1)
                .truncationMode(.tail)
                .modifier(NumericTextModifier(enabled: isNumeric))
        }
    }

    private var wifiText: String {
        guard telemetry.wifiEnabled else { return "Wi-Fi off" }
        return telemetry.ssid ?? "No network"
    }

    private var batteryText: String {
        telemetry.batteryPercent.map { "\($0)%" } ?? "AC power"
    }

    private var batterySymbol: String {
        guard let percent = telemetry.batteryPercent else { return "powerplug" }
        switch percent {
        case ..<13: return "battery.0"
        case ..<38: return "battery.25"
        case ..<63: return "battery.50"
        case ..<88: return "battery.75"
        default: return "battery.100"
        }
    }

    private var batteryTint: Color {
        guard let percent = telemetry.batteryPercent, telemetry.isOnBattery else {
            return Theme.Palette.textPrimary
        }
        return percent < 20 ? Theme.Palette.critical : Theme.Palette.textPrimary
    }

    private var thermalTint: Color {
        switch telemetry.thermalState {
        case .nominal, .fair: return Theme.Palette.textPrimary
        case .serious: return Theme.Palette.warning
        case .critical: return Theme.Palette.critical
        }
    }
}

private struct NumericTextModifier: ViewModifier {
    let enabled: Bool

    func body(content: Content) -> some View {
        if enabled {
            content.contentTransition(.numericText())
        } else {
            content
        }
    }
}
