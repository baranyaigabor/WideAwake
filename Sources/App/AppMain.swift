import AppKit
import Combine
import SwiftUI

/// Mirrors `showInMenuBar` for the App body.
///
/// SwiftUI does not re-evaluate scenes when an app delegate publishes a change, so the App observes this
/// object instead. It carries only this value, so the body does not run on every coordinator change.
@MainActor
final class MenuBarIconVisibility: ObservableObject {
    static let shared = MenuBarIconVisibility()

    @Published fileprivate(set) var isShown = true
}

/// Owns the coordinator and the menu bar click monitor, and restores every system setting before the app quits.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    static private(set) weak var shared: AppDelegate?

    let coordinator = SessionCoordinator()
    private var settingsWindow: NSWindow?
    /// The `MenuPanelController`, created on first use. Typed `Any?` because a stored property cannot carry
    /// the macOS 26 availability of the controller.
    private var menuPanelStorage: Any?
    private lazy var clickMonitor = StatusItemClickMonitor { [weak self] in
        self?.coordinator.toggleLastProfile()
    }

    override init() {
        super.init()
        coordinator.$config
            .map(\.showInMenuBar)
            .removeDuplicates()
            .assign(to: &MenuBarIconVisibility.shared.$isShown)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        Self.shared = self
        guard !Self.isRunningUnitTests else { return }
        coordinator.start()
        clickMonitor.start()
    }

    /// Opens `wideawake://menu`, sent by the Control Center button, and shows the menu in a panel of its own.
    func application(_ application: NSApplication, open urls: [URL]) {
        guard #available(macOS 26, *),
              urls.contains(where: { $0.scheme == "wideawake" && $0.host == "menu" }) else {
            return
        }
        // At a cold launch the URL can arrive before applicationDidFinishLaunching has run.
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated { self?.showMenuPanel() }
        }
    }

    @available(macOS 26, *)
    private func showMenuPanel() {
        closeMenuBarPopover()
        menuPanelController().show()
    }

    @available(macOS 26, *)
    private func menuPanelController() -> MenuPanelController {
        if let controller = menuPanelStorage as? MenuPanelController {
            return controller
        }
        let controller = MenuPanelController(coordinator: coordinator)
        menuPanelStorage = controller
        return controller
    }

    func openSettingsWindow() {
        closeMenuBarPopover()
        if #available(macOS 26, *) {
            menuPanelController().close()
        }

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

    /// The app lives in the menu bar, so closing the Settings window must not quit it.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        return false
    }

    /// With the menu bar icon hidden, opening the app again is the only way back in. It shows the menu on
    /// macOS 26+ and the Settings window otherwise. Opening it with the icon visible keeps the system behavior.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        guard !coordinator.config.showInMenuBar, !flag else { return true }
        if #available(macOS 26, *) {
            showMenuPanel()
        } else {
            openSettingsWindow()
        }
        return false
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
    @ObservedObject private var menuBarIcon = MenuBarIconVisibility.shared

    /// The system sets this to false when the user Command-drags the icon out of the menu bar.
    private var menuBarIconBinding: Binding<Bool> {
        Binding(
            get: { menuBarIcon.isShown },
            set: { newValue in appDelegate.coordinator.updateConfig { $0.showInMenuBar = newValue } }
        )
    }

    var body: some Scene {
        MenuBarExtra(isInserted: menuBarIconBinding) {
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
