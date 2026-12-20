import AppKit
import ServiceManagement
import SharedKit
import SwiftUI

/// Privileged helper management and the `wideawake` command line tool installation.
struct CLISettingsView: View {
    @ObservedObject var coordinator: SessionCoordinator
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var installAttempted = false
    @State private var didCopyCommand = false

    var body: some View {
        SettingsPage {
            helperSection
            commandLineSection
        }
    }

    private var helperSection: some View {
        SettingsSection(
            title: "Privileged Helper",
            footnote: "The helper performs the root-level power changes that closed-lid sessions need. macOS asks for approval once."
        ) {
            SettingsRow("Status", detail: helperDetail) {
                SettingsBadge(helperText, tone: helperTone)
            }
            if let status = coordinator.helperStatus, coordinator.helperState == .connected {
                helperStatusRows(status)
                    .transition(SettingsMotion.reveal(reduceMotion: reduceMotion))
            }
            SettingsDivider()
            HStack(spacing: 8) {
                if coordinator.helperState == .notRegistered {
                    Button("Register Helper") {
                        Task { await coordinator.registerHelper() }
                    }
                    .buttonStyle(SettingsButtonStyle(kind: .prominent))
                } else {
                    Button("Unregister Helper") {
                        Task { await coordinator.unregisterHelper() }
                    }
                    .buttonStyle(SettingsButtonStyle(kind: .destructive))
                }
                Button("Refresh Status") {
                    refreshHelper()
                }
                .buttonStyle(SettingsButtonStyle())
                Button("Open Login Items") {
                    SMAppService.openSystemSettingsLoginItems()
                }
                .buttonStyle(SettingsButtonStyle())
            }
            .animation(SettingsMotion.animation(SettingsMotion.snappy, reduceMotion: reduceMotion), value: coordinator.helperState == .notRegistered)
        }
        .animation(
            SettingsMotion.animation(SettingsMotion.smooth, reduceMotion: reduceMotion),
            value: coordinator.helperState == .connected && coordinator.helperStatus != nil
        )
    }

    private func helperStatusRows(_ status: HelperStatus) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            SettingsRow("Closed-lid sleep prevention") {
                SettingsBadge(status.disableSleepActive ? "Active" : "Inactive", tone: status.disableSleepActive ? .green : .gray)
            }
            SettingsRow("Low Power Mode set by helper") {
                SettingsBadge(
                    status.lowPowerModeEnabledByHelper ? "On" : "Off",
                    tone: status.lowPowerModeEnabledByHelper ? .yellow : .gray
                )
            }
            if let seconds = status.secondsSinceLastHeartbeat {
                SettingsRow("Last heartbeat") {
                    Text(String(format: "%.1f s ago", seconds))
                        .font(.system(size: 12, weight: .medium).monospacedDigit())
                        .foregroundColor(SettingsPalette.primaryText)
                        .contentTransition(.numericText())
                }
            }
        }
    }

    private var commandLineSection: some View {
        SettingsSection(
            title: "Command Line Tool",
            footnote: "Links wideawake into /usr/local/bin so you can control sessions from Terminal."
        ) {
            SettingsRow("Control socket", detail: "The command line tool talks to the running app through it.") {
                SettingsBadge(
                    coordinator.isControlSocketRunning ? "Listening" : "Unavailable",
                    tone: coordinator.isControlSocketRunning ? .green : .red
                )
            }
            SettingsRow("wideawake command", detail: cliDetail) {
                SettingsBadge(cliText, tone: cliTone)
            }
            SettingsDivider()
            HStack(spacing: 8) {
                if coordinator.cliInstallState == .installed {
                    Button("Uninstall") {
                        installAttempted = false
                        coordinator.uninstallCLI()
                    }
                    .buttonStyle(SettingsButtonStyle(kind: .destructive))
                } else {
                    Button("Install") {
                        coordinator.installCLI()
                        installAttempted = coordinator.cliInstallState != .installed && coordinator.lastErrorMessage != nil
                    }
                    .buttonStyle(SettingsButtonStyle(kind: .prominent))
                    .disabled(coordinator.cliInstallState == .bundledBinaryMissing)
                }
                Button("Refresh") {
                    coordinator.refreshCLIState()
                }
                .buttonStyle(SettingsButtonStyle())
            }
            .animation(SettingsMotion.animation(SettingsMotion.snappy, reduceMotion: reduceMotion), value: coordinator.cliInstallState == .installed)
            if showsManualCommand {
                manualCommandBox
                    .transition(SettingsMotion.reveal(reduceMotion: reduceMotion))
            }
        }
        .animation(SettingsMotion.animation(SettingsMotion.smooth, reduceMotion: reduceMotion), value: showsManualCommand)
    }

    private var manualCommandBox: some View {
        let command = CLIInstaller().manualInstallCommand
        return VStack(alignment: .leading, spacing: 8) {
            Text("Administrator rights are required. Run this command in Terminal:")
                .font(.system(size: 11))
                .foregroundColor(SettingsPalette.secondaryText)
            Text(command)
                .font(.system(size: 11, design: .monospaced))
                .foregroundColor(SettingsPalette.primaryText)
                .textSelection(.enabled)
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 7).fill(SettingsPalette.field))
            Button(didCopyCommand ? "Copied" : "Copy Command") {
                copy(command)
            }
            .buttonStyle(SettingsButtonStyle())
            .contentTransition(.opacity)
            .animation(SettingsMotion.animation(SettingsMotion.snappy, reduceMotion: reduceMotion), value: didCopyCommand)
        }
    }

    private var showsManualCommand: Bool {
        guard installAttempted, coordinator.lastErrorMessage != nil else { return false }
        switch coordinator.cliInstallState {
        case .notInstalled, .pointsElsewhere: return true
        case .installed, .bundledBinaryMissing, .blockedByExistingFile: return false
        }
    }

    private func copy(_ command: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(command, forType: .string)
        didCopyCommand = true
    }

    private func refreshHelper() {
        Task {
            switch coordinator.helperState {
            case .requiresApproval, .disconnected, .failed:
                await coordinator.registerHelper()
            case .connected, .notRegistered:
                break
            }
            await coordinator.refreshHelperStatus()
        }
    }

    private var helperText: String {
        switch coordinator.helperState {
        case .connected: return "Connected"
        case .disconnected: return "Not connected"
        case .requiresApproval: return "Approval required"
        case .notRegistered: return "Not registered"
        case .failed: return "Error"
        }
    }

    private var helperTone: BadgeTone {
        switch coordinator.helperState {
        case .connected: return .green
        case .disconnected, .requiresApproval: return .yellow
        case .notRegistered: return .gray
        case .failed: return .red
        }
    }

    private var helperDetail: String? {
        switch coordinator.helperState {
        case .connected: return "The helper is running and answers requests."
        case .disconnected: return "The helper is registered but not reachable. WideAwake keeps retrying."
        case .requiresApproval: return "Approve WideAwake in System Settings under Login Items, then refresh."
        case .notRegistered: return "Register the helper to enable closed-lid sessions."
        case .failed(let reason): return reason
        }
    }

    private var cliText: String {
        switch coordinator.cliInstallState {
        case .installed: return "Installed"
        case .notInstalled: return "Not installed"
        case .pointsElsewhere: return "Links elsewhere"
        case .blockedByExistingFile: return "Blocked"
        case .bundledBinaryMissing: return "Missing from app"
        }
    }

    private var cliTone: BadgeTone {
        switch coordinator.cliInstallState {
        case .installed: return .green
        case .notInstalled: return .gray
        case .pointsElsewhere: return .yellow
        case .blockedByExistingFile, .bundledBinaryMissing: return .red
        }
    }

    private var cliDetail: String? {
        switch coordinator.cliInstallState {
        case .installed: return "/usr/local/bin/wideawake points to this app."
        case .notInstalled: return "Install the link to use wideawake in Terminal."
        case .pointsElsewhere(let path): return "The existing link points to \(path). Install replaces it."
        case .blockedByExistingFile: return "A file that is not a WideAwake link already exists at /usr/local/bin/wideawake."
        case .bundledBinaryMissing: return "The command line tool is not part of this build of the app."
        }
    }
}
