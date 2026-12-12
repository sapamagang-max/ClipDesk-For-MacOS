import Foundation

enum ProxyHelperConstants {
    static let machServiceName = "com.syaifullohrohmat.clipdesk.proxyhelper"
    static let daemonPlistName = "com.syaifullohrohmat.clipdesk.proxyhelper.plist"
    static let systemDaemonPlistPath = "/Library/LaunchDaemons/com.syaifullohrohmat.clipdesk.proxyhelper.plist"
    static let systemHelperBinaryPath = "/Library/PrivilegedHelperTools/com.syaifullohrohmat.clipdesk.proxyhelper"
    static let installedAppHelperPath = "/Applications/ClipDesk.app/Contents/MacOS/ClipDeskProxyHelper"
    static let clientBundleIdentifier = "com.syaifullohrohmat.clipdesk"
    static let teamIdentifier = "K24Y8VJ2X8"
}

enum ProxyHelperResultCode: Int {
    case succeeded = 0
    case conflicted = 1
    case incompleteEndpoints = 2
    case failedBeforeCommit = 3
    case commitSucceededApplyFailed = 4
    case invalidRequest = 5
}

enum ProxyHelperWiFiResultCode: Int {
    case succeeded = 0
    case notInRange = 1
    case failed = 2
    case invalidRequest = 3
    case permissionDenied = 4
}

@objc(ClipDeskProxyHelperProtocol)
protocol ClipDeskProxyHelperProtocol {
    func ping(withReply reply: @escaping (Bool) -> Void)

    func setProxyFlags(enable: Bool,
                       expectedLocationID: String,
                       expectedServiceID: String,
                       expectedHTTP: Bool,
                       expectedHTTPS: Bool,
                       withReply reply: @escaping (Int, Data?, Bool) -> Void)

    func restoreProxyConfiguration(expectedLocationID: String,
                                   expectedServiceID: String,
                                   expectedTargetHTTP: Bool,
                                   expectedTargetHTTPS: Bool,
                                   previousConfigurationData: Data,
                                   previousProtocolEnabled: Bool,
                                   withReply reply: @escaping (Bool) -> Void)

    func setProxyEndpoints(httpHost: String,
                           httpPort: Int,
                           httpsHost: String,
                           httpsPort: Int,
                           expectedLocationID: String,
                           expectedServiceID: String,
                           withReply reply: @escaping (Int) -> Void)

    func switchWiFiNetwork(interfaceName: String,
                           ssid: String,
                           withReply reply: @escaping (Int) -> Void)
}
