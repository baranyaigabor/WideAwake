import Foundation
import IOKit.ps

/// Point-in-time reading of the internal battery and the active power source.
struct BatterySnapshot: Equatable {
    /// Charge level between 0 and 100, or `nil` on Macs without an internal battery.
    let percent: Int?
    /// Whether the Mac currently draws power from the mains. Always `true` on desktop Macs.
    let onACPower: Bool

    /// Snapshot used on Macs that have no internal battery.
    static let noBattery = BatterySnapshot(percent: nil, onACPower: true)
}

/// Observes the battery level and the AC/battery power state through `IOKit.ps`.
///
/// Call `start()` and `stop()` on the main thread. `onChange` is always delivered on the main run loop.
final class BatteryMonitor {
    /// Called with the initial reading after `start()` and again whenever the reading changes.
    var onChange: ((BatterySnapshot) -> Void)?

    private var runLoopSource: CFRunLoopSource?
    private var lastSnapshot: BatterySnapshot?

    deinit {
        stop()
    }

    /// Reads the current battery state without registering for notifications.
    func currentSnapshot() -> BatterySnapshot {
        guard
            let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
            let sources = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef]
        else {
            return .noBattery
        }
        for source in sources {
            guard
                let description = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue()
                    as? [String: Any],
                description[kIOPSTypeKey] as? String == kIOPSInternalBatteryType
            else {
                continue
            }
            return BatterySnapshot(
                percent: Self.percent(from: description),
                onACPower: description[kIOPSPowerSourceStateKey] as? String == kIOPSACPowerValue
            )
        }
        return .noBattery
    }

    /// Starts live monitoring and publishes the initial reading.
    func start() {
        guard runLoopSource == nil else { return }
        let callback: IOPowerSourceCallbackType = { context in
            guard let context else { return }
            Unmanaged<BatteryMonitor>.fromOpaque(context).takeUnretainedValue().publishIfChanged()
        }
        let context = Unmanaged.passUnretained(self).toOpaque()
        guard let source = IOPSNotificationCreateRunLoopSource(callback, context)?.takeRetainedValue() else {
            return
        }
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        runLoopSource = source
        lastSnapshot = nil
        publishIfChanged()
    }

    /// Stops live monitoring.
    func stop() {
        guard let source = runLoopSource else { return }
        CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
        CFRunLoopSourceInvalidate(source)
        runLoopSource = nil
        lastSnapshot = nil
    }

    private func publishIfChanged() {
        let snapshot = currentSnapshot()
        guard snapshot != lastSnapshot else { return }
        lastSnapshot = snapshot
        onChange?(snapshot)
    }

    private static func percent(from description: [String: Any]) -> Int? {
        guard
            let current = description[kIOPSCurrentCapacityKey] as? Int,
            let maximum = description[kIOPSMaxCapacityKey] as? Int,
            maximum > 0
        else {
            return nil
        }
        let ratio = (Double(current) / Double(maximum) * 100).rounded()
        return min(max(Int(ratio), 0), 100)
    }
}
