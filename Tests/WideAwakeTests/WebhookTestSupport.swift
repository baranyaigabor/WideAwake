import Foundation
import SharedKit
import XCTest
@testable import WideAwake

/// Request captured by `MockURLProtocol`, including the fully read body.
struct RecordedRequest {
    let request: URLRequest
    let body: Data

    var url: URL? { request.url }
    var method: String? { request.httpMethod }

    /// Value of a request header.
    func header(_ name: String) -> String? {
        request.value(forHTTPHeaderField: name)
    }

    /// Body decoded as UTF-8 text.
    var bodyText: String {
        String(decoding: body, as: UTF8.self)
    }

    /// Body decoded as a JSON object.
    func jsonObject() throws -> [String: Any] {
        let object = try JSONSerialization.jsonObject(with: body)
        return try XCTUnwrap(object as? [String: Any])
    }
}

/// Canned answer produced by the mocked network.
struct MockResponse {
    var statusCode: Int = 200
    var body: Data = Data()
    var error: URLError?

    static let ok = MockResponse()

    static func status(_ code: Int) -> MockResponse {
        MockResponse(statusCode: code)
    }

    static func failure(_ code: URLError.Code) -> MockResponse {
        MockResponse(error: URLError(code))
    }
}

/// Process wide state of the mocked network, guarded by a lock because URLSession calls from other threads.
enum MockNetwork {
    private static let lock = NSLock()
    private static var recorded: [RecordedRequest] = []
    private static var responder: (RecordedRequest) -> MockResponse = { _ in .ok }

    /// Requests received since the last `reset()`, in arrival order.
    static var requests: [RecordedRequest] {
        lock.withLock { recorded }
    }

    /// Clears recorded requests and answers every request with `200 OK` again.
    static func reset() {
        lock.withLock {
            recorded = []
            responder = { _ in .ok }
        }
    }

    /// Installs the function that decides the answer for each request.
    static func respond(with newResponder: @escaping (RecordedRequest) -> MockResponse) {
        lock.withLock { responder = newResponder }
    }

    /// Answers every request with the same response.
    static func respondToAll(with response: MockResponse) {
        respond { _ in response }
    }

    /// Session whose traffic never leaves the process.
    static func makeSession() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [MockURLProtocol.self]
        return URLSession(configuration: configuration)
    }

    fileprivate static func handle(_ request: URLRequest) -> MockResponse {
        let entry = RecordedRequest(request: request, body: readBody(of: request))
        return lock.withLock {
            recorded.append(entry)
            return responder(entry)
        }
    }

    private static func readBody(of request: URLRequest) -> Data {
        if let body = request.httpBody { return body }
        guard let stream = request.httpBodyStream else { return Data() }
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while stream.hasBytesAvailable {
            let count = stream.read(&buffer, maxLength: buffer.count)
            if count <= 0 { break }
            data.append(buffer, count: count)
        }
        return data
    }
}

/// `URLProtocol` that records every request and answers it from `MockNetwork`.
final class MockURLProtocol: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool {
        true
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest {
        request
    }

    override func startLoading() {
        let response = MockNetwork.handle(request)
        if let error = response.error {
            client?.urlProtocol(self, didFailWithError: error)
            return
        }
        guard
            let url = request.url,
            let http = HTTPURLResponse(url: url, statusCode: response.statusCode, httpVersion: "HTTP/1.1", headerFields: nil)
        else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }
        client?.urlProtocol(self, didReceive: http, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: response.body)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

/// Mutable clock shared between a test and the code under test.
final class TestClock: @unchecked Sendable {
    private let lock = NSLock()
    private var current: Date

    init(_ start: Date = WebhookFixtures.referenceDate) {
        current = start
    }

    var now: Date {
        lock.withLock { current }
    }

    func advance(by seconds: TimeInterval) {
        lock.withLock { current = current.addingTimeInterval(seconds) }
    }
}

/// `LocalNotificationDelivering` double that records banners instead of showing them.
final class RecordingLocalDelivery: LocalNotificationDelivering, @unchecked Sendable {
    private let lock = NSLock()
    private var recorded: [(title: String, body: String)] = []
    private let error: NotificationDeliveryError?

    init(error: NotificationDeliveryError? = nil) {
        self.error = error
    }

    var deliveries: [(title: String, body: String)] {
        lock.withLock { recorded }
    }

    func deliver(title: String, body: String) async throws {
        lock.withLock { recorded.append((title, body)) }
        if let error { throw error }
    }
}

/// Shared sample values for the webhook tests.
enum WebhookFixtures {
    static let referenceDate = Date(timeIntervalSince1970: 1_700_000_000)
    static let referenceTimestamp = "2023-11-14T22:13:20Z"
    static let hostName = "Test-Mac"
    static let discordWebhookURL = "https://discord.com/api/webhooks/123456/token-abc"
    static let telegramBaseURL = URL(string: "https://telegram.test")!
    static let telegramToken = "123456:ABC-DEF"

    static let lowBatteryEvent = NotificationEvent(
        type: .lowBattery,
        batteryPercent: 18,
        batteryThresholdPercent: 20,
        action: .lowPower
    )

    static let overheatingEvent = NotificationEvent(
        type: .overheating,
        thermalState: .serious,
        action: .lowPower
    )

    /// Message built exactly like the dispatcher builds it.
    static func message(
        for event: NotificationEvent = lowBatteryEvent,
        hostName: String = WebhookFixtures.hostName
    ) -> NotificationMessage {
        NotificationMessage.make(from: event, hostName: hostName, timestamp: referenceDate)
    }

    static func testMessage() -> NotificationMessage {
        NotificationMessage.test(hostName: hostName, timestamp: referenceDate)
    }

    /// Secrets for every channel.
    static func fullSecrets() -> InMemorySecretStore {
        InMemorySecretStore(initialSecrets: [
            .ntfyAuthToken: "tk_secret",
            .discordWebhookURL: discordWebhookURL,
            .telegramBotToken: telegramToken
        ])
    }

    /// Configuration with all three remote channels enabled.
    static func allChannelsConfig(cooldownMinutes: Int = 10) -> NotificationConfig {
        NotificationConfig(
            ntfy: NtfyConfig(
                isEnabled: true,
                serverURL: "https://ntfy.example.com",
                topic: "wideawake",
                authMethod: .bearer
            ),
            discord: DiscordConfig(isEnabled: true),
            telegram: TelegramConfig(isEnabled: true, chatID: "-100123"),
            enabledEvents: [.lowBattery, .overheating],
            cooldownMinutes: cooldownMinutes
        )
    }
}
