import Foundation

/// Action executed when a protection rule threshold is crossed.
public enum GuardAction: String, Codable, CaseIterable, Equatable, Sendable {
    case none
    case lowPower
    case sleep

    /// Human readable name shown in pickers.
    public var displayName: String {
        switch self {
        case .none: return "None"
        case .lowPower: return "Low Power Mode"
        case .sleep: return "Sleep"
        }
    }
}

/// Identifies which protection rule produced an alert or an action.
public enum GuardKind: String, Codable, CaseIterable, Hashable, Sendable {
    case battery
    case thermal
}

/// Thermal level reported by the operating system.
public enum ThermalLevel: String, Codable, CaseIterable, Comparable, Equatable, Sendable {
    case nominal
    case fair
    case serious
    case critical

    private var rank: Int {
        switch self {
        case .nominal: return 0
        case .fair: return 1
        case .serious: return 2
        case .critical: return 3
        }
    }

    public static func < (lhs: ThermalLevel, rhs: ThermalLevel) -> Bool {
        lhs.rank < rhs.rank
    }
}

/// Lowest thermal level that arms the thermal guard.
public enum ThermalThreshold: String, Codable, CaseIterable, Equatable, Sendable {
    case serious
    case critical

    /// Human readable name shown in pickers.
    public var displayName: String {
        switch self {
        case .serious: return "Serious"
        case .critical: return "Critical"
        }
    }

    /// Thermal level that corresponds to this threshold.
    public var level: ThermalLevel {
        switch self {
        case .serious: return .serious
        case .critical: return .critical
        }
    }

    /// Returns whether the given thermal level reaches or exceeds the threshold.
    public func isReached(by level: ThermalLevel) -> Bool {
        level >= self.level
    }
}

/// Battery protection rule. It is evaluated only while running on battery power.
public struct BatteryGuardRule: Codable, Equatable, Sendable {
    public var isEnabled: Bool
    public var thresholdPercent: Int
    public var action: GuardAction
    public var restoresLowPowerModeOnACPower: Bool

    public init(
        isEnabled: Bool = false,
        thresholdPercent: Int = 20,
        action: GuardAction = .lowPower,
        restoresLowPowerModeOnACPower: Bool = true
    ) {
        self.isEnabled = isEnabled
        self.thresholdPercent = thresholdPercent
        self.action = action
        self.restoresLowPowerModeOnACPower = restoresLowPowerModeOnACPower
    }

    private enum CodingKeys: String, CodingKey {
        case isEnabled, thresholdPercent, action, restoresLowPowerModeOnACPower
    }

    public init(from decoder: Decoder) throws {
        let defaults = BatteryGuardRule()
        let container = try decoder.container(keyedBy: CodingKeys.self)
        isEnabled = try container.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? defaults.isEnabled
        thresholdPercent = try container.decodeIfPresent(Int.self, forKey: .thresholdPercent)
            ?? defaults.thresholdPercent
        action = try container.decodeIfPresent(GuardAction.self, forKey: .action) ?? defaults.action
        restoresLowPowerModeOnACPower = try container.decodeIfPresent(
            Bool.self,
            forKey: .restoresLowPowerModeOnACPower
        ) ?? defaults.restoresLowPowerModeOnACPower
    }
}

/// Thermal protection rule. The threshold must persist for the sustain period before it triggers.
public struct ThermalGuardRule: Codable, Equatable, Sendable {
    public var isEnabled: Bool
    public var threshold: ThermalThreshold
    public var action: GuardAction
    public var sustainSeconds: TimeInterval

    public init(
        isEnabled: Bool = false,
        threshold: ThermalThreshold = .serious,
        action: GuardAction = .lowPower,
        sustainSeconds: TimeInterval = 30
    ) {
        self.isEnabled = isEnabled
        self.threshold = threshold
        self.action = action
        self.sustainSeconds = sustainSeconds
    }

    private enum CodingKeys: String, CodingKey {
        case isEnabled, threshold, action, sustainSeconds
    }

    public init(from decoder: Decoder) throws {
        let defaults = ThermalGuardRule()
        let container = try decoder.container(keyedBy: CodingKeys.self)
        isEnabled = try container.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? defaults.isEnabled
        threshold = try container.decodeIfPresent(ThermalThreshold.self, forKey: .threshold)
            ?? defaults.threshold
        action = try container.decodeIfPresent(GuardAction.self, forKey: .action) ?? defaults.action
        sustainSeconds = try container.decodeIfPresent(TimeInterval.self, forKey: .sustainSeconds)
            ?? defaults.sustainSeconds
    }
}
