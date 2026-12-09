import Foundation
import OSLog
import SystemConfiguration

private let helperLog = Logger(subsystem: "ClipDesk", category: "ProxyHelper")

final class ProxyHelperService: NSObject, NSXPCListenerDelegate, ClipDeskProxyHelperProtocol, @unchecked Sendable {
    private let lock = NSLock()
    private static let clientRequirement =
        "identifier \"\(ProxyHelperConstants.clientBundleIdentifier)\" and anchor apple generic and certificate leaf[subject.OU] = \"\(ProxyHelperConstants.teamIdentifier)\" and certificate 1[field.1.2.840.113635.100.6.2.1] /* exists */"

    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection newConnection: NSXPCConnection) -> Bool {
        newConnection.exportedInterface = NSXPCInterface(with: ClipDeskProxyHelperProtocol.self)
        newConnection.exportedObject = self
        newConnection.setCodeSigningRequirement(Self.clientRequirement)
        newConnection.resume()
        return true
    }

    func ping(withReply reply: @escaping (Bool) -> Void) {
        reply(true)
    }

    func setProxyFlags(enable: Bool,
                       expectedLocationID: String,
                       expectedServiceID: String,
                       expectedHTTP: Bool,
                       expectedHTTPS: Bool,
                       withReply reply: @escaping (Int, Data?, Bool) -> Void) {
        lock.lock()
        defer { lock.unlock() }

        let source = "ClipDesk.ProxyHelper" as CFString
        guard let store = SCDynamicStoreCreate(nil, source, nil, nil),
              let prefs = SCPreferencesCreate(nil, source, nil),
              SCPreferencesLock(prefs, true) else {
            helperLog.error("Helper failed to lock SCPreferences code=\(Int(SCError()), privacy: .public)")
            reply(ProxyHelperResultCode.failedBeforeCommit.rawValue, nil, false)
            return
        }
        defer { SCPreferencesUnlock(prefs) }

        guard let target = resolveTarget(store: store,
                                         prefs: prefs,
                                         expectedLocationID: expectedLocationID,
                                         expectedServiceID: expectedServiceID) else {
            reply(ProxyHelperResultCode.conflicted.rawValue, nil, false)
            return
        }

        let previousProtocolEnabled = SCNetworkProtocolGetEnabled(target.proxyProtocol)
        let rawConfiguration = SCNetworkProtocolGetConfiguration(target.proxyProtocol) as? [String: Any]
        guard let previousConfiguration = rawConfiguration ?? (previousProtocolEnabled ? nil : [:]),
              let currentHTTP = readFlag(kSCPropNetProxiesHTTPEnable, in: previousConfiguration, protocolEnabled: previousProtocolEnabled),
              let currentHTTPS = readFlag(kSCPropNetProxiesHTTPSEnable, in: previousConfiguration, protocolEnabled: previousProtocolEnabled),
              currentHTTP == expectedHTTP,
              currentHTTPS == expectedHTTPS else {
            reply(ProxyHelperResultCode.conflicted.rawValue, nil, false)
            return
        }

        if enable && !hasCompleteEndpoints(in: previousConfiguration) {
            reply(ProxyHelperResultCode.incompleteEndpoints.rawValue, nil, false)
            return
        }

        guard let previousData = try? PropertyListSerialization.data(fromPropertyList: previousConfiguration,
                                                                     format: .binary,
                                                                     options: 0) else {
            reply(ProxyHelperResultCode.failedBeforeCommit.rawValue, nil, false)
            return
        }

        var updated = previousConfiguration
        updated[kSCPropNetProxiesHTTPEnable as String] = enable ? 1 : 0
        updated[kSCPropNetProxiesHTTPSEnable as String] = enable ? 1 : 0

        if enable && !previousProtocolEnabled {
            guard SCNetworkProtocolSetEnabled(target.proxyProtocol, true) else {
                reply(ProxyHelperResultCode.failedBeforeCommit.rawValue, nil, false)
                return
            }
        }

        guard SCNetworkProtocolSetConfiguration(target.proxyProtocol, updated as CFDictionary),
              SCPreferencesCommitChanges(prefs) else {
            helperLog.error("Helper failed to commit proxy flags code=\(Int(SCError()), privacy: .public)")
            reply(ProxyHelperResultCode.failedBeforeCommit.rawValue, nil, false)
            return
        }

        guard SCPreferencesApplyChanges(prefs) else {
            helperLog.error("Helper failed to apply proxy flags code=\(Int(SCError()), privacy: .public)")
            reply(ProxyHelperResultCode.commitSucceededApplyFailed.rawValue, previousData, previousProtocolEnabled)
            return
        }

        reply(ProxyHelperResultCode.succeeded.rawValue, previousData, previousProtocolEnabled)
    }

    func restoreProxyConfiguration(expectedLocationID: String,
                                   expectedServiceID: String,
                                   expectedTargetHTTP: Bool,
                                   expectedTargetHTTPS: Bool,
                                   previousConfigurationData: Data,
                                   previousProtocolEnabled: Bool,
                                   withReply reply: @escaping (Bool) -> Void) {
        lock.lock()
        defer { lock.unlock() }

        guard let previousConfiguration = (try? PropertyListSerialization.propertyList(
            from: previousConfigurationData, options: [], format: nil
        )) as? [String: Any] else {
            reply(false)
            return
        }

        let source = "ClipDesk.ProxyHelper" as CFString
        guard let store = SCDynamicStoreCreate(nil, source, nil, nil),
              let prefs = SCPreferencesCreate(nil, source, nil),
              SCPreferencesLock(prefs, true) else {
            reply(false)
            return
        }
        defer { SCPreferencesUnlock(prefs) }

        guard let target = resolveTarget(store: store,
                                         prefs: prefs,
                                         expectedLocationID: expectedLocationID,
                                         expectedServiceID: expectedServiceID) else {
            reply(false)
            return
        }

        let liveEnabled = SCNetworkProtocolGetEnabled(target.proxyProtocol)
        let rawLive = SCNetworkProtocolGetConfiguration(target.proxyProtocol) as? [String: Any]
        guard let liveConfig = rawLive ?? (liveEnabled ? nil : [:]),
              let liveHTTP = readFlag(kSCPropNetProxiesHTTPEnable, in: liveConfig, protocolEnabled: liveEnabled),
              let liveHTTPS = readFlag(kSCPropNetProxiesHTTPSEnable, in: liveConfig, protocolEnabled: liveEnabled),
              liveHTTP == expectedTargetHTTP,
              liveHTTPS == expectedTargetHTTPS else {
            reply(false)
            return
        }

        guard SCNetworkProtocolSetEnabled(target.proxyProtocol, previousProtocolEnabled),
              SCNetworkProtocolSetConfiguration(target.proxyProtocol, previousConfiguration as CFDictionary),
              SCPreferencesCommitChanges(prefs),
              SCPreferencesApplyChanges(prefs) else {
            reply(false)
            return
        }
        reply(true)
    }

    func setProxyEndpoints(httpHost: String,
                           httpPort: Int,
                           httpsHost: String,
                           httpsPort: Int,
                           expectedLocationID: String,
                           expectedServiceID: String,
                           withReply reply: @escaping (Int) -> Void) {
        lock.lock()
        defer { lock.unlock() }

        let trimmedHTTP = httpHost.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedHTTPS = httpsHost.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedHTTP.isEmpty, (1...65535).contains(httpPort),
              !trimmedHTTPS.isEmpty, (1...65535).contains(httpsPort) else {
            reply(ProxyHelperResultCode.invalidRequest.rawValue)
            return
        }

        let source = "ClipDesk.ProxyHelper" as CFString
        guard let store = SCDynamicStoreCreate(nil, source, nil, nil),
              let prefs = SCPreferencesCreate(nil, source, nil),
              SCPreferencesLock(prefs, true) else {
            reply(ProxyHelperResultCode.failedBeforeCommit.rawValue)
            return
        }
        defer { SCPreferencesUnlock(prefs) }

        guard let target = resolveTarget(store: store,
                                         prefs: prefs,
                                         expectedLocationID: expectedLocationID,
                                         expectedServiceID: expectedServiceID) else {
            reply(ProxyHelperResultCode.conflicted.rawValue)
            return
        }

        let protocolEnabled = SCNetworkProtocolGetEnabled(target.proxyProtocol)
        var updated = (SCNetworkProtocolGetConfiguration(target.proxyProtocol) as? [String: Any])
            ?? (protocolEnabled ? nil : [:])
            ?? [:]
        updated[kSCPropNetProxiesHTTPProxy as String] = trimmedHTTP
        updated[kSCPropNetProxiesHTTPPort as String] = httpPort
        updated[kSCPropNetProxiesHTTPSProxy as String] = trimmedHTTPS
        updated[kSCPropNetProxiesHTTPSPort as String] = httpsPort

        guard SCNetworkProtocolSetConfiguration(target.proxyProtocol, updated as CFDictionary),
              SCPreferencesCommitChanges(prefs),
              SCPreferencesApplyChanges(prefs) else {
            reply(ProxyHelperResultCode.failedBeforeCommit.rawValue)
            return
        }
        reply(ProxyHelperResultCode.succeeded.rawValue)
    }

    private func resolveTarget(store: SCDynamicStore,
                               prefs: SCPreferences,
                               expectedLocationID: String,
                               expectedServiceID: String) -> (proxyProtocol: SCNetworkProtocol, Void)? {
        guard primaryServiceID(in: store) == expectedServiceID,
              let location = SCNetworkSetCopyCurrent(prefs),
              (SCNetworkSetGetSetID(location) as String?) == expectedLocationID,
              let services = SCNetworkSetCopyServices(location) as? [SCNetworkService],
              let service = services.first(where: { (SCNetworkServiceGetServiceID($0) as String?) == expectedServiceID }),
              SCNetworkServiceGetEnabled(service),
              let proxy = SCNetworkServiceCopyProtocol(service, kSCNetworkProtocolTypeProxies) else {
            return nil
        }
        return (proxy, ())
    }

    private func primaryServiceID(in store: SCDynamicStore) -> String? {
        let keys = ["State:/Network/Global/IPv4", "State:/Network/Global/IPv6"]
        guard let values = SCDynamicStoreCopyMultiple(store, keys as CFArray, nil) as? [String: Any] else {
            return nil
        }
        let ids = Set(keys.compactMap {
            (values[$0] as? [String: Any])?[kSCDynamicStorePropNetPrimaryService as String] as? String
        })
        return ids.count == 1 ? ids.first : nil
    }

    private func readFlag(_ key: CFString, in configuration: [String: Any], protocolEnabled: Bool) -> Bool? {
        if !protocolEnabled { return false }
        guard let value = configuration[key as String] else { return false }
        guard let number = value as? NSNumber else { return nil }
        if number == 0 { return false }
        if number == 1 { return true }
        return nil
    }

    private func hasCompleteEndpoints(in configuration: [String: Any]) -> Bool {
        func complete(_ hostKey: CFString, _ portKey: CFString) -> Bool {
            guard let raw = configuration[hostKey as String] as? String,
                  !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  let port = configuration[portKey as String] as? NSNumber else {
                return false
            }
            return (1...65535).contains(port.intValue)
        }
        return complete(kSCPropNetProxiesHTTPProxy, kSCPropNetProxiesHTTPPort)
            && complete(kSCPropNetProxiesHTTPSProxy, kSCPropNetProxiesHTTPSPort)
    }
}

@main
struct ProxyHelperMain {
    static func main() {
        let service = ProxyHelperService()
        let listener = NSXPCListener(machServiceName: ProxyHelperConstants.machServiceName)
        listener.delegate = service
        listener.resume()
        RunLoop.main.run()
    }
}
