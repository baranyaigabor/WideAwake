import Foundation

/// Kind of duration a session was started with.
public enum DurationKind: String, Codable, CaseIterable, Equatable, Sendable {
    case indefinite
    case countdown
    case until
    case processBound
}

/// Describes how long a session lasts.
public enum DurationSpec: Equatable, Sendable {
    case indefinite
    case countdown(seconds: TimeInterval)
    case until(Date)
    case processBound

    /// Kind of this duration used in status output.
    public var kind: DurationKind {
        switch self {
        case .indefinite: return .indefinite
        case .countdown: return .countdown
        case .until: return .until
        case .processBound: return .processBound
        }
    }

    /// Absolute expiration date for a session that starts at the given date, if the duration is bounded.
    public func expirationDate(startingAt start: Date) -> Date? {
        switch self {
        case .indefinite, .processBound: return nil
        case .countdown(let seconds): return start.addingTimeInterval(seconds)
        case .until(let date): return date
        }
    }
}

extension DurationSpec: Codable {
    private enum CodingKeys: String, CodingKey {
        case kind, seconds, date
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        switch try container.decode(DurationKind.self, forKey: .kind) {
        case .indefinite:
            self = .indefinite
        case .countdown:
            self = .countdown(seconds: try container.decode(TimeInterval.self, forKey: .seconds))
        case .until:
            self = .until(try container.decode(Date.self, forKey: .date))
        case .processBound:
            self = .processBound
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(kind, forKey: .kind)
        switch self {
        case .indefinite, .processBound:
            break
        case .countdown(let seconds):
            try container.encode(seconds, forKey: .seconds)
        case .until(let date):
            try container.encode(date, forKey: .date)
        }
    }
}

/// Parameters that describe a session the user or a trigger wants to start.
public struct SessionStartRequest: Codable, Equatable, Sendable {
    public var mode: AppMode
    public var duration: DurationSpec
    public var processTargets: [ProcessTarget]
    public var offlineKeepsAwakeOnLidClosed: Bool

    public init(
        mode: AppMode,
        duration: DurationSpec = .indefinite,
        processTargets: [ProcessTarget] = [],
        offlineKeepsAwakeOnLidClosed: Bool = false
    ) {
        self.mode = mode
        self.duration = duration
        self.processTargets = processTargets
        self.offlineKeepsAwakeOnLidClosed = offlineKeepsAwakeOnLidClosed
    }

    private enum CodingKeys: String, CodingKey {
        case mode, duration, processTargets, offlineKeepsAwakeOnLidClosed
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        mode = try container.decode(AppMode.self, forKey: .mode)
        duration = try container.decodeIfPresent(DurationSpec.self, forKey: .duration) ?? .indefinite
        processTargets = try container.decodeIfPresent([ProcessTarget].self, forKey: .processTargets) ?? []
        offlineKeepsAwakeOnLidClosed = try container.decodeIfPresent(
            Bool.self,
            forKey: .offlineKeepsAwakeOnLidClosed
        ) ?? false
    }
}

/// Reason why a session start request was refused.
public enum SessionRejection: String, Codable, Equatable, Sendable {
    case invalidDuration
    case missingProcessTargets
    case ssidNotTrusted

    /// Message shown to the user.
    public var message: String {
        switch self {
        case .invalidDuration: return "The requested duration is not valid."
        case .missingProcessTargets: return "A process-bound session needs at least one application or process."
        case .ssidNotTrusted: return "The current Wi-Fi network is not on the trusted list."
        }
    }
}

/// Reason why a session ended.
public enum StopReason: String, Codable, Equatable, Sendable {
    case manual
    case replaced
    case timerExpired
    case ssidLost
    case processesEnded
    case batteryGuard
    case thermalGuard
}

/// Source that currently keeps a session alive.
public enum SessionTrigger: Hashable, Sendable {
    case manual
    case process(ProcessTarget)

    /// Stable textual identifier used in status output.
    public var identifier: String {
        switch self {
        case .manual: return "manual"
        case .process(let target): return target.triggerIdentifier
        }
    }
}

/// Color of the menu bar status indicator.
public enum StatusColor: String, Codable, CaseIterable, Equatable, Sendable {
    case gray
    case green
    case yellow
    case red
}

/// Snapshot of the system conditions that influence a session.
public struct SystemTelemetry: Codable, Equatable, Sendable {
    public var wifiEnabled: Bool
    public var ssid: String?
    public var batteryPercent: Int?
    public var onACPower: Bool
    public var lowPowerMode: Bool
    public var thermalState: ThermalLevel

    public init(
        wifiEnabled: Bool = true,
        ssid: String? = nil,
        batteryPercent: Int? = nil,
        onACPower: Bool = true,
        lowPowerMode: Bool = false,
        thermalState: ThermalLevel = .nominal
    ) {
        self.wifiEnabled = wifiEnabled
        self.ssid = ssid
        self.batteryPercent = batteryPercent
        self.onACPower = onACPower
        self.lowPowerMode = lowPowerMode
        self.thermalState = thermalState
    }

    /// Whether the Mac currently draws power from its battery.
    public var isOnBattery: Bool {
        !onACPower
    }
}

/// Observable state of the keep-awake session maintained by the state machine.
public struct SessionState: Equatable, Sendable {
    public var isActive: Bool
    public var mode: AppMode
    public var duration: DurationSpec
    public var startedAt: Date?
    public var expiresAt: Date?
    public var offlineKeepsAwakeOnLidClosed: Bool
    public var manualHoldActive: Bool
    public var processTargets: [ProcessTarget]
    public var heldProcessTargets: [ProcessTarget]
    public var activeAlerts: Set<GuardKind>
    public var lowPowerSources: Set<GuardKind>
    public var helperConnected: Bool
    public var lastStopReason: StopReason?

    public init(
        isActive: Bool = false,
        mode: AppMode = .closedLidOnline,
        duration: DurationSpec = .indefinite,
        startedAt: Date? = nil,
        expiresAt: Date? = nil,
        offlineKeepsAwakeOnLidClosed: Bool = false,
        manualHoldActive: Bool = false,
        processTargets: [ProcessTarget] = [],
        heldProcessTargets: [ProcessTarget] = [],
        activeAlerts: Set<GuardKind> = [],
        lowPowerSources: Set<GuardKind> = [],
        helperConnected: Bool = true,
        lastStopReason: StopReason? = nil
    ) {
        self.isActive = isActive
        self.mode = mode
        self.duration = duration
        self.startedAt = startedAt
        self.expiresAt = expiresAt
        self.offlineKeepsAwakeOnLidClosed = offlineKeepsAwakeOnLidClosed
        self.manualHoldActive = manualHoldActive
        self.processTargets = processTargets
        self.heldProcessTargets = heldProcessTargets
        self.activeAlerts = activeAlerts
        self.lowPowerSources = lowPowerSources
        self.helperConnected = helperConnected
        self.lastStopReason = lastStopReason
    }

    /// Whether Low Power Mode is currently engaged by a protection rule.
    public var lowPowerEngaged: Bool {
        !lowPowerSources.isEmpty
    }

    /// Whether the active session depends on the privileged helper.
    public var requiresPrivilegedHelper: Bool {
        isActive && mode.keepsAwakeWithLidClosed(offlineKeepsAwakeOnLidClosed: offlineKeepsAwakeOnLidClosed)
    }

    /// Seconds left until the timer expires, or `nil` when no timer is running.
    public func remainingSeconds(at now: Date) -> Int? {
        guard isActive, manualHoldActive, let expiresAt else { return nil }
        return max(Int(expiresAt.timeIntervalSince(now).rounded(.up)), 0)
    }

    /// Triggers that currently keep the session alive.
    public var activeTriggers: [SessionTrigger] {
        guard isActive else { return [] }
        let manual: [SessionTrigger] = manualHoldActive ? [.manual] : []
        return manual + heldProcessTargets.map { SessionTrigger.process($0) }
    }
}
