import Foundation
import SharedKit
import XCTest
@testable import WideAwake

final class NotificationDispatcherTests: XCTestCase {
    private var clock: TestClock!
    private var local: RecordingLocalDelivery!

    override func setUp() {
        super.setUp()
        MockNetwork.reset()
        clock = TestClock()
        local = RecordingLocalDelivery()
    }

    private func makeDispatcher(
        secrets: SecretStoring = WebhookFixtures.fullSecrets(),
        localDelivery: LocalNotificationDelivering? = nil
    ) -> NotificationDispatcher {
        let clock = self.clock!
        return NotificationDispatcher(
            secrets: secrets,
            session: MockNetwork.makeSession(),
            telegramAPIBaseURL: WebhookFixtures.telegramBaseURL,
            localDelivery: localDelivery ?? local,
            cooldown: CooldownTracker(clock: { clock.now }),
            hostName: { WebhookFixtures.hostName },
            clock: { clock.now }
        )
    }

    private func requestHosts() -> Set<String> {
        Set(MockNetwork.requests.compactMap { $0.url?.host })
    }

    func testDisabledEventTypeIsSuppressedWithoutRequests() async {
        var config = WebhookFixtures.allChannelsConfig()
        config.enabledEvents = [.lowBattery]

        let report = await makeDispatcher().dispatch(WebhookFixtures.overheatingEvent, config: config, isOfflineMode: false)

        XCTAssertEqual(report.suppression, .eventDisabled)
        XCTAssertTrue(report.results.isEmpty)
        XCTAssertTrue(MockNetwork.requests.isEmpty)
    }

    func testNoEnabledChannelIsSuppressedWithoutRequests() async {
        let config = NotificationConfig(enabledEvents: [.lowBattery])

        let report = await makeDispatcher().dispatch(WebhookFixtures.lowBatteryEvent, config: config, isOfflineMode: false)

        XCTAssertEqual(report.suppression, .noChannelsEnabled)
        XCTAssertTrue(MockNetwork.requests.isEmpty)
    }

    func testEnabledEventIsDeliveredToEveryEnabledChannel() async {
        let report = await makeDispatcher().dispatch(
            WebhookFixtures.lowBatteryEvent,
            config: WebhookFixtures.allChannelsConfig(),
            isOfflineMode: false
        )

        XCTAssertNil(report.suppression)
        XCTAssertEqual(report.results.map(\.channel), [.ntfy, .discord, .telegram])
        XCTAssertTrue(report.results.allSatisfy(\.isSuccess))
        XCTAssertEqual(requestHosts(), ["ntfy.example.com", "discord.com", "telegram.test"])
        XCTAssertTrue(local.deliveries.isEmpty)
    }

    func testOnlyEnabledChannelsReceiveRequests() async {
        var config = WebhookFixtures.allChannelsConfig()
        config.ntfy.isEnabled = false
        config.telegram.isEnabled = false

        let report = await makeDispatcher().dispatch(WebhookFixtures.lowBatteryEvent, config: config, isOfflineMode: false)

        XCTAssertEqual(report.results.map(\.channel), [.discord])
        XCTAssertEqual(requestHosts(), ["discord.com"])
    }

    func testSecretsAreReadFromSecretStore() async throws {
        _ = await makeDispatcher().dispatch(
            WebhookFixtures.lowBatteryEvent,
            config: WebhookFixtures.allChannelsConfig(),
            isOfflineMode: false
        )

        let byHost = Dictionary(uniqueKeysWithValues: MockNetwork.requests.compactMap { entry in
            entry.url?.host.map { ($0, entry) }
        })
        XCTAssertEqual(byHost["ntfy.example.com"]?.header("Authorization"), "Bearer tk_secret")
        XCTAssertEqual(byHost["discord.com"]?.url?.absoluteString, WebhookFixtures.discordWebhookURL)
        XCTAssertEqual(
            byHost["telegram.test"]?.url?.absoluteString,
            "https://telegram.test/bot\(WebhookFixtures.telegramToken)/sendMessage"
        )
    }

    func testSecretChangesAreVisibleOnNextDelivery() async throws {
        let secrets = WebhookFixtures.fullSecrets()
        let dispatcher = makeDispatcher(secrets: secrets)
        var config = WebhookFixtures.allChannelsConfig(cooldownMinutes: 0)
        config.ntfy.isEnabled = false
        config.telegram.isEnabled = false
        try secrets.setSecret("https://discord.com/api/webhooks/999/new", for: .discordWebhookURL)

        _ = await dispatcher.dispatch(WebhookFixtures.lowBatteryEvent, config: config, isOfflineMode: false)

        XCTAssertEqual(MockNetwork.requests.first?.url?.absoluteString, "https://discord.com/api/webhooks/999/new")
    }

    func testMissingSecretFailsOnlyThatChannelWithoutRequest() async {
        let secrets = InMemorySecretStore(initialSecrets: [
            .ntfyAuthToken: "tk_secret",
            .telegramBotToken: WebhookFixtures.telegramToken
        ])

        let report = await makeDispatcher(secrets: secrets).dispatch(
            WebhookFixtures.lowBatteryEvent,
            config: WebhookFixtures.allChannelsConfig(),
            isOfflineMode: false
        )

        let discord = report.results.first { $0.channel == .discord }
        XCTAssertEqual(discord?.isSuccess, false)
        guard case .failed(let reason)? = discord?.outcome else { return XCTFail("Expected a failure") }
        XCTAssertTrue(reason.contains(SecretKey.discordWebhookURL.rawValue))
        XCTAssertEqual(report.results.filter(\.isSuccess).map(\.channel), [.ntfy, .telegram])
        XCTAssertFalse(requestHosts().contains("discord.com"))
    }

    func testOneFailingChannelDoesNotBlockTheOthers() async {
        MockNetwork.respond { $0.url?.host == "ntfy.example.com" ? .status(500) : .ok }

        let report = await makeDispatcher().dispatch(
            WebhookFixtures.lowBatteryEvent,
            config: WebhookFixtures.allChannelsConfig(),
            isOfflineMode: false
        )

        XCTAssertEqual(report.results.map(\.channel), [.ntfy, .discord, .telegram])
        XCTAssertEqual(report.results.map(\.isSuccess), [false, true, true])
    }

    func testCooldownSuppressesRepeatedEventOfSameType() async {
        let dispatcher = makeDispatcher()
        let config = WebhookFixtures.allChannelsConfig(cooldownMinutes: 10)
        _ = await dispatcher.dispatch(WebhookFixtures.lowBatteryEvent, config: config, isOfflineMode: false)
        MockNetwork.reset()
        clock.advance(by: 60)

        let report = await dispatcher.dispatch(WebhookFixtures.lowBatteryEvent, config: config, isOfflineMode: false)

        XCTAssertEqual(report.suppression, .cooldown(remainingSeconds: 540))
        XCTAssertTrue(report.results.isEmpty)
        XCTAssertTrue(MockNetwork.requests.isEmpty)
    }

    func testCooldownExpiresAfterConfiguredWindow() async {
        let dispatcher = makeDispatcher()
        let config = WebhookFixtures.allChannelsConfig(cooldownMinutes: 10)
        _ = await dispatcher.dispatch(WebhookFixtures.lowBatteryEvent, config: config, isOfflineMode: false)
        MockNetwork.reset()
        clock.advance(by: 600)

        let report = await dispatcher.dispatch(WebhookFixtures.lowBatteryEvent, config: config, isOfflineMode: false)

        XCTAssertNil(report.suppression)
        XCTAssertEqual(MockNetwork.requests.count, 3)
    }

    func testCooldownIsTrackedPerEventType() async {
        let dispatcher = makeDispatcher()
        let config = WebhookFixtures.allChannelsConfig()
        _ = await dispatcher.dispatch(WebhookFixtures.lowBatteryEvent, config: config, isOfflineMode: false)
        MockNetwork.reset()

        let report = await dispatcher.dispatch(WebhookFixtures.overheatingEvent, config: config, isOfflineMode: false)

        XCTAssertNil(report.suppression)
        XCTAssertEqual(MockNetwork.requests.count, 3)
    }

    func testChangedCooldownSettingAppliesToNextDispatch() async {
        let dispatcher = makeDispatcher()
        _ = await dispatcher.dispatch(
            WebhookFixtures.lowBatteryEvent,
            config: WebhookFixtures.allChannelsConfig(cooldownMinutes: 10),
            isOfflineMode: false
        )
        clock.advance(by: 120)

        let report = await dispatcher.dispatch(
            WebhookFixtures.lowBatteryEvent,
            config: WebhookFixtures.allChannelsConfig(cooldownMinutes: 1),
            isOfflineMode: false
        )

        XCTAssertNil(report.suppression)
    }

    func testManualTestBypassesActiveCooldown() async {
        let dispatcher = makeDispatcher()
        let config = WebhookFixtures.allChannelsConfig()
        _ = await dispatcher.dispatch(WebhookFixtures.lowBatteryEvent, config: config, isOfflineMode: false)
        MockNetwork.reset()

        let result = await dispatcher.sendTest(channel: .discord, config: config)

        XCTAssertEqual(result, ChannelDeliveryResult(channel: .discord, outcome: .delivered))
        XCTAssertEqual(MockNetwork.requests.count, 1)
    }

    func testManualTestDoesNotStartCooldown() async {
        let dispatcher = makeDispatcher()
        let config = WebhookFixtures.allChannelsConfig()
        _ = await dispatcher.sendTest(channel: .discord, config: config)
        MockNetwork.reset()

        let report = await dispatcher.dispatch(WebhookFixtures.lowBatteryEvent, config: config, isOfflineMode: false)

        XCTAssertNil(report.suppression)
        XCTAssertEqual(MockNetwork.requests.count, 3)
    }

    func testManualTestIgnoresDisabledChannelFlag() async {
        var config = WebhookFixtures.allChannelsConfig()
        config.discord.isEnabled = false

        let result = await makeDispatcher().sendTest(channel: .discord, config: config)

        XCTAssertTrue(result.isSuccess)
        let body = MockNetwork.requests.first?.bodyText ?? ""
        XCTAssertTrue(body.contains("Test Notification"))
    }

    func testSendTestToAllEnabledChannelsSkipsDisabledOnes() async {
        var config = WebhookFixtures.allChannelsConfig()
        config.telegram.isEnabled = false

        let results = await makeDispatcher().sendTestAllEnabled(config: config, isOfflineMode: false)

        XCTAssertEqual(results.map(\.channel), [.ntfy, .discord])
        XCTAssertEqual(requestHosts(), ["ntfy.example.com", "discord.com"])
    }

    func testSendTestToAllEnabledReturnsEmptyWithoutChannels() async {
        let results = await makeDispatcher().sendTestAllEnabled(config: NotificationConfig(), isOfflineMode: false)

        XCTAssertTrue(results.isEmpty)
        XCTAssertTrue(MockNetwork.requests.isEmpty)
    }

    func testOfflineModeDeliversLocalNotificationWithoutAnyHTTPRequest() async {
        let report = await makeDispatcher().dispatch(
            WebhookFixtures.lowBatteryEvent,
            config: WebhookFixtures.allChannelsConfig(),
            isOfflineMode: true
        )

        XCTAssertTrue(MockNetwork.requests.isEmpty)
        XCTAssertNil(report.suppression)
        XCTAssertEqual(report.results, [ChannelDeliveryResult(channel: .local, outcome: .delivered)])
        XCTAssertEqual(local.deliveries.count, 1)
        XCTAssertEqual(local.deliveries.first?.title, "WideAwake — Low Battery")
        XCTAssertTrue(local.deliveries.first?.body.contains("Battery: 18% (threshold: 20%)") ?? false)
    }

    func testOfflineModeStillHonorsCooldown() async {
        let dispatcher = makeDispatcher()
        let config = WebhookFixtures.allChannelsConfig()
        _ = await dispatcher.dispatch(WebhookFixtures.lowBatteryEvent, config: config, isOfflineMode: true)

        let report = await dispatcher.dispatch(WebhookFixtures.lowBatteryEvent, config: config, isOfflineMode: true)

        XCTAssertEqual(report.suppression, .cooldown(remainingSeconds: 600))
        XCTAssertEqual(local.deliveries.count, 1)
        XCTAssertTrue(MockNetwork.requests.isEmpty)
    }

    func testOfflineTestNotificationUsesLocalChannelOnly() async {
        let results = await makeDispatcher().sendTestAllEnabled(
            config: WebhookFixtures.allChannelsConfig(),
            isOfflineMode: true
        )

        XCTAssertEqual(results, [ChannelDeliveryResult(channel: .local, outcome: .delivered)])
        XCTAssertEqual(local.deliveries.first?.title, "WideAwake — Test Notification")
        XCTAssertTrue(MockNetwork.requests.isEmpty)
    }

    func testOfflineModeReportsDeniedLocalNotifications() async {
        let denied = RecordingLocalDelivery(error: .localNotificationDenied)

        let report = await makeDispatcher(localDelivery: denied).dispatch(
            WebhookFixtures.lowBatteryEvent,
            config: WebhookFixtures.allChannelsConfig(),
            isOfflineMode: true
        )

        XCTAssertEqual(report.results.map(\.channel), [.local])
        XCTAssertFalse(report.results[0].isSuccess)
        XCTAssertTrue(MockNetwork.requests.isEmpty)
    }

    func testOfflineModeStillRespectsDisabledEvents() async {
        var config = WebhookFixtures.allChannelsConfig()
        config.enabledEvents = []

        let report = await makeDispatcher().dispatch(WebhookFixtures.lowBatteryEvent, config: config, isOfflineMode: true)

        XCTAssertEqual(report.suppression, .eventDisabled)
        XCTAssertTrue(local.deliveries.isEmpty)
    }
}
