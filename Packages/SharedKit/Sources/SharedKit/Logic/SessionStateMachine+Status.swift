import Foundation

extension SessionStateMachine {
    /// Color of the menu bar status indicator.
    public func statusColor(at now: Date) -> StatusColor {
        guard state.isActive else { return .gray }
        if !state.activeAlerts.isEmpty || isHelperDisconnected {
            return .red
        }
        if state.mode == .offline || state.lowPowerEngaged || isTimerNearingExpiry(at: now) {
            return .yellow
        }
        return .green
    }

    /// Builds the payload returned by `wideawake status --json`.
    public func statusPayload(at now: Date) -> StatusPayload {
        StatusPayload(
            active: state.isActive,
            mode: state.isActive ? state.mode : nil,
            durationType: state.isActive ? state.duration.kind : nil,
            remainingSeconds: state.remainingSeconds(at: now),
            startedAt: state.startedAt,
            expiresAt: state.isActive && state.manualHoldActive ? state.expiresAt : nil,
            activeTriggers: state.activeTriggers.map(\.identifier),
            system: SystemStatusPayload(
                telemetry: telemetry,
                ssidTrusted: config.trustedNetworks.isTrusted(telemetry.ssid)
            ),
            helperConnected: state.helperConnected
        )
    }

    private var isHelperDisconnected: Bool {
        state.requiresPrivilegedHelper && !state.helperConnected
    }

    private func isTimerNearingExpiry(at now: Date) -> Bool {
        guard let remaining = state.remainingSeconds(at: now) else { return false }
        return TimeInterval(remaining) < Self.nearingExpiryThreshold
    }
}
