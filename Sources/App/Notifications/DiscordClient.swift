import Foundation
import SharedKit

/// Posts color-coded embed cards to a Discord webhook.
struct DiscordClient {
    /// Embed color for informational messages and tests.
    static let greenColor = 3_066_993
    /// Embed color for warnings.
    static let yellowColor = 16_776_960
    /// Embed color for critical alerts.
    static let redColor = 15_158_332

    private let session: URLSession

    /// Creates a client.
    /// - Parameter session: Session used for the request, injectable for tests.
    init(session: URLSession = .shared) {
        self.session = session
    }

    /// Builds the webhook request carrying one embed for the message.
    /// - Parameters:
    ///   - webhookURL: Webhook URL stored in the Keychain.
    ///   - message: Content to publish.
    /// - Throws: `NotificationDeliveryError` when the URL is missing or invalid.
    func makeRequest(webhookURL: String?, message: NotificationMessage) throws -> URLRequest {
        let trimmed = webhookURL?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !trimmed.isEmpty else {
            throw NotificationDeliveryError.missingSecret(.discordWebhookURL)
        }
        guard let url = NotificationHTTP.validatedURL(trimmed, requiresHTTPS: true) else {
            throw NotificationDeliveryError.invalidConfiguration("The Discord webhook URL is not a valid https URL.")
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = NotificationHTTP.requestTimeout
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try Self.encode(payload(for: message))
        return request
    }

    /// Publishes the message.
    /// - Throws: `NotificationDeliveryError` when the request cannot be built or Discord rejects it.
    func send(webhookURL: String?, message: NotificationMessage) async throws {
        let request = try makeRequest(webhookURL: webhookURL, message: message)
        try await NotificationHTTP.perform(request, using: session)
    }

    /// Embed color for a severity.
    static func color(for severity: NotificationSeverity) -> Int {
        switch severity {
        case .info: return greenColor
        case .warning: return yellowColor
        case .critical: return redColor
        }
    }

    private func payload(for message: NotificationMessage) -> Payload {
        Payload(embeds: [
            Embed(
                title: message.headline,
                description: message.markdownDescription(),
                color: Self.color(for: message.severity),
                timestamp: NotificationHTTP.isoTimestamp(message.timestamp),
                footer: Footer(text: message.hostName)
            )
        ])
    }

    private static func encode(_ payload: Payload) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        do {
            return try encoder.encode(payload)
        } catch {
            throw NotificationDeliveryError.invalidConfiguration("The Discord payload could not be encoded.")
        }
    }

    private struct Payload: Encodable {
        let embeds: [Embed]
    }

    private struct Embed: Encodable {
        let title: String
        let description: String
        let color: Int
        let timestamp: String
        let footer: Footer
    }

    private struct Footer: Encodable {
        let text: String
    }
}
