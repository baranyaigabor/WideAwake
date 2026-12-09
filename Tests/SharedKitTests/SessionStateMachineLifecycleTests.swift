import XCTest
@testable import SharedKit

final class SessionStateMachineLifecycleTests: XCTestCase {
    func testStartActivatesIndefiniteClosedLidSession() {
        var machine = SessionStateMachine()

        let effects = machine.startIndefinitely()

        XCTAssertEqual(effects, [.sessionStarted(mode: .closedLidOnline, keepsAwakeWithLidClosed: true)])
        XCTAssertTrue(machine.state.isActive)
        XCTAssertEqual(machine.state.activeTriggers, [.manual])
        XCTAssertNil(machine.state.expiresAt)
        XCTAssertNil(machine.state.remainingSeconds(at: TestClock.start))
        XCTAssertEqual(machine.state.startedAt, TestClock.start)
    }

    func testStartReportsLidBehaviourPerMode() {
        var standard = SessionStateMachine()
        XCTAssertEqual(
            standard.startIndefinitely(mode: .standard),
            [.sessionStarted(mode: .standard, keepsAwakeWithLidClosed: false)]
        )

        var offlineOpen = SessionStateMachine()
        XCTAssertEqual(
            offlineOpen.startIndefinitely(mode: .offline),
            [.sessionStarted(mode: .offline, keepsAwakeWithLidClosed: false)]
        )

        var offlineClosed = SessionStateMachine()
        let request = SessionStartRequest(mode: .offline, offlineKeepsAwakeOnLidClosed: true)
        XCTAssertEqual(
            offlineClosed.start(request, at: TestClock.start),
            [.sessionStarted(mode: .offline, keepsAwakeWithLidClosed: true)]
        )
    }

    func testStopEndsActiveSessionAndRecordsReason() {
        var machine = SessionStateMachine()
        machine.startIndefinitely()

        let effects = machine.stop(at: TestClock.after(10))

        XCTAssertEqual(effects, [.sessionStopped(.manual)])
        XCTAssertFalse(machine.state.isActive)
        XCTAssertEqual(machine.state.lastStopReason, .manual)
        XCTAssertTrue(machine.state.activeTriggers.isEmpty)
    }

    func testStopWhenIdleProducesNoEffects() {
        var machine = SessionStateMachine()

        XCTAssertTrue(machine.stop(at: TestClock.start).isEmpty)
        XCTAssertNil(machine.state.lastStopReason)
    }

    func testToggleStartsWhenIdleAndStopsWhenActive() {
        var machine = SessionStateMachine()
        let request = SessionStartRequest(mode: .standard)

        let startEffects = machine.toggle(request, at: TestClock.start)
        XCTAssertEqual(startEffects, [.sessionStarted(mode: .standard, keepsAwakeWithLidClosed: false)])
        XCTAssertTrue(machine.state.isActive)

        let stopEffects = machine.toggle(request, at: TestClock.after(5))
        XCTAssertEqual(stopEffects, [.sessionStopped(.manual)])
        XCTAssertFalse(machine.state.isActive)
    }

    func testStartWhileActiveReplacesSession() {
        var machine = SessionStateMachine()
        machine.startIndefinitely(mode: .closedLidOnline)

        let effects = machine.startIndefinitely(mode: .standard, at: TestClock.after(30))

        XCTAssertEqual(effects, [
            .sessionStopped(.replaced),
            .sessionStarted(mode: .standard, keepsAwakeWithLidClosed: false)
        ])
        XCTAssertEqual(machine.state.mode, .standard)
        XCTAssertEqual(machine.state.startedAt, TestClock.after(30))
    }

    func testHandleDispatchesEvents() {
        var machine = SessionStateMachine()
        let request = SessionStartRequest(mode: .standard)

        XCTAssertEqual(
            machine.handle(.start(request), at: TestClock.start),
            [.sessionStarted(mode: .standard, keepsAwakeWithLidClosed: false)]
        )
        XCTAssertTrue(machine.handle(.tick, at: TestClock.after(1)).isEmpty)
        XCTAssertEqual(machine.handle(.stop, at: TestClock.after(2)), [.sessionStopped(.manual)])
    }

    func testIdleTicksAndTelemetryProduceNoEffects() {
        var machine = SessionStateMachine()

        XCTAssertTrue(machine.handle(.tick, at: TestClock.start).isEmpty)
        XCTAssertTrue(machine.handle(.telemetryUpdated(.onBattery(percent: 3)), at: TestClock.start).isEmpty)
        XCTAssertTrue(machine.handle(.processesUpdated(running: []), at: TestClock.start).isEmpty)
    }
}
