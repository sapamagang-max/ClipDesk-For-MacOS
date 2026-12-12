import AppKit
import CoreLocation
import CoreWLAN
import Foundation
import LocalAuthentication
import Network
import OSLog
import Security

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
    case keychainAccessRequired(String)
    case associationFailed(String, code: Int?)
    case requiresSystemWiFiSelection(String)
}

enum ProxyHelperWiFiOutcome: Equatable, Sendable {
    case unavailable
    case succeeded
    case notInRange
    case permissionDenied
    case failed
}

struct WiFiDiagnosticReport: Equatable, Sendable {
    let locationServicesEnabled: Bool
    let authorization: WiFiLocationAuthorization
    let interfaceName: String?
    let powerOn: Bool?
    let currentSSID: String?
    let targetSSID: String
    let targetDetected: Bool
    let targetSecurityLabel: String?
    let hasSavedEAPMetadata: Bool
}

protocol WiFiContextBackend: Sendable {
    func readSnapshot() async -> WiFiSnapshot
    @MainActor func requestLocationPermission() async -> WiFiLocationAuthorization
    func connectToNetwork(ssid: String) async -> WiFiConnectOutcome
    func diagnose(targetSSID: String) async -> WiFiDiagnosticReport
    func startMonitoring(onChange: @escaping @Sendable () -> Void)
    func stopMonitoring()
}

extension WiFiContextBackend {
    func diagnose(targetSSID: String) async -> WiFiDiagnosticReport {
        let snapshot = await readSnapshot()
        return WiFiDiagnosticReport(
            locationServicesEnabled: snapshot.authorization == .authorized,
            authorization: snapshot.authorization,
            interfaceName: snapshot.interfaceName,
            powerOn: snapshot.powerOn,
            currentSSID: snapshot.ssid,
            targetSSID: targetSSID,
            targetDetected: snapshot.ssid == targetSSID,
            targetSecurityLabel: nil,
            hasSavedEAPMetadata: false
        )
    }
}

@MainActor
private final class LocationPermissionRequester: NSObject, CLLocationManagerDelegate {
    private let manager = CLLocationManager()
    private var continuations: [CheckedContinuation<WiFiLocationAuthorization, Never>] = []
    private var timeoutTask: Task<Void, Never>?

    override init() {
        super.init()
        manager.delegate = self
    }

    var currentStatus: WiFiLocationAuthorization {
        guard CLLocationManager.locationServicesEnabled() else {
            return .denied
        }
        return WiFiLocationAuthorization(manager.authorizationStatus)
    }

    func request() async -> WiFiLocationAuthorization {
        guard CLLocationManager.locationServicesEnabled() else {
            return .denied
        }
        let current = currentStatus
        guard current == .notDetermined else { return current }
        return await withCheckedContinuation { continuation in
            continuations.append(continuation)
            if continuations.count == 1 {
                NSApplication.shared.activate()
                manager.requestWhenInUseAuthorization()
                timeoutTask?.cancel()
                timeoutTask = Task { @MainActor [weak self] in
                    try? await Task.sleep(for: .seconds(20))
                    guard let self, !Task.isCancelled else { return }
                    self.resolveAll(with: self.currentStatus)
                }
            }
        }
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let status = WiFiLocationAuthorization(manager.authorizationStatus)
        Task { @MainActor [weak self] in
            guard let self, status != .notDetermined else { return }
            self.resolveAll(with: status)
        }
    }

    private func resolveAll(with status: WiFiLocationAuthorization) {
        timeoutTask?.cancel()
        timeoutTask = nil
        let pending = continuations
        continuations.removeAll()
        for continuation in pending {
            continuation.resume(returning: status)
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
    private let helperSwitch: (@Sendable (_ interfaceName: String, _ ssid: String) async -> ProxyHelperWiFiOutcome)?
    private var pathMonitor: NWPathMonitor?
    private var wifiDelegate: SystemWiFiMonitorDelegate?
    private var requesterStorage: LocationPermissionRequester?

    init(helperSwitch: (@Sendable (_ interfaceName: String, _ ssid: String) async -> ProxyHelperWiFiOutcome)? = nil) {
        self.helperSwitch = helperSwitch
    }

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
    func diagnose(targetSSID: String) async -> WiFiDiagnosticReport {
        let target = targetSSID.trimmingCharacters(in: .whitespacesAndNewlines)
        let (servicesEnabled, authorization) = await MainActor.run {
            (CLLocationManager.locationServicesEnabled(), requester().currentStatus)
        }
        return await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let interface = CWWiFiClient.shared().interface()
                let powerOn = interface?.powerOn()
                let interfaceName = interface?.interfaceName
                let currentSSID = authorization == .authorized ? interface?.ssid() : nil

                var targetDetected = false
                var securityLabel: String?
                if let interface, powerOn == true, !target.isEmpty {
                    if let matched = Self.findBestNetwork(named: target, on: interface) {
                        targetDetected = true
                        securityLabel = Self.securityDescription(for: matched)
                    } else if authorization != .authorized,
                              let directed = try? interface.scanForNetworks(withName: target, includeHidden: false),
                              let first = directed.first {
                        targetDetected = true
                        securityLabel = Self.securityDescription(for: first)
                    }
                }

                let hasSavedEAP = !target.isEmpty && Self.hasSavedEAPItemMetadata(ssid: target)
                let report = WiFiDiagnosticReport(
                    locationServicesEnabled: servicesEnabled,
                    authorization: authorization,
                    interfaceName: interfaceName,
                    powerOn: powerOn,
                    currentSSID: currentSSID,
                    targetSSID: target,
                    targetDetected: targetDetected,
                    targetSecurityLabel: securityLabel,
                    hasSavedEAPMetadata: hasSavedEAP
                )
                continuation.resume(returning: report)
            }
        }
    }

    private static func securityDescription(for network: CWNetwork) -> String {
        if isEnterprise(network) { return "WPA2/WPA3 Enterprise (802.1X)" }
        if network.supportsSecurity(.none) { return "Terbuka (Tanpa sandi)" }
        return "WPA/WPA2/WPA3 Personal"
    }

    private static func hasSavedEAPItemMetadata(ssid: String) -> Bool {
        let context = LAContext()
        context.interactionNotAllowed = true
        let query: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: "com.apple.network.eap.user.item.wlan.ssid.\(ssid)",
            kSecMatchLimit: kSecMatchLimitOne,
            kSecUseAuthenticationContext: context,
            kSecReturnAttributes: false,
            kSecReturnData: false
        ]
        let status = SecItemCopyMatching(query as CFDictionary, nil)
        return status == errSecSuccess || status == errSecInteractionNotAllowed
    }

    @concurrent
    func connectToNetwork(ssid: String) async -> WiFiConnectOutcome {
        let target = ssid.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !target.isEmpty else { return .notInRange(ssid) }

        var snapshot = await readSnapshot()
        if snapshot.powerOn == false { return .wifiPoweredOff }

        if snapshot.authorization == .notDetermined {
            let auth = await requestLocationPermission()
            guard auth == .authorized else { return .locationRequired }
            snapshot = await readSnapshot()
        } else if snapshot.authorization != .authorized {
            return .locationRequired
        }

        if snapshot.ssid == target {
            return .alreadyConnected
        }

        guard let interfaceName = snapshot.interfaceName ?? CWWiFiClient.shared().interface()?.interfaceName else {
            return .wifiPoweredOff
        }

        let joinDecision = await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let decision = Self.performCoreWLANJoin(target: target)
                continuation.resume(returning: decision)
            }
        }

        switch joinDecision {
        case .associated:
            let verified = await waitForAssociation(target: target)
            return verified ? .connected : .associationFailed(target, code: nil)
        case .outcome(let immediate):
            return immediate
        case .tryHelperOrNetworkSetupForPersonal:
            if let helperSwitch {
                switch await helperSwitch(interfaceName, target) {
                case .succeeded:
                    let verified = await waitForAssociation(target: target)
                    return verified ? .connected : .associationFailed(target, code: nil)
                case .notInRange:
                    return .notInRange(target)
                case .permissionDenied:
                    return .keychainAccessRequired(target)
                case .failed:
                    return .requiresSystemWiFiSelection(target)
                case .unavailable:
                    break
                }
            }

            switch await runDirectNetworkSetupJoin(interfaceName: interfaceName, ssid: target) {
            case .succeeded:
                let verified = await waitForAssociation(target: target)
                return verified ? .connected : .associationFailed(target, code: nil)
            case .notInRange:
                return .notInRange(target)
            case .permissionDenied:
                return .keychainAccessRequired(target)
            case .failed, .unavailable:
                return .requiresSystemWiFiSelection(target)
            }
        }
    }

    private enum CoreWLANJoinDecision: Sendable {
        case associated
        case outcome(WiFiConnectOutcome)
        case tryHelperOrNetworkSetupForPersonal
    }

    private static func performCoreWLANJoin(target: String) -> CoreWLANJoinDecision {
        guard let interface = CWWiFiClient.shared().interface() else {
            return .outcome(.wifiPoweredOff)
        }
        guard interface.powerOn() else {
            return .outcome(.wifiPoweredOff)
        }

        guard let bestNetwork = findBestNetwork(named: target, on: interface) else {
            return .outcome(.notInRange(target))
        }

        // CoreWLAN crashes with CFRetain(NULL) in EAPOLClientItemIDCreateWithWLANSSID
        // when given a redacted CWNetwork whose ssidData is nil.
        guard bestNetwork.ssid == target, let ssidData = bestNetwork.ssidData else {
            return .outcome(.locationRequired)
        }

        if isEnterprise(bestNetwork) {
            return joinEnterprise(interface: interface, network: bestNetwork, ssid: target, ssidData: ssidData)
        }

        if bestNetwork.supportsSecurity(.none) {
            do {
                try interface.associate(to: bestNetwork, password: nil)
                return .associated
            } catch {
                let code = (error as NSError).code
                wifiLog.error("Open Wi-Fi associate failed code=\(code, privacy: .public)")
                return .outcome(.associationFailed(target, code: code))
            }
        }

        // Non-enterprise (Personal / WEP) networks can use CoreWLAN Keychain or networksetup fallback.
        switch findPersonalPassword(ssidData: ssidData) {
        case .found(let password):
            do {
                try interface.associate(to: bestNetwork, password: password)
                return .associated
            } catch {
                let code = (error as NSError).code
                wifiLog.error("Personal Wi-Fi associate failed code=\(code, privacy: .public)")
                return .outcome(.associationFailed(target, code: code))
            }
        case .accessDenied:
            return .outcome(.keychainAccessRequired(target))
        case .notFound:
            return .tryHelperOrNetworkSetupForPersonal
        }
    }

    private static func findBestNetwork(named target: String, on interface: CWInterface) -> CWNetwork? {
        // Fast directed probe first (~0.3-0.6s); requires Location Services so ssid & ssidData are unredacted.
        let directedResults = (try? interface.scanForNetworks(withName: target, includeHidden: false)) ?? []
        if let best = directedResults
            .filter({ $0.ssid == target && $0.ssidData != nil })
            .sorted(by: { $0.rssiValue > $1.rssiValue })
            .first {
            return best
        }

        // Fallback full scan in case a directed probe missed the AP beacon.
        let fullResults = (try? interface.scanForNetworks(withName: nil, includeHidden: false)) ?? []
        return fullResults
            .filter { $0.ssid == target && $0.ssidData != nil }
            .sorted { $0.rssiValue > $1.rssiValue }
            .first
    }

    private static func isEnterprise(_ network: CWNetwork) -> Bool {
        network.supportsSecurity(.wpa2Enterprise)
            || network.supportsSecurity(.wpaEnterprise)
            || network.supportsSecurity(.wpaEnterpriseMixed)
            || network.supportsSecurity(.enterprise)
            || network.supportsSecurity(.wpa3Enterprise)
    }

    private static func joinEnterprise(
        interface: CWInterface,
        network: CWNetwork,
        ssid: String,
        ssidData: Data
    ) -> CoreWLANJoinDecision {
        // NEVER pass 802.1X Enterprise networks to `networksetup -setairportnetwork`,
        // which cannot authenticate EAP and drops the active Wi-Fi interface.
        var identity: SecIdentity?
        var identityDenied = false
        for domain in [CWKeychainDomain.user, CWKeychainDomain.system] {
            var ref: Unmanaged<SecIdentity>?
            let status = CWKeychainCopyWiFiEAPIdentity(domain, ssidData, &ref)
            if status == errSecSuccess, let resolved = ref?.takeRetainedValue() {
                identity = resolved
                break
            }
            if isKeychainAccessDenied(status) {
                identityDenied = true
                break
            }
        }

        var username: String?
        var password: String?
        var credDenied = false
        for domain in [CWKeychainDomain.user, CWKeychainDomain.system] {
            var userNS: NSString?
            var passNS: NSString?
            let status = CWKeychainFindWiFiEAPUsernameAndPassword(domain, ssidData, &userNS, &passNS)
            if status == errSecSuccess {
                username = userNS as String?
                password = passNS as String?
                break
            }
            if isKeychainAccessDenied(status) {
                credDenied = true
                break
            }
        }

        if !credDenied && (username == nil || password == nil) {
            switch findGenericEAPCredentials(ssid: ssid) {
            case .found(let acct, let secret):
                username = username ?? acct
                password = password ?? secret
            case .accessDenied:
                credDenied = true
            case .notFound:
                break
            }
        }

        if identity == nil && (username == nil || password == nil) {
            if identityDenied || credDenied {
                return .outcome(.keychainAccessRequired(ssid))
            }
            return .outcome(.requiresSystemWiFiSelection(ssid))
        }

        do {
            try interface.associate(
                toEnterpriseNetwork: network,
                identity: identity,
                username: username,
                password: password
            )
            return .associated
        } catch {
            let code = (error as NSError).code
            wifiLog.error("Enterprise Wi-Fi associate failed code=\(code, privacy: .public)")
            return .outcome(.associationFailed(ssid, code: code))
        }
    }

    private enum KeychainLookupResult {
        case found(String, String?)
        case accessDenied
        case notFound
    }

    private enum PersonalPasswordResult {
        case found(String)
        case accessDenied
        case notFound
    }

    private static func findPersonalPassword(ssidData: Data) -> PersonalPasswordResult {
        for domain in [CWKeychainDomain.user, CWKeychainDomain.system] {
            var passNS: NSString?
            let status = CWKeychainFindWiFiPassword(domain, ssidData, &passNS)
            if status == errSecSuccess, let pass = passNS as String? {
                return .found(pass)
            }
            if isKeychainAccessDenied(status) {
                return .accessDenied
            }
        }
        return .notFound
    }

    private static func findGenericEAPCredentials(ssid: String) -> KeychainLookupResult {
        let service = "com.apple.network.eap.user.item.wlan.ssid.\(ssid)"
        let query: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecMatchLimit: kSecMatchLimitOne,
            kSecReturnAttributes: true,
            kSecReturnData: true
        ]
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecSuccess, let dict = result as? [CFString: Any] {
            let username = (dict[kSecAttrAccount] as? String) ?? ""
            let password = (dict[kSecValueData] as? Data).flatMap { String(data: $0, encoding: .utf8) }
            if !username.isEmpty {
                return .found(username, password)
            }
        }
        if isKeychainAccessDenied(status) {
            return .accessDenied
        }
        return .notFound
    }

    private static func isKeychainAccessDenied(_ status: OSStatus) -> Bool {
        status == errSecAuthFailed || status == errSecUserCanceled || status == errSecInteractionNotAllowed
    }

    private func waitForAssociation(target: String) async -> Bool {
        for attempt in 0..<14 {
            let iface = CWWiFiClient.shared().interface()
            if iface?.ssid() == target {
                if iface?.serviceActive() == true || attempt >= 6 {
                    return true
                }
            }
            try? await Task.sleep(for: .milliseconds(200))
        }
        return CWWiFiClient.shared().interface()?.ssid() == target
    }

    private func runDirectNetworkSetupJoin(interfaceName: String, ssid: String) async -> ProxyHelperWiFiOutcome {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: "/usr/sbin/networksetup")
                process.arguments = ["-setairportnetwork", interfaceName, ssid]

                let outputPipe = Pipe()
                process.standardOutput = outputPipe
                process.standardError = outputPipe

                let finished = DispatchSemaphore(value: 0)
                process.terminationHandler = { _ in finished.signal() }

                do {
                    try process.run()
                } catch {
                    wifiLog.error("Failed to launch networksetup")
                    continuation.resume(returning: .failed)
                    return
                }

                if finished.wait(timeout: .now() + .seconds(10)) == .timedOut {
                    process.terminate()
                    wifiLog.error("networksetup Wi-Fi join timed out")
                    continuation.resume(returning: .failed)
                    return
                }

                let data = outputPipe.fileHandleForReading.readDataToEndOfFile()
                let output = (String(data: data, encoding: .utf8) ?? "").lowercased()

                if output.contains("could not find") || output.contains("not found") {
                    continuation.resume(returning: .notInRange)
                    return
                }
                if output.contains("requires root") || output.contains("not authorized") || output.contains("privilege") {
                    continuation.resume(returning: .permissionDenied)
                    return
                }
                if process.terminationStatus != 0 || output.contains("error") || output.contains("failed to join") {
                    wifiLog.error("networksetup Wi-Fi join failed status=\(process.terminationStatus, privacy: .public)")
                    continuation.resume(returning: .failed)
                    return
                }
                continuation.resume(returning: .succeeded)
            }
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
