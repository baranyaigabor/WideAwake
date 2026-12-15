import Foundation
import SharedKit

/// Applies the power related side effects of a session and remembers what it changed so it can undo exactly that.
///
/// Every operation collects human readable error messages instead of throwing, because a failing step must not
/// prevent the remaining steps (for example restoring Wi-Fi after the helper could not be reached).
@MainActor
final class PowerEffectExecutor {
    private static let assertionReason = "WideAwake keep-awake session"

    private let assertions: AssertionManaging
    private let privilege: PrivilegeBackend
    private let wifi: WiFiMonitor
    private let keepAlive: WiFiKeepAlive
    private var disableSleepApplied = false
    private var lowPowerApplied = false
    private var wifiOfflineApplied = false
    private var keepAliveInterval: TimeInterval?

    /// Creates an executor.
    /// - Parameters:
    ///   - assertions: Holds the IOKit assertions of the session.
    ///   - privilege: Talks to the privileged helper.
    ///   - wifi: Switches the Wi-Fi radio for Offline mode.
    ///   - keepAlive: Pings the gateway while the keep-alive option is enabled.
    init(
        assertions: AssertionManaging,
        privilege: PrivilegeBackend,
        wifi: WiFiMonitor,
        keepAlive: WiFiKeepAlive
    ) {
        self.assertions = assertions
        self.privilege = privilege
        self.wifi = wifi
        self.keepAlive = keepAlive
    }

    /// Whether Offline mode currently holds the Wi-Fi radio off.
    var isWiFiOfflineApplied: Bool {
        wifiOfflineApplied
    }

    /// Whether closed-lid sleep prevention is currently applied through the helper.
    var isDisableSleepApplied: Bool {
        disableSleepApplied
    }

    /// Applies the settings of a freshly started session.
    /// - Parameters:
    ///   - mode: Mode of the session.
    ///   - keepsAwakeWithLidClosed: Whether the helper has to disable closed-lid sleep.
    /// - Returns: Error messages of the steps that failed.
    func beginSession(mode: AppMode, keepsAwakeWithLidClosed: Bool) async -> [String] {
        var errors: [String] = []
        do {
            try assertions.start(reason: Self.assertionReason, keepDisplayAwake: mode == .standard)
        } catch {
            errors.append("Could not hold the power assertion: \(error.localizedDescription)")
        }
        if mode.disablesWiFi {
            errors += switchWiFiOffline()
        }
        if keepsAwakeWithLidClosed {
            errors += await applyDisableSleep()
        }
        return errors
    }

    /// Releases everything a session applied.
    func endSession() async -> [String] {
        var errors: [String] = []
        assertions.stop()
        if disableSleepApplied || lowPowerApplied {
            errors += await restoreHelperDefaults()
        }
        if wifiOfflineApplied {
            errors += restoreWiFi()
        }
        return errors
    }

    /// Turns Low Power Mode on through the helper.
    func enableLowPowerMode() async -> [String] {
        guard !lowPowerApplied else { return [] }
        if let failure = await ensureHelperConnection() {
            return [failure]
        }
        do {
            try await privilege.setLowPowerMode(true)
            lowPowerApplied = true
            return []
        } catch {
            return ["Could not enable Low Power Mode: \(Self.describe(error))"]
        }
    }

    /// Turns Low Power Mode off again when WideAwake enabled it.
    func restoreLowPowerMode() async -> [String] {
        guard lowPowerApplied else { return [] }
        do {
            try await privilege.setLowPowerMode(false)
            lowPowerApplied = false
            return []
        } catch {
            lowPowerApplied = false
            return ["Could not restore Low Power Mode: \(Self.describe(error))"]
        }
    }

    /// Puts the Mac to sleep through the helper.
    func sleepNow() async -> [String] {
        if let failure = await ensureHelperConnection() {
            return [failure]
        }
        do {
            try await privilege.triggerSleepNow()
            return []
        } catch {
            return ["Could not put the Mac to sleep: \(Self.describe(error))"]
        }
    }

    /// Forgets helper side state after the connection dropped. The helper restores defaults on its own then.
    func helperConnectionLost() {
        disableSleepApplied = false
        lowPowerApplied = false
    }

    /// Re-applies helper settings after the connection was re-established.
    /// - Parameters:
    ///   - needsDisableSleep: Whether the active session requires closed-lid sleep prevention.
    ///   - needsLowPower: Whether a protection rule currently requires Low Power Mode.
    func reapplyAfterReconnect(needsDisableSleep: Bool, needsLowPower: Bool) async -> [String] {
        var errors: [String] = []
        if needsDisableSleep, !disableSleepApplied {
            errors += await applyDisableSleep()
        }
        if needsLowPower, !lowPowerApplied {
            errors += await enableLowPowerMode()
        }
        return errors
    }

    /// Starts, restarts or stops the Wi-Fi keep-alive probe so it matches the desired state.
    func reconcileKeepAlive(shouldRun: Bool, interval: TimeInterval) {
        guard shouldRun else {
            if keepAliveInterval != nil {
                keepAlive.stop()
                keepAliveInterval = nil
            }
            return
        }
        guard keepAliveInterval != interval else { return }
        keepAlive.start(interval: interval)
        keepAliveInterval = interval
    }

    private func applyDisableSleep() async -> [String] {
        if let failure = await ensureHelperConnection() {
            return [failure]
        }
        do {
            try await privilege.setDisableSleep(true)
            disableSleepApplied = true
            return []
        } catch {
            return ["Could not keep the Mac awake with the lid closed: \(Self.describe(error))"]
        }
    }

    private func restoreHelperDefaults() async -> [String] {
        defer {
            disableSleepApplied = false
            lowPowerApplied = false
        }
        guard privilege.isConnected else { return [] }
        do {
            try await privilege.restoreDefaults()
            return []
        } catch {
            return ["Could not restore the power settings: \(Self.describe(error))"]
        }
    }

    private func switchWiFiOffline() -> [String] {
        do {
            try wifi.setOfflineMode(true)
            wifiOfflineApplied = true
            return []
        } catch {
            return ["Could not switch Wi-Fi off: \(error.localizedDescription)"]
        }
    }

    private func restoreWiFi() -> [String] {
        defer { wifiOfflineApplied = false }
        do {
            try wifi.setOfflineMode(false)
            return []
        } catch {
            return ["Could not restore Wi-Fi: \(error.localizedDescription)"]
        }
    }

    private func ensureHelperConnection() async -> String? {
        guard !privilege.isConnected else { return nil }
        do {
            try await privilege.registerHelper()
            return privilege.isConnected ? nil : "The privileged helper is not connected."
        } catch {
            return "The privileged helper is unavailable: \(Self.describe(error))"
        }
    }

    /// Message for a backend error, with guidance for the cases the user can resolve.
    static func describe(_ error: Error) -> String {
        guard let backendError = error as? PrivilegeBackendError else {
            return error.localizedDescription
        }
        switch backendError {
        case .notRegistered:
            return "The helper is not installed."
        case .requiresApproval:
            return "Approve WideAwake in System Settings > General > Login Items & Extensions."
        case .notConnected:
            return "The helper is not running."
        case .registrationFailed(let reason), .operationFailed(let reason):
            return reason
        case .invalidResponse:
            return "The helper sent an unreadable answer."
        }
    }
}
