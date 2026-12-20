import Foundation
import SharedKit

/// Sends HTML formatted messages through the Telegram Bot API.
struct TelegramClient {
    static let defaultAPIBaseURL = URL(string: "https://api.telegram.org")!

    private let session: URLSession
    private let apiBaseURL: URL

    /// Creates a client.
    /// - Parameters:
    ///   - session: Session used for the request, injectable for tests.
    ///   - apiBaseURL: Bot API host, injectable for tests.
    init(session: URLSession = .shared, apiBaseURL: URL = TelegramClient.defaultAPIBaseURL) {
        self.session = session
        self.apiBaseURL = apiBaseURL
    }

    /// Builds `POST {apiBaseURL}/bot{token}/sendMessage` for the message.
    /// - Parameters:
    ///   - config: Chat ID and silent flag.
    ///   - botToken: Bot token stored in the Keychain.
    ///   - message: Content to publish.
    /// - Throws: `NotificationDeliveryError` when the token or chat ID is missing or invalid.
    func makeRequest(config: TelegramConfig, botToken: String?, message: NotificationMessage) throws -> URLRequest {
        let token = botToken?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !token.isEmpty else {
            throw NotificationDeliveryError.missingSecret(.telegramBotToken)
        }
        let chatID = config.chatID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !chatID.isEmpty else {
            throw NotificationDeliveryError.invalidConfiguration("The Telegram chat ID is empty.")
        }
        guard let url = URL(string: apiBaseURL.absoluteString + "/bot\(token)/sendMessage") else {
            throw NotificationDeliveryError.invalidConfiguration("The Telegram bot token contains invalid characters.")
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = NotificationHTTP.requestTimeout
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try Self.encode(
            Payload(
                chatID: chatID,
                text: message.htmlBody(),
                parseMode: "HTML",
                disableNotification: config.isSilent
            )
        )
        return request
    }

    /// Publishes the message.
    /// - Throws: `NotificationDeliveryError` when the request cannot be built or Telegram rejects it.
    func send(config: TelegramConfig, botToken: String?, message: NotificationMessage) async throws {
        let request = try makeRequest(config: config, botToken: botToken, message: message)
        try await NotificationHTTP.perform(request, using: session)
    }

    private static func encode(_ payload: Payload) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        do {
            return try encoder.encode(payload)
        } catch {
            throw NotificationDeliveryError.invalidConfiguration("The Telegram payload could not be encoded.")
        }
    }

    private struct Payload: Encodable {
        let chatID: String
        let text: String
        let parseMode: String
        let disableNotification: Bool

        private enum CodingKeys: String, CodingKey {
            case chatID = "chat_id"
            case text
            case parseMode = "parse_mode"
            case disableNotification = "disable_notification"
        }
    }
}
