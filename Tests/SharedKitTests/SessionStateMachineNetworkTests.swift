import XCTest
@testable import SharedKit

final class SessionStateMachineNetworkTests: XCTestCase {
    private func makeMachine(ssids: [String] = ["HomeWiFi"], currentSSID: String? = "HomeWiFi") -> SessionStateMachine {
        SessionStateMachine(
            config: .makeTrustedNetworkConfig(ssids: ssids),
            telemetry: SystemTelemetry(ssid: currentSSID)
        )
    }

    func testClosedLidSessionStartsOnTrustedNetwork() {
        var machine = makeMachine()

        let effects = machine.startIndefinitely()

        XCTAssertEqual(effects, [.sessionStarted(mode: .closedLidOnline, keepsAwakeWithLidClosed: true)])
    }

    func testClosedLidSessionIsRejectedOnUntrustedNetwork() {
        var machine = makeMachine(currentSSID: "CafeGuest")

        XCTAssertEqual(machine.startIndefinitely(), [.startRejected(.ssidNotTrusted)])
        XCTAssertFalse(machine.state.isActive)
    }

    func testClosedLidSessionIsRejectedWithoutSSID() {
        var machine = makeMachine(currentSSID: nil)

        XCTAssertEqual(machine.startIndefinitely(), [.startRejected(.ssidNotTrusted)])
    }

    func testNetworkRestrictionDoesNotApplyToOtherModes() {
        var machine = makeMachine(currentSSID: "CafeGuest")

        XCTAssertFalse(machine.startIndefinitely(mode: .standard).contains(.startRejected(.ssidNotTrusted)))
        XCTAssertTrue(machine.state.isActive)
        XCTAssertTrue(machine.handle(.telemetryUpdated(SystemTelemetry(ssid: "Other")), at: TestClock.after(5)).isEmpty)
        XCTAssertTrue(machine.state.isActive)
    }

    func testLeavingTrustedNetworkStopsSessionAndNotifies() {
        var machine = makeMachine()
        machine.startIndefinitely()

        let effects = machine.handle(.telemetryUpdated(SystemTelemetry(ssid: "Hotspot")), at: TestClock.after(20))

        XCTAssertEqual(effects, [.sessionStopped(.ssidLost), .notify(NotificationEvent(type: .ssidLost))])
        XCTAssertFalse(machine.state.isActive)
        XCTAssertEqual(machine.state.lastStopReason, .ssidLost)
    }

    func testDisconnectingFromWiFiStopsSession() {
        var machine = makeMachine()
        machine.startIndefinitely()

        let effects = machine.handle(.telemetryUpdated(SystemTelemetry(ssid: nil)), at: TestClock.after(20))

        XCTAssertEqual(effects.first, .sessionStopped(.ssidLost))
    }

    func testStayingOnTrustedNetworkKeepsSession() {
        var machine = makeMachine()
        machine.startIndefinitely()

        XCTAssertTrue(machine.handle(.telemetryUpdated(SystemTelemetry(ssid: "HomeWiFi")), at: TestClock.after(20)).isEmpty)
        XCTAssertTrue(machine.state.isActive)
    }

    func testDisabledWhitelistAllowsAnyNetwork() {
        var machine = SessionStateMachine(
            config: AppConfig(),
            telemetry: SystemTelemetry(ssid: "Anything")
        )

        XCTAssertEqual(
            machine.startIndefinitely(),
            [.sessionStarted(mode: .closedLidOnline, keepsAwakeWithLidClosed: true)]
        )
    }
}
