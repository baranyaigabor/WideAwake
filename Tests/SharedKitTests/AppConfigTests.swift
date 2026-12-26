import XCTest
@testable import SharedKit

final class AppConfigTests: XCTestCase {
    func testDefaultsMatchSpecification() {
        let config = AppConfig()

        XCTAssertFalse(config.batteryGuard.isEnabled)
        XCTAssertEqual(config.batteryGuard.thresholdPercent, 20)
        XCTAssertEqual(config.batteryGuard.action, .lowPower)
        XCTAssertFalse(config.thermalGuard.isEnabled)
        XCTAssertEqual(config.thermalGuard.threshold, .serious)
        XCTAssertEqual(config.thermalGuard.sustainSeconds, 30)
        XCTAssertEqual(config.notifications.cooldownMinutes, 10)
        XCTAssertEqual(config.notifications.enabledEvents, [.lowBattery, .overheating])
        XCTAssertEqual(config.wifiKeepAlive.intervalSeconds, 30)
        XCTAssertEqual(config.processTriggers.gracePeriodSeconds, 120)
        XCTAssertEqual(config.lastProfile.mode, .closedLidOnline)
        XCTAssertNil(config.lastProfile.durationSeconds)
    }

    func testConfigRoundTripsThroughJSON() throws {
        var config = AppConfig()
        config.trustedNetworks = TrustedNetworksConfig(isEnabled: true, ssids: ["Home", "Office"])
        config.batteryGuard = BatteryGuardRule(isEnabled: true, thresholdPercent: 35, action: .sleep)
        config.thermalGuard = ThermalGuardRule(isEnabled: true, threshold: .critical, action: .none, sustainSeconds: 45)
        config.processTriggers = ProcessTriggersConfig(
            isEnabled: true,
            targets: [.name("Docker Desktop"), .bundleIdentifier("com.apple.dt.Xcode")],
            gracePeriodSeconds: 60,
            mode: .standard
        )
        config.notifications = NotificationConfig(
            ntfy: NtfyConfig(isEnabled: true, serverURL: "https://ntfy.example.org", topic: "mac", authMethod: .bearer),
            discord: DiscordConfig(isEnabled: true),
            telegram: TelegramConfig(isEnabled: true, chatID: "42", isSilent: true),
            enabledEvents: [.lowBattery, .timerExpired],
            cooldownMinutes: 3
        )
        config.lastProfile = SessionProfile(mode: .offline, durationSeconds: 3600, offlineKeepsAwakeOnLidClosed: true)

        let data = try AppConfig.makeEncoder().encode(config)

        XCTAssertEqual(try JSONDecoder().decode(AppConfig.self, from: data), config)
    }

    func testEmptyJSONDecodesToDefaults() throws {
        let config = try JSONDecoder().decode(AppConfig.self, from: Data("{}".utf8))

        XCTAssertEqual(config, AppConfig())
    }

    func testPartialJSONKeepsDefaultsForMissingFields() throws {
        let json = #"{"batteryGuard":{"isEnabled":true},"notifications":{"cooldownMinutes":2}}"#

        let config = try JSONDecoder().decode(AppConfig.self, from: Data(json.utf8))

        XCTAssertTrue(config.batteryGuard.isEnabled)
        XCTAssertEqual(config.batteryGuard.thresholdPercent, 20)
        XCTAssertEqual(config.notifications.cooldownMinutes, 2)
        XCTAssertEqual(config.notifications.ntfy, NtfyConfig())
    }

    func testSerializedConfigContainsNoSecretFields() throws {
        let data = try AppConfig.makeEncoder().encode(AppConfig())
        let text = try XCTUnwrap(String(data: data, encoding: .utf8)).lowercased()

        for forbidden in ["token", "password", "webhookurl", "secret"] {
            XCTAssertFalse(text.contains(forbidden), "Config must not contain '\(forbidden)'")
        }
    }

    func testProfileBuildsStartRequest() {
        let indefinite = SessionProfile(mode: .standard).makeStartRequest()
        let timed = SessionProfile(mode: .offline, durationSeconds: 1800, offlineKeepsAwakeOnLidClosed: true)
            .makeStartRequest()

        XCTAssertEqual(indefinite, SessionStartRequest(mode: .standard, duration: .indefinite))
        XCTAssertEqual(
            timed,
            SessionStartRequest(mode: .offline, duration: .countdown(seconds: 1800), offlineKeepsAwakeOnLidClosed: true)
        )
    }

    func testTrustedNetworksMatchExactSSID() {
        let networks = TrustedNetworksConfig(isEnabled: true, ssids: ["HomeWiFi"])

        XCTAssertTrue(networks.isTrusted("HomeWiFi"))
        XCTAssertFalse(networks.isTrusted("homewifi"))
        XCTAssertFalse(networks.isTrusted(nil))
    }

    func testThermalLevelsAreOrderedAndThresholdsCompare() {
        XCTAssertLessThan(ThermalLevel.nominal, .fair)
        XCTAssertLessThan(ThermalLevel.fair, .serious)
        XCTAssertLessThan(ThermalLevel.serious, .critical)
        XCTAssertFalse(ThermalThreshold.serious.isReached(by: .fair))
        XCTAssertTrue(ThermalThreshold.serious.isReached(by: .critical))
        XCTAssertFalse(ThermalThreshold.critical.isReached(by: .serious))
    }

    func testNotificationSeverityFollowsEventAndAction() {
        XCTAssertEqual(NotificationEvent(type: .lowBattery, action: .lowPower).severity, .warning)
        XCTAssertEqual(NotificationEvent(type: .overheating, action: .sleep).severity, .critical)
        XCTAssertEqual(NotificationEvent(type: .timerExpired).severity, .info)
        XCTAssertEqual(NotificationEvent(type: .ssidLost).severity, .warning)
    }

    func testHelperStatusEncodesAndDecodesThroughXPCHelpers() throws {
        let status = HelperStatus(
            disableSleepActive: true,
            lowPowerModeEnabledByHelper: false,
            secondsSinceLastHeartbeat: 1.5
        )

        let data = try XCTUnwrap(HelperXPCInterface.encodeStatus(status))

        XCTAssertEqual(HelperXPCInterface.decodeStatus(data), status)
        XCTAssertNil(HelperXPCInterface.decodeStatus(nil))
        XCTAssertNil(HelperXPCInterface.decodeStatus(Data("nope".utf8)))
    }

    func testMissingShowInMenuBarKeyDecodesToTrue() throws {
        let json = #"{"showCountdownInMenuBar":false,"launchAtLogin":true}"#

        let config = try JSONDecoder().decode(AppConfig.self, from: Data(json.utf8))

        XCTAssertTrue(config.showInMenuBar)
        XCTAssertFalse(config.showCountdownInMenuBar)
    }

    func testHiddenMenuBarIconSurvivesRoundTrip() throws {
        var config = AppConfig()
        config.showInMenuBar = false

        let data = try AppConfig.makeEncoder().encode(config)
        let decoded = try JSONDecoder().decode(AppConfig.self, from: data)

        XCTAssertFalse(decoded.showInMenuBar)
        XCTAssertEqual(decoded, config)
    }
}
