import AppKit
import SharedKit
import SwiftUI

/// Renders the eye icon shown in the menu bar: open while a session runs, closed otherwise.
enum StatusIconRenderer {
    private static let iconSize = NSSize(width: 26, height: 15)
    private static let fallbackPointSize: CGFloat = 15

    /// Returns the ON or OFF menu bar icon from the asset catalog as a template image.
    static func image(isActive: Bool, status: StatusColor) -> NSImage {
        let assetName = isActive ? "MenuBarIconOn" : "MenuBarIconOff"
        if let asset = NSImage(named: assetName) {
            asset.size = iconSize
            asset.isTemplate = true
            asset.accessibilityDescription = isActive ? "WideAwake active" : "WideAwake inactive"
            return asset
        }

        let symbolName = isActive ? "eye.fill" : "eye.slash"
        let color = NSColor(Theme.color(for: status))
        let configuration = NSImage.SymbolConfiguration(pointSize: fallbackPointSize, weight: .semibold)
            .applying(NSImage.SymbolConfiguration(paletteColors: [color]))
        let symbol = NSImage(systemSymbolName: symbolName, accessibilityDescription: "WideAwake status")
        let image = symbol?.withSymbolConfiguration(configuration) ?? NSImage()
        image.isTemplate = false
        return image
    }
}

/// Menu bar label: a status colored glyph and, optionally, the remaining time.
struct MenuBarIconView: View {
    @ObservedObject var coordinator: SessionCoordinator

    var body: some View {
        HStack(spacing: Theme.Spacing.small) {
            Image(nsImage: StatusIconRenderer.image(isActive: coordinator.sessionState.isActive, status: coordinator.statusColor))
            if let countdown {
                Text("  \(countdown)")
                    .font(Theme.Fonts.countdown)
            }
        }
    }

    private var countdown: String? {
        guard coordinator.config.showCountdownInMenuBar, let remaining = coordinator.remainingSeconds else {
            return nil
        }
        return CountdownFormatter.string(from: remaining)
    }
}

/// Turns right clicks and Option+clicks on the menu bar icon into an instant toggle.
///
/// The monitor swallows those clicks so the popover only opens for a plain left click.
@MainActor
final class StatusItemClickMonitor {
    private var monitor: Any?
    private let onToggle: () -> Void

    /// Creates a monitor.
    /// - Parameter onToggle: Called for every right click or Option+click on the status item.
    init(onToggle: @escaping () -> Void) {
        self.onToggle = onToggle
    }

    deinit {
        if let monitor {
            NSEvent.removeMonitor(monitor)
        }
    }

    /// Starts observing mouse events. Calling it twice has no additional effect.
    func start() {
        guard monitor == nil else { return }
        let mask: NSEvent.EventTypeMask = [.rightMouseDown, .leftMouseDown]
        monitor = NSEvent.addLocalMonitorForEvents(matching: mask) { [weak self] event in
            guard Self.isToggleGesture(event) else { return event }
            Task { @MainActor in
                self?.onToggle()
            }
            return nil
        }
    }

    /// Stops observing mouse events.
    func stop() {
        guard let monitor else { return }
        NSEvent.removeMonitor(monitor)
        self.monitor = nil
    }

    private static func isToggleGesture(_ event: NSEvent) -> Bool {
        guard let window = event.window, isStatusBarWindow(window) else { return false }
        switch event.type {
        case .rightMouseDown:
            return true
        case .leftMouseDown:
            return event.modifierFlags.contains(.option)
        default:
            return false
        }
    }

    private static func isStatusBarWindow(_ window: NSWindow) -> Bool {
        String(describing: type(of: window)).contains("StatusBar")
    }
}
