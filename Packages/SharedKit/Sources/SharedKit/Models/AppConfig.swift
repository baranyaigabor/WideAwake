import Foundation

/// Mode and duration used by the quick toggle. A `nil` duration means indefinite.
public struct SessionProfile: Codable, Equatable, Sendable {
    public var mode: AppMode
    public var durationSeconds: TimeInterval?
    public var offlineKeepsAwakeOnLidClosed: Bool

    public init(
        mode: AppMode = .closedLidOnline,
        durationSeconds: TimeInterval? = nil,
        offlineKeepsAwakeOnLidClosed: Bool = false
    ) {
        self.mode = mode
        self.durationSeconds = durationSeconds
        self.offlineKeepsAwakeOnLidClosed = offlineKeepsAwakeOnLidClosed
    }

    private enum CodingKeys: String, CodingKey {
        case mode, durationSeconds, offlineKeepsAwakeOnLidClosed
    }

    public init(from decoder: Decoder) throws {
        let defaults = SessionProfile()
        let container = try decoder.container(keyedBy: CodingKeys.self)
        mode = try container.decodeIfPresent(AppMode.self, forKey: .mode) ?? defaults.mode
        durationSeconds = try container.decodeIfPresent(TimeInterval.self, forKey: .durationSeconds)
        offlineKeepsAwakeOnLidClosed = try container.decodeIfPresent(
            Bool.self,
            forKey: .offlineKeepsAwakeOnLidClosed
        ) ?? defaults.offlineKeepsAwakeOnLidClosed
    }

    /// Builds the start request that repeats this profile.
    public func makeStartRequest() -> SessionStartRequest {
        let duration: DurationSpec = durationSeconds.map { .countdown(seconds: $0) } ?? .indefinite
        return SessionStartRequest(
            mode: mode,
            duration: duration,
            offlineKeepsAwakeOnLidClosed: offlineKeepsAwakeOnLidClosed
        )
    }
}

/// Trusted Wi-Fi networks that restrict closed-lid sessions.
public struct TrustedNetworksConfig: Codable, Equatable, Sendable {
    public var isEnabled: Bool
    public var ssids: [String]

    public init(isEnabled: Bool = false, ssids: [String] = []) {
        self.isEnabled = isEnabled
        self.ssids = ssids
    }

    /// Returns whether the given network name is on the trusted list.
    public func isTrusted(_ ssid: String?) -> Bool {
        guard let ssid else { return false }
        return ssids.contains(ssid)
    }
}

/// Periodic gateway ping that prevents aggressive Wi-Fi power saving.
public struct WiFiKeepAliveConfig: Codable, Equatable, Sendable {
    public var isEnabled: Bool
    public var intervalSeconds: TimeInterval

    public init(isEnabled: Bool = false, intervalSeconds: TimeInterval = 30) {
        self.isEnabled = isEnabled
        self.intervalSeconds = intervalSeconds
    }
}

/// Applications and processes that start and extend sessions automatically.
public struct ProcessTriggersConfig: Codable, Equatable, Sendable {
    public var isEnabled: Bool
    public var targets: [ProcessTarget]
    public var gracePeriodSeconds: TimeInterval
    public var mode: AppMode

    public init(
        isEnabled: Bool = false,
        targets: [ProcessTarget] = [],
        gracePeriodSeconds: TimeInterval = 120,
        mode: AppMode = .closedLidOnline
    ) {
        self.isEnabled = isEnabled
        self.targets = targets
        self.gracePeriodSeconds = gracePeriodSeconds
        self.mode = mode
    }

    private enum CodingKeys: String, CodingKey {
        case isEnabled, targets, gracePeriodSeconds, mode
    }

    public init(from decoder: Decoder) throws {
        let defaults = ProcessTriggersConfig()
        let container = try decoder.container(keyedBy: CodingKeys.self)
        isEnabled = try container.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? defaults.isEnabled
        targets = try container.decodeIfPresent([ProcessTarget].self, forKey: .targets) ?? defaults.targets
        gracePeriodSeconds = try container.decodeIfPresent(TimeInterval.self, forKey: .gracePeriodSeconds)
            ?? defaults.gracePeriodSeconds
        mode = try container.decodeIfPresent(AppMode.self, forKey: .mode) ?? defaults.mode
    }
}

/// Persistent application settings stored as JSON. Secrets never belong here; they live in the Keychain.
public struct AppConfig: Codable, Equatable, Sendable {
    public var lastProfile: SessionProfile
    public var launchAtLogin: Bool
    public var showInMenuBar: Bool
    public var showCountdownInMenuBar: Bool
    public var wifiKeepAlive: WiFiKeepAliveConfig
    public var trustedNetworks: TrustedNetworksConfig
    public var processTriggers: ProcessTriggersConfig
    public var batteryGuard: BatteryGuardRule
    public var thermalGuard: ThermalGuardRule
    public var notifications: NotificationConfig

    public init(
        lastProfile: SessionProfile = SessionProfile(),
        launchAtLogin: Bool = false,
        showInMenuBar: Bool = true,
        showCountdownInMenuBar: Bool = true,
        wifiKeepAlive: WiFiKeepAliveConfig = WiFiKeepAliveConfig(),
        trustedNetworks: TrustedNetworksConfig = TrustedNetworksConfig(),
        processTriggers: ProcessTriggersConfig = ProcessTriggersConfig(),
        batteryGuard: BatteryGuardRule = BatteryGuardRule(),
        thermalGuard: ThermalGuardRule = ThermalGuardRule(),
        notifications: NotificationConfig = NotificationConfig()
    ) {
        self.lastProfile = lastProfile
        self.launchAtLogin = launchAtLogin
        self.showInMenuBar = showInMenuBar
        self.showCountdownInMenuBar = showCountdownInMenuBar
        self.wifiKeepAlive = wifiKeepAlive
        self.trustedNetworks = trustedNetworks
        self.processTriggers = processTriggers
        self.batteryGuard = batteryGuard
        self.thermalGuard = thermalGuard
        self.notifications = notifications
    }

    private enum CodingKeys: String, CodingKey {
        case lastProfile, launchAtLogin, showInMenuBar, showCountdownInMenuBar, wifiKeepAlive
        case trustedNetworks, processTriggers, batteryGuard, thermalGuard, notifications
    }

    public init(from decoder: Decoder) throws {
        let defaults = AppConfig()
        let container = try decoder.container(keyedBy: CodingKeys.self)
        lastProfile = try container.decodeIfPresent(SessionProfile.self, forKey: .lastProfile)
            ?? defaults.lastProfile
        launchAtLogin = try container.decodeIfPresent(Bool.self, forKey: .launchAtLogin)
            ?? defaults.launchAtLogin
        showInMenuBar = try container.decodeIfPresent(Bool.self, forKey: .showInMenuBar)
            ?? defaults.showInMenuBar
        showCountdownInMenuBar = try container.decodeIfPresent(Bool.self, forKey: .showCountdownInMenuBar)
            ?? defaults.showCountdownInMenuBar
        wifiKeepAlive = try container.decodeIfPresent(WiFiKeepAliveConfig.self, forKey: .wifiKeepAlive)
            ?? defaults.wifiKeepAlive
        trustedNetworks = try container.decodeIfPresent(TrustedNetworksConfig.self, forKey: .trustedNetworks)
            ?? defaults.trustedNetworks
        processTriggers = try container.decodeIfPresent(ProcessTriggersConfig.self, forKey: .processTriggers)
            ?? defaults.processTriggers
        batteryGuard = try container.decodeIfPresent(BatteryGuardRule.self, forKey: .batteryGuard)
            ?? defaults.batteryGuard
        thermalGuard = try container.decodeIfPresent(ThermalGuardRule.self, forKey: .thermalGuard)
            ?? defaults.thermalGuard
        notifications = try container.decodeIfPresent(NotificationConfig.self, forKey: .notifications)
            ?? defaults.notifications
    }

    /// JSON encoder that produces stable, human readable settings files.
    public static func makeEncoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return encoder
    }
}
