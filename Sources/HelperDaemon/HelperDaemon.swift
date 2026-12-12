import Darwin
import Foundation
import OSLog
import SharedKit

/// XPC service of the privileged helper.
///
/// Accepts connections only from the genuine WideAwake app, applies power commands through `PmsetController`
/// and feeds the `CrashWatchdog`.
final class HelperDaemon: NSObject, NSXPCListenerDelegate, HelperXPCProtocol {
    private let controller: PmsetController
    private let watchdog: CrashWatchdog
    private let validator: ClientValidator
    private let logger: Logger
    private let listener: NSXPCListener

    /// Creates the daemon.
    /// - Parameters:
    ///   - controller: Applies `pmset` changes.
    ///   - watchdog: Restores defaults when the app disappears.
    ///   - validator: Authorizes connecting clients.
    ///   - listener: Mach service listener, injectable for tests.
    ///   - logger: Receives connection and command events.
    init(
        controller: PmsetController,
        watchdog: CrashWatchdog,
        validator: ClientValidator = ClientValidator(),
        listener: NSXPCListener = NSXPCListener(machServiceName: WideAwakeConstants.machServiceName),
        logger: Logger = Logger(subsystem: WideAwakeConstants.helperBundleIdentifier, category: "Daemon")
    ) {
        self.controller = controller
        self.watchdog = watchdog
        self.validator = validator
        self.listener = listener
        self.logger = logger
        super.init()
        self.listener.delegate = self
    }

    /// Starts the watchdog and begins accepting XPC connections.
    func start() {
        watchdog.start()
        listener.resume()
        logger.info("Helper listening on \(WideAwakeConstants.machServiceName, privacy: .public)")
    }

    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection newConnection: NSXPCConnection) -> Bool {
        guard let auditToken = newConnection.auditTokenData, validator.isValid(auditToken: auditToken) else {
            logger.error("Rejected XPC connection from pid \(newConnection.processIdentifier, privacy: .public)")
            return false
        }
        newConnection.setCodeSigningRequirement(validator.requirementString)
        newConnection.exportedInterface = HelperXPCInterface.make()
        newConnection.exportedObject = self
        newConnection.invalidationHandler = { [weak self] in
            self?.watchdog.connectionInvalidated()
        }
        newConnection.resume()
        return true
    }

    func setDisableSleep(_ enabled: Bool, withReply reply: @escaping (Bool, String?) -> Void) {
        perform(reply) {
            try controller.setDisableSleep(enabled)
            if enabled {
                watchdog.recordHeartbeat()
            }
        }
    }

    func setLowPowerMode(_ enabled: Bool, withReply reply: @escaping (Bool, String?) -> Void) {
        perform(reply) {
            try controller.setLowPowerMode(enabled)
        }
    }

    func triggerSleepNow(withReply reply: @escaping (Bool, String?) -> Void) {
        perform(reply) {
            try controller.triggerSleepNow()
        }
    }

    func heartbeat(withReply reply: @escaping (Bool) -> Void) {
        watchdog.recordHeartbeat()
        reply(true)
    }

    func getStatus(withReply reply: @escaping (Data?) -> Void) {
        let status = HelperStatus(
            disableSleepActive: controller.isDisableSleepActive,
            lowPowerModeEnabledByHelper: controller.isLowPowerEnabledByHelper,
            secondsSinceLastHeartbeat: watchdog.secondsSinceLastHeartbeat
        )
        reply(HelperXPCInterface.encodeStatus(status))
    }

    func restoreDefaults(withReply reply: @escaping (Bool, String?) -> Void) {
        perform(reply) {
            try controller.restoreDefaults()
        }
    }

    private func perform(_ reply: (Bool, String?) -> Void, _ operation: () throws -> Void) {
        do {
            try operation()
            reply(true, nil)
        } catch {
            logger.error("Command failed: \(error.localizedDescription, privacy: .public)")
            reply(false, error.localizedDescription)
        }
    }
}

private extension NSXPCConnection {
    /// Raw `audit_token_t` bytes of the peer, read through the connection's `auditToken` property.
    var auditTokenData: Data? {
        guard let value = value(forKey: "auditToken") as? NSValue else { return nil }
        var valueSize = 0
        NSGetSizeAndAlignment(value.objCType, &valueSize, nil)
        guard valueSize == MemoryLayout<audit_token_t>.size else { return nil }
        var token = audit_token_t()
        value.getValue(&token, size: MemoryLayout<audit_token_t>.size)
        return withUnsafeBytes(of: &token) { Data($0) }
    }
}
