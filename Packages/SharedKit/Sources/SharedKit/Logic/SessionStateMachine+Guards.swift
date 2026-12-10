import Foundation

extension SessionStateMachine {
    /// Evaluates the battery and thermal protection rules against the latest telemetry.
    mutating func evaluateGuards(at now: Date) -> [SessionEffect] {
        guard state.isActive else { return [] }
        let batteryEffects = evaluateBatteryGuard()
        guard state.isActive else { return batteryEffects }
        return batteryEffects + evaluateThermalGuard(at: now)
    }

    private var isBatteryBelowThreshold: Bool {
        guard config.batteryGuard.isEnabled, telemetry.isOnBattery, let percent = telemetry.batteryPercent else {
            return false
        }
        return percent < config.batteryGuard.thresholdPercent
    }

    private var isBatteryAtOrAboveThreshold: Bool {
        guard let percent = telemetry.batteryPercent else {
            return true
        }
        return percent >= config.batteryGuard.thresholdPercent
    }

    private mutating func evaluateBatteryGuard() -> [SessionEffect] {
        let rule = config.batteryGuard
        if isBatteryBelowThreshold {
            return tracking.batteryGuardTripped ? [] : tripBatteryGuard(rule)
        }
        var effects: [SessionEffect] = []
        if tracking.batteryGuardTripped {
            tracking.batteryGuardTripped = false
            state.activeAlerts.remove(.battery)
        }
        if telemetry.onACPower,
           rule.restoresLowPowerModeOnACPower,
           isBatteryAtOrAboveThreshold,
           state.lowPowerSources.remove(.battery) != nil,
           !state.lowPowerEngaged {
            effects.append(.restoreLowPowerMode)
        }
        return effects
    }

    private mutating func tripBatteryGuard(_ rule: BatteryGuardRule) -> [SessionEffect] {
        tracking.batteryGuardTripped = true
        state.activeAlerts.insert(.battery)
        let event = NotificationEvent(
            type: .lowBattery,
            batteryPercent: telemetry.batteryPercent,
            batteryThresholdPercent: rule.thresholdPercent,
            action: rule.action
        )
        return apply(rule.action, kind: .battery, event: event, stopReason: .batteryGuard)
    }

    private mutating func evaluateThermalGuard(at now: Date) -> [SessionEffect] {
        let rule = config.thermalGuard
        let isBreached = rule.isEnabled && rule.threshold.isReached(by: telemetry.thermalState)
        guard isBreached else { return releaseThermalGuard() }
        let breachStart = tracking.thermalBreachSince ?? now
        tracking.thermalBreachSince = breachStart
        let isSustained = now.timeIntervalSince(breachStart) >= rule.sustainSeconds
        guard isSustained, !tracking.thermalGuardTripped else { return [] }
        return tripThermalGuard(rule)
    }

    private mutating func tripThermalGuard(_ rule: ThermalGuardRule) -> [SessionEffect] {
        tracking.thermalGuardTripped = true
        state.activeAlerts.insert(.thermal)
        let event = NotificationEvent(
            type: .overheating,
            thermalState: telemetry.thermalState,
            action: rule.action
        )
        return apply(rule.action, kind: .thermal, event: event, stopReason: .thermalGuard)
    }

    private mutating func releaseThermalGuard() -> [SessionEffect] {
        tracking.thermalBreachSince = nil
        if tracking.thermalGuardTripped {
            tracking.thermalGuardTripped = false
            state.activeAlerts.remove(.thermal)
        }
        return []
    }

    private mutating func apply(
        _ action: GuardAction,
        kind: GuardKind,
        event: NotificationEvent,
        stopReason: StopReason
    ) -> [SessionEffect] {
        switch action {
        case .none:
            return [.notify(event)]
        case .lowPower:
            let enableEffects: [SessionEffect] = state.lowPowerEngaged ? [] : [.enableLowPowerMode(kind)]
            state.lowPowerSources.insert(kind)
            return enableEffects + [.notify(event)]
        case .sleep:
            return [.notify(event)] + finishSession(reason: stopReason) + [.sleepNow]
        }
    }
}
