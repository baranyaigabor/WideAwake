import Foundation
import SharedKit

/// Publishes notifications to an ntfy topic.
struct NtfyClient {
    private let session: URLSession

    /// Creates a client.
    /// - Parameter session: Session used for the request, injectable for tests.
    init(session: URLSession = .shared) {
        self.session = session
    }

    /// Builds `POST {serverURL}/{topic}` for the message.
    /// - Parameters:
    ///   - config: Server, topic and authentication method.
    ///   - secret: Access token or password stored in the Keychain.
    ///   - message: Content to publish.
    /// - Throws: `NotificationDeliveryError` for an invalid configuration or a missing secret.
    func makeRequest(config: NtfyConfig, secret: String?, message: NotificationMessage) throws -> URLRequest {
        var request = URLRequest(url: try makeURL(for: config))
        request.httpMethod = "POST"
        request.timeoutInterval = NotificationHTTP.requestTimeout
        request.httpBody = Data(message.plainTextBody().utf8)
        request.setValue("text/plain; charset=utf-8", forHTTPHeaderField: "Content-Type")
        request.setValue(Self.encodeHeaderValue(message.headline), forHTTPHeaderField: "Title")
        request.setValue(Self.priority(for: message.severity), forHTTPHeaderField: "Priority")
        request.setValue(Self.tags(for: message), forHTTPHeaderField: "Tags")
        if let authorization = try makeAuthorization(config: config, secret: secret) {
            request.setValue(authorization, forHTTPHeaderField: "Authorization")
        }
        return request
    }

    /// Publishes the message.
    /// - Throws: `NotificationDeliveryError` when the request cannot be built or the server rejects it.
    func send(config: NtfyConfig, secret: String?, message: NotificationMessage) async throws {
        let request = try makeRequest(config: config, secret: secret, message: message)
        try await NotificationHTTP.perform(request, using: session)
    }

    private func makeURL(for config: NtfyConfig) throws -> URL {
        let topic = config.topic.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !topic.isEmpty else {
            throw NotificationDeliveryError.invalidConfiguration("The ntfy topic is empty.")
        }
        guard let server = NotificationHTTP.validatedURL(config.serverURL) else {
            throw NotificationDeliveryError.invalidConfiguration("The ntfy server URL is not a valid http(s) URL.")
        }
        guard let encodedTopic = topic.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
              !encodedTopic.contains("/"),
              let url = URL(string: server.absoluteString.trimmingTrailingSlashes() + "/" + encodedTopic) else {
            throw NotificationDeliveryError.invalidConfiguration("The ntfy topic contains invalid characters.")
        }
        return url
    }

    private func makeAuthorization(config: NtfyConfig, secret: String?) throws -> String? {
        guard config.authMethod != .none else { return nil }
        let value = secret?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !value.isEmpty else {
            throw NotificationDeliveryError.missingSecret(.ntfyAuthToken)
        }
        if Self.hasExplicitScheme(value) {
            return value
        }
        switch config.authMethod {
        case .none:
            return nil
        case .bearer:
            return "Bearer \(value)"
        case .basic:
            let credentials = "\(config.basicUsername):\(value)"
            return "Basic \(Data(credentials.utf8).base64EncodedString())"
        }
    }

    /// Encodes non-ASCII header values as an RFC 2047 encoded word, which ntfy decodes.
    ///
    /// URLSession truncates raw non-ASCII header bytes on the wire, so the em dash in the title must be encoded.
    static func encodeHeaderValue(_ value: String) -> String {
        guard !value.allSatisfy({ $0.isASCII }) else { return value }
        return "=?UTF-8?B?\(Data(value.utf8).base64EncodedString())?="
    }

    private static func hasExplicitScheme(_ value: String) -> Bool {
        let lowered = value.lowercased()
        return lowered.hasPrefix("bearer ") || lowered.hasPrefix("basic ")
    }

    private static func priority(for severity: NotificationSeverity) -> String {
        switch severity {
        case .info: return "default"
        case .warning: return "high"
        case .critical: return "urgent"
        }
    }

    private static func tags(for message: NotificationMessage) -> String {
        guard let type = message.eventType else { return "white_check_mark" }
        switch type {
        case .lowBattery: return "warning,battery"
        case .overheating: return "fire,thermometer"
        case .ssidLost: return "warning,signal_strength"
        case .timerExpired: return "alarm_clock"
        }
    }
}

private extension String {
    func trimmingTrailingSlashes() -> String {
        var result = self
        while result.hasSuffix("/") {
            result.removeLast()
        }
        return result
    }
}
