import Combine
import Foundation
import OSLog
import ServiceManagement
import SharedKit

/// Everything the coordinator talks to. The live set uses the real system services.
struct SessionCoordinatorDependencies {
    var configStore: ConfigStoring
    var secrets: SecretStoring
    var assertions: AssertionManaging
    var privilege: PrivilegeBackend
    var battery: BatteryMonitor
    var thermal: ThermalMonitor
    var wifi: WiFiMonitor
    var keepAlive: WiFiKeepAlive
    var processes: ProcessMonitor
    var notifications: NotificationDispatcher
    var launchAtLogin: LaunchAtLoginControlling
    var cliInstaller: CLIInstalling
    var controlServer: ControlSocketServing
    var startsMonitors = true
    var clock: () -> Date = { Date() }

    /// Dependencies backed by the real Keychain, IOKit, XPC helper and Unix socket.
    static func live() -> SessionCoordinatorDependencies {
        let secrets = KeychainStore()
        return SessionCoordinatorDependencies(
            configStore: ConfigStore(),
            secrets: secrets,
            assertions: AssertionManager(),
            privilege: HelperXPCClient(),
            battery: BatteryMonitor(),
            thermal: ThermalMonitor(),
            wifi: WiFiMonitor(),
            keepAlive: WiFiKeepAlive(),
            processes: ProcessMonitor(),
            notifications: NotificationDispatcher(secrets: secrets),
            launchAtLogin: LaunchAtLoginManager(),
            cliInstaller: CLIInstaller(),
            controlServer: UnixSocketServer()
        )
    }
}

/// Central orchestrator of WideAwake.
///
/// It feeds monitor readings and user actions into the pure `SessionStateMachine`, executes the returned
/// effects in order, persists settings and answers CLI requests. All members must be used on the main actor.
@MainActor
final class SessionCoordinator: ObservableObject {
    private static let tickInterval: TimeInterval = 1
    private static let maximumRecentErrors = 20

    @Published private(set) var sessionState = SessionState()
    @Published private(set) var config: AppConfig
    @Published private(set) var telemetry = SystemTelemetry()
    @Published private(set) var statusColor: StatusColor = .gray
    @Published private(set) var remainingSeconds: Int?
    @Published private(set) var helperState: PrivilegeBackendState = .notRegistered
    @Published private(set) var helperStatus: HelperStatus?
    @Published private(set) var locationPermissionStatus: LocationPermissionStatus
    @Published private(set) var runningGUIApps: [RunningApplicationInfo] = []
    @Published private(set) var lastErrorMessage: String?
    @Published private(set) var launchAtLoginStatus: SMAppService.Status
    @Published private(set) var cliInstallState: CLIInstallState
    @Published private(set) var isControlSocketRunning = false

    private let dependencies: SessionCoordinatorDependencies
    private let power: PowerEffectExecutor
    private let logger = Logger(subsystem: WideAwakeConstants.appBundleIdentifier, category: "Coordinator")
    private var machine: SessionStateMachine
    private var currentTelemetry = SystemTelemetry()
    private var effectChain: Task<Void, Never>?
    private var tickTimer: Timer?
    private var lowPowerObserver: NSObjectProtocol?
    private var monitoredTargets: Set<ProcessTarget> = []
    private var capturedErrors: [String]?
    private var hasStarted = false

    /// Creates a coordinator and loads the persisted settings.
    init(dependencies: SessionCoordinatorDependencies = .live()) {
        let loadedConfig = dependencies.configStore.load()
        self.dependencies = dependencies
        self.config = loadedConfig
        self.machine = SessionStateMachine(config: loadedConfig)
        self.power = PowerEffectExecutor(
            assertions: dependencies.assertions,
            privilege: dependencies.privilege,
            wifi: dependencies.wifi,
            keepAlive: dependencies.keepAlive
        )
        self.locationPermissionStatus = dependencies.wifi.locationPermissionStatus
        self.launchAtLoginStatus = dependencies.launchAtLogin.status
        self.cliInstallState = dependencies.cliInstaller.state()
    }


    /// Starts monitors, the helper connection and the control socket.
    func start() {
        guard !hasStarted else { return }
        hasStarted = true
        currentTelemetry = readInitialTelemetry()
        send(.telemetryUpdated(currentTelemetry))
        if dependencies.startsMonitors {
            startMonitors()
        }
        observeHelper()
        startControlServer()
        refreshRunningApplications()
        requestLocationPermissionIfNeeded()
    }

    /// Ends the active session, restores all system settings and stops every service.
    func shutdown() async {
        guard hasStarted else { return }
        send(.stop)
        await drainEffects()
        hasStarted = false
        tickTimer?.invalidate()
        tickTimer = nil
        dependencies.controlServer.stop()
        isControlSocketRunning = false
        dependencies.battery.stop()
        dependencies.thermal.stop()
        dependencies.wifi.stop()
        dependencies.processes.stop()
        power.reconcileKeepAlive(shouldRun: false, interval: 0)
        if let lowPowerObserver {
            NotificationCenter.default.removeObserver(lowPowerObserver)
        }
        lowPowerObserver = nil
        dependencies.privilege.onStateChange = nil
    }


    /// Feeds an event into the state machine, queues its effects and publishes the new state.
    @discardableResult
    func send(_ event: SessionEvent) -> [SessionEffect] {
        let now = dependencies.clock()
        let isOffline = power.isWiFiOfflineApplied || !currentTelemetry.wifiEnabled
        let effects = machine.handle(event, at: now)
        effects.forEach { enqueue($0, isOffline: isOffline) }
        publish(at: now)
        return effects
    }

    /// Waits until every queued effect finished.
    func drainEffects() async {
        await effectChain?.value
    }

    /// Records an error for the UI and for the request that is currently being answered.
    func report(_ message: String) {
        logger.error("\(message, privacy: .public)")
        lastErrorMessage = message
        capturedErrors?.append(message)
    }

    /// Clears the error banner.
    func clearError() {
        lastErrorMessage = nil
    }

    func beginErrorCapture() {
        capturedErrors = []
    }

    func endErrorCapture() -> [String] {
        defer { capturedErrors = nil }
        return capturedErrors ?? []
    }

    private func publish(at now: Date) {
        assignIfChanged(\.sessionState, machine.state)
        assignIfChanged(\.telemetry, machine.telemetry)
        assignIfChanged(\.statusColor, machine.statusColor(at: now))
        assignIfChanged(\.remainingSeconds, machine.state.remainingSeconds(at: now))
        updateTicker()
        power.reconcileKeepAlive(
            shouldRun: machine.state.isActive && machine.state.mode != .offline && config.wifiKeepAlive.isEnabled,
            interval: config.wifiKeepAlive.intervalSeconds
        )
        refreshProcessTargets()
    }

    private func assignIfChanged<Value: Equatable>(
        _ keyPath: ReferenceWritableKeyPath<SessionCoordinator, Value>,
        _ value: Value
    ) {
        if self[keyPath: keyPath] != value {
            self[keyPath: keyPath] = value
        }
    }

    private func updateTicker() {
        if machine.state.isActive, tickTimer == nil {
            let timer = Timer(timeInterval: Self.tickInterval, repeats: true) { [weak self] _ in
                Task { @MainActor in
                    self?.send(.tick)
                }
            }
            RunLoop.main.add(timer, forMode: .common)
            tickTimer = timer
        } else if !machine.state.isActive, let timer = tickTimer {
            timer.invalidate()
            tickTimer = nil
        }
    }

    private func refreshProcessTargets() {
        let targets = machine.monitoredTargets
        guard targets != monitoredTargets else { return }
        monitoredTargets = targets
        dependencies.processes.updateTargets(Array(targets))
    }


    private func enqueue(_ effect: SessionEffect, isOffline: Bool) {
        enqueueOperation { [weak self] in
            await self?.execute(effect, isOffline: isOffline)
        }
    }

    private func enqueueOperation(_ operation: @escaping @MainActor () async -> Void) {
        let previous = effectChain
        effectChain = Task { @MainActor in
            await previous?.value
            await operation()
        }
    }

    private func execute(_ effect: SessionEffect, isOffline: Bool) async {
        switch effect {
        case .sessionStarted(let mode, let keepsAwakeWithLidClosed):
            reportAll(await power.beginSession(mode: mode, keepsAwakeWithLidClosed: keepsAwakeWithLidClosed))
        case .sessionStopped:
            reportAll(await power.endSession())
        case .startRejected(let rejection):
            report(rejection.message)
        case .enableLowPowerMode:
            reportAll(await power.enableLowPowerMode())
        case .restoreLowPowerMode:
            reportAll(await power.restoreLowPowerMode())
        case .sleepNow:
            reportAll(await power.sleepNow())
        case .notify(let event):
            deliver(event, isOffline: isOffline)
        }
    }

    private func reportAll(_ messages: [String]) {
        messages.forEach(report)
    }

    private func deliver(_ event: NotificationEvent, isOffline: Bool) {
        let settings = config.notifications
        let dispatcher = dependencies.notifications
        Task {
            await dispatcher.dispatch(event, config: settings, isOfflineMode: isOffline)
        }
    }


    private func readInitialTelemetry() -> SystemTelemetry {
        let battery = dependencies.battery.currentSnapshot()
        let wifiSnapshot = dependencies.wifi.currentSnapshot()
        return SystemTelemetry(
            wifiEnabled: wifiSnapshot.isPoweredOn,
            ssid: wifiSnapshot.ssid,
            batteryPercent: battery.percent,
            onACPower: battery.onACPower,
            lowPowerMode: ProcessInfo.processInfo.isLowPowerModeEnabled,
            thermalState: dependencies.thermal.currentLevel
        )
    }

    private func startMonitors() {
        dependencies.battery.onChange = { [weak self] snapshot in
            self?.updateTelemetry {
                $0.batteryPercent = snapshot.percent
                $0.onACPower = snapshot.onACPower
            }
        }
        dependencies.thermal.onChange = { [weak self] level in
            self?.updateTelemetry { $0.thermalState = level }
        }
        dependencies.wifi.onChange = { [weak self] snapshot in
            self?.updateTelemetry {
                $0.wifiEnabled = snapshot.isPoweredOn
                $0.ssid = snapshot.ssid
            }
        }
        dependencies.wifi.onLocationPermissionChange = { [weak self] status in
            self?.locationPermissionStatus = status
        }
        dependencies.processes.onRunningTargetsChanged = { [weak self] running in
            self?.send(.processesUpdated(running: running))
            self?.refreshRunningApplications()
        }
        lowPowerObserver = NotificationCenter.default.addObserver(
            forName: .NSProcessInfoPowerStateDidChange,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.updateTelemetry { $0.lowPowerMode = ProcessInfo.processInfo.isLowPowerModeEnabled }
            }
        }
        dependencies.battery.start()
        dependencies.thermal.start()
        dependencies.wifi.start()
        dependencies.processes.start()
        refreshProcessTargets()
    }

    private func updateTelemetry(_ change: (inout SystemTelemetry) -> Void) {
        var updated = currentTelemetry
        change(&updated)
        guard updated != currentTelemetry else { return }
        currentTelemetry = updated
        send(.telemetryUpdated(updated))
    }


    private func observeHelper() {
        dependencies.privilege.onStateChange = { [weak self] state in
            Task { @MainActor in
                self?.handleHelperState(state)
            }
        }
        Task {
            let state = await dependencies.privilege.refreshState()
            handleHelperState(state)
        }
    }

    /// Applies a state change of the privileged helper.
    func handleHelperState(_ state: PrivilegeBackendState) {
        assignIfChanged(\.helperState, state)
        let isConnected = state == .connected
        if !isConnected {
            power.helperConnectionLost()
        }
        send(.helperConnectionChanged(isConnected))
        guard isConnected else { return }
        enqueueOperation { [weak self] in
            await self?.reapplyHelperSettings()
        }
        Task { await refreshHelperStatus() }
    }

    private func reapplyHelperSettings() async {
        let state = machine.state
        reportAll(await power.reapplyAfterReconnect(
            needsDisableSleep: state.requiresPrivilegedHelper,
            needsLowPower: state.lowPowerEngaged
        ))
    }

    private func startControlServer() {
        let server = dependencies.controlServer
        server.requestHandler = { [weak self] request in
            guard let self else { return .failure("WideAwake is shutting down.") }
            return await self.handleControl(request)
        }
        do {
            try server.start()
            isControlSocketRunning = true
        } catch {
            isControlSocketRunning = false
            report("The command line control socket is unavailable: \(error.localizedDescription)")
        }
    }

    func requestLocationPermissionIfNeeded() {
        guard config.trustedNetworks.isEnabled else { return }
        dependencies.wifi.requestLocationPermission()
        locationPermissionStatus = dependencies.wifi.locationPermissionStatus
    }

    func refreshRunningApplications() {
        let applications = dependencies.processes.runningApplications()
        assignIfChanged(\.runningGUIApps, applications)
    }

    /// Fetches the helper status for the Settings screen.
    func refreshHelperStatus() async {
        guard dependencies.privilege.isConnected else {
            helperStatus = nil
            return
        }
        helperStatus = try? await dependencies.privilege.fetchStatus()
    }
}


extension SessionCoordinator {
    /// Starts a session. A running session is replaced.
    /// - Returns: The rejection reason when the request is not valid, otherwise `nil`.
    @discardableResult
    func start(_ request: SessionStartRequest) -> SessionRejection? {
        rememberProfile(of: request)
        let effects = send(.start(request))
        return effects.compactMap(Self.rejection(in:)).first
    }

    /// Stops the running session.
    func stop() {
        send(.stop)
    }

    /// Stops the running session, or starts one that repeats the last used mode and duration.
    func toggleLastProfile() {
        send(.toggle(config.lastProfile.makeStartRequest()))
    }

    /// Replaces the settings, persists them and propagates them to the running services.
    func updateConfig(_ newConfig: AppConfig) {
        guard newConfig != config else { return }
        let previous = config
        config = newConfig
        persistConfig()
        send(.configUpdated(newConfig))
        if previous.launchAtLogin != newConfig.launchAtLogin {
            applyLaunchAtLogin(newConfig.launchAtLogin)
        }
        if !previous.trustedNetworks.isEnabled {
            requestLocationPermissionIfNeeded()
        }
    }

    /// Applies a modification to the current settings.
    func updateConfig(_ change: (inout AppConfig) -> Void) {
        var updated = config
        change(&updated)
        updateConfig(updated)
    }

    /// Registers or removes the login item and mirrors the real status into the settings.
    func setLaunchAtLogin(_ enabled: Bool) {
        if config.launchAtLogin == enabled {
            applyLaunchAtLogin(enabled)
        } else {
            updateConfig { $0.launchAtLogin = enabled }
        }
    }


    /// Stores a token or webhook URL in the Keychain.
    func saveSecret(_ value: String, for key: SecretKey) throws {
        try dependencies.secrets.setSecret(value, for: key)
    }

    /// Reads a stored secret.
    func loadSecret(for key: SecretKey) -> String? {
        dependencies.secrets.secret(for: key)
    }

    /// Whether a non-empty secret is stored.
    func hasSecret(for key: SecretKey) -> Bool {
        loadSecret(for: key)?.isEmpty == false
    }

    /// Removes a stored secret.
    func deleteSecret(for key: SecretKey) throws {
        try dependencies.secrets.removeSecret(for: key)
    }


    /// Sends a test message through one channel for the Settings "Send Test" button.
    func sendTestNotification(channel: NotificationChannel) async -> ChannelDeliveryResult {
        await dependencies.notifications.sendTest(channel: channel, config: config.notifications)
    }

    /// Sends a test message through every enabled channel.
    func sendTestNotifications() async -> [ChannelDeliveryResult] {
        await dependencies.notifications.sendTestAllEnabled(config: config.notifications, isOfflineMode: isOfflineSession)
    }


    /// Registers the privileged helper and connects to it.
    func registerHelper() async {
        do {
            try await dependencies.privilege.registerHelper()
        } catch {
            report("The privileged helper could not be registered: \(PowerEffectExecutor.describe(error))")
        }
        handleHelperState(dependencies.privilege.state)
    }

    /// Removes the privileged helper registration.
    func unregisterHelper() async {
        do {
            try await dependencies.privilege.unregisterHelper()
        } catch {
            report("The privileged helper could not be removed: \(PowerEffectExecutor.describe(error))")
        }
        handleHelperState(dependencies.privilege.state)
    }

    /// Asks the user for Location permission, which macOS requires to read the Wi-Fi name.
    func requestLocationPermission() {
        dependencies.wifi.requestLocationPermission()
        locationPermissionStatus = dependencies.wifi.locationPermissionStatus
    }

    /// Creates the `wideawake` command line symlink.
    func installCLI() {
        perform {
            try dependencies.cliInstaller.install()
            lastErrorMessage = nil
        }
        cliInstallState = dependencies.cliInstaller.state()
    }

    /// Removes the `wideawake` command line symlink.
    func uninstallCLI() {
        perform {
            try dependencies.cliInstaller.uninstall()
            lastErrorMessage = nil
        }
        cliInstallState = dependencies.cliInstaller.state()
    }

    /// Re-reads the installation state of the command line tool.
    func refreshCLIState() {
        cliInstallState = dependencies.cliInstaller.state()
    }

    private func perform(_ operation: () throws -> Void) {
        do {
            try operation()
        } catch CLIInstallerError.cancelled {
            return
        } catch {
            report(error.localizedDescription)
        }
    }

    private func applyLaunchAtLogin(_ enabled: Bool) {
        perform { try dependencies.launchAtLogin.setEnabled(enabled) }
        launchAtLoginStatus = dependencies.launchAtLogin.status
        let actual = launchAtLoginStatus == .enabled || launchAtLoginStatus == .requiresApproval
        if config.launchAtLogin != actual {
            config.launchAtLogin = actual
            persistConfig()
            send(.configUpdated(config))
        }
    }

    private func persistConfig() {
        do {
            try dependencies.configStore.save(config)
        } catch {
            report("The settings could not be saved: \(error.localizedDescription)")
        }
    }

    private func rememberProfile(of request: SessionStartRequest) {
        guard request.duration.kind != .processBound else { return }
        var seconds: TimeInterval?
        if case .countdown(let value) = request.duration {
            seconds = value
        }
        let profile = SessionProfile(
            mode: request.mode,
            durationSeconds: seconds,
            offlineKeepsAwakeOnLidClosed: request.offlineKeepsAwakeOnLidClosed
        )
        updateConfig { $0.lastProfile = profile }
    }

    private static func rejection(in effect: SessionEffect) -> SessionRejection? {
        guard case .startRejected(let rejection) = effect else { return nil }
        return rejection
    }

    /// Whether notifications currently have to avoid the network.
    private var isOfflineSession: Bool {
        power.isWiFiOfflineApplied || !currentTelemetry.wifiEnabled
    }
}


extension SessionCoordinator {
    /// Answers one request that arrived over the control socket.
    func handleControl(_ request: IPCRequest) async -> IPCResponse {
        switch request.command {
        case .on:
            return await handleOn(request.start)
        case .off:
            return await handleOff()
        case .status:
            return .success(status: machine.statusPayload(at: dependencies.clock()))
        case .notifyTest:
            return await handleNotifyTest()
        }
    }

    private func handleOn(_ start: SessionStartRequest?) async -> IPCResponse {
        guard let start else {
            return .failure("The on command needs session parameters.")
        }
        beginErrorCapture()
        if let rejection = self.start(start) {
            _ = endErrorCapture()
            return .failure(rejection.message)
        }
        await drainEffects()
        let warnings = endErrorCapture()
        let summary = "Session started in \(start.mode.displayName) mode."
        return .success(message: ([summary] + warnings).joined(separator: " "))
    }

    private func handleOff() async -> IPCResponse {
        guard machine.state.isActive else {
            return .success(message: "No session is running.")
        }
        beginErrorCapture()
        stop()
        await drainEffects()
        let warnings = endErrorCapture()
        return .success(message: (["Session stopped."] + warnings).joined(separator: " "))
    }

    private func handleNotifyTest() async -> IPCResponse {
        let results = await sendTestNotifications()
        guard !results.isEmpty else {
            return .failure("No notification channel is enabled.")
        }
        let lines = results.map { result -> String in
            switch result.outcome {
            case .delivered: return "\(result.channel.displayName): delivered"
            case .failed(let reason): return "\(result.channel.displayName): failed (\(reason))"
            }
        }
        let message = lines.joined(separator: "\n")
        return results.allSatisfy(\.isSuccess) ? .success(message: message) : IPCResponse(ok: false, message: message, error: "Some notifications failed.")
    }
}
