import ServiceManagement
import SwiftUI

/// Startup behavior, menu bar appearance and the Wi-Fi keep-alive ping.
struct GeneralSettingsView: View {
    private static let intervalRange: ClosedRange<Double> = 5...300
    private static let intervalStep: Double = 5

    @ObservedObject var coordinator: SessionCoordinator
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        SettingsPage {
            startupSection
            menuBarSection
            keepAliveSection
        }
    }

    private var startupSection: some View {
        SettingsSection(title: "Startup", icon: .symbol("power")) {
            SettingsRow("Launch at login") {
                Toggle("Launch at login", isOn: launchAtLoginBinding)
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .tint(BadgeTone.green.color)
            }
            if coordinator.launchAtLoginStatus == .requiresApproval {
                SettingsRow("Approval required", detail: "Allow WideAwake in System Settings under Login Items.") {
                    Button("Open Login Items") {
                        SMAppService.openSystemSettingsLoginItems()
                    }
                    .buttonStyle(SettingsButtonStyle(kind: .prominent))
                }
                .transition(SettingsMotion.reveal(reduceMotion: reduceMotion))
            }
        }
        .animation(SettingsMotion.animation(SettingsMotion.smooth, reduceMotion: reduceMotion), value: coordinator.launchAtLoginStatus)
    }

    private var menuBarSection: some View {
        let isShown = coordinator.config.showInMenuBar
        return SettingsSection(title: "Menu bar", icon: .symbol("menubar.rectangle")) {
            // The spacing is part of the collapsible content, so none is left over while it is hidden.
            VStack(alignment: .leading, spacing: 0) {
                SettingsToggleRow(
                    "Show WideAwake in menu bar",
                    isOn: coordinator.binding(\.showInMenuBar)
                )
                CollapsibleContent(isExpanded: isShown) {
                    VStack(alignment: .leading, spacing: 12) {
                        SettingsDivider()
                        SettingsToggleRow(
                            "Show countdown in menu bar",
                            isOn: coordinator.binding(\.showCountdownInMenuBar)
                        )
                    }
                    .padding(.top, 12)
                }
            }
        }
    }

    private var keepAliveSection: some View {
        let isEnabled = coordinator.config.wifiKeepAlive.isEnabled
        let interval = coordinator.config.wifiKeepAlive.intervalSeconds
        return SettingsSection(
            title: "Wi-Fi Keep-Alive",
            icon: .symbol("wifi")
        ) {
            SettingsToggleRow(
                "Ping the router periodically",
                isOn: coordinator.binding(\.wifiKeepAlive.isEnabled)
            )
            SettingsDivider()
            SettingsRow("Ping interval") {
                Stepper(
                    value: coordinator.binding(\.wifiKeepAlive.intervalSeconds),
                    in: Self.intervalRange,
                    step: Self.intervalStep
                ) {
                    Text("\(Int(interval)) s")
                        .font(.system(size: 13, weight: .medium).monospacedDigit())
                        .foregroundColor(SettingsPalette.primaryText)
                        .contentTransition(.numericText())
                        .frame(minWidth: 52, alignment: .trailing)
                }
            }
            .disabled(!isEnabled)
            .opacity(isEnabled ? 1 : 0.45)
        }
        .animation(SettingsMotion.animation(SettingsMotion.smooth, reduceMotion: reduceMotion), value: isEnabled)
        .animation(SettingsMotion.animation(SettingsMotion.snappy, reduceMotion: reduceMotion), value: interval)
    }

    private var launchAtLoginBinding: Binding<Bool> {
        Binding(
            get: { coordinator.config.launchAtLogin },
            set: { coordinator.setLaunchAtLogin($0) }
        )
    }
}
