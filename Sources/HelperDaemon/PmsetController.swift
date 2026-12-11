import Foundation
import OSLog
import SharedKit

/// Every `pmset` invocation the helper is allowed to perform.
///
/// Argument arrays are generated exclusively from this enum so no caller-provided string ever reaches the process.
enum PmsetCommand: Equatable {
    case disableSleep(Bool)
    case lowPowerMode(Bool)
    case sleepNow
    case queryCurrentSettings

    /// Exact argument vector passed to `/usr/bin/pmset`.
    var arguments: [String] {
        switch self {
        case .disableSleep(let enabled):
            return ["-a", "disablesleep", enabled ? "1" : "0"]
        case .lowPowerMode(let enabled):
            return ["-a", "lowpowermode", enabled ? "1" : "0"]
        case .sleepNow:
            return ["sleepnow"]
        case .queryCurrentSettings:
            return ["-g"]
        }
    }
}

/// Failures raised while talking to `pmset`.
enum PmsetError: Error, Equatable, LocalizedError {
    case launchFailed(String)
    case nonZeroExit(status: Int32, output: String)
    case unreadableLowPowerMode

    var errorDescription: String? {
        switch self {
        case .launchFailed(let reason):
            return "Could not launch pmset: \(reason)"
        case .nonZeroExit(let status, let output):
            return "pmset exited with status \(status): \(output)"
        case .unreadableLowPowerMode:
            return "Could not read the current Low Power Mode state from pmset."
        }
    }
}

/// Executes a `PmsetCommand` and returns its standard output.
protocol PmsetExecuting {
    func run(_ command: PmsetCommand) throws -> String
}

/// Runs `/usr/bin/pmset` directly through `Foundation.Process` without involving a shell.
struct ProcessPmsetExecutor: PmsetExecuting {
    private static let executablePath = "/usr/bin/pmset"

    func run(_ command: PmsetCommand) throws -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: Self.executablePath)
        process.arguments = command.arguments

        let outputPipe = Pipe()
        let errorPipe = Pipe()
        process.standardOutput = outputPipe
        process.standardError = errorPipe

        do {
            try process.run()
        } catch {
            throw PmsetError.launchFailed(error.localizedDescription)
        }

        let output = outputPipe.fileHandleForReading.readDataToEndOfFile()
        let errorOutput = errorPipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()

        let standardOutput = String(decoding: output, as: UTF8.self)
        guard process.terminationStatus == 0 else {
            let message = String(decoding: errorOutput, as: UTF8.self)
            throw PmsetError.nonZeroExit(status: process.terminationStatus, output: message)
        }
        return standardOutput
    }
}

/// Power state the crash watchdog can inspect and reset.
protocol WatchdogTarget: AnyObject {
    /// Whether WideAwake currently keeps closed-lid sleep disabled.
    var isDisableSleepActive: Bool { get }

    /// Restores `disablesleep 0` and the Low Power Mode state that existed before WideAwake changed it.
    func restoreDefaults() throws
}

/// Applies power settings through `pmset` and remembers which ones WideAwake changed.
///
/// Low Power Mode is only switched back off when WideAwake was the one that switched it on.
final class PmsetController: WatchdogTarget {
    private let executor: PmsetExecuting
    private let logger: Logger
    private let lock = NSLock()
    private var disableSleepActive = false
    private var lowPowerEnabledByHelper = false

    /// Creates a controller.
    /// - Parameters:
    ///   - executor: Runs the generated `pmset` commands.
    ///   - logger: Receives failures and state changes.
    init(
        executor: PmsetExecuting = ProcessPmsetExecutor(),
        logger: Logger = Logger(subsystem: WideAwakeConstants.helperBundleIdentifier, category: "Pmset")
    ) {
        self.executor = executor
        self.logger = logger
    }

    var isDisableSleepActive: Bool {
        lock.lock()
        defer { lock.unlock() }
        return disableSleepActive
    }

    /// Whether the helper turned Low Power Mode on and therefore has to turn it off again.
    var isLowPowerEnabledByHelper: Bool {
        lock.lock()
        defer { lock.unlock() }
        return lowPowerEnabledByHelper
    }

    /// Runs `pmset -a disablesleep 0` without consulting any remembered state. Used at helper startup.
    func resetDisableSleep() throws {
        lock.lock()
        defer { lock.unlock() }
        try applyDisableSleep(false)
    }

    /// Enables or disables closed-lid sleep prevention.
    func setDisableSleep(_ enabled: Bool) throws {
        lock.lock()
        defer { lock.unlock() }
        try applyDisableSleep(enabled)
    }

    /// Enables or disables Low Power Mode.
    ///
    /// Enabling reads the current state first. When Low Power Mode is already on, nothing is changed and the
    /// helper does not take ownership, so a later disable request leaves the user's setting untouched.
    func setLowPowerMode(_ enabled: Bool) throws {
        lock.lock()
        defer { lock.unlock() }
        try applyLowPowerMode(enabled)
    }

    /// Puts the Mac to sleep immediately.
    func triggerSleepNow() throws {
        lock.lock()
        defer { lock.unlock() }
        _ = try executor.run(.sleepNow)
    }

    /// Restores `disablesleep 0` and, when WideAwake enabled it, `lowpowermode 0`.
    ///
    /// Both steps are always attempted. The first error is rethrown after the second step ran.
    func restoreDefaults() throws {
        lock.lock()
        defer { lock.unlock() }

        var firstError: Error?
        do {
            try applyDisableSleep(false)
        } catch {
            firstError = error
        }
        do {
            try applyLowPowerMode(false)
        } catch {
            firstError = firstError ?? error
        }
        if let firstError {
            throw firstError
        }
    }

    private func applyDisableSleep(_ enabled: Bool) throws {
        do {
            _ = try executor.run(.disableSleep(enabled))
        } catch {
            logger.error("pmset disablesleep \(enabled ? 1 : 0, privacy: .public) failed: \(error.localizedDescription, privacy: .public)")
            throw error
        }
        disableSleepActive = enabled
    }

    private func applyLowPowerMode(_ enabled: Bool) throws {
        if enabled {
            try enableLowPowerModeIfNeeded()
        } else if lowPowerEnabledByHelper {
            try disableLowPowerModeEnabledByHelper()
        }
    }

    private func enableLowPowerModeIfNeeded() throws {
        guard !lowPowerEnabledByHelper else { return }
        let output = try executor.run(.queryCurrentSettings)
        guard let currentlyEnabled = Self.parseLowPowerMode(from: output) else {
            logger.error("Could not parse lowpowermode from pmset -g output")
            throw PmsetError.unreadableLowPowerMode
        }
        guard !currentlyEnabled else { return }
        do {
            _ = try executor.run(.lowPowerMode(true))
        } catch {
            logger.error("pmset lowpowermode 1 failed: \(error.localizedDescription, privacy: .public)")
            throw error
        }
        lowPowerEnabledByHelper = true
    }

    private func disableLowPowerModeEnabledByHelper() throws {
        do {
            _ = try executor.run(.lowPowerMode(false))
        } catch {
            logger.error("pmset lowpowermode 0 failed: \(error.localizedDescription, privacy: .public)")
            throw error
        }
        lowPowerEnabledByHelper = false
    }

    /// Extracts the `lowpowermode` value from `pmset -g` output.
    /// - Returns: `true` or `false` when the line exists, `nil` when it cannot be found or parsed.
    static func parseLowPowerMode(from output: String) -> Bool? {
        for line in output.split(whereSeparator: \.isNewline) {
            let fields = line.split(whereSeparator: { $0 == " " || $0 == "\t" })
            guard fields.count >= 2, fields[0] == "lowpowermode" else { continue }
            switch fields[1] {
            case "1": return true
            case "0": return false
            default: return nil
            }
        }
        return nil
    }
}
