import Foundation

/// Suppresses repeated notifications of the same event type within a cooldown window.
public struct CooldownTracker {
    public static let defaultCooldown: TimeInterval = 600

    public var defaultCooldown: TimeInterval
    private var overrides: [NotificationEventType: TimeInterval]
    private var lastSent: [NotificationEventType: Date]
    private let clock: () -> Date

    /// Creates a tracker.
    /// - Parameters:
    ///   - defaultCooldown: Cooldown applied to events without an override, in seconds.
    ///   - clock: Source of the current time, injectable for deterministic tests.
    public init(
        defaultCooldown: TimeInterval = CooldownTracker.defaultCooldown,
        clock: @escaping () -> Date = Date.init
    ) {
        self.defaultCooldown = defaultCooldown
        self.overrides = [:]
        self.lastSent = [:]
        self.clock = clock
    }

    /// Sets a cooldown for one event type. Passing `nil` removes the override.
    public mutating func setCooldown(_ cooldown: TimeInterval?, for event: NotificationEventType) {
        overrides[event] = cooldown
    }

    /// Cooldown that currently applies to the event type, in seconds.
    public func cooldown(for event: NotificationEventType) -> TimeInterval {
        overrides[event] ?? defaultCooldown
    }

    /// Whether an alert of this type would be allowed right now, without recording it.
    public func canSend(_ event: NotificationEventType, isTest: Bool = false) -> Bool {
        guard !isTest else { return true }
        guard let last = lastSent[event] else { return true }
        return clock().timeIntervalSince(last) >= cooldown(for: event)
    }

    /// Checks the cooldown and records the alert when it is allowed.
    ///
    /// Test notifications always pass and never start a cooldown window.
    /// - Returns: `true` when the notification should be delivered.
    public mutating func registerAttempt(_ event: NotificationEventType, isTest: Bool = false) -> Bool {
        guard canSend(event, isTest: isTest) else { return false }
        if !isTest {
            lastSent[event] = clock()
        }
        return true
    }

    /// Seconds until the event type may be sent again, or zero when it may be sent now.
    public func remainingCooldown(for event: NotificationEventType) -> TimeInterval {
        guard let last = lastSent[event] else { return 0 }
        let elapsed = clock().timeIntervalSince(last)
        return max(cooldown(for: event) - elapsed, 0)
    }

    /// Forgets the recorded send time of one event type or of all types.
    public mutating func reset(_ event: NotificationEventType? = nil) {
        guard let event else {
            lastSent.removeAll()
            return
        }
        lastSent[event] = nil
    }
}
