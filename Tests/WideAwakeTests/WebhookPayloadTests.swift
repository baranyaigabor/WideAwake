import Foundation
import SharedKit
import XCTest
@testable import WideAwake

final class NtfyClientTests: XCTestCase {
    private let client = NtfyClient(session: MockNetwork.makeSession())

    override func setUp() {
        super.setUp()
        MockNetwork.reset()
    }

    private func config(
        server: String = "https://ntfy.example.com",
        topic: String = "alerts",
        auth: NtfyAuthMethod = .none,
        username: String = ""
    ) -> NtfyConfig {
        NtfyConfig(isEnabled: true, serverURL: server, topic: topic, authMethod: auth, basicUsername: username)
    }

    private func decodedTitle(_ header: String?) throws -> String {
        let value = try XCTUnwrap(header)
        let prefix = "=?UTF-8?B?"
        XCTAssertTrue(value.hasPrefix(prefix) && value.hasSuffix("?="))
        let encoded = String(value.dropFirst(prefix.count).dropLast(2))
        let data = try XCTUnwrap(Data(base64Encoded: encoded))
        return String(decoding: data, as: UTF8.self)
    }

    func testBuildsPostRequestToServerAndTopic() throws {
        let request = try client.makeRequest(config: config(), secret: nil, message: WebhookFixtures.message())

        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertEqual(request.url?.absoluteString, "https://ntfy.example.com/alerts")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Content-Type"), "text/plain; charset=utf-8")
    }

    func testTrailingSlashOfServerIsNotDuplicated() throws {
        let request = try client.makeRequest(
            config: config(server: "https://ntfy.example.com///"),
            secret: nil,
            message: WebhookFixtures.message()
        )

        XCTAssertEqual(request.url?.absoluteString, "https://ntfy.example.com/alerts")
    }

    func testTopicIsPercentEncoded() throws {
        let request = try client.makeRequest(
            config: config(topic: "my alerts"),
            secret: nil,
            message: WebhookFixtures.message()
        )

        XCTAssertEqual(request.url?.absoluteString, "https://ntfy.example.com/my%20alerts")
    }

    func testRejectsEmptyTopic() {
        XCTAssertThrowsError(
            try client.makeRequest(config: config(topic: "  "), secret: nil, message: WebhookFixtures.message())
        ) { error in
            guard case NotificationDeliveryError.invalidConfiguration = error else {
                return XCTFail("Unexpected error \(error)")
            }
        }
    }

    func testRejectsTopicContainingSlash() {
        XCTAssertThrowsError(
            try client.makeRequest(config: config(topic: "a/b"), secret: nil, message: WebhookFixtures.message())
        ) { error in
            guard case NotificationDeliveryError.invalidConfiguration = error else {
                return XCTFail("Unexpected error \(error)")
            }
        }
    }

    func testRejectsInvalidServerURL() {
        XCTAssertThrowsError(
            try client.makeRequest(config: config(server: "ftp://example.com"), secret: nil, message: WebhookFixtures.message())
        ) { error in
            guard case NotificationDeliveryError.invalidConfiguration = error else {
                return XCTFail("Unexpected error \(error)")
            }
        }
    }

    func testTitleHeaderCarriesEncodedHeadline() throws {
        let request = try client.makeRequest(config: config(), secret: nil, message: WebhookFixtures.message())

        let title = try decodedTitle(request.value(forHTTPHeaderField: "Title"))

        XCTAssertEqual(title, "WideAwake — Low Battery")
    }

    func testPriorityFollowsSeverity() throws {
        let warning = WebhookFixtures.message(for: NotificationEvent(type: .lowBattery, action: .lowPower))
        let critical = WebhookFixtures.message(for: NotificationEvent(type: .lowBattery, action: .sleep))
        let info = WebhookFixtures.message(for: NotificationEvent(type: .timerExpired))

        let priorities = try [warning, critical, info].map {
            try client.makeRequest(config: config(), secret: nil, message: $0).value(forHTTPHeaderField: "Priority")
        }

        XCTAssertEqual(priorities, ["high", "urgent", "default"])
    }

    func testTagsFollowEventType() throws {
        let events: [NotificationEventType: String] = [
            .lowBattery: "warning,battery",
            .overheating: "fire,thermometer",
            .ssidLost: "warning,signal_strength",
            .timerExpired: "alarm_clock"
        ]

        for (type, expectedTags) in events {
            let message = WebhookFixtures.message(for: NotificationEvent(type: type))
            let request = try client.makeRequest(config: config(), secret: nil, message: message)
            XCTAssertEqual(request.value(forHTTPHeaderField: "Tags"), expectedTags, "tags for \(type)")
        }
    }

    func testTestMessageUsesCheckmarkTag() throws {
        let request = try client.makeRequest(config: config(), secret: nil, message: WebhookFixtures.testMessage())

        XCTAssertEqual(request.value(forHTTPHeaderField: "Tags"), "white_check_mark")
    }

    func testNoAuthorizationHeaderWithoutAuthMethod() throws {
        let request = try client.makeRequest(config: config(auth: .none), secret: "ignored", message: WebhookFixtures.message())

        XCTAssertNil(request.value(forHTTPHeaderField: "Authorization"))
    }

    func testBearerAuthorization() throws {
        let request = try client.makeRequest(config: config(auth: .bearer), secret: " tk_abc \n", message: WebhookFixtures.message())

        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer tk_abc")
    }

    func testBasicAuthorization() throws {
        let request = try client.makeRequest(
            config: config(auth: .basic, username: "alice"),
            secret: "pa:ss",
            message: WebhookFixtures.message()
        )

        let expected = "Basic " + Data("alice:pa:ss".utf8).base64EncodedString()
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), expected)
    }

    func testExplicitAuthorizationSchemeIsPassedThrough() throws {
        let request = try client.makeRequest(
            config: config(auth: .bearer),
            secret: "Basic dXNlcjpwYXNz",
            message: WebhookFixtures.message()
        )

        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Basic dXNlcjpwYXNz")
    }

    func testMissingSecretThrowsWhenAuthenticationIsConfigured() {
        XCTAssertThrowsError(
            try client.makeRequest(config: config(auth: .bearer), secret: "  ", message: WebhookFixtures.message())
        ) { error in
            XCTAssertEqual(error as? NotificationDeliveryError, .missingSecret(.ntfyAuthToken))
        }
    }

    func testSentBodyIsUTF8PlainText() async throws {
        let message = WebhookFixtures.message(hostName: "Józsi MacBook Pró")

        try await client.send(config: config(), secret: nil, message: message)

        let recorded = try XCTUnwrap(MockNetwork.requests.first)
        XCTAssertEqual(recorded.bodyText, message.plainTextBody())
        XCTAssertTrue(recorded.bodyText.contains("Host: Józsi MacBook Pró"))
        XCTAssertTrue(recorded.bodyText.contains("Event: Low Battery"))
        XCTAssertTrue(recorded.bodyText.contains("Battery: 18% (threshold: 20%)"))
        XCTAssertTrue(recorded.bodyText.contains("Action: Low Power Mode enabled"))
    }

    func testServerErrorIsReportedAsHTTPStatus() async {
        MockNetwork.respondToAll(with: .status(503))

        do {
            try await client.send(config: config(), secret: nil, message: WebhookFixtures.message())
            XCTFail("Expected an error")
        } catch {
            XCTAssertEqual(error as? NotificationDeliveryError, .httpStatus(503))
        }
    }

    func testUnauthorizedIsReportedAsHTTPStatus() async {
        MockNetwork.respondToAll(with: .status(401))

        do {
            try await client.send(config: config(), secret: nil, message: WebhookFixtures.message())
            XCTFail("Expected an error")
        } catch {
            XCTAssertEqual(error as? NotificationDeliveryError, .httpStatus(401))
        }
    }

    func testConnectionFailureIsReportedAsTransportError() async {
        MockNetwork.respondToAll(with: .failure(.notConnectedToInternet))

        do {
            try await client.send(config: config(), secret: nil, message: WebhookFixtures.message())
            XCTFail("Expected an error")
        } catch {
            guard case NotificationDeliveryError.transport = error else {
                return XCTFail("Unexpected error \(error)")
            }
        }
    }

    func testAnyTwoHundredRangeStatusSucceeds() async throws {
        MockNetwork.respondToAll(with: .status(204))

        try await client.send(config: config(), secret: nil, message: WebhookFixtures.message())

        XCTAssertEqual(MockNetwork.requests.count, 1)
    }
}

final class DiscordClientTests: XCTestCase {
    private let client = DiscordClient(session: MockNetwork.makeSession())

    override func setUp() {
        super.setUp()
        MockNetwork.reset()
    }

    private func embed(of request: URLRequest, body: Data) throws -> [String: Any] {
        let object = try JSONSerialization.jsonObject(with: body)
        let root = try XCTUnwrap(object as? [String: Any])
        let embeds = try XCTUnwrap(root["embeds"] as? [[String: Any]])
        XCTAssertEqual(embeds.count, 1)
        return try XCTUnwrap(embeds.first)
    }

    private func sentEmbed(for message: NotificationMessage) async throws -> [String: Any] {
        MockNetwork.reset()
        try await client.send(webhookURL: WebhookFixtures.discordWebhookURL, message: message)
        let recorded = try XCTUnwrap(MockNetwork.requests.first)
        return try embed(of: recorded.request, body: recorded.body)
    }

    func testPostsJSONToWebhookURL() async throws {
        try await client.send(webhookURL: WebhookFixtures.discordWebhookURL, message: WebhookFixtures.message())

        let recorded = try XCTUnwrap(MockNetwork.requests.first)
        XCTAssertEqual(recorded.method, "POST")
        XCTAssertEqual(recorded.url?.absoluteString, WebhookFixtures.discordWebhookURL)
        XCTAssertEqual(recorded.header("Content-Type"), "application/json")
    }

    func testEmbedStructure() async throws {
        let embed = try await sentEmbed(for: WebhookFixtures.message())

        XCTAssertEqual(embed["title"] as? String, "WideAwake — Low Battery")
        XCTAssertEqual(
            embed["description"] as? String,
            "Battery: **18%** (threshold: 20%)\nAction: **Low Power Mode enabled**"
        )
        XCTAssertEqual(embed["color"] as? Int, DiscordClient.yellowColor)
        XCTAssertEqual(embed["timestamp"] as? String, WebhookFixtures.referenceTimestamp)
        let footer = try XCTUnwrap(embed["footer"] as? [String: Any])
        XCTAssertEqual(footer["text"] as? String, WebhookFixtures.hostName)
    }

    func testColorConstantsMatchDiscordDecimalCodes() {
        XCTAssertEqual(DiscordClient.greenColor, 3_066_993)
        XCTAssertEqual(DiscordClient.yellowColor, 16_776_960)
        XCTAssertEqual(DiscordClient.redColor, 15_158_332)
    }

    func testColorFollowsSeverity() {
        XCTAssertEqual(DiscordClient.color(for: .info), 3_066_993)
        XCTAssertEqual(DiscordClient.color(for: .warning), 16_776_960)
        XCTAssertEqual(DiscordClient.color(for: .critical), 15_158_332)
    }

    func testSentColorsForInfoWarningAndCriticalMessages() async throws {
        let info = try await sentEmbed(for: WebhookFixtures.testMessage())
        let warning = try await sentEmbed(for: WebhookFixtures.message())
        let critical = try await sentEmbed(
            for: WebhookFixtures.message(for: NotificationEvent(type: .overheating, thermalState: .critical, action: .sleep))
        )

        XCTAssertEqual(info["color"] as? Int, 3_066_993)
        XCTAssertEqual(warning["color"] as? Int, 16_776_960)
        XCTAssertEqual(critical["color"] as? Int, 15_158_332)
    }

    func testMissingWebhookURLThrows() {
        for value in [nil, "", "   "] as [String?] {
            XCTAssertThrowsError(try client.makeRequest(webhookURL: value, message: WebhookFixtures.message())) { error in
                XCTAssertEqual(error as? NotificationDeliveryError, .missingSecret(.discordWebhookURL))
            }
        }
    }

    func testPlainHTTPWebhookURLIsRejected() {
        XCTAssertThrowsError(
            try client.makeRequest(webhookURL: "http://discord.com/api/webhooks/1/x", message: WebhookFixtures.message())
        ) { error in
            guard case NotificationDeliveryError.invalidConfiguration = error else {
                return XCTFail("Unexpected error \(error)")
            }
        }
    }

    func testBadRequestIsReportedAsHTTPStatus() async {
        MockNetwork.respondToAll(with: .status(400))

        do {
            try await client.send(webhookURL: WebhookFixtures.discordWebhookURL, message: WebhookFixtures.message())
            XCTFail("Expected an error")
        } catch {
            XCTAssertEqual(error as? NotificationDeliveryError, .httpStatus(400))
        }
    }

    func testRateLimitIsReportedAsHTTPStatus() async {
        MockNetwork.respondToAll(with: .status(429))

        do {
            try await client.send(webhookURL: WebhookFixtures.discordWebhookURL, message: WebhookFixtures.message())
            XCTFail("Expected an error")
        } catch {
            XCTAssertEqual(error as? NotificationDeliveryError, .httpStatus(429))
        }
    }

    func testSuccessfulNoContentAnswerIsAccepted() async throws {
        MockNetwork.respondToAll(with: .status(204))

        try await client.send(webhookURL: WebhookFixtures.discordWebhookURL, message: WebhookFixtures.message())

        XCTAssertEqual(MockNetwork.requests.count, 1)
    }
}

final class TelegramClientTests: XCTestCase {
    private let client = TelegramClient(
        session: MockNetwork.makeSession(),
        apiBaseURL: WebhookFixtures.telegramBaseURL
    )
    private let chat = TelegramConfig(isEnabled: true, chatID: "-100123", isSilent: false)

    override func setUp() {
        super.setUp()
        MockNetwork.reset()
    }

    private func sentJSON(config: TelegramConfig, message: NotificationMessage) async throws -> [String: Any] {
        MockNetwork.reset()
        try await client.send(config: config, botToken: WebhookFixtures.telegramToken, message: message)
        return try XCTUnwrap(MockNetwork.requests.first).jsonObject()
    }

    func testPostsToSendMessageEndpointOfBot() async throws {
        try await client.send(config: chat, botToken: WebhookFixtures.telegramToken, message: WebhookFixtures.message())

        let recorded = try XCTUnwrap(MockNetwork.requests.first)
        XCTAssertEqual(recorded.method, "POST")
        XCTAssertEqual(recorded.url?.absoluteString, "https://telegram.test/bot123456:ABC-DEF/sendMessage")
        XCTAssertEqual(recorded.header("Content-Type"), "application/json")
    }

    func testJSONBodyFields() async throws {
        let json = try await sentJSON(config: chat, message: WebhookFixtures.message())

        XCTAssertEqual(json["chat_id"] as? String, "-100123")
        XCTAssertEqual(json["parse_mode"] as? String, "HTML")
        XCTAssertEqual(json["disable_notification"] as? Bool, false)
        XCTAssertEqual(
            json["text"] as? String,
            "<b>WideAwake — Low Battery</b>\nHost: <b>Test-Mac</b>\nBattery: <b>18%</b> (threshold: 20%)\nAction: <b>Low Power Mode enabled</b>"
        )
    }

    func testSilentFlagDisablesNotification() async throws {
        let silent = TelegramConfig(isEnabled: true, chatID: "42", isSilent: true)

        let json = try await sentJSON(config: silent, message: WebhookFixtures.message())

        XCTAssertEqual(json["disable_notification"] as? Bool, true)
        XCTAssertEqual(json["chat_id"] as? String, "42")
    }

    func testDynamicValuesAreHTMLEscaped() async throws {
        let message = WebhookFixtures.message(hostName: "Mac <&> \"Pro\"")

        let json = try await sentJSON(config: chat, message: message)

        let text = try XCTUnwrap(json["text"] as? String)
        XCTAssertTrue(text.contains("Host: <b>Mac &lt;&amp;&gt; \"Pro\"</b>"))
        XCTAssertFalse(text.contains("<&>"))
    }

    func testEscapeHTMLEscapesAmpersandBeforeAngleBrackets() {
        XCTAssertEqual(NotificationMessage.escapeHTML("a & b < c > d"), "a &amp; b &lt; c &gt; d")
        XCTAssertEqual(NotificationMessage.escapeHTML("&lt;"), "&amp;lt;")
    }

    func testMissingTokenThrows() {
        for value in [nil, "", "  "] as [String?] {
            XCTAssertThrowsError(
                try client.makeRequest(config: chat, botToken: value, message: WebhookFixtures.message())
            ) { error in
                XCTAssertEqual(error as? NotificationDeliveryError, .missingSecret(.telegramBotToken))
            }
        }
    }

    func testEmptyChatIDThrows() {
        let noChat = TelegramConfig(isEnabled: true, chatID: " ", isSilent: false)

        XCTAssertThrowsError(
            try client.makeRequest(config: noChat, botToken: WebhookFixtures.telegramToken, message: WebhookFixtures.message())
        ) { error in
            guard case NotificationDeliveryError.invalidConfiguration = error else {
                return XCTFail("Unexpected error \(error)")
            }
        }
    }

    func testForbiddenIsReportedAsHTTPStatus() async {
        MockNetwork.respondToAll(with: .status(403))

        do {
            try await client.send(config: chat, botToken: WebhookFixtures.telegramToken, message: WebhookFixtures.message())
            XCTFail("Expected an error")
        } catch {
            XCTAssertEqual(error as? NotificationDeliveryError, .httpStatus(403))
        }
    }

    func testConnectionFailureIsReportedAsTransportError() async {
        MockNetwork.respondToAll(with: .failure(.timedOut))

        do {
            try await client.send(config: chat, botToken: WebhookFixtures.telegramToken, message: WebhookFixtures.message())
            XCTFail("Expected an error")
        } catch {
            guard case NotificationDeliveryError.transport = error else {
                return XCTFail("Unexpected error \(error)")
            }
        }
    }
}
