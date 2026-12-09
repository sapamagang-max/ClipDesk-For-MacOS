import CoreLocation
import CoreWLAN
import Foundation
import Network
import OSLog

private let wifiLog = Logger(subsystem: "ClipDesk", category: "WiFiContext")

enum WiFiLocationAuthorization: Equatable, Sendable {
    case notDetermined
    case authorized
    case denied
    case restricted

    init(_ status: CLAuthorizationStatus) {
        switch status {
        case .authorizedAlways, .authorizedWhenInUse:
            self = .authorized
        case .notDetermined:
            self = .notDetermined
        case .denied:
            self = .denied
        case .restricted:
            self = .restricted
        @unknown default:
            self = .denied
        }
    }
}

struct WiFiSnapshot: Equatable, Sendable {
    let authorization: WiFiLocationAuthorization
    let ssid: String?
    let powerOn: Bool?
    let interfaceName: String?

    init(authorization: WiFiLocationAuthorization = .notDetermined,
         ssid: String? = nil,
         powerOn: Bool? = nil,
         interfaceName: String? = nil) {
        self.authorization = authorization
        self.ssid = ssid
        self.powerOn = powerOn
        self.interfaceName = interfaceName
    }
}

enum OfficeWiFiStatus: Equatable, Sendable {
    case unavailable
    case disconnected
    case alignedOffice(ssid: String)
    case officeWithoutProxy(ssid: String)
    case externalWithProxy(ssid: String)
    case externalNormal(ssid: String)

    var hasMismatchWarning: Bool {
        switch self {
        case .officeWithoutProxy, .externalWithProxy: true
        default: false
        }
    }
}

enum OfficeWiFiEvaluator {
    static func evaluate(wifi: WiFiSnapshot, officeSSID: String, proxyStatus: ProxyStatus) -> OfficeWiFiStatus {
        let target = officeSSID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !target.isEmpty else { return .unavailable }
        if wifi.powerOn == false { return .disconnected }
        guard wifi.authorization == .authorized else { return .unavailable }
        guard let ssid = wifi.ssid, !ssid.isEmpty else { return .disconnected }

        let isOffice = ssid == target
        switch (isOffice, proxyStatus) {
        case (true, .enabled):
            return .alignedOffice(ssid: ssid)
        case (true, .disabled), (true, .mixed):
            return .officeWithoutProxy(ssid: ssid)
        case (false, .enabled), (false, .mixed):
            return .externalWithProxy(ssid: ssid)
        case (false, .disabled):
            return .externalNormal(ssid: ssid)
        default:
            return .unavailable
        }
    }
}

enum WiFiConnectOutcome: Equatable, Sendable {
    case alreadyConnected
    case connected
    case locationRequired
    case wifiPoweredOff
    case notInRange(String)
    case requiresSystemWiFiSelection(String)
}

protocol WiFiContextBackend: Sendable {
    func readSnapshot() async -> WiFiSnapshot
    @MainActor func requestLocationPermission() async -> WiFiLocationAuthorization
    func connectToNetwork(ssid: String) async -> WiFiConnectOutcome
    func startMonitoring(onChange: @escaping @Sendable () -> Void)
    func stopMonitoring()
}

@MainActor
private final class LocationPermissionRequester: NSObject, CLLocationManagerDelegate {
    private let manager = CLLocationManager()
    private var continuations: [CheckedContinuation<WiFiLocationAuthorization, Never>] = []

    override init() {
        super.init()
        manager.delegate = self
    }

    var currentStatus: WiFiLocationAuthorization {
        WiFiLocationAuthorization(manager.authorizationStatus)
    }

    func request() async -> WiFiLocationAuthorization {
        let current = currentStatus
        guard current == .notDetermined else { return current }
        return await withCheckedContinuation { continuation in
            continuations.append(continuation)
            if continuations.count == 1 {
                manager.requestWhenInUseAuthorization()
            }
        }
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let status = WiFiLocationAuthorization(manager.authorizationStatus)
        Task { @MainActor [weak self] in
            guard let self, status != .notDetermined else { return }
            let pending = self.continuations
            self.continuations.removeAll()
            for continuation in pending {
                continuation.resume(returning: status)
            }
        }
    }
}

private final class SystemWiFiMonitorDelegate: NSObject, CWEventDelegate {
    private let onChange: @Sendable () -> Void

    init(onChange: @escaping @Sendable () -> Void) {
        self.onChange = onChange
    }

    func ssidDidChangeForWiFiInterface(withName interfaceName: String) {
        onChange()
    }

    func linkDidChangeForWiFiInterface(withName interfaceName: String) {
        onChange()
    }

    @objc(powerStateDidChangeForWiFiInterfaceWithName:)
    func powerStateDidChangeForWiFiInterface(withName interfaceName: String) {
        onChange()
    }
}

final class SystemWiFiContextBackend: WiFiContextBackend, @unchecked Sendable {
    private let lock = NSLock()
    private var pathMonitor: NWPathMonitor?
    private var wifiDelegate: SystemWiFiMonitorDelegate?
    private var requesterStorage: LocationPermissionRequester?

    @MainActor
    private func requester() -> LocationPermissionRequester {
        if let existing = requesterStorage { return existing }
        let created = LocationPermissionRequester()
        requesterStorage = created
        return created
    }

    @MainActor
    func requestLocationPermission() async -> WiFiLocationAuthorization {
        await requester().request()
    }

    @concurrent
    func readSnapshot() async -> WiFiSnapshot {
        let authorization = await MainActor.run {
            requester().currentStatus
        }
        let client = CWWiFiClient.shared()
        let interface = client.interface()
        let powerOn = interface?.powerOn()
        let interfaceName = interface?.interfaceName
        let ssid = authorization == .authorized ? interface?.ssid() : nil
        return WiFiSnapshot(authorization: authorization,
                            ssid: ssid,
                            powerOn: powerOn,
                            interfaceName: interfaceName)
    }

    @concurrent
    func connectToNetwork(ssid: String) async -> WiFiConnectOutcome {
        let target = ssid.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !target.isEmpty else { return .notInRange(ssid) }

        let snapshot = await readSnapshot()
        guard snapshot.authorization == .authorized else { return .locationRequired }
        if snapshot.powerOn == false { return .wifiPoweredOff }
        if snapshot.ssid == target { return .alreadyConnected }

        guard let interface = CWWiFiClient.shared().interface() else {
            return .wifiPoweredOff
        }
        do {
            let networks = try interface.scanForNetworks(withName: target, includeHidden: false)
            guard let match = networks.first else {
                return .notInRange(target)
            }
            if match.supportsSecurity(.none) {
                try interface.associate(to: match, password: nil)
                return .connected
            }
            // Secured/Enterprise Wi-Fi credentials remain managed by macOS without pulling passwords.
            return .requiresSystemWiFiSelection(target)
        } catch {
            wifiLog.error("CoreWLAN scan/associate failed code=\((error as NSError).code, privacy: .public)")
            return .notInRange(target)
        }
    }

    func startMonitoring(onChange: @escaping @Sendable () -> Void) {
        lock.lock()
        defer { lock.unlock() }
        guard pathMonitor == nil else { return }

        let queue = DispatchQueue(label: "ClipDesk.NetworkMonitor", qos: .utility)
        let monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { _ in onChange() }
        monitor.start(queue: queue)
        pathMonitor = monitor

        let delegate = SystemWiFiMonitorDelegate(onChange: onChange)
        let client = CWWiFiClient.shared()
        client.delegate = delegate
        do {
            try client.startMonitoringEvent(with: .ssidDidChange)
            try client.startMonitoringEvent(with: .linkDidChange)
            try client.startMonitoringEvent(with: .powerDidChange)
            wifiDelegate = delegate
        } catch {
            wifiLog.info("CoreWLAN event monitoring unavailable code=\((error as NSError).code, privacy: .public)")
        }
    }

    func stopMonitoring() {
        lock.lock()
        let monitor = pathMonitor
        pathMonitor = nil
        let hadDelegate = wifiDelegate != nil
        wifiDelegate = nil
        lock.unlock()

        monitor?.cancel()
        if hadDelegate {
            let client = CWWiFiClient.shared()
            try? client.stopMonitoringAllEvents()
            client.delegate = nil
        }
    }
}
