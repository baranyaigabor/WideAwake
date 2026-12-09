import XCTest
@testable import SharedKit

final class SessionStateMachineTimerTests: XCTestCase {
    private func startCountdown(_ seconds: TimeInterval, in machine: inout SessionStateMachine) {
        machine.start(SessionStartRequest(mode: .closedLidOnline, duration: .countdown(seconds: seconds)), at: TestClock.start)
    }

    func testCountdownSetsExpirationAndRemainingTime() {
        var machine = SessionStateMachine()

        startCountdown(7200, in: &machine)

        XCTAssertEqual(machine.state.expiresAt, TestClock.after(7200))
        XCTAssertEqual(machine.state.remainingSeconds(at: TestClock.after(2080)), 5120)
        XCTAssertEqual(machine.state.duration.kind, .countdown)
    }

    func testCountdownExpiryStopsSessionAndNotifies() {
        var machine = SessionStateMachine()
        startCountdown(60, in: &machine)

        XCTAssertTrue(machine.handle(.tick, at: TestClock.after(59)).isEmpty)
        let effects = machine.handle(.tick, at: TestClock.after(60))

        XCTAssertEqual(effects, [
            .sessionStopped(.timerExpired),
            .notify(NotificationEvent(type: .timerExpired))
        ])
        XCTAssertFalse(machine.state.isActive)
        XCTAssertEqual(machine.state.lastStopReason, .timerExpired)
    }

    func testUntilDurationExpiresAtAbsoluteDate() {
        var machine = SessionStateMachine()
        let deadline = TestClock.after(900)
        machine.start(SessionStartRequest(mode: .standard, duration: .until(deadline)), at: TestClock.start)

        XCTAssertEqual(machine.state.expiresAt, deadline)
        XCTAssertTrue(machine.handle(.tick, at: TestClock.after(899)).isEmpty)
        XCTAssertEqual(
            machine.handle(.tick, at: deadline),
            [.sessionStopped(.timerExpired), .notify(NotificationEvent(type: .timerExpired))]
        )
    }

    func testInvalidDurationsAreRejected() {
        var machine = SessionStateMachine()

        let zero = SessionStartRequest(mode: .standard, duration: .countdown(seconds: 0))
        XCTAssertEqual(machine.start(zero, at: TestClock.start), [.startRejected(.invalidDuration)])

        let past = SessionStartRequest(mode: .standard, duration: .until(TestClock.after(-1)))
        XCTAssertEqual(machine.start(past, at: TestClock.start), [.startRejected(.invalidDuration)])

        XCTAssertFalse(machine.state.isActive)
    }

    func testRejectedStartKeepsRunningSession() {
        var machine = SessionStateMachine()
        machine.startIndefinitely()

        let effects = machine.start(
            SessionStartRequest(mode: .standard, duration: .countdown(seconds: -5)),
            at: TestClock.after(1)
        )

        XCTAssertEqual(effects, [.startRejected(.invalidDuration)])
        XCTAssertTrue(machine.state.isActive)
        XCTAssertEqual(machine.state.mode, .closedLidOnline)
    }

    func testTimerNearingExpiryTurnsIndicatorYellow() {
        var machine = SessionStateMachine()
        startCountdown(3600, in: &machine)

        XCTAssertEqual(machine.statusColor(at: TestClock.after(60)), .green)
        XCTAssertEqual(machine.statusColor(at: TestClock.after(3600 - 299)), .yellow)
    }

    func testRemainingSecondsAreNilWithoutTimer() {
        var machine = SessionStateMachine()
        machine.startIndefinitely()

        XCTAssertNil(machine.state.remainingSeconds(at: TestClock.after(100)))
        XCTAssertEqual(machine.statusColor(at: TestClock.after(100)), .green)
    }
}
