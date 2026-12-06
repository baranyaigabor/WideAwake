import Foundation

/// Event categories that can produce a notification.
public enum NotificationEventType: String, Codable, CaseIterable, Hashable, Sendable {
    case lowBattery
    case overheating
    case ssidLost
    case timerExpired

    /// Human readable name shown in settings.
    public var displayName: String {
        switch self {
        case .lowBattery: return "Low battery"
        case .overheating: return "Overheating"
        case .ssidLost: return "Left trusted Wi-Fi"
        case .timerExpired: return "Timer expired"
        }
    }
}

/// Severity that drives colors, priorities and tags of outgoing notifications.
public enum NotificationSeverity: String, Codable, CaseIterable, Equatable, Sendable {
    case info
    case warning
    case critical
}

/// Describes a notification before it is rendered for a specific channel.
public struct NotificationEvent: Codable, Equatable, Sendable {
    public var type: NotificationEventType
    public var batteryPercent: Int?
    public var batteryThresholdPercent: Int?
    public var thermalState: ThermalLevel?
    public var action: GuardAction?

    public init(
        type: NotificationEventType,
        batteryPercent: Int? = nil,
        batteryThresholdPercent: Int? = nil,
        thermalState: ThermalLevel? = nil,
        action: GuardAction? = nil
    ) {
        self.type = type
        self.batteryPercent = batteryPercent
        self.batteryThresholdPercent = batteryThresholdPercent
        self.thermalState = thermalState
        self.action = action
    }

    /// Severity derived from the event type and the executed action.
    public var severity: NotificationSeverity {
        switch type {
        case .lowBattery, .overheating:
            return action == .sleep ? .critical : .warning
        case .ssidLost:
            return .warning
        case .timerExpired:
            return .info
        }
    }
}

/// Authentication scheme used for an ntfy server.
public enum NtfyAuthMethod: String, Codable, CaseIterable, Equatable, Sendable {
    case none
    case bearer
    case basic
}

/// ntfy channel settings. The access token or password lives in the Keychain.
public struct NtfyConfig: Codable, Equatable, Sendable {
    public var isEnabled: Bool
    public var serverURL: String
    public var topic: String
    public var authMethod: NtfyAuthMethod
    public var basicUsername: String

    public init(
        isEnabled: Bool = false,
        serverURL: String = "https://ntfy.sh",
        topic: String = "",
        authMethod: NtfyAuthMethod = .none,
        basicUsername: String = ""
    ) {
        self.isEnabled = isEnabled
        self.serverURL = serverURL
        self.topic = topic
        self.authMethod = authMethod
        self.basicUsername = basicUsername
    }

    private enum CodingKeys: String, CodingKey {
        case isEnabled, serverURL, topic, authMethod, basicUsername
    }

    public init(from decoder: Decoder) throws {
        let defaults = NtfyConfig()
        let container = try decoder.container(keyedBy: CodingKeys.self)
        isEnabled = try container.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? defaults.isEnabled
        serverURL = try container.decodeIfPresent(String.self, forKey: .serverURL) ?? defaults.serverURL
        topic = try container.decodeIfPresent(String.self, forKey: .topic) ?? defaults.topic
        authMethod = try container.decodeIfPresent(NtfyAuthMethod.self, forKey: .authMethod)
            ?? defaults.authMethod
        basicUsername = try container.decodeIfPresent(String.self, forKey: .basicUsername)
            ?? defaults.basicUsername
    }
}

/// Discord channel settings. The webhook URL lives in the Keychain.
public struct DiscordConfig: Codable, Equatable, Sendable {
    public var isEnabled: Bool

    public init(isEnabled: Bool = false) {
        self.isEnabled = isEnabled
    }
}

/// Telegram channel settings. The bot token lives in the Keychain.
public struct TelegramConfig: Codable, Equatable, Sendable {
    public var isEnabled: Bool
    public var chatID: String
    public var isSilent: Bool

    public init(isEnabled: Bool = false, chatID: String = "", isSilent: Bool = false) {
        self.isEnabled = isEnabled
        self.chatID = chatID
        self.isSilent = isSilent
    }

    private enum CodingKeys: String, CodingKey {
        case isEnabled, chatID, isSilent
    }

    public init(from decoder: Decoder) throws {
        let defaults = TelegramConfig()
        let container = try decoder.container(keyedBy: CodingKeys.self)
        isEnabled = try container.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? defaults.isEnabled
        chatID = try container.decodeIfPresent(String.self, forKey: .chatID) ?? defaults.chatID
        isSilent = try container.decodeIfPresent(Bool.self, forKey: .isSilent) ?? defaults.isSilent
    }
}

/// Notification channels, enabled events and the anti-spam cooldown.
public struct NotificationConfig: Codable, Equatable, Sendable {
    public static let defaultCooldownMinutes = 10

    public var ntfy: NtfyConfig
    public var discord: DiscordConfig
    public var telegram: TelegramConfig
    public var enabledEvents: Set<NotificationEventType>
    public var cooldownMinutes: Int

    public init(
        ntfy: NtfyConfig = NtfyConfig(),
        discord: DiscordConfig = DiscordConfig(),
        telegram: TelegramConfig = TelegramConfig(),
        enabledEvents: Set<NotificationEventType> = [.lowBattery, .overheating],
        cooldownMinutes: Int = NotificationConfig.defaultCooldownMinutes
    ) {
        self.ntfy = ntfy
        self.discord = discord
        self.telegram = telegram
        self.enabledEvents = enabledEvents
        self.cooldownMinutes = cooldownMinutes
    }

    private enum CodingKeys: String, CodingKey {
        case ntfy, discord, telegram, enabledEvents, cooldownMinutes
    }

    public init(from decoder: Decoder) throws {
        let defaults = NotificationConfig()
        let container = try decoder.container(keyedBy: CodingKeys.self)
        ntfy = try container.decodeIfPresent(NtfyConfig.self, forKey: .ntfy) ?? defaults.ntfy
        discord = try container.decodeIfPresent(DiscordConfig.self, forKey: .discord) ?? defaults.discord
        telegram = try container.decodeIfPresent(TelegramConfig.self, forKey: .telegram) ?? defaults.telegram
        enabledEvents = try container.decodeIfPresent(Set<NotificationEventType>.self, forKey: .enabledEvents)
            ?? defaults.enabledEvents
        cooldownMinutes = try container.decodeIfPresent(Int.self, forKey: .cooldownMinutes)
            ?? defaults.cooldownMinutes
    }

    /// Cooldown window between two alerts of the same event type, in seconds.
    public var cooldownSeconds: TimeInterval {
        TimeInterval(max(cooldownMinutes, 0) * 60)
    }

    /// Whether at least one channel is enabled.
    public var hasEnabledChannel: Bool {
        ntfy.isEnabled || discord.isEnabled || telegram.isEnabled
    }
}
