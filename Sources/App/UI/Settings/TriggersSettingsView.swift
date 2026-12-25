import AppKit
import SharedKit
import SwiftUI

/// Trusted Wi-Fi networks and application or process triggers.
struct TriggersSettingsView: View {
    private static let locationSettingsURL = URL(
        string: "x-apple.systempreferences:com.apple.preference.security?Privacy_LocationServices"
    )
    private static let graceRange: ClosedRange<Double> = 0...900
    private static let graceStep: Double = 30

    @ObservedObject var coordinator: SessionCoordinator
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var manualSSID = ""
    @State private var manualProcess = ""

    var body: some View {
        SettingsPage {
            trustedNetworksSection
            processTriggersSection
        }
    }

    private var trustedNetworksSection: some View {
        let networks = coordinator.config.trustedNetworks
        return SettingsSection(
            title: "Trusted Wi-Fi",
            icon: .symbol("wifi.router"),
            footnote: "Closed-lid sessions only run on trusted networks and stop when the Mac leaves them."
        ) {
            SettingsToggleRow(
                "Restrict to trusted networks",
                isOn: coordinator.binding(\.trustedNetworks.isEnabled)
            )
            SettingsDivider()
            locationRow
            Group {
                currentNetworkRow(networks: networks)
                networkList(networks: networks)
                HStack(spacing: 8) {
                    TextField("Network name", text: $manualSSID)
                        .settingsField()
                        .onSubmit(addManualSSID)
                    Button("Add", action: addManualSSID)
                        .buttonStyle(SettingsButtonStyle())
                        .disabled(trimmed(manualSSID).isEmpty)
                }
            }
            .disabled(!networks.isEnabled)
            .opacity(networks.isEnabled ? 1 : 0.45)
        }
        .animation(SettingsMotion.animation(SettingsMotion.smooth, reduceMotion: reduceMotion), value: networks.isEnabled)
        .animation(SettingsMotion.animation(SettingsMotion.smooth, reduceMotion: reduceMotion), value: networks.ssids)
    }

    private var locationRow: some View {
        let status = coordinator.locationPermissionStatus
        return VStack(alignment: .leading, spacing: 8) {
            SettingsRow("Location access", detail: "macOS only reveals the network name with Location access.") {
                SettingsBadge(Self.locationText(for: status), tone: Self.locationTone(for: status))
            }
            Button("Grant Location Access") {
                grantLocationAccess(for: status)
            }
            .buttonStyle(SettingsButtonStyle(kind: .prominent))
            .disabled(status.allowsSSIDAccess)
        }
    }

    private func currentNetworkRow(networks: TrustedNetworksConfig) -> some View {
        let ssid = coordinator.telemetry.ssid
        let canAdd = ssid.map { !networks.ssids.contains($0) } ?? false
        return SettingsRow("Current network", detail: ssid ?? "Network name unavailable") {
            Button("Add Current SSID") {
                if let ssid { addSSID(ssid) }
            }
            .buttonStyle(SettingsButtonStyle())
            .disabled(!canAdd)
        }
    }

    @ViewBuilder
    private func networkList(networks: TrustedNetworksConfig) -> some View {
        if networks.ssids.isEmpty {
            Text("No trusted networks yet.")
                .font(.system(size: 12))
                .foregroundColor(SettingsPalette.secondaryText)
                .transition(.opacity)
        } else {
            VStack(spacing: 6) {
                ForEach(networks.ssids, id: \.self) { ssid in
                    ListEntryRow(title: ssid, subtitle: nil) {
                        removeSSID(ssid)
                    }
                    .transition(SettingsMotion.reveal(reduceMotion: reduceMotion))
                }
            }
        }
    }

    private var processTriggersSection: some View {
        let triggers = coordinator.config.processTriggers
        return SettingsSection(
            title: "App & Process Monitoring",
            icon: .symbol("app.badge.checkmark"),
            footnote: "A session starts when a monitored item launches and ends after the grace period once all have quit."
        ) {
            SettingsToggleRow(
                "Start sessions automatically",
                isOn: coordinator.binding(\.processTriggers.isEnabled)
            )
            SettingsDivider()
            Group {
                SettingsRow("Session mode") {
                    SettingsDropdown(
                        options: Array(AppMode.allCases),
                        selection: coordinator.binding(\.processTriggers.mode),
                        label: { $0.displayName },
                        width: 170
                    )
                }
                SettingsRow("Grace period", detail: "Time to keep waking after the last item quits.") {
                    Stepper(
                        value: coordinator.binding(\.processTriggers.gracePeriodSeconds),
                        in: Self.graceRange,
                        step: Self.graceStep
                    ) {
                        Text("\(Int(triggers.gracePeriodSeconds)) s")
                            .font(.system(size: 13, weight: .medium).monospacedDigit())
                            .foregroundColor(SettingsPalette.primaryText)
                            .contentTransition(.numericText())
                            .frame(minWidth: 52, alignment: .trailing)
                    }
                }
                runningAppsRow(triggers: triggers)
                customProcessRow
                targetList(triggers: triggers)
            }
            .disabled(!triggers.isEnabled)
            .opacity(triggers.isEnabled ? 1 : 0.45)
        }
        .animation(SettingsMotion.animation(SettingsMotion.smooth, reduceMotion: reduceMotion), value: triggers.isEnabled)
        .animation(SettingsMotion.animation(SettingsMotion.snappy, reduceMotion: reduceMotion), value: triggers.gracePeriodSeconds)
        .animation(SettingsMotion.animation(SettingsMotion.smooth, reduceMotion: reduceMotion), value: triggers.targets)
    }

    private func runningAppsRow(triggers: ProcessTriggersConfig) -> some View {
        SettingsRow("Running applications") {
            HStack(spacing: 8) {
                SettingsActionDropdown(
                    title: "Add Running App",
                    items: coordinator.runningGUIApps,
                    emptyText: "No running apps found.",
                    label: { $0.localizedName },
                    isItemDisabled: { triggers.targets.contains(.bundleIdentifier($0.bundleIdentifier)) },
                    onSelect: { addTarget(.bundleIdentifier($0.bundleIdentifier)) }
                )
                Button("Refresh") {
                    coordinator.refreshRunningApplications()
                }
                .buttonStyle(SettingsButtonStyle())
            }
        }
    }

    private var customProcessRow: some View {
        HStack(spacing: 8) {
            TextField("Process name or PID", text: $manualProcess)
                .settingsField()
                .onSubmit(addManualProcess)
            Button("Add", action: addManualProcess)
                .buttonStyle(SettingsButtonStyle())
                .disabled(Self.target(fromInput: manualProcess) == nil)
        }
    }

    @ViewBuilder
    private func targetList(triggers: ProcessTriggersConfig) -> some View {
        if triggers.targets.isEmpty {
            Text("No monitored applications or processes yet.")
                .font(.system(size: 12))
                .foregroundColor(SettingsPalette.secondaryText)
                .transition(.opacity)
        } else {
            VStack(spacing: 6) {
                ForEach(triggers.targets, id: \.self) { target in
                    ListEntryRow(title: title(for: target), subtitle: Self.subtitle(for: target)) {
                        removeTarget(target)
                    }
                    .transition(SettingsMotion.reveal(reduceMotion: reduceMotion))
                }
            }
        }
    }

    private func grantLocationAccess(for status: LocationPermissionStatus) {
        if status == .notDetermined {
            coordinator.requestLocationPermission()
        } else if let url = Self.locationSettingsURL {
            NSWorkspace.shared.open(url)
        }
    }

    private func addManualSSID() {
        let ssid = trimmed(manualSSID)
        guard !ssid.isEmpty else { return }
        addSSID(ssid)
        manualSSID = ""
    }

    private func addSSID(_ ssid: String) {
        coordinator.updateConfig { config in
            guard !config.trustedNetworks.ssids.contains(ssid) else { return }
            config.trustedNetworks.ssids.append(ssid)
        }
    }

    private func removeSSID(_ ssid: String) {
        coordinator.updateConfig { $0.trustedNetworks.ssids.removeAll { $0 == ssid } }
    }

    private func addManualProcess() {
        guard let target = Self.target(fromInput: manualProcess) else { return }
        addTarget(target)
        manualProcess = ""
    }

    private func addTarget(_ target: ProcessTarget) {
        coordinator.updateConfig { config in
            guard !config.processTriggers.targets.contains(target) else { return }
            config.processTriggers.targets.append(target)
        }
    }

    private func removeTarget(_ target: ProcessTarget) {
        coordinator.updateConfig { $0.processTriggers.targets.removeAll { $0 == target } }
    }

    private func title(for target: ProcessTarget) -> String {
        guard target.kind == .bundleIdentifier else { return target.value }
        let application = coordinator.runningGUIApps.first { $0.bundleIdentifier == target.value }
        return application?.localizedName ?? target.value
    }

    private func trimmed(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Converts typed text into a PID target when it is a positive number, otherwise into a name target.
    static func target(fromInput input: String) -> ProcessTarget? {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        guard text.allSatisfy(\.isASCII), text.allSatisfy(\.isNumber) else { return .name(text) }
        guard let pid = Int32(text), pid > 0 else { return nil }
        return .pid(pid)
    }

    private static func subtitle(for target: ProcessTarget) -> String {
        switch target.kind {
        case .bundleIdentifier: return "Application · \(target.value)"
        case .name: return "Process name"
        case .pid: return "Process ID"
        }
    }

    private static func locationText(for status: LocationPermissionStatus) -> String {
        switch status {
        case .authorized: return "Granted"
        case .notDetermined: return "Not requested"
        case .denied: return "Denied"
        case .restricted: return "Restricted"
        case .servicesDisabled: return "Location Services off"
        }
    }

    private static func locationTone(for status: LocationPermissionStatus) -> BadgeTone {
        switch status {
        case .authorized: return .green
        case .notDetermined: return .gray
        case .denied, .restricted, .servicesDisabled: return .red
        }
    }
}

/// One removable entry of a list inside a Settings card.
private struct ListEntryRow: View {
    let title: String
    let subtitle: String?
    let onRemove: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false

    var body: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(SettingsPalette.primaryText)
                if let subtitle {
                    Text(subtitle)
                        .font(.system(size: 10))
                        .foregroundColor(SettingsPalette.secondaryText)
                }
            }
            Spacer()
            Button("Remove", action: onRemove)
                .buttonStyle(SettingsButtonStyle(kind: .destructive))
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(
            RoundedRectangle(cornerRadius: 7)
                .fill(SettingsPalette.field)
                .overlay(
                    RoundedRectangle(cornerRadius: 7)
                        .fill(Color.white.opacity(isHovered ? 0.04 : 0))
                )
        )
        .animation(SettingsMotion.animation(SettingsMotion.hover, reduceMotion: reduceMotion), value: isHovered)
        .onHover { isHovered = $0 }
    }
}
