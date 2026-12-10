import XCTest
@testable import SharedKit

final class CooldownTrackerTests: XCTestCase {
    private var now = TestClock.start

    private func makeTracker(cooldown: TimeInterval = 600) -> CooldownTracker {
        CooldownTracker(defaultCooldown: cooldown, clock: { [unowned self] in self.now })
    }

    func testFirstAttemptIsAllowed() {
        var tracker = makeTracker()

        XCTAssertTrue(tracker.registerAttempt(.lowBattery))
    }

    func testRepeatWithinCooldownIsSuppressed() {
        var tracker = makeTracker()
        XCTAssertTrue(tracker.registerAttempt(.lowBattery))

        now = TestClock.after(599)

        XCTAssertFalse(tracker.registerAttempt(.lowBattery))
        XCTAssertFalse(tracker.canSend(.lowBattery))
    }

    func testAttemptIsAllowedAgainWhenCooldownElapsed() {
        var tracker = makeTracker()
        XCTAssertTrue(tracker.registerAttempt(.lowBattery))

        now = TestClock.after(600)

        XCTAssertTrue(tracker.registerAttempt(.lowBattery))
    }

    func testSuppressedAttemptDoesNotExtendCooldown() {
        var tracker = makeTracker()
        XCTAssertTrue(tracker.registerAttempt(.overheating))

        now = TestClock.after(300)
        XCTAssertFalse(tracker.registerAttempt(.overheating))

        now = TestClock.after(600)
        XCTAssertTrue(tracker.registerAttempt(.overheating))
    }

    func testEventTypesHaveIndependentCooldowns() {
        var tracker = makeTracker()
        XCTAssertTrue(tracker.registerAttempt(.lowBattery))

        XCTAssertTrue(tracker.registerAttempt(.overheating))
        XCTAssertTrue(tracker.registerAttempt(.ssidLost))
        XCTAssertTrue(tracker.registerAttempt(.timerExpired))
        XCTAssertFalse(tracker.registerAttempt(.lowBattery))
    }

    func testTestNotificationsBypassCooldownAndDoNotRecord() {
        var tracker = makeTracker()

        XCTAssertTrue(tracker.registerAttempt(.lowBattery, isTest: true))
        XCTAssertTrue(tracker.registerAttempt(.lowBattery, isTest: true))
        XCTAssertTrue(tracker.registerAttempt(.lowBattery))
        XCTAssertTrue(tracker.registerAttempt(.lowBattery, isTest: true))
        XCTAssertFalse(tracker.registerAttempt(.lowBattery))
    }

    func testPerEventCooldownOverride() {
        var tracker = makeTracker(cooldown: 600)
        tracker.setCooldown(30, for: .ssidLost)
        XCTAssertTrue(tracker.registerAttempt(.ssidLost))
        XCTAssertTrue(tracker.registerAttempt(.lowBattery))

        now = TestClock.after(31)

        XCTAssertTrue(tracker.registerAttempt(.ssidLost))
        XCTAssertFalse(tracker.registerAttempt(.lowBattery))
        XCTAssertEqual(tracker.cooldown(for: .ssidLost), 30)
        XCTAssertEqual(tracker.cooldown(for: .lowBattery), 600)
    }

    func testRemovingOverrideRestoresDefaultCooldown() {
        var tracker = makeTracker(cooldown: 600)
        tracker.setCooldown(30, for: .ssidLost)

        tracker.setCooldown(nil, for: .ssidLost)

        XCTAssertEqual(tracker.cooldown(for: .ssidLost), 600)
    }

    func testZeroCooldownNeverSuppresses() {
        var tracker = makeTracker(cooldown: 0)

        XCTAssertTrue(tracker.registerAttempt(.lowBattery))
        XCTAssertTrue(tracker.registerAttempt(.lowBattery))
    }

    func testRemainingCooldownCountsDown() {
        var tracker = makeTracker()
        XCTAssertEqual(tracker.remainingCooldown(for: .lowBattery), 0)
        XCTAssertTrue(tracker.registerAttempt(.lowBattery))

        now = TestClock.after(100)
        XCTAssertEqual(tracker.remainingCooldown(for: .lowBattery), 500)

        now = TestClock.after(700)
        XCTAssertEqual(tracker.remainingCooldown(for: .lowBattery), 0)
    }

    func testResetClearsRecordedEvents() {
        var tracker = makeTracker()
        XCTAssertTrue(tracker.registerAttempt(.lowBattery))
        XCTAssertTrue(tracker.registerAttempt(.overheating))

        tracker.reset(.lowBattery)
        XCTAssertTrue(tracker.registerAttempt(.lowBattery))
        XCTAssertFalse(tracker.registerAttempt(.overheating))

        tracker.reset()
        XCTAssertTrue(tracker.registerAttempt(.overheating))
    }

    func testDefaultCooldownMatchesNotificationConfiguration() {
        let config = NotificationConfig()

        XCTAssertEqual(CooldownTracker().defaultCooldown, config.cooldownSeconds)
        XCTAssertEqual(config.cooldownSeconds, 600)
    }
}
