import CoreLocation
import CoreWLAN
import Foundation

/// Authorization state of Location Services, which macOS requires before it reveals the current SSID.
enum LocationPermissionStatus: Equatable {
    case notDetermined
    case restricted
    case denied
    case authorized
    case servicesDisabled

    /// Whether the SSID can be read with this permission state.
    var allowsSSIDAccess: Bool {
        self == .authorized
    }
}

/// Point-in-time reading of the Wi-Fi interface.
struct WiFiSnapshot: Equatable {
    /// Whether the Wi-Fi radio is powered on. `false` when the Mac has no Wi-Fi interface.
    let isPoweredOn: Bool
    /// Name of the joined network, or `nil` when not associated or when Location permission is missing.
    let ssid: String?
}

/// Failure raised while changing the Wi-Fi power state.
enum WiFiMonitorError: Error, Equatable {
    case interfaceUnavailable
    case powerChangeFailed(String)
}

/// Observes the Wi-Fi SSID and power state through CoreWLAN and toggles the radio for Offline mode.
///
/// Location permission is requested only through `requestLocationPermission()`, which the caller invokes
/// when SSID whitelisting is enabled. All members must be used on the main thread and `onChange` and
/// `onLocationPermissionChange` are delivered on the main queue.
final class WiFiMonitor: NSObject {
    /// Called with the initial reading after `start()` and again whenever the SSID or power state changes.
    var onChange: ((WiFiSnapshot) -> Void)?
    /// Called when the Location Services authorization changes.
    var onLocationPermissionChange: ((LocationPermissionStatus) -> Void)?

    /// Whether the radio was powered on right before Offline mode switched it off. `nil` outside Offline mode.
    private(set) var wasWifiPoweredOnBeforeOffline: Bool?

    private let client: CWWiFiClient
    private lazy var locationManager: CLLocationManager = {
        let manager = CLLocationManager()
        manager.delegate = self
        return manager
    }()
    private var isMonitoring = false
    private var lastSnapshot: WiFiSnapshot?

    /// Creates a monitor that uses the given CoreWLAN client.
    init(client: CWWiFiClient = .shared()) {
        self.client = client
        super.init()
    }

    deinit {
        stop()
    }

    /// Current Location Services authorization state.
    var locationPermissionStatus: LocationPermissionStatus {
        guard CLLocationManager.locationServicesEnabled() else { return .servicesDisabled }
        return Self.permissionStatus(for: locationManager.authorizationStatus)
    }

    /// Whether Offline mode currently holds the Wi-Fi radio switched off.
    var isOfflineModeActive: Bool {
        wasWifiPoweredOnBeforeOffline != nil
    }

    /// Reads the current Wi-Fi state without registering for notifications.
    func currentSnapshot() -> WiFiSnapshot {
        guard let interface = client.interface() else {
            return WiFiSnapshot(isPoweredOn: false, ssid: nil)
        }
        let isPoweredOn = interface.powerOn()
        return WiFiSnapshot(isPoweredOn: isPoweredOn, ssid: isPoweredOn ? interface.ssid() : nil)
    }

    /// Asks the user for Location permission so that the SSID becomes readable.
    func requestLocationPermission() {
        guard locationPermissionStatus == .notDetermined else { return }
        locationManager.requestWhenInUseAuthorization()
    }

    /// Starts observing SSID and power changes and publishes the initial reading.
    func start() {
        guard !isMonitoring else { return }
        client.delegate = self
        try? client.startMonitoringEvent(with: .ssidDidChange)
        try? client.startMonitoringEvent(with: .powerDidChange)
        isMonitoring = true
        lastSnapshot = nil
        publishIfChanged()
    }

    /// Stops observing SSID and power changes.
    func stop() {
        guard isMonitoring else { return }
        try? client.stopMonitoringAllEvents()
        client.delegate = nil
        isMonitoring = false
        lastSnapshot = nil
    }

    /// Switches the Wi-Fi radio off for Offline mode, or restores it when `enabled` is `false`.
    ///
    /// The radio is switched back on only when it was powered on before Offline mode started.
    /// - Throws: `WiFiMonitorError` when there is no Wi-Fi interface or the power change is rejected.
    func setOfflineMode(_ enabled: Bool) throws {
        guard let interface = client.interface() else {
            throw WiFiMonitorError.interfaceUnavailable
        }
        if enabled {
            let wasPoweredOn = wasWifiPoweredOnBeforeOffline ?? interface.powerOn()
            try setPower(false, on: interface)
            wasWifiPoweredOnBeforeOffline = wasPoweredOn
        } else {
            let shouldRestore = wasWifiPoweredOnBeforeOffline ?? false
            wasWifiPoweredOnBeforeOffline = nil
            if shouldRestore {
                try setPower(true, on: interface)
            }
        }
        publishIfChanged()
    }

    private func setPower(_ powerOn: Bool, on interface: CWInterface) throws {
        do {
            try interface.setPower(powerOn)
        } catch {
            throw WiFiMonitorError.powerChangeFailed(error.localizedDescription)
        }
    }

    private func publishIfChanged() {
        guard isMonitoring else { return }
        let snapshot = currentSnapshot()
        guard snapshot != lastSnapshot else { return }
        lastSnapshot = snapshot
        onChange?(snapshot)
    }

    private static func permissionStatus(for status: CLAuthorizationStatus) -> LocationPermissionStatus {
        switch status {
        case .notDetermined: return .notDetermined
        case .restricted: return .restricted
        case .denied: return .denied
        case .authorizedAlways: return .authorized
        @unknown default: return .denied
        }
    }
}

extension WiFiMonitor: CWEventDelegate {
    func ssidDidChangeForWiFiInterface(withName interfaceName: String) {
        DispatchQueue.main.async { [weak self] in
            self?.publishIfChanged()
        }
    }

    func powerStateDidChangeForWiFiInterface(withName interfaceName: String) {
        DispatchQueue.main.async { [weak self] in
            self?.publishIfChanged()
        }
    }
}

extension WiFiMonitor: CLLocationManagerDelegate {
    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.onLocationPermissionChange?(self.locationPermissionStatus)
            self.publishIfChanged()
        }
    }
}
