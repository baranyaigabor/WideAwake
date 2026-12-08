import Foundation

/// Input accepted by `SessionStateMachine`.
public enum SessionEvent: Equatable, Sendable {
    case start(SessionStartRequest)
    case stop
    case toggle(SessionStartRequest)
    case tick
    case telemetryUpdated(SystemTelemetry)
    case processesUpdated(running: Set<ProcessTarget>)
    case helperConnectionChanged(Bool)
    case configUpdated(AppConfig)
}

/// Side effect the coordinator must perform after the state machine handled an event.
public enum SessionEffect: Equatable, Sendable {
    case sessionStarted(mode: AppMode, keepsAwakeWithLidClosed: Bool)
    case sessionStopped(StopReason)
    case startRejected(SessionRejection)
    case enableLowPowerMode(GuardKind)
    case restoreLowPowerMode
    case sleepNow
    case notify(NotificationEvent)
}
