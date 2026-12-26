import AppKit
import SwiftUI

/// Shows the menu bar popover in a window of its own when Control Center asks for it.
///
/// `MenuBarExtra` has no way to open its window from code, and its icon may be hidden behind the notch.
@available(macOS 26, *)
@MainActor
final class MenuPanelController {
    private let coordinator: SessionCoordinator
    private var panel: MenuPanel?
    private var clickMonitor: Any?
    /// The app whose menus are in the menu bar. WideAwake has none of its own, so this is the app under the menu.
    private var menuBarOwner: NSRunningApplication?
    private var observers: [(center: NotificationCenter, token: any NSObjectProtocol)] = []

    init(coordinator: SessionCoordinator) {
        self.coordinator = coordinator
    }

    /// Opens the menu near where Control Center was: at the top right of the screen with the pointer.
    /// If the menu is already open, only activates the app and brings the panel to the front. One
    /// Control Center press can send both the reopen event and the URL, and recreating the panel
    /// would make the menu flicker.
    func show() {
        if let panel {
            NSApp.activate(ignoringOtherApps: true)
            panel.makeKeyAndOrderFront(nil)
            return
        }
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) }) ?? .main else { return }

        menuBarOwner = NSWorkspace.shared.menuBarOwningApplication
        let panel = MenuPanel(coordinator: coordinator, screen: screen) { [weak self] in self?.close() }
        self.panel = panel
        // Without this the panel has no keyboard when WideAwake was in the background. The plain
        // activate() is refused then.
        NSApp.activate(ignoringOtherApps: true)
        panel.fadeIn()
        closeWhenLeaving(panel)
    }

    func close() {
        guard let panel else { return }
        self.panel = nil
        clickMonitor.map(NSEvent.removeMonitor)
        clickMonitor = nil
        observers.forEach { $0.center.removeObserver($0.token) }
        observers = []
        panel.fadeOut()
    }

    /// Closes like a menu: on a click in another app, when a different app comes forward,
    /// and when another WideAwake window, such as Settings, takes over.
    private func closeWhenLeaving(_ panel: MenuPanel) {
        clickMonitor = NSEvent.addGlobalMonitorForEvents(
            matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.close() }
        }
        observe(NSWorkspace.didActivateApplicationNotification, in: NSWorkspace.shared.notificationCenter) { [weak self] in
            self?.otherAppCameForward()
        }
        observe(NSWindow.didBecomeKeyNotification, in: .default) { [weak self] in
            guard let self, let key = NSApp.keyWindow, !key.isInside(self.panel) else { return }
            self.close()
        }
    }

    private func observe(_ name: Notification.Name, in center: NotificationCenter, _ action: @escaping @MainActor () -> Void) {
        let token = center.addObserver(forName: name, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { action() }
        }
        observers.append((center, token))
    }

    /// Over a full-screen app, the system brings that app forward without a click whenever its
    /// menu bar slides in or out. The menu has to survive that, so only a different app closes it.
    private func otherAppCameForward() {
        let app = NSWorkspace.shared.frontmostApplication
        guard let panel, app != .current else { return }
        if let app, app == menuBarOwner {
            // Keeps the Escape key working.
            panel.makeKey()
        } else {
            close()
        }
    }
}

/// Looks like the window of `MenuBarExtra`: no title bar, above other windows, with the popover content on top.
@available(macOS 26, *)
private final class MenuPanel: NSPanel {
    private static let cornerRadius: CGFloat = 16
    /// The distance from the menu bar and from the right edge of the screen.
    private static let inset = NSSize(width: 24, height: 20)
    /// Used where the screen does not tell, as over a full-screen app, where the menu bar is hidden.
    private static let minimumMenuBarHeight: CGFloat = 32

    private static let fadeInDuration: TimeInterval = 0.12
    private static let fadeOutDuration: TimeInterval = 0.1

    private let onClose: () -> Void
    private let topRight: NSPoint
    private var contentSize = CGSize.zero

    init(coordinator: SessionCoordinator, screen: NSScreen, onClose: @escaping () -> Void) {
        self.onClose = onClose
        let area = screen.visibleFrame
        let menuBarHeight = max(screen.frame.maxY - area.maxY, screen.safeAreaInsets.top, Self.minimumMenuBarHeight)
        topRight = NSPoint(x: area.maxX - Self.inset.width, y: screen.frame.maxY - menuBarHeight - Self.inset.height)
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)

        title = "WideAwake"
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        level = .popUpMenu
        animationBehavior = .none
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        appearance = NSAppearance(named: .darkAqua)

        let content = PopoverView(coordinator: coordinator, onClose: onClose)
            .fixedSize()
            .onGeometryChange(for: CGSize.self, of: \.size) { [weak self] in self?.contentSizeChanged(to: $0) }
            // Until the window has caught up, the bottom is cut off and never the top.
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        let host = NSHostingView(rootView: content)
        contentSize = host.fittingSize
        fit()
        // From here on `fit` sets the size, which keeps the top edge in place when the content changes.
        host.sizingOptions = []
        // PopoverView draws its own opaque background, so the rounded corners are clipped here
        // rather than by a glass effect.
        let container = NSView(frame: NSRect(origin: .zero, size: contentSize))
        container.wantsLayer = true
        container.layer?.cornerRadius = Self.cornerRadius
        container.layer?.cornerCurve = .continuous
        container.layer?.masksToBounds = true
        host.frame = container.bounds
        host.autoresizingMask = [.width, .height]
        container.addSubview(host)
        contentView = container
    }

    /// Borderless windows refuse the keyboard by default, and the text fields and Escape need it.
    override var canBecomeKey: Bool { true }
    /// The Escape key.
    override func cancelOperation(_ sender: Any?) { onClose() }

    func fadeIn() {
        alphaValue = 0
        makeKeyAndOrderFront(nil)
        NSAnimationContext.runAnimationGroup { context in
            context.duration = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0 : Self.fadeInDuration
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            animator().alphaValue = 1
        }
    }

    /// Takes no more clicks while it disappears, then leaves the screen.
    func fadeOut() {
        ignoresMouseEvents = true
        NSAnimationContext.runAnimationGroup { context in
            context.duration = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0 : Self.fadeOutDuration
            context.timingFunction = CAMediaTimingFunction(name: .easeIn)
            animator().alphaValue = 0
        } completionHandler: {
            MainActor.assumeIsolated {
                self.orderOut(nil)
            }
        }
    }

    /// Resizes after the current layout pass. SwiftUI reports the size in the middle of it, and
    /// resizing the window right there makes it drop the pass and stop reporting sizes for good.
    private func contentSizeChanged(to size: CGSize) {
        guard size.width > 0, size.height > 0, size != contentSize else { return }
        contentSize = size
        DispatchQueue.main.async { [weak self] in self?.fit() }
    }

    /// Follows the content and keeps the top right corner in place.
    private func fit() {
        guard contentSize != frame.size else { return }
        setFrame(
            NSRect(origin: NSPoint(x: topRight.x - contentSize.width, y: topRight.y - contentSize.height), size: contentSize),
            display: true
        )
        invalidateShadow()
    }
}

private extension NSWindow {
    /// True for the window itself and for popovers and sheets that belong to it.
    func isInside(_ window: NSWindow?) -> Bool {
        sequence(first: self) { $0.parent ?? $0.sheetParent }.contains { $0 === window }
    }
}
