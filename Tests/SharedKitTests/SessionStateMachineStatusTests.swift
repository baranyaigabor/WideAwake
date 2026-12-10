import XCTest
@testable import SharedKit

final class SessionStateMachineStatusTests: XCTestCase {
    func testInactiveSessionIsGray() {
        let machine = SessionStateMachine()

        XCTAssertEqual(machine.statusColor(at: TestClock.start), .gray)
    }

    func testActiveClosedLidAndStandardSessionsAreGreen() {
        var closedLid = SessionStateMachine()
        closedLid.startIndefinitely(mode: .closedLidOnline)
        var standard = SessionStateMachine()
        standard.startIndefinitely(mode: .standard)

        XCTAssertEqual(closedLid.statusColor(at: TestClock.start), .green)
        XCTAssertEqual(standard.statusColor(at: TestClock.start), .green)
    }

    func testOfflineSessionIsYellow() {
        var machine = SessionStateMachine()
        machine.startIndefinitely(mode: .offline)

        XCTAssertEqual(machine.statusColor(at: TestClock.start), .yellow)
    }

    func testHelperDisconnectIsRedForClosedLidSession() {
        var machine = SessionStateMachine()
        machine.startIndefinitely(mode: .closedLidOnline)

        _ = machine.handle(.helperConnectionChanged(false), at: TestClock.after(1))
        XCTAssertEqual(machine.statusColor(at: TestClock.after(1)), .red)

        _ = machine.handle(.helperConnectionChanged(true), at: TestClock.after(2))
        XCTAssertEqual(machine.statusColor(at: TestClock.after(2)), .green)
    }

    func testHelperDisconnectIsIgnoredForStandardSession() {
        var machine = SessionStateMachine()
        machine.startIndefinitely(mode: .standard)

        _ = machine.handle(.helperConnectionChanged(false), at: TestClock.after(1))

        XCTAssertEqual(machine.statusColor(at: TestClock.after(1)), .green)
    }

    func testHelperDisconnectIsRedForOfflineSessionWithClosedLid() {
        var machine = SessionStateMachine()
        machine.start(SessionStartRequest(mode: .offline, offlineKeepsAwakeOnLidClosed: true), at: TestClock.start)

        _ = machine.handle(.helperConnectionChanged(false), at: TestClock.after(1))

        XCTAssertEqual(machine.statusColor(at: TestClock.after(1)), .red)
    }

    func testInactiveStatusPayloadUsesNulls() throws {
        let machine = SessionStateMachine(telemetry: SystemTelemetry(ssid: "HomeWiFi", batteryPercent: 84))

        let payload = machine.statusPayload(at: TestClock.start)

        XCTAssertFalse(payload.active)
        XCTAssertNil(payload.mode)
        XCTAssertNil(payload.durationType)
        XCTAssertNil(payload.remainingSeconds)
        XCTAssertTrue(payload.activeTriggers.isEmpty)
    }

    func testActiveStatusPayloadDescribesCountdownSession() {
        let config = AppConfig.makeTrustedNetworkConfig(ssids: ["HomeWiFi"])
        let telemetry = SystemTelemetry(ssid: "HomeWiFi", batteryPercent: 84, onACPower: false)
        var machine = SessionStateMachine(config: config, telemetry: telemetry)
        machine.start(
            SessionStartRequest(mode: .closedLidOnline, duration: .countdown(seconds: 7200)),
            at: TestClock.start
        )

        let payload = machine.statusPayload(at: TestClock.after(2080))

        XCTAssertTrue(payload.active)
        XCTAssertEqual(payload.mode, .closedLidOnline)
        XCTAssertEqual(payload.durationType, .countdown)
        XCTAssertEqual(payload.remainingSeconds, 5120)
        XCTAssertEqual(payload.startedAt, TestClock.start)
        XCTAssertEqual(payload.expiresAt, TestClock.after(7200))
        XCTAssertEqual(payload.activeTriggers, ["manual"])
        XCTAssertTrue(payload.system.ssidTrusted)
        XCTAssertEqual(payload.system.batteryPercent, 84)
        XCTAssertFalse(payload.system.onACPower)
        XCTAssertTrue(payload.helperConnected)
    }

    func testConfigUpdateAppliesGuardsToRunningSession() {
        var machine = SessionStateMachine(telemetry: .onBattery(percent: 10))
        machine.startIndefinitely()
        var config = AppConfig()
        config.batteryGuard = BatteryGuardRule(isEnabled: true, thresholdPercent: 20, action: .sleep)

        let effects = machine.handle(.configUpdated(config), at: TestClock.after(5))

        XCTAssertTrue(effects.contains(.sleepNow))
        XCTAssertFalse(machine.state.isActive)
    }
}
