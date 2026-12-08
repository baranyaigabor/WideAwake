import Foundation

/// Mutable bookkeeping that supports the state machine but is not part of the public session state.
struct SessionTracking: Equatable {
    var runningTargets: Set<ProcessTarget> = []
    var lastSeen: [ProcessTarget: Date] = [:]
    var thermalBreachSince: Date?
    var batteryGuardTripped = false
    var thermalGuardTripped = false
    var autoStartSuppressed = false

    mutating func resetSessionBookkeeping() {
        lastSeen = [:]
        thermalBreachSince = nil
        batteryGuardTripped = false
        thermalGuardTripped = false
    }
}

/// Pure, deterministic state machine that decides when a keep-awake session starts and stops.
///
/// The machine performs no I/O. Callers feed it events with explicit timestamps and execute the
/// returned effects.
public struct SessionStateMachine: Equatable {
    public static let nearingExpiryThreshold: TimeInterval = 300

    public internal(set) var state: SessionState
    public internal(set) var telemetry: SystemTelemetry
    public internal(set) var config: AppConfig
    var tracking = SessionTracking()

    public init(
        config: AppConfig = AppConfig(),
        telemetry: SystemTelemetry = SystemTelemetry(),
        state: SessionState = SessionState()
    ) {
        self.config = config
        self.telemetry = telemetry
        self.state = state
    }

    /// Targets the process monitor has to watch for the current session and the configured triggers.
    public var monitoredTargets: Set<ProcessTarget> {
        var targets = Set(state.processTargets)
        if config.processTriggers.isEnabled {
            targets.formUnion(config.processTriggers.targets)
        }
        return targets
    }

    /// Applies an event and returns the effects the caller has to execute.
    public mutating func handle(_ event: SessionEvent, at now: Date) -> [SessionEffect] {
        switch event {
        case .start(let request):
            return start(request, at: now)
        case .stop:
            return stop(at: now)
        case .toggle(let request):
            return toggle(request, at: now)
        case .tick:
            return reconcile(at: now)
        case .telemetryUpdated(let newTelemetry):
            return updateTelemetry(newTelemetry, at: now)
        case .processesUpdated(let running):
            return updateRunningProcesses(running, at: now)
        case .helperConnectionChanged(let isConnected):
            state.helperConnected = isConnected
            return []
        case .configUpdated(let newConfig):
            return updateConfig(newConfig, at: now)
        }
    }

    /// Starts a session, replacing a running one.
    public mutating func start(_ request: SessionStartRequest, at now: Date) -> [SessionEffect] {
        if let rejection = validate(request, at: now) {
            return [.startRejected(rejection)]
        }
        var effects = state.isActive ? finishSession(reason: .replaced) : []
        tracking.autoStartSuppressed = false
        activate(request, at: now)
        effects.append(.sessionStarted(
            mode: request.mode,
            keepsAwakeWithLidClosed: request.mode.keepsAwakeWithLidClosed(
                offlineKeepsAwakeOnLidClosed: request.offlineKeepsAwakeOnLidClosed
            )
        ))
        return effects + evaluateGuards(at: now)
    }

    /// Stops the running session on user request.
    public mutating func stop(at now: Date) -> [SessionEffect] {
        guard state.isActive else { return [] }
        return finishSession(reason: .manual)
    }

    /// Stops the running session, or starts one with the given request when idle.
    public mutating func toggle(_ request: SessionStartRequest, at now: Date) -> [SessionEffect] {
        state.isActive ? stop(at: now) : start(request, at: now)
    }

    /// Re-evaluates timers, process holds, the trusted network and the protection rules for the active session.
    private mutating func reconcile(at now: Date) -> [SessionEffect] {
        guard state.isActive else { return [] }
        let timerExpired = expireTimerIfNeeded(at: now)
        refreshHeldTargets(at: now)
        guard hasActiveHold else {
            return endSessionWithoutHold(timerExpired: timerExpired)
        }
        if isTrustedNetworkLost {
            return finishSession(reason: .ssidLost) + [.notify(NotificationEvent(type: .ssidLost))]
        }
        return evaluateGuards(at: now)
    }

    private mutating func updateTelemetry(_ newTelemetry: SystemTelemetry, at now: Date) -> [SessionEffect] {
        telemetry = newTelemetry
        return reconcile(at: now)
    }

    private mutating func updateRunningProcesses(_ running: Set<ProcessTarget>, at now: Date) -> [SessionEffect] {
        tracking.runningTargets = running
        running.forEach { tracking.lastSeen[$0] = now }
        releaseAutoStartSuppressionIfIdle()
        guard state.isActive else { return autoStartIfNeeded(at: now) }
        return reconcile(at: now)
    }

    private mutating func updateConfig(_ newConfig: AppConfig, at now: Date) -> [SessionEffect] {
        config = newConfig
        releaseAutoStartSuppressionIfIdle()
        guard state.isActive else { return autoStartIfNeeded(at: now) }
        return reconcile(at: now)
    }

    private var hasActiveHold: Bool {
        state.manualHoldActive || !state.heldProcessTargets.isEmpty
    }

    private var isTrustedNetworkLost: Bool {
        state.mode == .closedLidOnline
            && config.trustedNetworks.isEnabled
            && !config.trustedNetworks.isTrusted(telemetry.ssid)
    }

    private func validate(_ request: SessionStartRequest, at now: Date) -> SessionRejection? {
        if let rejection = validateDuration(of: request, at: now) {
            return rejection
        }
        let blockedByNetwork = request.mode == .closedLidOnline
            && config.trustedNetworks.isEnabled
            && !config.trustedNetworks.isTrusted(telemetry.ssid)
        return blockedByNetwork ? .ssidNotTrusted : nil
    }

    private func validateDuration(of request: SessionStartRequest, at now: Date) -> SessionRejection? {
        switch request.duration {
        case .indefinite:
            return nil
        case .countdown(let seconds):
            return seconds > 0 ? nil : .invalidDuration
        case .until(let date):
            return date > now ? nil : .invalidDuration
        case .processBound:
            return request.processTargets.isEmpty ? .missingProcessTargets : nil
        }
    }

    private mutating func activate(_ request: SessionStartRequest, at now: Date) {
        let targets = uniqueTargets(request.processTargets)
        tracking.resetSessionBookkeeping()
        targets.forEach { tracking.lastSeen[$0] = now }
        state = SessionState(
            isActive: true,
            mode: request.mode,
            duration: request.duration,
            startedAt: now,
            expiresAt: request.duration.expirationDate(startingAt: now),
            offlineKeepsAwakeOnLidClosed: request.offlineKeepsAwakeOnLidClosed,
            manualHoldActive: request.duration.kind != .processBound,
            processTargets: targets,
            helperConnected: state.helperConnected
        )
        refreshHeldTargets(at: now)
    }

    private func uniqueTargets(_ targets: [ProcessTarget]) -> [ProcessTarget] {
        var seen = Set<ProcessTarget>()
        return targets.filter { seen.insert($0).inserted }
    }

    private mutating func expireTimerIfNeeded(at now: Date) -> Bool {
        guard state.manualHoldActive, let expiresAt = state.expiresAt, now >= expiresAt else { return false }
        state.manualHoldActive = false
        return true
    }

    private mutating func refreshHeldTargets(at now: Date) {
        let grace = max(config.processTriggers.gracePeriodSeconds, 0)
        state.heldProcessTargets = state.processTargets.filter { target in
            if tracking.runningTargets.contains(target) { return true }
            guard let seen = tracking.lastSeen[target] else { return false }
            return now.timeIntervalSince(seen) < grace
        }
    }

    private mutating func endSessionWithoutHold(timerExpired: Bool) -> [SessionEffect] {
        guard timerExpired else { return finishSession(reason: .processesEnded) }
        return finishSession(reason: .timerExpired) + [.notify(NotificationEvent(type: .timerExpired))]
    }

    /// Ends the session and returns the effects that undo its changes.
    mutating func finishSession(reason: StopReason) -> [SessionEffect] {
        var effects: [SessionEffect] = [.sessionStopped(reason)]
        if state.lowPowerEngaged {
            effects.append(.restoreLowPowerMode)
        }
        state = SessionState(mode: state.mode, helperConnected: state.helperConnected, lastStopReason: reason)
        tracking.resetSessionBookkeeping()
        if reason != .replaced, isAnyConfiguredTargetRunning {
            tracking.autoStartSuppressed = true
        }
        return effects
    }

    private var isAnyConfiguredTargetRunning: Bool {
        let triggers = config.processTriggers
        return triggers.isEnabled && triggers.targets.contains { tracking.runningTargets.contains($0) }
    }

    private mutating func releaseAutoStartSuppressionIfIdle() {
        if !isAnyConfiguredTargetRunning {
            tracking.autoStartSuppressed = false
        }
    }

    private mutating func autoStartIfNeeded(at now: Date) -> [SessionEffect] {
        let triggers = config.processTriggers
        guard isAnyConfiguredTargetRunning, !tracking.autoStartSuppressed else { return [] }
        let request = SessionStartRequest(
            mode: triggers.mode,
            duration: .processBound,
            processTargets: triggers.targets,
            offlineKeepsAwakeOnLidClosed: config.lastProfile.offlineKeepsAwakeOnLidClosed
        )
        let effects = start(request, at: now)
        if !state.isActive {
            tracking.autoStartSuppressed = true
        }
        return effects
    }
}
