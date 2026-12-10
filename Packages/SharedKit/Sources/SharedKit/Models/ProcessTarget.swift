import Foundation

/// Kind of identifier used to match a monitored application or process.
public enum ProcessTargetKind: String, Codable, CaseIterable, Equatable, Sendable {
    case bundleIdentifier
    case name
    case pid
}

/// Application or process whose lifetime keeps the Mac awake.
public struct ProcessTarget: Codable, Hashable, Sendable {
    public var kind: ProcessTargetKind
    public var value: String

    public init(kind: ProcessTargetKind, value: String) {
        self.kind = kind
        self.value = value
    }

    /// Creates a target that matches an application by its bundle identifier.
    public static func bundleIdentifier(_ value: String) -> ProcessTarget {
        ProcessTarget(kind: .bundleIdentifier, value: value)
    }

    /// Creates a target that matches an application or process by its name.
    public static func name(_ value: String) -> ProcessTarget {
        ProcessTarget(kind: .name, value: value)
    }

    /// Creates a target that matches a process by its identifier.
    public static func pid(_ value: Int32) -> ProcessTarget {
        ProcessTarget(kind: .pid, value: String(value))
    }

    /// Stable textual identifier used in status output, for example `process:Docker Desktop`.
    public var triggerIdentifier: String {
        switch kind {
        case .bundleIdentifier: return "app:\(value)"
        case .name: return "process:\(value)"
        case .pid: return "pid:\(value)"
        }
    }
}
