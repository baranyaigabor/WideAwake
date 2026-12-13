import Foundation
import SharedKit

/// Renders the `status` response as a human readable summary or as pretty printed JSON.
struct StatusFormatter {
    private let timeZone: TimeZone

    /// Creates a formatter.
    /// - Parameter timeZone: Time zone used for the start and expiry times.
    init(timeZone: TimeZone = .current) {
        self.timeZone = timeZone
    }

    /// JSON matching the documented `status --json` schema, with explicit `null` values.
    func json(for payload: StatusPayload) throws -> String {
        let encoder = IPCCodec.makeEncoder()
        encoder.outputFormatting.insert(.prettyPrinted)
        return String(decoding: try encoder.encode(payload), as: UTF8.self)
    }

    /// Multi-line summary of the session and the system state.
    func summary(for payload: StatusPayload) -> String {
        var rows: [(String, String)] = [("Session", payload.active ? "Active" : "Inactive")]
        if payload.active {
            rows += sessionRows(for: payload)
        }
        rows += systemRows(for: payload.system)
        rows.append(("Helper", payload.helperConnected ? "connected" : "not connected"))
        let width = rows.map(\.0.count).max() ?? 0
        return rows
            .map { "\($0.0.padding(toLength: width, withPad: " ", startingAt: 0))  \($0.1)" }
            .joined(separator: "\n")
    }

    /// Formats seconds as `1h 25m 20s`.
    static func formatDuration(seconds: Int) -> String {
        let hours = seconds / 3600
        let minutes = (seconds % 3600) / 60
        let rest = seconds % 60
        var parts: [String] = []
        if hours > 0 { parts.append("\(hours)h") }
        if minutes > 0 { parts.append("\(minutes)m") }
        if rest > 0 || parts.isEmpty { parts.append("\(rest)s") }
        return parts.joined(separator: " ")
    }

    private func sessionRows(for payload: StatusPayload) -> [(String, String)] {
        var rows: [(String, String)] = []
        if let mode = payload.mode {
            rows.append(("Mode", mode.displayName))
        }
        rows.append(("Duration", durationText(for: payload)))
        if let startedAt = payload.startedAt {
            rows.append(("Started", format(startedAt)))
        }
        if let expiresAt = payload.expiresAt {
            rows.append(("Expires", format(expiresAt)))
        }
        if !payload.activeTriggers.isEmpty {
            rows.append(("Triggers", payload.activeTriggers.joined(separator: ", ")))
        }
        return rows
    }

    private func systemRows(for system: SystemStatusPayload) -> [(String, String)] {
        [
            ("Wi-Fi", wifiText(for: system)),
            ("Battery", batteryText(for: system)),
            ("Low Power Mode", system.lowPowerMode ? "on" : "off"),
            ("Thermal", system.thermalState.rawValue)
        ]
    }

    private func durationText(for payload: StatusPayload) -> String {
        switch payload.durationType {
        case .indefinite?: return "until stopped"
        case .processBound?: return "while watched processes run"
        case .countdown?, .until?:
            guard let remaining = payload.remainingSeconds else { return "timed" }
            return "\(Self.formatDuration(seconds: remaining)) remaining"
        case nil: return "unknown"
        }
    }

    private func wifiText(for system: SystemStatusPayload) -> String {
        guard system.wifiEnabled else { return "off" }
        guard let ssid = system.ssid else { return "on (network name unavailable)" }
        return "\(ssid) (\(system.ssidTrusted ? "trusted" : "not trusted"))"
    }

    private func batteryText(for system: SystemStatusPayload) -> String {
        let source = system.onACPower ? "AC power" : "battery power"
        guard let percent = system.batteryPercent else { return "no battery (\(source))" }
        return "\(percent)% (\(source))"
    }

    private func format(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss zzz"
        return formatter.string(from: date)
    }
}
