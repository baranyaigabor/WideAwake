import XCTest
@testable import SharedKit

final class SessionStateMachineGuardTests: XCTestCase {
    private func makeMachine(
        battery: BatteryGuardRule = BatteryGuardRule(),
        thermal: ThermalGuardRule = ThermalGuardRule(),
        telemetry: SystemTelemetry = .pluggedIn()
    ) -> SessionStateMachine {
        var config = AppConfig()
        config.batteryGuard = battery
        config.thermalGuard = thermal
        return SessionStateMachine(config: config, telemetry: telemetry)
    }

    private func lowBatteryEvent(percent: Int, action: GuardAction) -> SessionEffect {
        .notify(NotificationEvent(
            type: .lowBattery,
            batteryPercent: percent,
            batteryThresholdPercent: 20,
            action: action
        ))
    }

    func testBatteryGuardIgnoredWhenDisabled() {
        var machine = makeMachine(battery: BatteryGuardRule(isEnabled: false), telemetry: .onBattery(percent: 5))
        machine.startIndefinitely()

        XCTAssertTrue(machine.handle(.telemetryUpdated(.onBattery(percent: 4)), at: TestClock.after(5)).isEmpty)
        XCTAssertTrue(machine.state.activeAlerts.isEmpty)
    }

    func testBatteryGuardIgnoredOnACPower() {
        let rule = BatteryGuardRule(isEnabled: true, thresholdPercent: 20, action: .sleep)
        var machine = makeMachine(battery: rule, telemetry: .pluggedIn(percent: 5))

        machine.startIndefinitely()

        XCTAssertTrue(machine.state.isActive)
        XCTAssertTrue(machine.handle(.telemetryUpdated(.pluggedIn(percent: 3)), at: TestClock.after(5)).isEmpty)
        XCTAssertTrue(machine.state.activeAlerts.isEmpty)
    }

    func testBatteryGuardIgnoredWhenPercentIsUnknown() {
        let rule = BatteryGuardRule(isEnabled: true, action: .sleep)
        var machine = makeMachine(battery: rule)
        machine.startIndefinitely()

        let telemetry = SystemTelemetry(batteryPercent: nil, onACPower: false)

        XCTAssertTrue(machine.handle(.telemetryUpdated(telemetry), at: TestClock.after(5)).isEmpty)
    }

    func testBatteryGuardNoneActionOnlyNotifiesOnce() {
        let rule = BatteryGuardRule(isEnabled: true, thresholdPercent: 20, action: .none)
        var machine = makeMachine(battery: rule, telemetry: .onBattery(percent: 50))
        machine.startIndefinitely()

        let first = machine.handle(.telemetryUpdated(.onBattery(percent: 19)), at: TestClock.after(5))
        let second = machine.handle(.telemetryUpdated(.onBattery(percent: 18)), at: TestClock.after(10))

        XCTAssertEqual(first, [lowBatteryEvent(percent: 19, action: .none)])
        XCTAssertTrue(second.isEmpty)
        XCTAssertTrue(machine.state.isActive)
        XCTAssertEqual(machine.state.activeAlerts, [.battery])
        XCTAssertEqual(machine.statusColor(at: TestClock.after(10)), .red)
    }

    func testBatteryThresholdIsExclusive() {
        let rule = BatteryGuardRule(isEnabled: true, thresholdPercent: 20, action: .sleep)
        var machine = makeMachine(battery: rule, telemetry: .onBattery(percent: 50))
        machine.startIndefinitely()

        XCTAssertTrue(machine.handle(.telemetryUpdated(.onBattery(percent: 20)), at: TestClock.after(5)).isEmpty)
        XCTAssertTrue(machine.state.isActive)
    }

    func testBatteryGuardLowPowerActionEnablesLowPowerMode() {
        let rule = BatteryGuardRule(isEnabled: true, thresholdPercent: 20, action: .lowPower)
        var machine = makeMachine(battery: rule, telemetry: .onBattery(percent: 50))
        machine.startIndefinitely()

        let effects = machine.handle(.telemetryUpdated(.onBattery(percent: 18)), at: TestClock.after(5))

        XCTAssertEqual(effects, [.enableLowPowerMode(.battery), lowBatteryEvent(percent: 18, action: .lowPower)])
        XCTAssertTrue(machine.state.lowPowerEngaged)
        XCTAssertTrue(machine.state.isActive)
        XCTAssertEqual(machine.statusColor(at: TestClock.after(5)), .red)
    }

    func testBatteryGuardSleepActionStopsSessionAndSleeps() {
        let rule = BatteryGuardRule(isEnabled: true, thresholdPercent: 20, action: .sleep)
        var machine = makeMachine(battery: rule, telemetry: .onBattery(percent: 50))
        machine.startIndefinitely()

        let effects = machine.handle(.telemetryUpdated(.onBattery(percent: 15)), at: TestClock.after(5))

        XCTAssertEqual(effects, [
            lowBatteryEvent(percent: 15, action: .sleep),
            .sessionStopped(.batteryGuard),
            .sleepNow
        ])
        XCTAssertFalse(machine.state.isActive)
        XCTAssertEqual(machine.state.lastStopReason, .batteryGuard)
    }

    func testBatteryGuardTripsImmediatelyWhenSessionStartsBelowThreshold() {
        let rule = BatteryGuardRule(isEnabled: true, thresholdPercent: 20, action: .lowPower)
        var machine = makeMachine(battery: rule, telemetry: .onBattery(percent: 10))

        let effects = machine.startIndefinitely()

        XCTAssertEqual(effects, [
            .sessionStarted(mode: .closedLidOnline, keepsAwakeWithLidClosed: true),
            .enableLowPowerMode(.battery),
            lowBatteryEvent(percent: 10, action: .lowPower)
        ])
    }

    func testPluggingInRestoresLowPowerModeWhenConfigured() {
        let rule = BatteryGuardRule(
            isEnabled: true,
            thresholdPercent: 20,
            action: .lowPower,
            restoresLowPowerModeOnACPower: true
        )
        var machine = makeMachine(battery: rule, telemetry: .onBattery(percent: 50))
        machine.startIndefinitely()
        _ = machine.handle(.telemetryUpdated(.onBattery(percent: 18)), at: TestClock.after(5))

        let belowThreshold = machine.handle(.telemetryUpdated(.pluggedIn(percent: 18)), at: TestClock.after(60))
        XCTAssertTrue(belowThreshold.isEmpty)
        XCTAssertTrue(machine.state.lowPowerEngaged)
        XCTAssertTrue(machine.state.activeAlerts.isEmpty)
        XCTAssertEqual(machine.statusColor(at: TestClock.after(60)), .yellow)

        let stillBelow = machine.handle(.telemetryUpdated(.pluggedIn(percent: 19)), at: TestClock.after(90))
        XCTAssertTrue(stillBelow.isEmpty)
        XCTAssertTrue(machine.state.lowPowerEngaged)

        let effects = machine.handle(.telemetryUpdated(.pluggedIn(percent: 20)), at: TestClock.after(120))

        XCTAssertEqual(effects, [.restoreLowPowerMode])
        XCTAssertFalse(machine.state.lowPowerEngaged)
        XCTAssertTrue(machine.state.activeAlerts.isEmpty)
        XCTAssertEqual(machine.statusColor(at: TestClock.after(120)), .green)
    }

    func testPluggingInRestoresLowPowerModeWhenAlreadyAboveThreshold() {
        let rule = BatteryGuardRule(
            isEnabled: true,
            thresholdPercent: 20,
            action: .lowPower,
            restoresLowPowerModeOnACPower: true
        )
        var machine = makeMachine(battery: rule, telemetry: .onBattery(percent: 50))
        machine.startIndefinitely()
        _ = machine.handle(.telemetryUpdated(.onBattery(percent: 18)), at: TestClock.after(5))

        let effects = machine.handle(.telemetryUpdated(.pluggedIn(percent: 25)), at: TestClock.after(60))

        XCTAssertEqual(effects, [.restoreLowPowerMode])
        XCTAssertFalse(machine.state.lowPowerEngaged)
        XCTAssertEqual(machine.statusColor(at: TestClock.after(60)), .green)
    }

    func testPluggingInKeepsLowPowerModeWhenRestoreIsDisabled() {
        let rule = BatteryGuardRule(
            isEnabled: true,
            thresholdPercent: 20,
            action: .lowPower,
            restoresLowPowerModeOnACPower: false
        )
        var machine = makeMachine(battery: rule, telemetry: .onBattery(percent: 50))
        machine.startIndefinitely()
        _ = machine.handle(.telemetryUpdated(.onBattery(percent: 18)), at: TestClock.after(5))

        XCTAssertTrue(machine.handle(.telemetryUpdated(.pluggedIn(percent: 25)), at: TestClock.after(60)).isEmpty)
        XCTAssertTrue(machine.state.lowPowerEngaged)
        XCTAssertEqual(machine.statusColor(at: TestClock.after(60)), .yellow)
    }

    func testBatteryGuardRetriggersAfterRecovery() {
        let rule = BatteryGuardRule(isEnabled: true, thresholdPercent: 20, action: .none)
        var machine = makeMachine(battery: rule, telemetry: .onBattery(percent: 50))
        machine.startIndefinitely()
        _ = machine.handle(.telemetryUpdated(.onBattery(percent: 18)), at: TestClock.after(5))
        _ = machine.handle(.telemetryUpdated(.pluggedIn(percent: 30)), at: TestClock.after(30))

        let effects = machine.handle(.telemetryUpdated(.onBattery(percent: 19)), at: TestClock.after(600))

        XCTAssertEqual(effects, [lowBatteryEvent(percent: 19, action: .none)])
    }

    func testStoppingSessionRestoresGuardLowPowerMode() {
        let rule = BatteryGuardRule(isEnabled: true, thresholdPercent: 20, action: .lowPower)
        var machine = makeMachine(battery: rule, telemetry: .onBattery(percent: 50))
        machine.startIndefinitely()
        _ = machine.handle(.telemetryUpdated(.onBattery(percent: 18)), at: TestClock.after(5))

        let effects = machine.stop(at: TestClock.after(10))

        XCTAssertEqual(effects, [.sessionStopped(.manual), .restoreLowPowerMode])
        XCTAssertFalse(machine.state.lowPowerEngaged)
    }

    func testThermalGuardRequiresSustainedBreach() {
        let rule = ThermalGuardRule(isEnabled: true, threshold: .serious, action: .sleep, sustainSeconds: 30)
        var machine = makeMachine(thermal: rule)
        machine.startIndefinitely()
        let hot = SystemTelemetry.pluggedIn(thermal: .serious)

        XCTAssertTrue(machine.handle(.telemetryUpdated(hot), at: TestClock.after(0)).isEmpty)
        XCTAssertTrue(machine.handle(.tick, at: TestClock.after(29)).isEmpty)

        let effects = machine.handle(.tick, at: TestClock.after(30))

        XCTAssertEqual(effects, [
            .notify(NotificationEvent(type: .overheating, thermalState: .serious, action: .sleep)),
            .sessionStopped(.thermalGuard),
            .sleepNow
        ])
        XCTAssertFalse(machine.state.isActive)
    }

    func testThermalSpikeShorterThanSustainPeriodIsIgnored() {
        let rule = ThermalGuardRule(isEnabled: true, threshold: .serious, action: .sleep, sustainSeconds: 30)
        var machine = makeMachine(thermal: rule)
        machine.startIndefinitely()

        _ = machine.handle(.telemetryUpdated(.pluggedIn(thermal: .serious)), at: TestClock.after(0))
        _ = machine.handle(.telemetryUpdated(.pluggedIn(thermal: .nominal)), at: TestClock.after(20))
        _ = machine.handle(.telemetryUpdated(.pluggedIn(thermal: .serious)), at: TestClock.after(25))

        XCTAssertTrue(machine.handle(.tick, at: TestClock.after(54)).isEmpty)
        XCTAssertTrue(machine.state.isActive)
        XCTAssertFalse(machine.handle(.tick, at: TestClock.after(55)).isEmpty)
    }

    func testCriticalThresholdIgnoresSeriousState() {
        let rule = ThermalGuardRule(isEnabled: true, threshold: .critical, action: .sleep, sustainSeconds: 10)
        var machine = makeMachine(thermal: rule)
        machine.startIndefinitely()

        _ = machine.handle(.telemetryUpdated(.pluggedIn(thermal: .serious)), at: TestClock.after(0))
        XCTAssertTrue(machine.handle(.tick, at: TestClock.after(60)).isEmpty)

        _ = machine.handle(.telemetryUpdated(.pluggedIn(thermal: .critical)), at: TestClock.after(61))
        XCTAssertFalse(machine.handle(.tick, at: TestClock.after(71)).isEmpty)
    }

    func testThermalLowPowerActionAndAlertClearing() {
        let rule = ThermalGuardRule(isEnabled: true, threshold: .serious, action: .lowPower, sustainSeconds: 5)
        var machine = makeMachine(thermal: rule)
        machine.startIndefinitely()
        _ = machine.handle(.telemetryUpdated(.pluggedIn(thermal: .critical)), at: TestClock.after(0))

        let effects = machine.handle(.tick, at: TestClock.after(5))

        XCTAssertEqual(effects, [
            .enableLowPowerMode(.thermal),
            .notify(NotificationEvent(type: .overheating, thermalState: .critical, action: .lowPower))
        ])
        XCTAssertEqual(machine.statusColor(at: TestClock.after(5)), .red)

        XCTAssertTrue(machine.handle(.telemetryUpdated(.pluggedIn(thermal: .nominal)), at: TestClock.after(40)).isEmpty)
        XCTAssertTrue(machine.state.activeAlerts.isEmpty)
        XCTAssertEqual(machine.statusColor(at: TestClock.after(40)), .yellow)
    }

    func testThermalGuardDoesNotRepeatWhileStateStaysHot() {
        let rule = ThermalGuardRule(isEnabled: true, threshold: .serious, action: .none, sustainSeconds: 5)
        var machine = makeMachine(thermal: rule)
        machine.startIndefinitely()
        _ = machine.handle(.telemetryUpdated(.pluggedIn(thermal: .serious)), at: TestClock.after(0))

        XCTAssertEqual(machine.handle(.tick, at: TestClock.after(5)).count, 1)
        XCTAssertTrue(machine.handle(.tick, at: TestClock.after(10)).isEmpty)
        XCTAssertTrue(machine.handle(.tick, at: TestClock.after(60)).isEmpty)
    }

    func testLowPowerModeStaysEnabledUntilBothGuardsReleaseIt() {
        let battery = BatteryGuardRule(isEnabled: true, thresholdPercent: 20, action: .lowPower)
        let thermal = ThermalGuardRule(isEnabled: true, threshold: .serious, action: .lowPower, sustainSeconds: 0)
        var machine = makeMachine(battery: battery, thermal: thermal, telemetry: .onBattery(percent: 50))
        machine.startIndefinitely()
        let batteryEffects = machine.handle(.telemetryUpdated(.onBattery(percent: 10)), at: TestClock.after(1))
        let thermalEffects = machine.handle(
            .telemetryUpdated(.onBattery(percent: 10, thermal: .serious)),
            at: TestClock.after(2)
        )

        XCTAssertTrue(batteryEffects.contains(.enableLowPowerMode(.battery)))
        XCTAssertFalse(thermalEffects.contains(.enableLowPowerMode(.thermal)))

        let pluggedIn = machine.handle(.telemetryUpdated(.pluggedIn(percent: 25, thermal: .serious)), at: TestClock.after(3))

        XCTAssertFalse(pluggedIn.contains(.restoreLowPowerMode))
        XCTAssertEqual(machine.state.lowPowerSources, [.thermal])
    }
}
