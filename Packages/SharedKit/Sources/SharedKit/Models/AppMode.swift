import Foundation

/// Operating mode of a keep-awake session.
public enum AppMode: String, Codable, CaseIterable, Equatable, Sendable {
    case closedLidOnline
    case offline
    case standard

    /// Human readable name shown in the UI and CLI output.
    public var displayName: String {
        switch self {
        case .closedLidOnline: return "Closed-Lid + Wi-Fi"
        case .offline: return "Offline"
        case .standard: return "Standard"
        }
    }

    /// Whether the mode switches the Wi-Fi interface off while active.
    public var disablesWiFi: Bool {
        self == .offline
    }

    /// Whether the mode keeps the Mac awake with the lid closed.
    /// - Parameter offlineKeepsAwakeOnLidClosed: The user choice that applies to offline mode only.
    public func keepsAwakeWithLidClosed(offlineKeepsAwakeOnLidClosed: Bool) -> Bool {
        switch self {
        case .closedLidOnline: return true
        case .offline: return offlineKeepsAwakeOnLidClosed
        case .standard: return false
        }
    }
}
