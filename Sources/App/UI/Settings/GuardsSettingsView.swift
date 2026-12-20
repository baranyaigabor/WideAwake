import SharedKit
import SwiftUI

/// Battery and thermal protection rules.
struct GuardsSettingsView: View {
    private static let thresholdRange: ClosedRange<Double> = 5...50
    private static let sustainRange: ClosedRange<Double> = 5...300
    private static let sustainStep: Double = 5

    @ObservedObject var coordinator: SessionCoordinator
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        SettingsPage {
            batterySection
            thermalSection
        }
    }

    private var batterySection: some View {
        let rule = coordinator.config.batteryGuard
        return SettingsSection(
            title: "Battery Guard",
            footnote: "The rule is evaluated only while the Mac runs on battery power."
        ) {
            SettingsToggleRow(
                "Enable battery guard",
                detail: "Protects the battery while the lid is closed.",
                isOn: coordinator.binding(\.batteryGuard.isEnabled)
            )
            SettingsDivider()
            Group {
                SettingsRow("Trigger below") {
                    HStack(spacing: 10) {
                        Slider(
                            value: coordinator.binding(\.batteryGuard.thresholdPercent).doubleValue(),
                            in: Self.thresholdRange,
                            step: 1
                        )
                        .frame(width: 160)
                        Text("\(rule.thresholdPercent)%")
                            .font(.system(size: 13, weight: .medium).monospacedDigit())
                            .foregroundColor(SettingsPalette.primaryText)
                            .contentTransition(.numericText())
                            .frame(width: 40, alignment: .trailing)
                    }
                }
                SettingsRow("Action") {
                    ActionPicker(selection: coordinator.binding(\.batteryGuard.action))
                }
                SettingsToggleRow(
                    "Restore on AC above threshold",
                    detail: "Turns Low Power Mode off when plugged in and at or above \(rule.thresholdPercent)%.",
                    isOn: coordinator.binding(\.batteryGuard.restoresLowPowerModeOnACPower)
                )
            }
            .disabled(!rule.isEnabled)
            .opacity(rule.isEnabled ? 1 : 0.45)
        }
        .animation(SettingsMotion.animation(SettingsMotion.smooth, reduceMotion: reduceMotion), value: rule.isEnabled)
        .animation(SettingsMotion.animation(SettingsMotion.snappy, reduceMotion: reduceMotion), value: rule.thresholdPercent)
    }

    private var thermalSection: some View {
        let rule = coordinator.config.thermalGuard
        return SettingsSection(
            title: "Thermal Guard",
            footnote: "The threshold must persist for the whole sustain time before the action runs."
        ) {
            SettingsToggleRow(
                "Enable thermal guard",
                detail: "Reacts when macOS reports sustained thermal pressure.",
                isOn: coordinator.binding(\.thermalGuard.isEnabled)
            )
            SettingsDivider()
            Group {
                SettingsRow("Threshold") {
                    SettingsDropdown(
                        options: Array(ThermalThreshold.allCases),
                        selection: coordinator.binding(\.thermalGuard.threshold),
                        label: { $0.displayName },
                        width: 170
                    )
                }
                SettingsRow("Sustain time") {
                    Stepper(
                        value: coordinator.binding(\.thermalGuard.sustainSeconds),
                        in: Self.sustainRange,
                        step: Self.sustainStep
                    ) {
                        Text("\(Int(rule.sustainSeconds)) s")
                            .font(.system(size: 13, weight: .medium).monospacedDigit())
                            .foregroundColor(SettingsPalette.primaryText)
                            .contentTransition(.numericText())
                            .frame(minWidth: 52, alignment: .trailing)
                    }
                }
                SettingsRow("Action") {
                    ActionPicker(selection: coordinator.binding(\.thermalGuard.action))
                }
            }
            .disabled(!rule.isEnabled)
            .opacity(rule.isEnabled ? 1 : 0.45)
        }
        .animation(SettingsMotion.animation(SettingsMotion.smooth, reduceMotion: reduceMotion), value: rule.isEnabled)
        .animation(SettingsMotion.animation(SettingsMotion.snappy, reduceMotion: reduceMotion), value: rule.sustainSeconds)
    }
}

/// Menu picker for the action a protection rule executes.
private struct ActionPicker: View {
    @Binding var selection: GuardAction

    var body: some View {
        SettingsDropdown(
            options: Array(GuardAction.allCases),
            selection: $selection,
            label: { $0.displayName },
            width: 170
        )
    }
}
