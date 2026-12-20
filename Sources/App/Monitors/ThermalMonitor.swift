import Foundation
import SharedKit

/// Observes the operating system thermal state and maps it to `ThermalLevel`.
///
/// The 30 second sustain window is applied by `SessionStateMachine`, so this monitor only reports changes.
/// Call `start()` and `stop()` on the main thread. `onChange` is always delivered on the main queue.
final class ThermalMonitor {
    /// Called with the initial level after `start()` and again whenever the level changes.
    var onChange: ((ThermalLevel) -> Void)?

    private let processInfo: ProcessInfo
    private let notificationCenter: NotificationCenter
    private var observer: NSObjectProtocol?
    private var lastLevel: ThermalLevel?

    /// Creates a monitor that reads the thermal state of the given process.
    init(processInfo: ProcessInfo = .processInfo, notificationCenter: NotificationCenter = .default) {
        self.processInfo = processInfo
        self.notificationCenter = notificationCenter
    }

    deinit {
        stop()
    }

    /// Current thermal level reported by the operating system.
    var currentLevel: ThermalLevel {
        Self.level(for: processInfo.thermalState)
    }

    /// Maps the Foundation thermal state to the shared thermal level.
    static func level(for state: ProcessInfo.ThermalState) -> ThermalLevel {
        switch state {
        case .nominal: return .nominal
        case .fair: return .fair
        case .serious: return .serious
        case .critical: return .critical
        @unknown default: return .fair
        }
    }

    /// Starts observing thermal state changes and publishes the initial level.
    func start() {
        guard observer == nil else { return }
        observer = notificationCenter.addObserver(
            forName: ProcessInfo.thermalStateDidChangeNotification,
            object: processInfo,
            queue: .main
        ) { [weak self] _ in
            self?.publishIfChanged()
        }
        lastLevel = nil
        publishIfChanged()
    }

    /// Stops observing thermal state changes.
    func stop() {
        guard let observer else { return }
        notificationCenter.removeObserver(observer)
        self.observer = nil
        lastLevel = nil
    }

    private func publishIfChanged() {
        let level = currentLevel
        guard level != lastLevel else { return }
        lastLevel = level
        onChange?(level)
    }
}
