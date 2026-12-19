import Foundation
import OSLog
import SharedKit
import UserNotifications

/// Delivers a notification through the native macOS notification system.
protocol LocalNotificationDelivering: Sendable {
    /// Shows a notification banner.
    /// - Throws: `NotificationDeliveryError.localNotificationDenied` when the user did not allow notifications.
    func deliver(title: String, body: String) async throws
}

/// `LocalNotificationDelivering` backed by `UNUserNotificationCenter`.
struct UserNotificationCenterDelivery: LocalNotificationDelivering {
    func deliver(title: String, body: String) async throws {
        let center = UNUserNotificationCenter.current()
        let granted = try await center.requestAuthorization(options: [.alert, .sound])
        guard granted else {
            throw NotificationDeliveryError.localNotificationDenied
        }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        let request = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
        try await center.add(request)
    }
}

/// Result of delivering one notification through one channel.
struct ChannelDeliveryResult: Equatable, Sendable {
    enum Outcome: Equatable, Sendable {
        case delivered
        case failed(String)
    }

    let channel: NotificationChannel
    let outcome: Outcome

    /// Whether the channel accepted the notification.
    var isSuccess: Bool {
        outcome == .delivered
    }
}

/// Reason an alert was not delivered at all.
enum NotificationSuppression: Equatable, Sendable {
    case eventDisabled
    case noChannelsEnabled
    case cooldown(remainingSeconds: TimeInterval)
}

/// Outcome of `NotificationDispatcher.dispatch`.
struct NotificationDispatchReport: Equatable, Sendable {
    /// Set when the alert was dropped before any delivery was attempted.
    let suppression: NotificationSuppression?
    /// One entry per attempted channel.
    let results: [ChannelDeliveryResult]
}

/// Central notification pipeline: event filter, anti-spam cooldown, offline fallback and channel fan-out.
///
/// Secrets are read from a `SecretStoring` right before each delivery and never logged.
actor NotificationDispatcher {
    private typealias Operation = @Sendable () async throws -> Void

    private let secrets: SecretStoring
    private let ntfyClient: NtfyClient
    private let discordClient: DiscordClient
    private let telegramClient: TelegramClient
    private let localDelivery: LocalNotificationDelivering
    private var cooldown: CooldownTracker
    private let hostName: @Sendable () -> String
    private let clock: @Sendable () -> Date
    private let logger: Logger

    /// Creates a dispatcher.
    /// - Parameters:
    ///   - secrets: Store that holds the tokens and webhook URLs.
    ///   - session: URLSession shared by all webhook clients, injectable for tests.
    ///   - telegramAPIBaseURL: Telegram Bot API host, injectable for tests.
    ///   - localDelivery: Native notification delivery used in offline mode.
    ///   - cooldown: Anti-spam tracker.
    ///   - hostName: Provides the Mac's name for message footers.
    ///   - clock: Source of message timestamps.
    ///   - logger: Receives delivery failures. Never receives secrets.
    init(
        secrets: SecretStoring,
        session: URLSession = .shared,
        telegramAPIBaseURL: URL = TelegramClient.defaultAPIBaseURL,
        localDelivery: LocalNotificationDelivering = UserNotificationCenterDelivery(),
        cooldown: CooldownTracker = CooldownTracker(),
        hostName: @escaping @Sendable () -> String = { NotificationDispatcher.currentHostName() },
        clock: @escaping @Sendable () -> Date = { Date() },
        logger: Logger = Logger(subsystem: WideAwakeConstants.appBundleIdentifier, category: "Notifications")
    ) {
        self.secrets = secrets
        self.ntfyClient = NtfyClient(session: session)
        self.discordClient = DiscordClient(session: session)
        self.telegramClient = TelegramClient(session: session, apiBaseURL: telegramAPIBaseURL)
        self.localDelivery = localDelivery
        self.cooldown = cooldown
        self.hostName = hostName
        self.clock = clock
        self.logger = logger
    }

    /// Name of this Mac as shown in System Settings.
    static func currentHostName() -> String {
        Host.current().localizedName ?? ProcessInfo.processInfo.hostName
    }

    /// Delivers an alert when its event type is enabled, a channel is configured and the cooldown allows it.
    /// - Parameters:
    ///   - event: Alert to deliver.
    ///   - config: Current notification settings.
    ///   - isOfflineMode: When `true`, only a native macOS notification is shown and no network request is made.
    @discardableResult
    func dispatch(
        _ event: NotificationEvent,
        config: NotificationConfig,
        isOfflineMode: Bool
    ) async -> NotificationDispatchReport {
        guard config.enabledEvents.contains(event.type) else {
            return NotificationDispatchReport(suppression: .eventDisabled, results: [])
        }
        guard config.hasEnabledChannel else {
            return NotificationDispatchReport(suppression: .noChannelsEnabled, results: [])
        }

        cooldown.defaultCooldown = config.cooldownSeconds
        guard cooldown.registerAttempt(event.type) else {
            let remaining = cooldown.remainingCooldown(for: event.type)
            return NotificationDispatchReport(suppression: .cooldown(remainingSeconds: remaining), results: [])
        }

        let message = NotificationMessage.make(from: event, hostName: hostName(), timestamp: clock())
        let channels = isOfflineMode ? [NotificationChannel.local] : enabledChannels(in: config)
        let results = await deliver(message, to: channels, config: config)
        return NotificationDispatchReport(suppression: nil, results: results)
    }

    /// Sends a test message through one channel. The cooldown and the enabled flag are ignored.
    func sendTest(channel: NotificationChannel, config: NotificationConfig) async -> ChannelDeliveryResult {
        let message = NotificationMessage.test(hostName: hostName(), timestamp: clock())
        let results = await deliver(message, to: [channel], config: config)
        return results[0]
    }

    /// Sends a test message through every enabled channel. Used by `wideawake notify test`.
    /// - Parameters:
    ///   - config: Current notification settings.
    ///   - isOfflineMode: When `true`, only a native macOS notification is shown.
    /// - Returns: One result per attempted channel, empty when no channel is enabled.
    func sendTestAllEnabled(config: NotificationConfig, isOfflineMode: Bool) async -> [ChannelDeliveryResult] {
        let channels = isOfflineMode ? [NotificationChannel.local] : enabledChannels(in: config)
        guard !channels.isEmpty else { return [] }
        let message = NotificationMessage.test(hostName: hostName(), timestamp: clock())
        return await deliver(message, to: channels, config: config)
    }

    private func enabledChannels(in config: NotificationConfig) -> [NotificationChannel] {
        var channels: [NotificationChannel] = []
        if config.ntfy.isEnabled { channels.append(.ntfy) }
        if config.discord.isEnabled { channels.append(.discord) }
        if config.telegram.isEnabled { channels.append(.telegram) }
        return channels
    }

    private func deliver(
        _ message: NotificationMessage,
        to channels: [NotificationChannel],
        config: NotificationConfig
    ) async -> [ChannelDeliveryResult] {
        let operations = channels.map { ($0, makeOperation(for: $0, config: config, message: message)) }
        let outcomes = await withTaskGroup(of: ChannelDeliveryResult.self) { group in
            for (channel, operation) in operations {
                group.addTask { await Self.run(operation, for: channel) }
            }
            var collected: [ChannelDeliveryResult] = []
            for await result in group {
                collected.append(result)
            }
            return collected
        }
        for result in outcomes {
            if case .failed(let reason) = result.outcome {
                logger.error("Delivery through \(result.channel.displayName, privacy: .public) failed: \(reason, privacy: .public)")
            }
        }
        return channels.compactMap { channel in outcomes.first { $0.channel == channel } }
    }

    private static func run(_ operation: Operation, for channel: NotificationChannel) async -> ChannelDeliveryResult {
        do {
            try await operation()
            return ChannelDeliveryResult(channel: channel, outcome: .delivered)
        } catch {
            return ChannelDeliveryResult(channel: channel, outcome: .failed(error.localizedDescription))
        }
    }

    private func makeOperation(
        for channel: NotificationChannel,
        config: NotificationConfig,
        message: NotificationMessage
    ) -> Operation {
        switch channel {
        case .ntfy:
            let client = ntfyClient
            let settings = config.ntfy
            let secret = secrets.secret(for: .ntfyAuthToken)
            return { try await client.send(config: settings, secret: secret, message: message) }
        case .discord:
            let client = discordClient
            let webhookURL = secrets.secret(for: .discordWebhookURL)
            return { try await client.send(webhookURL: webhookURL, message: message) }
        case .telegram:
            let client = telegramClient
            let settings = config.telegram
            let botToken = secrets.secret(for: .telegramBotToken)
            return { try await client.send(config: settings, botToken: botToken, message: message) }
        case .local:
            let delivery = localDelivery
            return { try await delivery.deliver(title: message.headline, body: message.plainDetails()) }
        }
    }
}
