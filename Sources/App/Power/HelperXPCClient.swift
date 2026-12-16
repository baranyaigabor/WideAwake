import Foundation
import ServiceManagement
import SharedKit

/// Registration surface of the helper daemon, abstracted so the client can be driven by a test double.
public protocol HelperDaemonService: AnyObject {
    /// Current registration status of the daemon.
    var status: SMAppService.Status { get }

    /// Registers the daemon with the system.
    func register() throws

    /// Removes the daemon registration.
    func unregister() async throws
}

/// `HelperDaemonService` backed by `SMAppService.daemon(plistName:)`.
public final class SystemHelperDaemonService: HelperDaemonService {
    private let service: SMAppService

    /// Creates a service handle for the launch daemon plist embedded in the app bundle.
    public init(plistName: String = WideAwakeConstants.launchDaemonPlistName) {
        service = SMAppService.daemon(plistName: plistName)
    }

    public var status: SMAppService.Status {
        service.status
    }

    public func register() throws {
        try service.register()
    }

    public func unregister() async throws {
        try await service.unregister()
    }
}

/// `PrivilegeBackend` that talks to the privileged helper daemon over a privileged Mach XPC connection.
///
/// The client registers the daemon through `SMAppService`, reconnects automatically after an interruption
/// or invalidation and sends a heartbeat every `WideAwakeConstants.heartbeatInterval` seconds while
/// closed-lid sleep prevention is active, so the helper's crash watchdog stays satisfied.
public final class HelperXPCClient: PrivilegeBackend {
    /// Initial delay before a reconnect attempt in seconds.
    static let initialReconnectDelay: TimeInterval = 1
    /// Upper bound for the reconnect delay in seconds.
    static let maximumReconnectDelay: TimeInterval = 10

    public var onStateChange: ((PrivilegeBackendState) -> Void)? {
        get { lock.withLock { stateObserver } }
        set { lock.withLock { stateObserver = newValue } }
    }

    private let service: HelperDaemonService
    private let machServiceName: String
    private let queue = DispatchQueue(label: "com.local.wideawake.helper-client", qos: .userInitiated)
    private let lock = NSLock()

    private var stateObserver: ((PrivilegeBackendState) -> Void)?
    private var currentState: PrivilegeBackendState = .notRegistered
    private var connection: NSXPCConnection?
    private var shouldReconnect = false
    private var reconnectDelay = HelperXPCClient.initialReconnectDelay
    private var pendingReconnect: DispatchWorkItem?
    private var heartbeatTimer: DispatchSourceTimer?

    /// Creates a client for the given daemon service and Mach service name.
    public init(
        service: HelperDaemonService = SystemHelperDaemonService(),
        machServiceName: String = WideAwakeConstants.machServiceName
    ) {
        self.service = service
        self.machServiceName = machServiceName
    }

    deinit {
        heartbeatTimer?.cancel()
        pendingReconnect?.cancel()
        connection?.invalidate()
    }

    public var state: PrivilegeBackendState {
        lock.withLock { currentState }
    }

    /// Whether the periodic heartbeat is currently running.
    public var isHeartbeatActive: Bool {
        lock.withLock { heartbeatTimer != nil }
    }


    public func registerHelper() async throws {
        if state == .connected { return }
        if service.status != .enabled {
            do {
                try service.register()
            } catch {
                try handleRegistrationFailure(error)
            }
        }
        try await connectIfEnabled()
    }

    public func unregisterHelper() async throws {
        if isConnected {
            try? await restoreDefaults()
        }
        stopHeartbeat()
        lock.withLock { shouldReconnect = false }
        cancelPendingReconnect()
        dropConnection()
        do {
            try await service.unregister()
        } catch {
            update(.failed(error.localizedDescription))
            throw PrivilegeBackendError.registrationFailed(error.localizedDescription)
        }
        update(.notRegistered)
    }

    /// Synchronizes the state with the registration status of the daemon and connects when it is enabled.
    ///
    /// Call this on launch and after the user approved the helper in System Settings.
    @discardableResult
    public func refreshState() async -> PrivilegeBackendState {
        if service.status == .enabled {
            try? await connectIfEnabled()
        } else {
            lock.withLock { shouldReconnect = false }
            dropConnection()
            update(Self.state(for: service.status))
        }
        return state
    }

    /// Maps the `SMAppService` status to the backend state used before a connection exists.
    static func state(for status: SMAppService.Status) -> PrivilegeBackendState {
        switch status {
        case .notRegistered: return .notRegistered
        case .requiresApproval: return .requiresApproval
        case .enabled: return .disconnected
        case .notFound: return .failed("The helper daemon plist is missing from the app bundle.")
        @unknown default: return .failed("The helper daemon reported an unknown status.")
        }
    }


    public func setDisableSleep(_ enabled: Bool) async throws {
        try requireConnected()
        try await perform { proxy, done in
            proxy.setDisableSleep(enabled) { done(Self.result(success: $0, message: $1)) }
        }
        if enabled {
            startHeartbeat()
        } else {
            stopHeartbeat()
        }
    }

    public func setLowPowerMode(_ enabled: Bool) async throws {
        try requireConnected()
        try await perform { proxy, done in
            proxy.setLowPowerMode(enabled) { done(Self.result(success: $0, message: $1)) }
        }
    }

    public func triggerSleepNow() async throws {
        try requireConnected()
        try await perform { proxy, done in
            proxy.triggerSleepNow { done(Self.result(success: $0, message: $1)) }
        }
    }

    public func sendHeartbeat() async throws {
        try requireConnected()
        try await sendHeartbeatOverConnection()
    }

    public func restoreDefaults() async throws {
        try requireConnected()
        try await perform { proxy, done in
            proxy.restoreDefaults { done(Self.result(success: $0, message: $1)) }
        }
        stopHeartbeat()
    }

    public func fetchStatus() async throws -> HelperStatus {
        try requireConnected()
        return try await perform { proxy, done in
            proxy.getStatus { data in
                if let status = HelperXPCInterface.decodeStatus(data) {
                    done(.success(status))
                } else {
                    done(.failure(.invalidResponse))
                }
            }
        }
    }


    /// Starts sending heartbeats. Calling it while the heartbeat runs has no effect.
    public func startHeartbeat() {
        lock.withLock {
            guard heartbeatTimer == nil else { return }
            let timer = DispatchSource.makeTimerSource(queue: queue)
            timer.schedule(
                deadline: .now() + WideAwakeConstants.heartbeatInterval,
                repeating: WideAwakeConstants.heartbeatInterval,
                leeway: .milliseconds(200)
            )
            timer.setEventHandler { [weak self] in
                Task { try? await self?.sendHeartbeat() }
            }
            heartbeatTimer = timer
            timer.resume()
        }
    }

    /// Stops sending heartbeats.
    public func stopHeartbeat() {
        lock.withLock {
            heartbeatTimer?.cancel()
            heartbeatTimer = nil
        }
    }


    private func handleRegistrationFailure(_ error: Error) throws {
        let status = service.status
        if status == .enabled { return }
        if status == .requiresApproval {
            update(.requiresApproval)
            throw PrivilegeBackendError.requiresApproval
        }
        update(.failed(error.localizedDescription))
        throw PrivilegeBackendError.registrationFailed(error.localizedDescription)
    }

    private func connectIfEnabled() async throws {
        switch service.status {
        case .enabled:
            lock.withLock { shouldReconnect = true }
            try await connect()
        case .requiresApproval:
            update(.requiresApproval)
            throw PrivilegeBackendError.requiresApproval
        case .notRegistered:
            update(.notRegistered)
            throw PrivilegeBackendError.notRegistered
        case .notFound:
            let message = "The helper daemon plist is missing from the app bundle."
            update(.failed(message))
            throw PrivilegeBackendError.registrationFailed(message)
        @unknown default:
            update(.failed("The helper daemon reported an unknown status."))
            throw PrivilegeBackendError.notRegistered
        }
    }

    private func connect() async throws {
        dropConnection()
        let newConnection = makeConnection()
        lock.withLock { connection = newConnection }
        newConnection.resume()
        do {
            try await sendHeartbeatOverConnection()
        } catch {
            dropConnection()
            update(.disconnected)
            scheduleReconnect()
            throw PrivilegeBackendError.notConnected
        }
        lock.withLock { reconnectDelay = Self.initialReconnectDelay }
        update(.connected)
    }

    private func makeConnection() -> NSXPCConnection {
        let newConnection = NSXPCConnection(machServiceName: machServiceName, options: .privileged)
        newConnection.remoteObjectInterface = HelperXPCInterface.make()
        newConnection.interruptionHandler = { [weak self, weak newConnection] in
            guard let newConnection else { return }
            self?.handleConnectionLoss(newConnection)
        }
        newConnection.invalidationHandler = { [weak self, weak newConnection] in
            guard let newConnection else { return }
            self?.handleConnectionLoss(newConnection)
        }
        return newConnection
    }

    private func handleConnectionLoss(_ lost: NSXPCConnection) {
        let isCurrent = lock.withLock { () -> Bool in
            guard connection === lost else { return false }
            connection = nil
            return true
        }
        guard isCurrent else { return }
        lost.invalidate()
        update(.disconnected)
        scheduleReconnect()
    }

    private func dropConnection() {
        let dropped = lock.withLock { () -> NSXPCConnection? in
            defer { connection = nil }
            return connection
        }
        dropped?.interruptionHandler = nil
        dropped?.invalidationHandler = nil
        dropped?.invalidate()
    }

    private func scheduleReconnect() {
        lock.withLock {
            guard shouldReconnect, pendingReconnect == nil else { return }
            let work = DispatchWorkItem { [weak self] in
                self?.runScheduledReconnect()
            }
            pendingReconnect = work
            queue.asyncAfter(deadline: .now() + reconnectDelay, execute: work)
            reconnectDelay = min(reconnectDelay * 2, Self.maximumReconnectDelay)
        }
    }

    private func runScheduledReconnect() {
        lock.withLock { pendingReconnect = nil }
        Task { [weak self] in
            guard let self, self.lock.withLock({ self.shouldReconnect }) else { return }
            if self.service.status == .enabled {
                try? await self.connect()
            } else {
                self.lock.withLock { self.shouldReconnect = false }
                self.update(Self.state(for: self.service.status))
            }
        }
    }

    private func cancelPendingReconnect() {
        lock.withLock {
            pendingReconnect?.cancel()
            pendingReconnect = nil
            reconnectDelay = Self.initialReconnectDelay
        }
    }


    private func requireConnected() throws {
        switch state {
        case .connected: return
        case .notRegistered: throw PrivilegeBackendError.notRegistered
        case .requiresApproval: throw PrivilegeBackendError.requiresApproval
        case .disconnected, .failed: throw PrivilegeBackendError.notConnected
        }
    }

    private func sendHeartbeatOverConnection() async throws {
        let acknowledged: Bool = try await perform { proxy, done in
            proxy.heartbeat { done(.success($0)) }
        }
        guard acknowledged else {
            throw PrivilegeBackendError.operationFailed("The helper rejected the heartbeat.")
        }
    }

    private func perform<Value>(
        _ call: @escaping (HelperXPCProtocol, @escaping (Result<Value, PrivilegeBackendError>) -> Void) -> Void
    ) async throws -> Value {
        guard let activeConnection = lock.withLock({ connection }) else {
            throw PrivilegeBackendError.notConnected
        }
        return try await withCheckedThrowingContinuation { continuation in
            let gate = SingleReply(continuation)
            let object = activeConnection.remoteObjectProxyWithErrorHandler { error in
                gate.deliver(.failure(.operationFailed(error.localizedDescription)))
            }
            guard let proxy = object as? HelperXPCProtocol else {
                gate.deliver(.failure(.invalidResponse))
                return
            }
            call(proxy) { gate.deliver($0) }
        }
    }

    private static func result(success: Bool, message: String?) -> Result<Void, PrivilegeBackendError> {
        success ? .success(()) : .failure(.operationFailed(message ?? "The helper reported a failure."))
    }

    private func update(_ newState: PrivilegeBackendState) {
        let change = lock.withLock { () -> ((PrivilegeBackendState) -> Void)? in
            guard newState != currentState else { return nil }
            currentState = newState
            return stateObserver
        }
        change?(newState)
    }
}

/// Resumes a continuation exactly once even when both the reply and the XPC error handler fire.
private final class SingleReply<Value> {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Value, Error>?

    init(_ continuation: CheckedContinuation<Value, Error>) {
        self.continuation = continuation
    }

    func deliver(_ result: Result<Value, PrivilegeBackendError>) {
        let pending = lock.withLock { () -> CheckedContinuation<Value, Error>? in
            defer { continuation = nil }
            return continuation
        }
        pending?.resume(with: result.mapError { $0 as Error })
    }
}
