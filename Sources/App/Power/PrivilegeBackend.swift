import Foundation
import SharedKit

/// Connection and registration state of the privileged helper.
public enum PrivilegeBackendState: Equatable, Sendable {
    case notRegistered
    case requiresApproval
    case disconnected
    case connected
    case failed(String)
}

/// Failures reported by a privilege backend.
public enum PrivilegeBackendError: Error, Equatable, Sendable {
    case notRegistered
    case requiresApproval
    case notConnected
    case registrationFailed(String)
    case operationFailed(String)
    case invalidResponse
}

/// Operations a privilege backend exposes. Used by tests to inject failures per operation.
public enum PrivilegeOperation: Equatable, Hashable, Sendable {
    case registerHelper
    case unregisterHelper
    case setDisableSleep
    case setLowPowerMode
    case triggerSleepNow
    case sendHeartbeat
    case restoreDefaults
    case fetchStatus
}

/// Abstraction over the privileged helper so the session logic runs against a live XPC client or a test double.
///
/// The operations mirror `HelperXPCProtocol`.
public protocol PrivilegeBackend: AnyObject {
    /// Current registration and connection state.
    var state: PrivilegeBackendState { get }

    /// Whether the helper is reachable and accepts commands.
    var isConnected: Bool { get }

    /// Called whenever `state` changes. Invoked on an arbitrary queue.
    var onStateChange: ((PrivilegeBackendState) -> Void)? { get set }

    /// Synchronizes `state` with the registration status of the helper and connects when it is enabled.
    @discardableResult
    func refreshState() async -> PrivilegeBackendState

    /// Registers the helper daemon with the system and connects to it.
    func registerHelper() async throws

    /// Removes the helper daemon registration and drops the connection.
    func unregisterHelper() async throws

    /// Enables or disables closed-lid sleep prevention.
    func setDisableSleep(_ enabled: Bool) async throws

    /// Enables or disables Low Power Mode.
    func setLowPowerMode(_ enabled: Bool) async throws

    /// Puts the Mac to sleep immediately.
    func triggerSleepNow() async throws

    /// Tells the helper watchdog that the app is still alive.
    func sendHeartbeat() async throws

    /// Restores the sleep and Low Power Mode settings that existed before WideAwake changed them.
    func restoreDefaults() async throws

    /// Returns the current helper status.
    func fetchStatus() async throws -> HelperStatus
}

public extension PrivilegeBackend {
    /// Whether the helper is reachable and accepts commands.
    var isConnected: Bool {
        state == .connected
    }
}

/// In-memory `PrivilegeBackend` that simulates the helper for unit tests.
public final class MockPrivilegeBackend: PrivilegeBackend {
    /// A recorded call to the mock.
    public enum Call: Equatable, Sendable {
        case registerHelper
        case unregisterHelper
        case setDisableSleep(Bool)
        case setLowPowerMode(Bool)
        case triggerSleepNow
        case sendHeartbeat
        case restoreDefaults
        case fetchStatus

        /// Operation that produced this call.
        public var operation: PrivilegeOperation {
            switch self {
            case .registerHelper: return .registerHelper
            case .unregisterHelper: return .unregisterHelper
            case .setDisableSleep: return .setDisableSleep
            case .setLowPowerMode: return .setLowPowerMode
            case .triggerSleepNow: return .triggerSleepNow
            case .sendHeartbeat: return .sendHeartbeat
            case .restoreDefaults: return .restoreDefaults
            case .fetchStatus: return .fetchStatus
            }
        }
    }

    public var onStateChange: ((PrivilegeBackendState) -> Void)?

    /// State the mock enters after a successful `registerHelper()`.
    public var stateAfterRegistration: PrivilegeBackendState = .connected
    /// Errors thrown by the matching operations while set.
    public var failures: [PrivilegeOperation: PrivilegeBackendError] = [:]
    /// Calls received so far, in order.
    public private(set) var calls: [Call] = []
    /// Simulated helper flag for closed-lid sleep prevention.
    public private(set) var disableSleepActive = false
    /// Simulated helper flag for Low Power Mode.
    public private(set) var lowPowerModeEnabled = false
    /// Number of heartbeats received.
    public private(set) var heartbeatCount = 0

    public private(set) var state: PrivilegeBackendState

    /// Creates a mock in the given initial state.
    public init(state: PrivilegeBackendState = .notRegistered) {
        self.state = state
    }

    /// Changes the state as if the helper connection changed and notifies the observer.
    public func simulateState(_ newState: PrivilegeBackendState) {
        updateState(newState)
    }

    public func refreshState() async -> PrivilegeBackendState {
        state
    }

    public func registerHelper() async throws {
        calls.append(.registerHelper)
        try failIfConfigured(for: .registerHelper)
        updateState(stateAfterRegistration)
    }

    public func unregisterHelper() async throws {
        calls.append(.unregisterHelper)
        try failIfConfigured(for: .unregisterHelper)
        disableSleepActive = false
        lowPowerModeEnabled = false
        updateState(.notRegistered)
    }

    public func setDisableSleep(_ enabled: Bool) async throws {
        calls.append(.setDisableSleep(enabled))
        try failIfConfigured(for: .setDisableSleep)
        try requireConnection()
        disableSleepActive = enabled
    }

    public func setLowPowerMode(_ enabled: Bool) async throws {
        calls.append(.setLowPowerMode(enabled))
        try failIfConfigured(for: .setLowPowerMode)
        try requireConnection()
        lowPowerModeEnabled = enabled
    }

    public func triggerSleepNow() async throws {
        calls.append(.triggerSleepNow)
        try failIfConfigured(for: .triggerSleepNow)
        try requireConnection()
    }

    public func sendHeartbeat() async throws {
        calls.append(.sendHeartbeat)
        try failIfConfigured(for: .sendHeartbeat)
        try requireConnection()
        heartbeatCount += 1
    }

    public func restoreDefaults() async throws {
        calls.append(.restoreDefaults)
        try failIfConfigured(for: .restoreDefaults)
        try requireConnection()
        disableSleepActive = false
        lowPowerModeEnabled = false
    }

    public func fetchStatus() async throws -> HelperStatus {
        calls.append(.fetchStatus)
        try failIfConfigured(for: .fetchStatus)
        try requireConnection()
        return HelperStatus(
            disableSleepActive: disableSleepActive,
            lowPowerModeEnabledByHelper: lowPowerModeEnabled,
            secondsSinceLastHeartbeat: heartbeatCount > 0 ? 0 : nil
        )
    }

    private func failIfConfigured(for operation: PrivilegeOperation) throws {
        if let error = failures[operation] {
            throw error
        }
    }

    private func requireConnection() throws {
        switch state {
        case .connected:
            return
        case .notRegistered:
            throw PrivilegeBackendError.notRegistered
        case .requiresApproval:
            throw PrivilegeBackendError.requiresApproval
        case .disconnected, .failed:
            throw PrivilegeBackendError.notConnected
        }
    }

    private func updateState(_ newState: PrivilegeBackendState) {
        guard newState != state else { return }
        state = newState
        onStateChange?(newState)
    }
}
