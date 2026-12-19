import Foundation
import SharedKit

/// Delivery channels a notification can leave the app through.
enum NotificationChannel: String, CaseIterable, Equatable, Hashable, Sendable {
    case ntfy
    case discord
    case telegram
    case local

    /// Human readable name shown in settings and CLI output.
    var displayName: String {
        switch self {
        case .ntfy: return "ntfy"
        case .discord: return "Discord"
        case .telegram: return "Telegram"
        case .local: return "macOS notification"
        }
    }
}

/// Failures that can occur while delivering a notification.
enum NotificationDeliveryError: Error, Equatable, LocalizedError {
    case invalidConfiguration(String)
    case missingSecret(SecretKey)
    case httpStatus(Int)
    case transport(String)
    case localNotificationDenied

    var errorDescription: String? {
        switch self {
        case .invalidConfiguration(let reason):
            return "Invalid notification configuration: \(reason)"
        case .missingSecret(let key):
            return "Missing secret in Keychain: \(key.rawValue)"
        case .httpStatus(let code):
            return "The notification service answered with HTTP status \(code)."
        case .transport(let reason):
            return "The notification could not be sent: \(reason)"
        case .localNotificationDenied:
            return "macOS notifications are not allowed for WideAwake."
        }
    }
}

/// One labeled line of a notification, for example `Battery: 18% (threshold: 20%)`.
struct NotificationDetail: Equatable, Sendable {
    var label: String
    var value: String
    var note: String?

    init(label: String, value: String, note: String? = nil) {
        self.label = label
        self.value = value
        self.note = note
    }
}

/// Channel independent content of a notification.
struct NotificationMessage: Equatable, Sendable {
    static let brand = "WideAwake"

    /// Event that produced the message, or `nil` for a test notification.
    var eventType: NotificationEventType?
    var title: String
    var severity: NotificationSeverity
    var hostName: String
    var details: [NotificationDetail]
    var timestamp: Date

    /// Whether the message is a manually triggered test.
    var isTest: Bool {
        eventType == nil
    }

    /// Title with the product prefix, for example `WideAwake — Low Battery`.
    var headline: String {
        "\(Self.brand) — \(title)"
    }

    /// Builds the message for an alert event.
    static func make(from event: NotificationEvent, hostName: String, timestamp: Date) -> NotificationMessage {
        NotificationMessage(
            eventType: event.type,
            title: title(for: event.type),
            severity: event.severity,
            hostName: hostName,
            details: details(for: event),
            timestamp: timestamp
        )
    }

    /// Builds the message used by the Settings "Send Test" button and `wideawake notify test`.
    static func test(hostName: String, timestamp: Date) -> NotificationMessage {
        NotificationMessage(
            eventType: nil,
            title: "Test Notification",
            severity: .info,
            hostName: hostName,
            details: [NotificationDetail(label: "Message", value: "This channel is configured correctly")],
            timestamp: timestamp
        )
    }

    /// Plain text detail lines without host and title.
    func plainDetails() -> String {
        details.map { Self.render($0, emphasis: { $0 }) }.joined(separator: "\n")
    }

    /// Plain text body with the host, the event title and every detail line.
    func plainTextBody() -> String {
        "Host: \(hostName)\nEvent: \(title)\n\(plainDetails())"
    }

    /// Detail lines with Markdown emphasis for Discord embeds.
    func markdownDescription() -> String {
        details.map { Self.render($0, emphasis: { "**\($0)**" }) }.joined(separator: "\n")
    }

    /// HTML message for Telegram with every dynamic value escaped.
    func htmlBody() -> String {
        var lines = ["<b>\(Self.escapeHTML(headline))</b>", "Host: <b>\(Self.escapeHTML(hostName))</b>"]
        lines += details.map { detail in
            Self.render(
                NotificationDetail(
                    label: Self.escapeHTML(detail.label),
                    value: Self.escapeHTML(detail.value),
                    note: detail.note.map(Self.escapeHTML)
                ),
                emphasis: { "<b>\($0)</b>" }
            )
        }
        return lines.joined(separator: "\n")
    }

    /// Escapes the characters Telegram's HTML parse mode treats as markup.
    static func escapeHTML(_ text: String) -> String {
        text
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
    }

    private static func render(_ detail: NotificationDetail, emphasis: (String) -> String) -> String {
        var line = "\(detail.label): \(emphasis(detail.value))"
        if let note = detail.note {
            line += " \(note)"
        }
        return line
    }

    private static func title(for type: NotificationEventType) -> String {
        switch type {
        case .lowBattery: return "Low Battery"
        case .overheating: return "Overheating"
        case .ssidLost: return "Left Trusted Wi-Fi"
        case .timerExpired: return "Timer Expired"
        }
    }

    private static func details(for event: NotificationEvent) -> [NotificationDetail] {
        switch event.type {
        case .lowBattery:
            return [batteryDetail(for: event), actionDetail(for: event.action)]
        case .overheating:
            return [thermalDetail(for: event), actionDetail(for: event.action)]
        case .ssidLost:
            return [
                NotificationDetail(label: "Wi-Fi", value: "Left trusted network"),
                NotificationDetail(label: "Action", value: "Session stopped")
            ]
        case .timerExpired:
            return [
                NotificationDetail(label: "Timer", value: "Expired"),
                NotificationDetail(label: "Action", value: "Session stopped")
            ]
        }
    }

    private static func batteryDetail(for event: NotificationEvent) -> NotificationDetail {
        NotificationDetail(
            label: "Battery",
            value: event.batteryPercent.map { "\($0)%" } ?? "unknown",
            note: event.batteryThresholdPercent.map { "(threshold: \($0)%)" }
        )
    }

    private static func thermalDetail(for event: NotificationEvent) -> NotificationDetail {
        NotificationDetail(
            label: "Thermal state",
            value: event.thermalState.map { $0.rawValue.capitalized } ?? "unknown"
        )
    }

    private static func actionDetail(for action: GuardAction?) -> NotificationDetail {
        let text: String
        switch action ?? .none {
        case .none: text = "None (alert only)"
        case .lowPower: text = "Low Power Mode enabled"
        case .sleep: text = "Mac put to sleep"
        }
        return NotificationDetail(label: "Action", value: text)
    }
}

/// Shared HTTP plumbing of the webhook clients.
enum NotificationHTTP {
    static let requestTimeout: TimeInterval = 15

    /// Sends the request and requires a 2xx answer.
    /// - Throws: `NotificationDeliveryError.transport` for connection problems and `.httpStatus` for non-2xx answers.
    static func perform(_ request: URLRequest, using session: URLSession) async throws {
        let response: URLResponse
        do {
            (_, response) = try await session.data(for: request)
        } catch {
            throw NotificationDeliveryError.transport((error as? URLError)?.localizedDescription ?? error.localizedDescription)
        }
        guard let http = response as? HTTPURLResponse else {
            throw NotificationDeliveryError.transport("Unexpected response type")
        }
        guard (200..<300).contains(http.statusCode) else {
            throw NotificationDeliveryError.httpStatus(http.statusCode)
        }
    }

    /// Parses an http(s) URL with a host.
    static func validatedURL(_ string: String, requiresHTTPS: Bool = false) -> URL? {
        let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed), let scheme = url.scheme?.lowercased(), url.host != nil else {
            return nil
        }
        let allowed = requiresHTTPS ? ["https"] : ["http", "https"]
        return allowed.contains(scheme) ? url : nil
    }

    /// ISO-8601 representation used by webhook payloads.
    static func isoTimestamp(_ date: Date) -> String {
        ISO8601DateFormatter().string(from: date)
    }
}
