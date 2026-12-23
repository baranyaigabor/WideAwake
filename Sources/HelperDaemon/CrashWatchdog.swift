import Foundation
import OSLog
import SharedKit

/// Safety net that restores default power settings when the main app stops sending heartbeats.
///
/// While closed-lid sleep prevention is active the app has to call `recordHeartbeat()` regularly. When the
/// silence exceeds the timeout, or the XPC connection is invalidated, the watchdog restores the defaults.
final class CrashWatchdog {
    private let target: WatchdogTarget
    private let timeout: TimeInterval
    private let checkInterval: TimeInterval
    private let clock: () -> Date
    private let queue: DispatchQueue
    private let logger: Logger
    private let stateLock = NSLock()
    private var lastHeartbeat: Date?
    private var timer: DispatchSourceTimer?

    /// Creates a watchdog.
    /// - Parameters:
    ///   - target: Power state to inspect and restore.
    ///   - timeout: Heartbeat silence tolerated while sleep prevention is active.
    ///   - checkInterval: Interval between checks.
    ///   - clock: Time source, injectable for tests.
    ///   - queue: Queue on which the periodic check runs.
    ///   - logger: Receives watchdog decisions.
    init(
        target: WatchdogTarget,
        timeout: TimeInterval = WideAwakeConstants.watchdogTimeout,
        checkInterval: TimeInterval = WideAwakeConstants.watchdogCheckInterval,
        clock: @escaping () -> Date = Date.init,
        queue: DispatchQueue = DispatchQueue(label: "\(WideAwakeConstants.helperBundleIdentifier).watchdog"),
        logger: Logger = Logger(subsystem: WideAwakeConstants.helperBundleIdentifier, category: "Watchdog")
    ) {
        self.target = target
        self.timeout = timeout
        self.checkInterval = checkInterval
        self.clock = clock
        self.queue = queue
        self.logger = logger
    }

    deinit {
        timer?.cancel()
    }

    /// Seconds since the last heartbeat, or `nil` when none was received yet.
    var secondsSinceLastHeartbeat: TimeInterval? {
        stateLock.lock()
        defer { stateLock.unlock() }
        return lastHeartbeat.map { clock().timeIntervalSince($0) }
    }

    /// Starts the periodic check. Calling it twice has no additional effect.
    func start() {
        guard timer == nil else { return }
        let source = DispatchSource.makeTimerSource(queue: queue)
        source.schedule(deadline: .now() + checkInterval, repeating: checkInterval)
        source.setEventHandler { [weak self] in
            self?.evaluate()
        }
        source.resume()
        timer = source
    }

    /// Stops the periodic check.
    func stop() {
        timer?.cancel()
        timer = nil
    }

    /// Records that the main app is alive.
    func recordHeartbeat() {
        stateLock.lock()
        lastHeartbeat = clock()
        stateLock.unlock()
    }

    /// Restores defaults immediately because the connection to the main app is gone.
    func connectionInvalidated() {
        guard target.isDisableSleepActive else { return }
        logger.error("XPC connection invalidated while sleep prevention is active, restoring defaults")
        restore()
    }

    /// Checks the heartbeat age and restores defaults when it exceeds the timeout.
    func evaluate() {
        guard target.isDisableSleepActive else { return }
        guard let silence = secondsSinceLastHeartbeat else {
            logger.error("Sleep prevention is active without a heartbeat, restoring defaults")
            restore()
            return
        }
        guard silence > timeout else { return }
        logger.error("No heartbeat for \(silence, privacy: .public) seconds, restoring defaults")
        restore()
    }

    private func restore() {
        do {
            try target.restoreDefaults()
        } catch {
            logger.error("Watchdog restore failed: \(error.localizedDescription, privacy: .public)")
        }
    }
}
