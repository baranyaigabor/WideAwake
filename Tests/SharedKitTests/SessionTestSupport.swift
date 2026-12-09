import Foundation
@testable import SharedKit

enum TestClock {
    static let start = Date(timeIntervalSince1970: 1_800_000_000)

    static func after(_ seconds: TimeInterval) -> Date {
        start.addingTimeInterval(seconds)
    }
}

extension AppConfig {
    static func makeTrustedNetworkConfig(ssids: [String]) -> AppConfig {
        var config = AppConfig()
        config.trustedNetworks = TrustedNetworksConfig(isEnabled: true, ssids: ssids)
        return config
    }
}

extension SystemTelemetry {
    static func onBattery(percent: Int, thermal: ThermalLevel = .nominal) -> SystemTelemetry {
        SystemTelemetry(batteryPercent: percent, onACPower: false, thermalState: thermal)
    }

    static func pluggedIn(percent: Int = 80, thermal: ThermalLevel = .nominal) -> SystemTelemetry {
        SystemTelemetry(batteryPercent: percent, onACPower: true, thermalState: thermal)
    }
}

extension SessionStateMachine {
    @discardableResult
    mutating func startIndefinitely(
        mode: AppMode = .closedLidOnline,
        at now: Date = TestClock.start
    ) -> [SessionEffect] {
        start(SessionStartRequest(mode: mode), at: now)
    }
}
