import AppKit
import SwiftUI

/// Owns the coordinator and the menu bar click monitor, and restores every system setting before the app quits.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    static private(set) weak var shared: AppDelegate?

    let coordinator = SessionCoordinator()
    private var settingsWindow: NSWindow?
    private lazy var clickMonitor = StatusItemClickMonitor { [weak self] in
        self?.coordinator.toggleLastProfile()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        Self.shared = self
        guard !Self.isRunningUnitTests else { return }
        coordinator.start()
        clickMonitor.start()
    }

    func openSettingsWindow() {
        closeMenuBarPopover()

        let window: NSWindow
        if let existing = settingsWindow {
            window = existing
        } else {
            let hosting = NSHostingController(rootView: SettingsRootView(coordinator: coordinator))
            let newWindow = NSWindow(contentViewController: hosting)
            newWindow.title = "WideAwake Settings"
            newWindow.styleMask = [.titled, .closable, .miniaturizable]
            newWindow.appearance = NSAppearance(named: .darkAqua)
            newWindow.isReleasedWhenClosed = false
            newWindow.setContentSize(NSSize(width: SettingsRootView.windowWidth, height: SettingsRootView.windowHeight))
            newWindow.center()
            settingsWindow = newWindow
            window = newWindow
        }

        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    private func closeMenuBarPopover() {
        guard let popoverWindow = PopoverWindowStabilizer.StabilizerView.activePopoverWindow,
              popoverWindow.isVisible else {
            return
        }
        popoverWindow.performClose(nil)
        if popoverWindow.isVisible, let button = findStatusBarButton() {
            button.performClick(nil)
        }
        if popoverWindow.isVisible {
            popoverWindow.orderOut(nil)
        }
    }

    private func findStatusBarButton() -> NSStatusBarButton? {
        for window in NSApp.windows where String(describing: type(of: window)).contains("StatusBar") {
            if let button = findButton(in: window.contentView) {
                return button
            }
        }
        return nil
    }

    private func findButton(in view: NSView?) -> NSStatusBarButton? {
        guard let view else { return nil }
        if let button = view as? NSStatusBarButton {
            return button
        }
        for subview in view.subviews {
            if let button = findButton(in: subview) {
                return button
            }
        }
        return nil
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        clickMonitor.stop()
        Task {
            await coordinator.shutdown()
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }

    private static var isRunningUnitTests: Bool {
        ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
    }
}

/// Window level actions shared by the popover and the menu.
enum AppWindowActions {
    /// Opens the Settings window directly in front of other applications.
    @MainActor
    static func openSettings() {
        AppDelegate.shared?.openSettingsWindow()
    }

    /// Quits the application after the coordinator restored all settings.
    @MainActor
    static func quit() {
        NSApp.terminate(nil)
    }
}

/// Entry point of the menu bar application.
@main
struct WideAwakeApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        MenuBarExtra {
            PopoverView(coordinator: appDelegate.coordinator)
        } label: {
            MenuBarIconView(coordinator: appDelegate.coordinator)
        }
        .menuBarExtraStyle(.window)

        Settings {
            SettingsRootView(coordinator: appDelegate.coordinator)
        }
        .commands {
            CommandGroup(replacing: .appSettings) { }
        }
    }
}
