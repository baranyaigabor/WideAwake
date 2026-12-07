import Foundation

/// Snapshot of the privileged helper state returned through `getStatus`.
public struct HelperStatus: Codable, Equatable, Sendable {
    public var disableSleepActive: Bool
    public var lowPowerModeEnabledByHelper: Bool
    public var secondsSinceLastHeartbeat: TimeInterval?

    public init(
        disableSleepActive: Bool,
        lowPowerModeEnabledByHelper: Bool,
        secondsSinceLastHeartbeat: TimeInterval?
    ) {
        self.disableSleepActive = disableSleepActive
        self.lowPowerModeEnabledByHelper = lowPowerModeEnabledByHelper
        self.secondsSinceLastHeartbeat = secondsSinceLastHeartbeat
    }
}

/// XPC interface exposed by the privileged helper daemon to the main app.
///
/// Every operation reports success through a boolean and an optional error message.
@objc public protocol HelperXPCProtocol {
    /// Enables or disables closed-lid sleep prevention (`pmset -a disablesleep`).
    func setDisableSleep(_ enabled: Bool, withReply reply: @escaping (Bool, String?) -> Void)

    /// Enables or disables Low Power Mode (`pmset -a lowpowermode`).
    func setLowPowerMode(_ enabled: Bool, withReply reply: @escaping (Bool, String?) -> Void)

    /// Puts the Mac to sleep immediately (`pmset sleepnow`).
    func triggerSleepNow(withReply reply: @escaping (Bool, String?) -> Void)

    /// Tells the crash watchdog that the main app is still alive.
    func heartbeat(withReply reply: @escaping (Bool) -> Void)

    /// Returns a JSON encoded `HelperStatus`.
    func getStatus(withReply reply: @escaping (Data?) -> Void)

    /// Restores `disablesleep 0` and the Low Power Mode state that existed before WideAwake changed it.
    func restoreDefaults(withReply reply: @escaping (Bool, String?) -> Void)
}

/// Helpers for building the `NSXPCInterface` on both ends of the connection.
public enum HelperXPCInterface {
    /// Creates the interface that describes `HelperXPCProtocol`.
    public static func make() -> NSXPCInterface {
        NSXPCInterface(with: HelperXPCProtocol.self)
    }

    /// Decodes the payload returned by `getStatus`.
    public static func decodeStatus(_ data: Data?) -> HelperStatus? {
        guard let data else { return nil }
        return try? JSONDecoder().decode(HelperStatus.self, from: data)
    }

    /// Encodes the payload returned by `getStatus`.
    public static func encodeStatus(_ status: HelperStatus) -> Data? {
        try? JSONEncoder().encode(status)
    }
}
