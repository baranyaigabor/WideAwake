import XCTest
@testable import SharedKit

final class SessionStateMachineProcessTests: XCTestCase {
    private let docker = ProcessTarget.name("Docker Desktop")
    private let xcode = ProcessTarget.bundleIdentifier("com.apple.dt.Xcode")

    private func makeConfig(grace: TimeInterval, enabled: Bool = false, targets: [ProcessTarget] = []) -> AppConfig {
        var config = AppConfig()
        config.processTriggers = ProcessTriggersConfig(
            isEnabled: enabled,
            targets: targets,
            gracePeriodSeconds: grace
        )
        return config
    }

    private func processBoundRequest(_ targets: [ProcessTarget]) -> SessionStartRequest {
        SessionStartRequest(mode: .closedLidOnline, duration: .processBound, processTargets: targets)
    }

    func testProcessBoundSessionWithoutTargetsIsRejected() {
        var machine = SessionStateMachine()

        XCTAssertEqual(
            machine.start(processBoundRequest([]), at: TestClock.start),
            [.startRejected(.missingProcessTargets)]
        )
    }

    func testProcessBoundSessionListsProcessTrigger() {
        var machine = SessionStateMachine(config: makeConfig(grace: 0))
        machine.start(processBoundRequest([docker]), at: TestClock.start)
        _ = machine.handle(.processesUpdated(running: [docker]), at: TestClock.after(1))

        XCTAssertEqual(machine.state.activeTriggers, [.process(docker)])
        XCTAssertEqual(machine.statusPayload(at: TestClock.after(1)).activeTriggers, ["process:Docker Desktop"])
    }

    func testProcessExitEndsSessionWhenNoGracePeriodIsConfigured() {
        var machine = SessionStateMachine(config: makeConfig(grace: 0))
        machine.start(processBoundRequest([docker]), at: TestClock.start)
        _ = machine.handle(.processesUpdated(running: [docker]), at: TestClock.after(1))

        let effects = machine.handle(.processesUpdated(running: []), at: TestClock.after(10))

        XCTAssertEqual(effects, [.sessionStopped(.processesEnded)])
        XCTAssertFalse(machine.state.isActive)
    }

    func testGracePeriodKeepsSessionAliveAfterProcessExit() {
        var machine = SessionStateMachine(config: makeConfig(grace: 120))
        machine.start(processBoundRequest([docker]), at: TestClock.start)
        _ = machine.handle(.processesUpdated(running: [docker]), at: TestClock.after(10))

        XCTAssertTrue(machine.handle(.processesUpdated(running: []), at: TestClock.after(20)).isEmpty)
        XCTAssertTrue(machine.handle(.tick, at: TestClock.after(129)).isEmpty)
        XCTAssertTrue(machine.state.isActive)

        let effects = machine.handle(.tick, at: TestClock.after(130))

        XCTAssertEqual(effects, [.sessionStopped(.processesEnded)])
    }

    func testProcessReturningWithinGraceCancelsCountdown() {
        var machine = SessionStateMachine(config: makeConfig(grace: 60))
        machine.start(processBoundRequest([docker]), at: TestClock.start)
        _ = machine.handle(.processesUpdated(running: [docker]), at: TestClock.after(5))
        _ = machine.handle(.processesUpdated(running: []), at: TestClock.after(10))
        _ = machine.handle(.processesUpdated(running: [docker]), at: TestClock.after(50))

        XCTAssertTrue(machine.handle(.tick, at: TestClock.after(100)).isEmpty)
        XCTAssertTrue(machine.state.isActive)
    }

    func testProcessThatNeverStartedEndsSessionAfterGracePeriod() {
        var machine = SessionStateMachine(config: makeConfig(grace: 30))
        machine.start(processBoundRequest([docker]), at: TestClock.start)

        XCTAssertTrue(machine.handle(.tick, at: TestClock.after(29)).isEmpty)
        XCTAssertEqual(machine.handle(.tick, at: TestClock.after(30)), [.sessionStopped(.processesEnded)])
    }

    func testAnyRunningTargetKeepsSessionAlive() {
        var machine = SessionStateMachine(config: makeConfig(grace: 0))
        machine.start(processBoundRequest([docker, xcode]), at: TestClock.start)
        _ = machine.handle(.processesUpdated(running: [docker, xcode]), at: TestClock.after(1))

        XCTAssertTrue(machine.handle(.processesUpdated(running: [xcode]), at: TestClock.after(5)).isEmpty)
        XCTAssertEqual(machine.state.heldProcessTargets, [xcode])
        XCTAssertEqual(
            machine.handle(.processesUpdated(running: []), at: TestClock.after(9)),
            [.sessionStopped(.processesEnded)]
        )
    }

    func testProcessKeepsTimedSessionAliveAfterTimerExpires() {
        var machine = SessionStateMachine(config: makeConfig(grace: 0))
        let request = SessionStartRequest(
            mode: .closedLidOnline,
            duration: .countdown(seconds: 60),
            processTargets: [docker]
        )
        machine.start(request, at: TestClock.start)
        _ = machine.handle(.processesUpdated(running: [docker]), at: TestClock.after(1))

        XCTAssertTrue(machine.handle(.tick, at: TestClock.after(61)).isEmpty)
        XCTAssertEqual(machine.state.activeTriggers, [.process(docker)])
        XCTAssertNil(machine.state.remainingSeconds(at: TestClock.after(61)))

        XCTAssertEqual(
            machine.handle(.processesUpdated(running: []), at: TestClock.after(90)),
            [.sessionStopped(.processesEnded)]
        )
    }

    func testDuplicateTargetsAreCollapsed() {
        var machine = SessionStateMachine(config: makeConfig(grace: 0))

        machine.start(processBoundRequest([docker, docker]), at: TestClock.start)

        XCTAssertEqual(machine.state.processTargets, [docker])
    }

    func testConfiguredProcessStartsSessionAutomatically() {
        var machine = SessionStateMachine(config: makeConfig(grace: 0, enabled: true, targets: [docker]))

        let effects = machine.handle(.processesUpdated(running: [docker]), at: TestClock.start)

        XCTAssertEqual(effects, [.sessionStarted(mode: .closedLidOnline, keepsAwakeWithLidClosed: true)])
        XCTAssertEqual(machine.state.duration, .processBound)
        XCTAssertEqual(machine.state.activeTriggers, [.process(docker)])
    }

    func testConfiguredProcessDoesNothingWhenTriggersAreDisabled() {
        var machine = SessionStateMachine(config: makeConfig(grace: 0, enabled: false, targets: [docker]))

        XCTAssertTrue(machine.handle(.processesUpdated(running: [docker]), at: TestClock.start).isEmpty)
    }

    func testManualStopSuppressesAutoStartUntilProcessExits() {
        var machine = SessionStateMachine(config: makeConfig(grace: 0, enabled: true, targets: [docker]))
        _ = machine.handle(.processesUpdated(running: [docker]), at: TestClock.start)

        _ = machine.stop(at: TestClock.after(5))
        XCTAssertTrue(machine.handle(.processesUpdated(running: [docker]), at: TestClock.after(6)).isEmpty)
        XCTAssertFalse(machine.state.isActive)

        _ = machine.handle(.processesUpdated(running: []), at: TestClock.after(10))
        let effects = machine.handle(.processesUpdated(running: [docker]), at: TestClock.after(20))

        XCTAssertEqual(effects, [.sessionStarted(mode: .closedLidOnline, keepsAwakeWithLidClosed: true)])
    }

    func testAutoStartRejectedByUntrustedNetworkIsNotRepeated() {
        var config = makeConfig(grace: 0, enabled: true, targets: [docker])
        config.trustedNetworks = TrustedNetworksConfig(isEnabled: true, ssids: ["HomeWiFi"])
        var machine = SessionStateMachine(config: config, telemetry: SystemTelemetry(ssid: "Hotspot"))

        XCTAssertEqual(
            machine.handle(.processesUpdated(running: [docker]), at: TestClock.start),
            [.startRejected(.ssidNotTrusted)]
        )
        XCTAssertTrue(machine.handle(.processesUpdated(running: [docker]), at: TestClock.after(3)).isEmpty)
    }

    func testMonitoredTargetsCombineSessionAndConfiguredTargets() {
        var machine = SessionStateMachine(config: makeConfig(grace: 0, enabled: true, targets: [docker]))
        machine.start(processBoundRequest([xcode]), at: TestClock.start)

        XCTAssertEqual(machine.monitoredTargets, [docker, xcode])
    }
}
