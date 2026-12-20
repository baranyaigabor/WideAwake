import Foundation
import ServiceManagement

/// Abstraction over the "launch at login" registration so it can be replaced in tests.
protocol LaunchAtLoginControlling: AnyObject {
    /// Current registration status of the main app.
    var status: SMAppService.Status { get }

    /// Registers or unregisters the main app as a login item.
    /// - Throws: The `SMAppService` error when the system rejects the change.
    func setEnabled(_ enabled: Bool) throws
}

extension LaunchAtLoginControlling {
    /// Whether the app launches at login.
    var isEnabled: Bool {
        status == .enabled
    }

    /// Whether the user still has to approve the login item in System Settings.
    var requiresApproval: Bool {
        status == .requiresApproval
    }
}

/// `LaunchAtLoginControlling` backed by `SMAppService.mainApp`.
final class LaunchAtLoginManager: LaunchAtLoginControlling {
    private let service: SMAppService

    /// Creates a manager for the main application.
    init(service: SMAppService = .mainApp) {
        self.service = service
    }

    var status: SMAppService.Status {
        service.status
    }

    func setEnabled(_ enabled: Bool) throws {
        let current = service.status
        if enabled {
            guard current != .enabled else { return }
            try service.register()
        } else {
            guard current == .enabled || current == .requiresApproval else { return }
            try service.unregister()
        }
    }
}
