import Foundation
import Observation
import OSLog
import Security
import ServiceManagement
import SystemConfiguration

private let proxyLog = Logger(subsystem: "ClipDesk", category: "ProxySwitcher")

struct ProxyFlags: Equatable, Sendable {
    let http: Bool
    let https: Bool

    init(http: Bool, https: Bool) {
        self.http = http
        self.https = https
    }

    // Absent keys in an available configuration are unset. Malformed values remain unknown.
    init?(configuration: [String: Any], protocolEnabled: Bool) {
        if !protocolEnabled {
            http = false
            https = false
            return
        }
        guard let http = Self.readFlag(kSCPropNetProxiesHTTPEnable, in: configuration),
              let https = Self.readFlag(kSCPropNetProxiesHTTPSEnable, in: configuration) else { return nil }
        self.http = http
        self.https = https
    }

    private static func readFlag(_ key: CFString, in configuration: [String: Any]) -> Bool? {
        guard let value = configuration[key as String] else { return false }
        guard let number = value as? NSNumber else { return nil }
        if number == 0 { return false }
        if number == 1 { return true }
        return nil
    }
}

struct ProxyEndpoint: Equatable, Sendable {
    let host: String
    let port: Int

    var isComplete: Bool {
        !host.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && (1...65535).contains(port)
    }

    var displayText: String { "\(host):\(port)" }

    static func read(hostKey: CFString, portKey: CFString, in configuration: [String: Any]) -> ProxyEndpoint? {
        guard let rawHost = configuration[hostKey as String] as? String else { return nil }
        let host = rawHost.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !host.isEmpty, let portNumber = configuration[portKey as String] as? NSNumber else { return nil }
        let port = portNumber.intValue
        guard (1...65535).contains(port) else { return nil }
        return ProxyEndpoint(host: host, port: port)
    }
}

struct ProxySnapshot: Equatable, Sendable {
    let locationID: String?
    let serviceID: String?
    let serviceName: String?
    let flags: ProxyFlags?
    let httpEndpoint: ProxyEndpoint?
    let httpsEndpoint: ProxyEndpoint?
    let exceptionsCount: Int
    let readErrorStatus: ProxyStatus?

    init(locationID: String? = nil,
         serviceID: String? = nil,
         serviceName: String? = nil,
         flags: ProxyFlags? = nil,
         httpEndpoint: ProxyEndpoint? = nil,
         httpsEndpoint: ProxyEndpoint? = nil,
         exceptionsCount: Int = 0,
         readErrorStatus: ProxyStatus? = nil) {
        self.locationID = locationID
        self.serviceID = serviceID
        self.serviceName = serviceName
        self.flags = flags
        self.httpEndpoint = httpEndpoint
        self.httpsEndpoint = httpsEndpoint
        self.exceptionsCount = exceptionsCount
        self.readErrorStatus = readErrorStatus
    }

    var hasCompleteWorkEndpoints: Bool {
        httpEndpoint?.isComplete == true && httpsEndpoint?.isComplete == true
    }

    var status: ProxyStatus {
        if let readErrorStatus { return readErrorStatus }
        if let flags { return ProxyStatus(flags: flags) }
        return .unknown
    }
}

enum ProxyStatus: Equatable, Sendable {
    case enabled, disabled, mixed, updating, applying, unknown, permissionRequired, recoveryRequired, error

    init(flags: ProxyFlags) {
        if flags.http != flags.https { self = .mixed }
        else { self = flags.http ? .enabled : .disabled }
    }

    var message: String {
        switch self {
        case .enabled: "HTTP & HTTPS aktif"
        case .disabled: "HTTP & HTTPS nonaktif"
        case .mixed: "Konfigurasi campuran"
        case .updating: "Membaca pengaturan proxy…"
        case .applying: "Menerapkan pengaturan proxy…"
        case .unknown: "Status proxy belum diketahui"
        case .permissionRequired: "Membutuhkan otorisasi macOS"
        case .recoveryRequired: "Perlu pemulihan di Pengaturan Sistem"
        case .error: "Pemeriksaan proxy gagal"
        }
    }
}

enum ProxyNotice: Equatable, Sendable {
    case authorizationCancelled
    case endpointsIncomplete
    case changedExternally
    case writeFailedReverted
    case recoveryRequired
    case writeUnavailable

    var message: String {
        switch self {
        case .authorizationCancelled:
            "Otorisasi macOS dibatalkan atau ditolak."
        case .endpointsIncomplete:
            "Server atau port proxy HTTP/HTTPS belum lengkap. Isi sekali di bawah atau di Pengaturan Sistem."
        case .changedExternally:
            "Pengaturan jaringan berubah sebelum diterapkan. Status sudah diperbarui."
        case .writeFailedReverted:
            "Penerapan proxy gagal dan perubahan dikembalikan ke kondisi sebelumnya."
        case .recoveryRequired:
            "Konfigurasi berubah atau gagal diverifikasi saat proses berlangsung. Periksa Pengaturan Sistem."
        case .writeUnavailable:
            "Pengaturan proxy tidak dapat diubah pada kondisi jaringan saat ini."
        }
    }
}

enum ProxyWriteOutcome: Equatable, Sendable {
    case succeeded(ProxySnapshot)
    case cancelledOrDenied
    case incompleteEndpoints(ProxySnapshot)
    case conflicted(ProxySnapshot)
    case rolledBack(ProxySnapshot)
    case recoveryRequired(ProxySnapshot?)
    case failed(ProxySnapshot?)
}

enum ProxyHelperStatus: Equatable, Sendable {
    case notRegistered
    case enabled
    case requiresApproval
    case unavailable
}

enum ProxyHelperWriteAttempt: Equatable, Sendable {
    case unavailable
    case conflicted
    case incompleteEndpoints
    case failedBeforeCommit
    case committed(previousConfigData: Data, previousProtocolEnabled: Bool, applySucceeded: Bool)
}

protocol ProxyHelperManaging: Sendable {
    var status: ProxyHelperStatus { get }
    func register() throws
    func unregister() throws
    @MainActor func openLoginItemsSettings()
    func writeFlags(enable: Bool,
                    expectedLocationID: String,
                    expectedServiceID: String,
                    expectedHTTP: Bool,
                    expectedHTTPS: Bool) async -> ProxyHelperWriteAttempt
    func restoreConfiguration(expectedLocationID: String,
                              expectedServiceID: String,
                              expectedTargetHTTP: Bool,
                              expectedTargetHTTPS: Bool,
                              previousConfigurationData: Data,
                              previousProtocolEnabled: Bool) async -> Bool
    func writeEndpoints(httpHost: String,
                        httpPort: Int,
                        httpsHost: String,
                        httpsPort: Int,
                        expectedLocationID: String,
                        expectedServiceID: String) async -> ProxyHelperResultCode?
}

private final class OnceReplyBox<T: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var resumed = false
    private let continuation: CheckedContinuation<T, Never>
    private weak var connection: NSXPCConnection?

    init(_ continuation: CheckedContinuation<T, Never>, connection: NSXPCConnection) {
        self.continuation = continuation
        self.connection = connection
    }

    func finish(_ value: T) {
        lock.lock()
        guard !resumed else {
            lock.unlock()
            return
        }
        resumed = true
        let conn = connection
        connection = nil
        lock.unlock()
        conn?.invalidate()
        continuation.resume(returning: value)
    }
}

struct SystemProxyHelperManager: ProxyHelperManaging {
    private func service() -> SMAppService {
        SMAppService.daemon(plistName: ProxyHelperConstants.daemonPlistName)
    }

    var status: ProxyHelperStatus {
        switch service().status {
        case .enabled: .enabled
        case .notRegistered: .notRegistered
        case .requiresApproval: .requiresApproval
        case .notFound: .unavailable
        @unknown default: .unavailable
        }
    }

    func register() throws {
        try service().register()
    }

    func unregister() throws {
        try service().unregister()
    }

    @MainActor
    func openLoginItemsSettings() {
        SMAppService.openSystemSettingsLoginItems()
    }

    func writeFlags(enable: Bool,
                    expectedLocationID: String,
                    expectedServiceID: String,
                    expectedHTTP: Bool,
                    expectedHTTPS: Bool) async -> ProxyHelperWriteAttempt {
        await callHelper(fallback: .unavailable) { proxy, finish in
            proxy.setProxyFlags(enable: enable,
                                expectedLocationID: expectedLocationID,
                                expectedServiceID: expectedServiceID,
                                expectedHTTP: expectedHTTP,
                                expectedHTTPS: expectedHTTPS) { codeValue, data, protocolEnabled in
                switch ProxyHelperResultCode(rawValue: codeValue) {
                case .succeeded:
                    guard let data else { finish(.failedBeforeCommit); return }
                    finish(.committed(previousConfigData: data,
                                      previousProtocolEnabled: protocolEnabled,
                                      applySucceeded: true))
                case .commitSucceededApplyFailed:
                    guard let data else { finish(.failedBeforeCommit); return }
                    finish(.committed(previousConfigData: data,
                                      previousProtocolEnabled: protocolEnabled,
                                      applySucceeded: false))
                case .conflicted:
                    finish(.conflicted)
                case .incompleteEndpoints:
                    finish(.incompleteEndpoints)
                case .failedBeforeCommit, .invalidRequest, .none:
                    finish(.failedBeforeCommit)
                }
            }
        }
    }

    func restoreConfiguration(expectedLocationID: String,
                              expectedServiceID: String,
                              expectedTargetHTTP: Bool,
                              expectedTargetHTTPS: Bool,
                              previousConfigurationData: Data,
                              previousProtocolEnabled: Bool) async -> Bool {
        await callHelper(fallback: false) { proxy, finish in
            proxy.restoreProxyConfiguration(expectedLocationID: expectedLocationID,
                                            expectedServiceID: expectedServiceID,
                                            expectedTargetHTTP: expectedTargetHTTP,
                                            expectedTargetHTTPS: expectedTargetHTTPS,
                                            previousConfigurationData: previousConfigurationData,
                                            previousProtocolEnabled: previousProtocolEnabled) { ok in
                finish(ok)
            }
        }
    }

    func writeEndpoints(httpHost: String,
                        httpPort: Int,
                        httpsHost: String,
                        httpsPort: Int,
                        expectedLocationID: String,
                        expectedServiceID: String) async -> ProxyHelperResultCode? {
        await callHelper(fallback: nil) { proxy, finish in
            proxy.setProxyEndpoints(httpHost: httpHost,
                                    httpPort: httpPort,
                                    httpsHost: httpsHost,
                                    httpsPort: httpsPort,
                                    expectedLocationID: expectedLocationID,
                                    expectedServiceID: expectedServiceID) { raw in
                finish(ProxyHelperResultCode(rawValue: raw))
            }
        }
    }

    private func callHelper<T: Sendable>(
        fallback: T,
        _ invoke: @escaping (any ClipDeskProxyHelperProtocol, @escaping @Sendable (T) -> Void) -> Void
    ) async -> T {
        await withCheckedContinuation { continuation in
            let connection = NSXPCConnection(machServiceName: ProxyHelperConstants.machServiceName, options: .privileged)
            connection.remoteObjectInterface = NSXPCInterface(with: ClipDeskProxyHelperProtocol.self)
            let box = OnceReplyBox(continuation, connection: connection)
            connection.invalidationHandler = { box.finish(fallback) }
            connection.interruptionHandler = { box.finish(fallback) }
            connection.resume()
            guard let proxy = connection.remoteObjectProxyWithErrorHandler({ error in
                proxyLog.info("XPC helper unavailable: \((error as NSError).code, privacy: .public)")
                box.finish(fallback)
            }) as? any ClipDeskProxyHelperProtocol else {
                box.finish(fallback)
                return
            }
            invoke(proxy) { result in
                box.finish(result)
            }
        }
    }
}

enum ProxyConfigurationPatch {
    static func applying(enable: Bool, to configuration: [String: Any]) -> [String: Any] {
        var updated = configuration
        updated[kSCPropNetProxiesHTTPEnable as String] = enable ? 1 : 0
        updated[kSCPropNetProxiesHTTPSEnable as String] = enable ? 1 : 0
        return updated
    }

    static func applyingEndpoints(httpHost: String, httpPort: Int, httpsHost: String, httpsPort: Int,
                                  to configuration: [String: Any]) -> [String: Any] {
        var updated = configuration
        updated[kSCPropNetProxiesHTTPProxy as String] = httpHost.trimmingCharacters(in: .whitespacesAndNewlines)
        updated[kSCPropNetProxiesHTTPPort as String] = httpPort
        updated[kSCPropNetProxiesHTTPSProxy as String] = httpsHost.trimmingCharacters(in: .whitespacesAndNewlines)
        updated[kSCPropNetProxiesHTTPSPort as String] = httpsPort
        return updated
    }

    static func shouldAttemptRollback(current: ProxySnapshot?,
                                      expectedLocationID: String,
                                      expectedServiceID: String,
                                      previousFlags: ProxyFlags,
                                      targetFlags: ProxyFlags,
                                      applySucceeded: Bool) -> Bool {
        guard let current,
              current.locationID == expectedLocationID,
              current.serviceID == expectedServiceID,
              let liveFlags = current.flags else {
            return false
        }
        if liveFlags == previousFlags {
            return false
        }
        if liveFlags == targetFlags {
            return !applySucceeded
        }
        return false
    }
}

protocol ProxyBackend: Sendable {
    func readSnapshot() async -> ProxySnapshot
    func writeWorkMode(_ enable: Bool, expected: ProxySnapshot) async -> ProxyWriteOutcome
    func writeEndpoints(httpHost: String, httpPort: Int, httpsHost: String, httpsPort: Int,
                        expected: ProxySnapshot) async -> ProxyWriteOutcome
    func invalidateAuthorization()
}

private struct LegacyReadProxyBackend: ProxyBackend {
    let read: @Sendable () async -> ProxyStatus

    func readSnapshot() async -> ProxySnapshot {
        let status = await read()
        switch status {
        case .enabled:
            return ProxySnapshot(flags: ProxyFlags(http: true, https: true))
        case .disabled:
            return ProxySnapshot(flags: ProxyFlags(http: false, https: false))
        case .mixed:
            return ProxySnapshot(flags: ProxyFlags(http: true, https: false))
        case .unknown:
            return ProxySnapshot()
        case .permissionRequired, .error, .recoveryRequired, .updating, .applying:
            return ProxySnapshot(readErrorStatus: status)
        }
    }

    func writeWorkMode(_ enable: Bool, expected: ProxySnapshot) async -> ProxyWriteOutcome {
        .cancelledOrDenied
    }

    func writeEndpoints(httpHost: String, httpPort: Int, httpsHost: String, httpsPort: Int,
                        expected: ProxySnapshot) async -> ProxyWriteOutcome {
        .cancelledOrDenied
    }

    func invalidateAuthorization() {}
}

private struct PassiveWiFiBackend: WiFiContextBackend {
    func readSnapshot() async -> WiFiSnapshot { WiFiSnapshot() }
    @MainActor func requestLocationPermission() async -> WiFiLocationAuthorization { .notDetermined }
    func connectToNetwork(ssid: String) async -> WiFiConnectOutcome { .locationRequired }
    func startMonitoring(onChange: @escaping @Sendable () -> Void) {}
    func stopMonitoring() {}
}

private struct PassiveHelperManager: ProxyHelperManaging {
    var status: ProxyHelperStatus { .unavailable }
    func register() throws {}
    func unregister() throws {}
    @MainActor func openLoginItemsSettings() {}
    func writeFlags(enable: Bool, expectedLocationID: String, expectedServiceID: String,
                    expectedHTTP: Bool, expectedHTTPS: Bool) async -> ProxyHelperWriteAttempt { .unavailable }
    func restoreConfiguration(expectedLocationID: String, expectedServiceID: String, expectedTargetHTTP: Bool,
                              expectedTargetHTTPS: Bool, previousConfigurationData: Data,
                              previousProtocolEnabled: Bool) async -> Bool { false }
    func writeEndpoints(httpHost: String, httpPort: Int, httpsHost: String, httpsPort: Int,
                        expectedLocationID: String, expectedServiceID: String) async -> ProxyHelperResultCode? { nil }
}

enum SystemProxyReader {
    @concurrent
    static func read() async -> ProxyStatus {
        readSnapshotSync().status
    }

    @concurrent
    static func readDetailed() async -> ProxySnapshot {
        readSnapshotSync()
    }

    static func readSnapshotSync() -> ProxySnapshot {
        let source = "ClipDesk.ProxySwitcher" as CFString
        guard let store = SCDynamicStoreCreate(nil, source, nil, nil) else { return failureSnapshot() }
        guard let serviceID = primaryServiceID(in: store) else { return ProxySnapshot() }
        guard let prefs = SCPreferencesCreate(nil, source, nil) else { return failureSnapshot() }
        guard let location = SCNetworkSetCopyCurrent(prefs),
              let locationID = SCNetworkSetGetSetID(location) as String?,
              let services = SCNetworkSetCopyServices(location) as? [SCNetworkService],
              let service = services.first(where: { (SCNetworkServiceGetServiceID($0) as String?) == serviceID }),
              SCNetworkServiceGetEnabled(service),
              let proxy = SCNetworkServiceCopyProtocol(service, kSCNetworkProtocolTypeProxies) else {
            return ProxySnapshot()
        }
        let serviceName = SCNetworkServiceGetName(service) as String?
        let protocolEnabled = SCNetworkProtocolGetEnabled(proxy)
        let rawConfiguration = SCNetworkProtocolGetConfiguration(proxy) as? [String: Any]
        guard let configuration = rawConfiguration ?? (protocolEnabled ? nil : [:]),
              let flags = ProxyFlags(configuration: configuration, protocolEnabled: protocolEnabled),
              primaryServiceID(in: store) == serviceID else {
            return ProxySnapshot()
        }
        let httpEndpoint = ProxyEndpoint.read(hostKey: kSCPropNetProxiesHTTPProxy,
                                              portKey: kSCPropNetProxiesHTTPPort,
                                              in: configuration)
        let httpsEndpoint = ProxyEndpoint.read(hostKey: kSCPropNetProxiesHTTPSProxy,
                                               portKey: kSCPropNetProxiesHTTPSPort,
                                               in: configuration)
        let exceptionsCount = (configuration[kSCPropNetProxiesExceptionsList as String] as? [String])?.count ?? 0
        return ProxySnapshot(
            locationID: locationID,
            serviceID: serviceID,
            serviceName: serviceName,
            flags: flags,
            httpEndpoint: httpEndpoint,
            httpsEndpoint: httpsEndpoint,
            exceptionsCount: exceptionsCount
        )
    }

    static func primaryServiceID(in store: SCDynamicStore) -> String? {
        let keys = ["State:/Network/Global/IPv4", "State:/Network/Global/IPv6"]
        guard let values = SCDynamicStoreCopyMultiple(store, keys as CFArray, nil) as? [String: Any] else {
            return nil
        }
        let ids = Set(keys.compactMap { (values[$0] as? [String: Any])?[kSCDynamicStorePropNetPrimaryService as String] as? String })
        // Different primary services for IPv4 and IPv6 leave no single target to report.
        return ids.count == 1 ? ids.first : nil
    }

    private static func failureSnapshot() -> ProxySnapshot {
        let code = Int(SCError())
        proxyLog.error("SystemConfiguration read failed code=\(code, privacy: .public)")
        switch code {
        case kSCStatusAccessError:
            return ProxySnapshot(readErrorStatus: .permissionRequired)
        case kSCStatusOK, kSCStatusNoKey:
            return ProxySnapshot()
        default:
            return ProxySnapshot(readErrorStatus: .error)
        }
    }
}

private final class ManagedAuthorization: @unchecked Sendable {
    let ref: AuthorizationRef

    init(_ ref: AuthorizationRef) {
        self.ref = ref
    }

    deinit {
        AuthorizationFree(ref, [])
    }
}

private final class ProxyAuthorizationSession: @unchecked Sendable {
    private static let networkRight = "system.services.systemconfiguration.network"
    private let lock = NSLock()
    private var current: ManagedAuthorization?

    enum AuthorizationOutcome: Sendable {
        case authorized(ManagedAuthorization)
        case failure(OSStatus)
    }

    func invalidate() {
        lock.lock()
        current = nil
        lock.unlock()
    }

    func acquireAuthorization() -> AuthorizationOutcome {
        let handle: ManagedAuthorization
        lock.lock()
        if let existing = current {
            handle = existing
            lock.unlock()
        } else {
            lock.unlock()
            var created: AuthorizationRef?
            let createStatus = AuthorizationCreate(nil, nil, [], &created)
            guard createStatus == errAuthorizationSuccess, let created else {
                return .failure(createStatus)
            }
            let fresh = ManagedAuthorization(created)
            lock.lock()
            if let raced = current {
                handle = raced
            } else {
                current = fresh
                handle = fresh
            }
            lock.unlock()
        }

        // Probe without UI first so an already authorized session avoids a redundant Touch ID prompt.
        var copyStatus = Self.copyRights(on: handle.ref, interactive: false)
        if copyStatus == errAuthorizationInteractionNotAllowed {
            copyStatus = Self.copyRights(on: handle.ref, interactive: true)
        }
        guard copyStatus == errAuthorizationSuccess else {
            if copyStatus != errAuthorizationCanceled {
                drop(handle)
            }
            return .failure(copyStatus)
        }
        return .authorized(handle)
    }

    func drop(_ handle: ManagedAuthorization) {
        lock.lock()
        if current === handle {
            current = nil
        }
        lock.unlock()
    }

    private static func copyRights(on ref: AuthorizationRef, interactive: Bool) -> OSStatus {
        networkRight.withCString { cName in
            var item = AuthorizationItem(name: cName, valueLength: 0, value: nil, flags: 0)
            return withUnsafeMutablePointer(to: &item) { itemPtr in
                var rights = AuthorizationRights(count: 1, items: itemPtr)
                let flags: AuthorizationFlags = interactive
                    ? [.interactionAllowed, .extendRights, .preAuthorize]
                    : [.extendRights]
                return AuthorizationCopyRights(ref, &rights, nil, flags, nil)
            }
        }
    }
}

struct SystemProxyBackend: ProxyBackend {
    private let authSession = ProxyAuthorizationSession()
    private let helperManager: any ProxyHelperManaging

    init(helperManager: any ProxyHelperManaging = SystemProxyHelperManager()) {
        self.helperManager = helperManager
    }

    func readSnapshot() async -> ProxySnapshot {
        await SystemProxyReader.readDetailed()
    }

    func invalidateAuthorization() {
        authSession.invalidate()
    }

    @concurrent
    func writeWorkMode(_ enable: Bool, expected: ProxySnapshot) async -> ProxyWriteOutcome {
        guard let locationID = expected.locationID,
              let serviceID = expected.serviceID,
              let expectedFlags = expected.flags else {
            return .failed(SystemProxyReader.readSnapshotSync())
        }
        if enable, !expected.hasCompleteWorkEndpoints {
            return .incompleteEndpoints(expected)
        }

        let targetFlags = ProxyFlags(http: enable, https: enable)

        // Prefer the installed background helper when active so no repeated Touch ID is required.
        if helperManager.status == .enabled {
            let helperAttempt = await helperManager.writeFlags(
                enable: enable,
                expectedLocationID: locationID,
                expectedServiceID: serviceID,
                expectedHTTP: expectedFlags.http,
                expectedHTTPS: expectedFlags.https
            )
            switch helperAttempt {
            case .unavailable:
                proxyLog.info("Proxy helper enabled in BTM but XPC unavailable; falling back to Touch ID authorization")
            case .conflicted:
                return .conflicted(SystemProxyReader.readSnapshotSync())
            case .incompleteEndpoints:
                return .incompleteEndpoints(SystemProxyReader.readSnapshotSync())
            case .failedBeforeCommit:
                return .failed(SystemProxyReader.readSnapshotSync())
            case .committed(let previousConfigData, let previousProtocolEnabled, let applySucceeded):
                let verified = SystemProxyReader.readSnapshotSync()
                if applySucceeded,
                   verified.locationID == locationID,
                   verified.serviceID == serviceID,
                   verified.flags == targetFlags {
                    return .succeeded(verified)
                }
                let allowRollback = ProxyConfigurationPatch.shouldAttemptRollback(
                    current: verified,
                    expectedLocationID: locationID,
                    expectedServiceID: serviceID,
                    previousFlags: expectedFlags,
                    targetFlags: targetFlags,
                    applySucceeded: applySucceeded
                )
                guard allowRollback else { return .recoveryRequired(verified) }
                let rolledBack = await helperManager.restoreConfiguration(
                    expectedLocationID: locationID,
                    expectedServiceID: serviceID,
                    expectedTargetHTTP: targetFlags.http,
                    expectedTargetHTTPS: targetFlags.https,
                    previousConfigurationData: previousConfigData,
                    previousProtocolEnabled: previousProtocolEnabled
                )
                return rolledBack ? .rolledBack(SystemProxyReader.readSnapshotSync()) : .recoveryRequired(SystemProxyReader.readSnapshotSync())
            }
        }

        let authHandle: ManagedAuthorization
        switch authSession.acquireAuthorization() {
        case .failure(let status):
            proxyLog.info("Proxy authorization returned status=\(status, privacy: .public)")
            return .cancelledOrDenied
        case .authorized(let value):
            authHandle = value
        }

        let attempt = performWrite(enable: enable,
                                   expectedLocationID: locationID,
                                   expectedServiceID: serviceID,
                                   expectedFlags: expectedFlags,
                                   authorization: authHandle.ref)

        switch attempt {
        case .accessDenied:
            authSession.drop(authHandle)
            return .cancelledOrDenied
        case .conflicted:
            return .conflicted(SystemProxyReader.readSnapshotSync())
        case .incompleteEndpoints:
            return .incompleteEndpoints(SystemProxyReader.readSnapshotSync())
        case .failedBeforeCommit:
            return .failed(SystemProxyReader.readSnapshotSync())
        case .committed(let previousConfig, let previousProtocolEnabled, let applySucceeded):
            let verified = SystemProxyReader.readSnapshotSync()
            if applySucceeded,
               verified.locationID == locationID,
               verified.serviceID == serviceID,
               verified.flags == targetFlags {
                return .succeeded(verified)
            }

            let allowRollback = ProxyConfigurationPatch.shouldAttemptRollback(
                current: verified,
                expectedLocationID: locationID,
                expectedServiceID: serviceID,
                previousFlags: expectedFlags,
                targetFlags: targetFlags,
                applySucceeded: applySucceeded
            )
            guard allowRollback else {
                proxyLog.error("Proxy verification mismatch without safe rollback target")
                return .recoveryRequired(verified)
            }

            let rollbackAuth: ManagedAuthorization
            switch authSession.acquireAuthorization() {
            case .authorized(let handle):
                rollbackAuth = handle
            case .failure:
                return .recoveryRequired(SystemProxyReader.readSnapshotSync())
            }
            let rolledBack = performRollback(expectedLocationID: locationID,
                                             expectedServiceID: serviceID,
                                             expectedTargetFlags: targetFlags,
                                             previousConfiguration: previousConfig,
                                             previousProtocolEnabled: previousProtocolEnabled,
                                             authorization: rollbackAuth.ref)
            guard rolledBack else {
                proxyLog.error("Proxy rollback failed")
                return .recoveryRequired(SystemProxyReader.readSnapshotSync())
            }
            return .rolledBack(SystemProxyReader.readSnapshotSync())
        }
    }

    @concurrent
    func writeEndpoints(httpHost: String, httpPort: Int, httpsHost: String, httpsPort: Int,
                        expected: ProxySnapshot) async -> ProxyWriteOutcome {
        guard let locationID = expected.locationID,
              let serviceID = expected.serviceID else {
            return .failed(SystemProxyReader.readSnapshotSync())
        }

        if helperManager.status == .enabled,
           let code = await helperManager.writeEndpoints(httpHost: httpHost,
                                                         httpPort: httpPort,
                                                         httpsHost: httpsHost,
                                                         httpsPort: httpsPort,
                                                         expectedLocationID: locationID,
                                                         expectedServiceID: serviceID) {
            switch code {
            case .succeeded:
                return .succeeded(SystemProxyReader.readSnapshotSync())
            case .conflicted:
                return .conflicted(SystemProxyReader.readSnapshotSync())
            case .incompleteEndpoints, .invalidRequest, .failedBeforeCommit, .commitSucceededApplyFailed:
                return .failed(SystemProxyReader.readSnapshotSync())
            }
        }

        let authHandle: ManagedAuthorization
        switch authSession.acquireAuthorization() {
        case .failure:
            return .cancelledOrDenied
        case .authorized(let value):
            authHandle = value
        }

        let source = "ClipDesk.ProxySwitcher" as CFString
        guard let store = SCDynamicStoreCreate(nil, source, nil, nil),
              let prefs = SCPreferencesCreateWithAuthorization(nil, source, nil, authHandle.ref),
              SCPreferencesLock(prefs, true) else {
            return .failed(SystemProxyReader.readSnapshotSync())
        }
        defer { SCPreferencesUnlock(prefs) }

        guard SystemProxyReader.primaryServiceID(in: store) == serviceID,
              let location = SCNetworkSetCopyCurrent(prefs),
              (SCNetworkSetGetSetID(location) as String?) == locationID,
              let services = SCNetworkSetCopyServices(location) as? [SCNetworkService],
              let service = services.first(where: { (SCNetworkServiceGetServiceID($0) as String?) == serviceID }),
              SCNetworkServiceGetEnabled(service),
              let proxy = SCNetworkServiceCopyProtocol(service, kSCNetworkProtocolTypeProxies) else {
            return .conflicted(SystemProxyReader.readSnapshotSync())
        }

        let protocolEnabled = SCNetworkProtocolGetEnabled(proxy)
        let current = (SCNetworkProtocolGetConfiguration(proxy) as? [String: Any])
            ?? (protocolEnabled ? nil : [:])
            ?? [:]
        let updated = ProxyConfigurationPatch.applyingEndpoints(
            httpHost: httpHost, httpPort: httpPort, httpsHost: httpsHost, httpsPort: httpsPort, to: current
        )
        guard SCNetworkProtocolSetConfiguration(proxy, updated as CFDictionary),
              SCPreferencesCommitChanges(prefs),
              SCPreferencesApplyChanges(prefs) else {
            let code = Int(SCError())
            if code == kSCStatusAccessError {
                authSession.drop(authHandle)
                return .cancelledOrDenied
            }
            return .failed(SystemProxyReader.readSnapshotSync())
        }
        return .succeeded(SystemProxyReader.readSnapshotSync())
    }

    private enum WriteAttempt {
        case accessDenied
        case conflicted
        case incompleteEndpoints
        case failedBeforeCommit
        case committed(previousConfig: [String: Any], previousProtocolEnabled: Bool, applySucceeded: Bool)
    }

    private func performWrite(enable: Bool,
                              expectedLocationID: String,
                              expectedServiceID: String,
                              expectedFlags: ProxyFlags,
                              authorization: AuthorizationRef) -> WriteAttempt {
        let source = "ClipDesk.ProxySwitcher" as CFString
        guard let store = SCDynamicStoreCreate(nil, source, nil, nil),
              let prefs = SCPreferencesCreateWithAuthorization(nil, source, nil, authorization) else {
            return failureAttempt()
        }
        guard SCPreferencesLock(prefs, true) else {
            return failureAttempt()
        }
        defer { SCPreferencesUnlock(prefs) }

        guard SystemProxyReader.primaryServiceID(in: store) == expectedServiceID,
              let location = SCNetworkSetCopyCurrent(prefs),
              (SCNetworkSetGetSetID(location) as String?) == expectedLocationID,
              let services = SCNetworkSetCopyServices(location) as? [SCNetworkService],
              let service = services.first(where: { (SCNetworkServiceGetServiceID($0) as String?) == expectedServiceID }),
              SCNetworkServiceGetEnabled(service),
              let proxy = SCNetworkServiceCopyProtocol(service, kSCNetworkProtocolTypeProxies) else {
            return .conflicted
        }

        let previousProtocolEnabled = SCNetworkProtocolGetEnabled(proxy)
        let rawConfiguration = SCNetworkProtocolGetConfiguration(proxy) as? [String: Any]
        guard let previousConfiguration = rawConfiguration ?? (previousProtocolEnabled ? nil : [:]),
              let currentFlags = ProxyFlags(configuration: previousConfiguration, protocolEnabled: previousProtocolEnabled),
              currentFlags == expectedFlags else {
            return .conflicted
        }

        if enable {
            let http = ProxyEndpoint.read(hostKey: kSCPropNetProxiesHTTPProxy,
                                          portKey: kSCPropNetProxiesHTTPPort,
                                          in: previousConfiguration)
            let https = ProxyEndpoint.read(hostKey: kSCPropNetProxiesHTTPSProxy,
                                           portKey: kSCPropNetProxiesHTTPSPort,
                                           in: previousConfiguration)
            guard http?.isComplete == true, https?.isComplete == true else {
                return .incompleteEndpoints
            }
        }

        let updated = ProxyConfigurationPatch.applying(enable: enable, to: previousConfiguration)
        if enable, !previousProtocolEnabled {
            guard SCNetworkProtocolSetEnabled(proxy, true) else { return failureAttempt() }
        }
        guard SCNetworkProtocolSetConfiguration(proxy, updated as CFDictionary) else {
            return failureAttempt()
        }
        guard SCPreferencesCommitChanges(prefs) else {
            return failureAttempt()
        }
        let applySucceeded = SCPreferencesApplyChanges(prefs)
        if !applySucceeded {
            proxyLog.error("SCPreferencesApplyChanges failed code=\(Int(SCError()), privacy: .public)")
        }
        return .committed(previousConfig: previousConfiguration,
                          previousProtocolEnabled: previousProtocolEnabled,
                          applySucceeded: applySucceeded)
    }

    private func performRollback(expectedLocationID: String,
                                 expectedServiceID: String,
                                 expectedTargetFlags: ProxyFlags,
                                 previousConfiguration: [String: Any],
                                 previousProtocolEnabled: Bool,
                                 authorization: AuthorizationRef) -> Bool {
        let source = "ClipDesk.ProxySwitcher" as CFString
        guard let store = SCDynamicStoreCreate(nil, source, nil, nil),
              let prefs = SCPreferencesCreateWithAuthorization(nil, source, nil, authorization),
              SCPreferencesLock(prefs, true) else {
            return false
        }
        defer { SCPreferencesUnlock(prefs) }

        guard SystemProxyReader.primaryServiceID(in: store) == expectedServiceID,
              let location = SCNetworkSetCopyCurrent(prefs),
              (SCNetworkSetGetSetID(location) as String?) == expectedLocationID,
              let services = SCNetworkSetCopyServices(location) as? [SCNetworkService],
              let service = services.first(where: { (SCNetworkServiceGetServiceID($0) as String?) == expectedServiceID }),
              SCNetworkServiceGetEnabled(service),
              let proxy = SCNetworkServiceCopyProtocol(service, kSCNetworkProtocolTypeProxies) else {
            return false
        }

        let liveEnabled = SCNetworkProtocolGetEnabled(proxy)
        let liveRaw = SCNetworkProtocolGetConfiguration(proxy) as? [String: Any]
        guard let liveConfig = liveRaw ?? (liveEnabled ? nil : [:]),
              let liveFlags = ProxyFlags(configuration: liveConfig, protocolEnabled: liveEnabled),
              liveFlags == expectedTargetFlags else {
            return false
        }

        guard SCNetworkProtocolSetEnabled(proxy, previousProtocolEnabled),
              SCNetworkProtocolSetConfiguration(proxy, previousConfiguration as CFDictionary),
              SCPreferencesCommitChanges(prefs) else {
            return false
        }
        return SCPreferencesApplyChanges(prefs)
    }

    private func failureAttempt() -> WriteAttempt {
        let code = Int(SCError())
        proxyLog.error("SystemConfiguration write failed code=\(code, privacy: .public)")
        return code == kSCStatusAccessError ? .accessDenied : .failedBeforeCommit
    }
}

@MainActor
@Observable
final class ProxySwitcher {
    enum InvalidationReason {
        case panelClosed
        case sessionSuspended
        case disabled
        case openedSettings
    }

    private static let enabledKey = "proxySwitcher.showStatus"
    private static let officeSSIDKey = "proxySwitcher.officeSSID"
    static let defaultOfficeSSID = "SAT_WIFI"

    private let defaults: UserDefaults
    private let backend: any ProxyBackend
    private let wifiBackend: any WiFiContextBackend
    private let helperManager: any ProxyHelperManaging
    private let openSystemSettings: @MainActor () -> Bool
    private var readGeneration = UUID()
    private var lastSnapshot = ProxySnapshot()
    @ObservationIgnored private var monitorRefreshTask: Task<Void, Never>?

    @ObservationIgnored var statusDidChange: (() -> Void)?

    private(set) var enabled: Bool { didSet { statusDidChange?() } }
    private(set) var officeSSID: String { didSet { statusDidChange?() } }
    private(set) var status = ProxyStatus.unknown { didSet { statusDidChange?() } }
    private(set) var serviceName: String?
    private(set) var httpEndpoint: ProxyEndpoint?
    private(set) var httpsEndpoint: ProxyEndpoint?
    private(set) var exceptionsCount = 0
    private(set) var notice: ProxyNotice?
    private(set) var wifiSnapshot = WiFiSnapshot() { didSet { statusDidChange?() } }
    private(set) var wifiConnectMessage: String?
    private(set) var helperStatus: ProxyHelperStatus
    private(set) var helperMessage: String?

    var isBusy: Bool { status == .updating || status == .applying }
    var hasCompleteWorkEndpoints: Bool { lastSnapshot.hasCompleteWorkEndpoints }
    var isWorkModeActive: Bool { status == .enabled }

    var officeWiFiStatus: OfficeWiFiStatus {
        OfficeWiFiEvaluator.evaluate(wifi: wifiSnapshot, officeSSID: officeSSID, proxyStatus: status)
    }

    var canToggleWorkMode: Bool {
        guard enabled, !isBusy else { return false }
        switch status {
        case .enabled, .disabled, .mixed, .permissionRequired:
            return lastSnapshot.flags != nil
        case .unknown, .recoveryRequired, .error, .updating, .applying:
            return false
        }
    }

    init(defaults: UserDefaults,
         backend: any ProxyBackend = SystemProxyBackend(),
         wifiBackend: any WiFiContextBackend = SystemWiFiContextBackend(),
         helperManager: any ProxyHelperManaging = SystemProxyHelperManager(),
         openSystemSettings: @escaping @MainActor () -> Bool = { false }) {
        self.defaults = defaults
        self.backend = backend
        self.wifiBackend = wifiBackend
        self.helperManager = helperManager
        self.openSystemSettings = openSystemSettings
        enabled = defaults.object(forKey: Self.enabledKey) as? Bool
            ?? defaults.bool(forKey: "networkSwitcher.enabled")
        let storedSSID = defaults.string(forKey: Self.officeSSIDKey)?.trimmingCharacters(in: .whitespacesAndNewlines)
        officeSSID = (storedSSID?.isEmpty == false) ? storedSSID! : Self.defaultOfficeSSID
        helperStatus = helperManager.status
    }

    convenience init(defaults: UserDefaults,
                     read: @escaping @Sendable () async -> ProxyStatus,
                     openSystemSettings: @escaping @MainActor () -> Bool = { false }) {
        self.init(defaults: defaults,
                  backend: LegacyReadProxyBackend(read: read),
                  wifiBackend: PassiveWiFiBackend(),
                  helperManager: PassiveHelperManager(),
                  openSystemSettings: openSystemSettings)
    }

    func setEnabled(_ enabled: Bool) {
        self.enabled = enabled
        defaults.set(enabled, forKey: Self.enabledKey)
        if enabled {
            startMonitoringIfNeeded()
        } else {
            stopMonitoring()
            invalidate(reason: .disabled)
        }
    }

    func setOfficeSSID(_ value: String) {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolved = trimmed.isEmpty ? Self.defaultOfficeSSID : trimmed
        officeSSID = resolved
        defaults.set(resolved, forKey: Self.officeSSIDKey)
        wifiConnectMessage = nil
    }

    func startMonitoringIfNeeded() {
        guard enabled else { return }
        wifiBackend.startMonitoring { [weak self] in
            Task { @MainActor [weak self] in
                guard let self, self.enabled else { return }
                self.monitorRefreshTask?.cancel()
                self.monitorRefreshTask = Task { [weak self] in
                    try? await Task.sleep(for: .milliseconds(350))
                    guard !Task.isCancelled else { return }
                    await self?.refresh()
                }
            }
        }
    }

    func stopMonitoring() {
        monitorRefreshTask?.cancel()
        monitorRefreshTask = nil
        wifiBackend.stopMonitoring()
    }

    func refresh() async {
        guard enabled, !isBusy else { return }
        let current = readGeneration
        notice = nil
        status = .updating
        helperStatus = helperManager.status
        async let proxyRead = backend.readSnapshot()
        async let wifiRead = wifiBackend.readSnapshot()
        let (snapshot, wifi) = await (proxyRead, wifiRead)
        guard readGeneration == current else { return }
        if Task.isCancelled {
            applySnapshot(ProxySnapshot())
            wifiSnapshot = WiFiSnapshot()
        } else {
            applySnapshot(snapshot)
            wifiSnapshot = wifi
        }
    }

    func refreshHelperStatus() {
        helperStatus = helperManager.status
    }

    func enableBackgroundHelper() {
        helperMessage = nil
        do {
            try helperManager.register()
        } catch {
            // SMAppService.daemon throws Operation not permitted when awaiting System Settings toggle.
            proxyLog.info("Helper register returned: \(error.localizedDescription, privacy: .public)")
        }
        helperStatus = helperManager.status
        switch helperStatus {
        case .enabled:
            helperMessage = "Helper aktif. Pergantian Mode Kerja berjalan tanpa sidik jari."
        case .requiresApproval:
            helperMessage = "Izinkan ClipDesk di Pengaturan Sistem → Umum → Item Masuk & Ekstensi."
            helperManager.openLoginItemsSettings()
        case .notRegistered, .unavailable:
            helperMessage = "Helper belum tersedia dari lokasi build ini; ClipDesk memakai Touch ID macOS. Untuk mode tanpa sidik jari berulang, pindahkan ClipDesk.app ke /Applications."
        }
    }

    func disableBackgroundHelper() {
        helperMessage = nil
        do {
            try helperManager.unregister()
            helperStatus = helperManager.status
            helperMessage = "Helper dinonaktifkan."
        } catch {
            helperStatus = helperManager.status
            helperMessage = "Nonaktifkan ClipDesk di Pengaturan Sistem → Umum → Item Masuk & Ekstensi."
            helperManager.openLoginItemsSettings()
        }
    }

    func openLoginItemsSettings() {
        helperManager.openLoginItemsSettings()
    }

    func requestWiFiLocationPermission() async {
        wifiConnectMessage = nil
        let auth = await wifiBackend.requestLocationPermission()
        wifiSnapshot = await wifiBackend.readSnapshot()
        if auth == .denied || auth == .restricted {
            wifiConnectMessage = "Izin Lokasi ditolak. Aktifkan di Pengaturan Sistem → Privasi & Keamanan → Layanan Lokasi."
        }
    }

    func connectToOfficeWiFi() async {
        wifiConnectMessage = nil
        let outcome = await wifiBackend.connectToNetwork(ssid: officeSSID)
        wifiSnapshot = await wifiBackend.readSnapshot()
        switch outcome {
        case .alreadyConnected:
            wifiConnectMessage = "Sudah terhubung ke \(officeSSID)."
        case .connected:
            wifiConnectMessage = "Berhasil terhubung ke \(officeSSID)."
        case .locationRequired:
            wifiConnectMessage = "Aktifkan izin Lokasi agar ClipDesk dapat mendeteksi \(officeSSID)."
        case .wifiPoweredOff:
            wifiConnectMessage = "Wi-Fi sedang nonaktif."
        case .notInRange(let ssid):
            wifiConnectMessage = "Wi-Fi \(ssid) tidak berada dalam jangkauan saat ini."
        case .requiresSystemWiFiSelection(let ssid):
            wifiConnectMessage = "\(ssid) terdeteksi. Pilih \(ssid) dari menu Wi-Fi macOS jika kredensial diminta."
        }
    }

    func setWorkMode(_ enable: Bool) async {
        guard enabled, !isBusy else { return }
        notice = nil
        wifiConnectMessage = nil
        status = .applying
        readGeneration = UUID()

        let baseline: ProxySnapshot
        if lastSnapshot.flags != nil, lastSnapshot.serviceID != nil {
            baseline = lastSnapshot
        } else {
            let refreshed = await backend.readSnapshot()
            guard refreshed.flags != nil, refreshed.serviceID != nil else {
                applySnapshot(refreshed)
                notice = refreshed.readErrorStatus == .permissionRequired ? .authorizationCancelled : .writeUnavailable
                return
            }
            baseline = refreshed
        }

        if enable && !baseline.hasCompleteWorkEndpoints {
            applySnapshot(baseline)
            notice = .endpointsIncomplete
            return
        }

        let outcome = await backend.writeWorkMode(enable, expected: baseline)
        guard enabled else { return }
        handleWriteOutcome(outcome, baseline: baseline)
        wifiSnapshot = await wifiBackend.readSnapshot()
    }

    func updateEndpoints(httpHost: String, httpPort: Int, httpsHost: String, httpsPort: Int) async -> Bool {
        guard enabled, !isBusy else { return false }
        let trimmedHTTP = httpHost.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedHTTPS = httpsHost.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedHTTP.isEmpty, (1...65535).contains(httpPort),
              !trimmedHTTPS.isEmpty, (1...65535).contains(httpsPort) else {
            notice = .endpointsIncomplete
            return false
        }

        notice = nil
        status = .applying
        readGeneration = UUID()

        let baseline: ProxySnapshot
        if lastSnapshot.serviceID != nil, lastSnapshot.locationID != nil {
            baseline = lastSnapshot
        } else {
            let refreshed = await backend.readSnapshot()
            guard refreshed.serviceID != nil, refreshed.locationID != nil else {
                applySnapshot(refreshed)
                notice = .writeUnavailable
                return false
            }
            baseline = refreshed
        }

        let outcome = await backend.writeEndpoints(
            httpHost: trimmedHTTP, httpPort: httpPort,
            httpsHost: trimmedHTTPS, httpsPort: httpsPort,
            expected: baseline
        )
        guard enabled else { return false }
        handleWriteOutcome(outcome, baseline: baseline)
        return notice == nil
    }

    func invalidate(reason: InvalidationReason = .panelClosed) {
        readGeneration = UUID()
        if reason != .panelClosed {
            backend.invalidateAuthorization()
        }
        if status == .applying && reason == .panelClosed {
            return
        }
        notice = nil
        wifiConnectMessage = nil
        applySnapshot(ProxySnapshot())
        wifiSnapshot = WiFiSnapshot()
    }

    func openProxySettings() -> Bool {
        invalidate(reason: .openedSettings)
        return openSystemSettings()
    }

    private func handleWriteOutcome(_ outcome: ProxyWriteOutcome, baseline: ProxySnapshot) {
        switch outcome {
        case .succeeded(let snapshot):
            applySnapshot(snapshot)
            notice = nil
        case .cancelledOrDenied:
            applySnapshot(baseline)
            notice = .authorizationCancelled
        case .incompleteEndpoints(let snapshot):
            applySnapshot(snapshot)
            notice = .endpointsIncomplete
        case .conflicted(let snapshot):
            applySnapshot(snapshot)
            notice = .changedExternally
        case .rolledBack(let snapshot):
            applySnapshot(snapshot)
            notice = .writeFailedReverted
        case .recoveryRequired(let snapshot):
            applySnapshot(snapshot ?? ProxySnapshot(readErrorStatus: .recoveryRequired))
            if snapshot == nil || status != .recoveryRequired {
                status = .recoveryRequired
            }
            notice = .recoveryRequired
        case .failed(let snapshot):
            applySnapshot(snapshot ?? ProxySnapshot(readErrorStatus: .error))
            notice = .writeUnavailable
        }
    }

    private func applySnapshot(_ snapshot: ProxySnapshot) {
        lastSnapshot = snapshot
        status = snapshot.status
        serviceName = snapshot.serviceName
        httpEndpoint = snapshot.httpEndpoint
        httpsEndpoint = snapshot.httpsEndpoint
        exceptionsCount = snapshot.exceptionsCount
    }
}
