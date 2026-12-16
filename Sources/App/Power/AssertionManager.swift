import Foundation
import IOKit.pwr_mgt
import OSLog
import SharedKit

/// Failures reported while creating or releasing power assertions.
public enum AssertionError: Error, Equatable {
    case creationFailed(code: Int32)
}

/// Holds the power assertions that implement the standard keep-awake mode.
public protocol AssertionManaging: AnyObject {
    /// Whether the assertions are currently held.
    var isHolding: Bool { get }

    /// Starts holding the assertions. Calling it while already holding is a no-op.
    /// - Parameters:
    ///   - reason: Human readable reason shown by `pmset -g assertions`.
    ///   - keepDisplayAwake: Also prevents the display from sleeping when `true`.
    /// - Throws: `AssertionError` when the system refuses the assertion.
    func start(reason: String, keepDisplayAwake: Bool) throws

    /// Releases all held assertions. Calling it while not holding is a no-op.
    func stop()
}

/// IOKit backed implementation of `AssertionManaging`.
///
/// Creates `PreventUserIdleSystemSleep` and, optionally, `PreventUserIdleDisplaySleep` assertions
/// and releases them in `stop()` and on deallocation.
public final class AssertionManager: AssertionManaging {
    private let logger: Logger
    private let lock = NSLock()
    private var assertionIDs: [IOPMAssertionID] = []

    /// Creates a manager that holds no assertion yet.
    public init(
        logger: Logger = Logger(subsystem: WideAwakeConstants.appBundleIdentifier, category: "AssertionManager")
    ) {
        self.logger = logger
    }

    deinit {
        releaseAll()
    }

    public var isHolding: Bool {
        lock.lock()
        defer { lock.unlock() }
        return !assertionIDs.isEmpty
    }

    public func start(reason: String, keepDisplayAwake: Bool) throws {
        lock.lock()
        defer { lock.unlock() }
        guard assertionIDs.isEmpty else { return }

        var types = [kIOPMAssertionTypePreventUserIdleSystemSleep as String]
        if keepDisplayAwake {
            types.append(kIOPMAssertionTypePreventUserIdleDisplaySleep as String)
        }
        for type in types {
            do {
                assertionIDs.append(try createAssertion(type: type, reason: reason))
            } catch {
                releaseHeldAssertions()
                throw error
            }
        }
    }

    public func stop() {
        releaseAll()
    }

    private func createAssertion(type: String, reason: String) throws -> IOPMAssertionID {
        var identifier = IOPMAssertionID(0)
        let result = IOPMAssertionCreateWithName(
            type as CFString,
            IOPMAssertionLevel(kIOPMAssertionLevelOn),
            reason as CFString,
            &identifier
        )
        guard result == kIOReturnSuccess else {
            logger.error("IOPMAssertionCreateWithName failed with code \(result, privacy: .public)")
            throw AssertionError.creationFailed(code: result)
        }
        return identifier
    }

    private func releaseAll() {
        lock.lock()
        defer { lock.unlock() }
        releaseHeldAssertions()
    }

    private func releaseHeldAssertions() {
        for identifier in assertionIDs {
            let result = IOPMAssertionRelease(identifier)
            if result != kIOReturnSuccess {
                logger.error("IOPMAssertionRelease failed with code \(result, privacy: .public)")
            }
        }
        assertionIDs.removeAll()
    }
}

/// Test double that records assertion requests without touching IOKit.
public final class MockAssertionManager: AssertionManaging {
    /// A recorded call to the mock.
    public enum Call: Equatable {
        case start(reason: String, keepDisplayAwake: Bool)
        case stop
    }

    /// Error thrown by the next `start` calls while set.
    public var startError: AssertionError?
    /// Calls received so far, in order.
    public private(set) var calls: [Call] = []
    public private(set) var isHolding = false

    public init() {}

    public func start(reason: String, keepDisplayAwake: Bool) throws {
        calls.append(.start(reason: reason, keepDisplayAwake: keepDisplayAwake))
        if let startError {
            throw startError
        }
        isHolding = true
    }

    public func stop() {
        calls.append(.stop)
        isHolding = false
    }
}
