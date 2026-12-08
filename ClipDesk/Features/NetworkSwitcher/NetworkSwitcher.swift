import Foundation
import Observation
import SystemConfiguration

enum NetworkMode: String, Codable, CaseIterable, Identifiable {
    case work, general
    var id: Self { self }
    var title: String { self == .work ? "Kerja" : "Umum" }
}

struct NetworkProxyDraft: Codable, Equatable {
    var enabled = false
    var host = ""
    var port = ""

    func validated() throws -> NetworkProxy? {
        guard enabled else { return nil }
        let labels = host.split(separator: ".", omittingEmptySubsequences: false)
        guard host.utf8.count <= 253, labels.allSatisfy({ label in
            !label.isEmpty && label.utf8.count <= 63 && label.first != "-" && label.last != "-" &&
                label.utf8.allSatisfy { (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || $0 == 45 }
        }), let number = Int(port), (1...65_535).contains(number) else {
            throw NetworkIssue.invalidProxy
        }
        return NetworkProxy(host: host.lowercased(), port: number)
    }
}

struct NetworkProfileDraft: Codable, Equatable {
    var ssid = ""
    var http = NetworkProxyDraft()
    var https = NetworkProxyDraft()

    func validated() throws -> NetworkProfile {
        guard !ssid.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, ssid.utf8.count <= 32,
              ssid.rangeOfCharacter(from: .controlCharacters) == nil else { throw NetworkIssue.invalidSSID }
        return try NetworkProfile(ssid: ssid, http: http.validated(), https: https.validated())
    }
}

struct NetworkProfiles: Codable, Equatable {
    var work = NetworkProfileDraft()
    var general = NetworkProfileDraft()

    func validated() throws -> [NetworkMode: NetworkProfile] {
        let workProfile = try work.validated()
        let generalProfile = try general.validated()
        guard workProfile.ssid != generalProfile.ssid else { throw NetworkIssue.duplicateSSID }
        return [.work: workProfile, .general: generalProfile]
    }
}

struct NetworkProxy: Equatable {
    let host: String
    let port: Int
}

struct NetworkProfile: Equatable {
    let ssid: String
    let http: NetworkProxy?
    let https: NetworkProxy?
}

struct NetworkSnapshot: Equatable {
    let profile: NetworkProfile?
    let revision: UUID

    init(profile: NetworkProfile?, revision: UUID = UUID()) {
        self.profile = profile
        self.revision = revision
    }
}

enum NetworkIssue: Error, Equatable {
    case invalidSSID, invalidProxy, duplicateSSID, unavailable, backupFailed, changed, verificationFailed, rolledBack
    var message: String {
        switch self {
        case .invalidSSID: "Isi SSID yang valid untuk kedua profil (maksimal 32 byte)."
        case .invalidProxy: "Gunakan hostname atau IPv4 dan port 1–65535 untuk proxy aktif."
        case .duplicateSSID: "Gunakan SSID yang berbeda untuk profil Kerja dan Umum."
        case .unavailable: "Status jaringan belum tersedia. Gunakan Pengaturan Sistem."
        case .backupFailed: "Backup simulasi gagal. Perpindahan dibatalkan."
        case .changed: "Kondisi jaringan berubah. Periksa melalui Pengaturan Sistem."
        case .verificationFailed: "Profil belum terverifikasi. Periksa melalui Pengaturan Sistem."
        case .rolledBack: "Verifikasi gagal. Profil simulasi sebelumnya sudah dipulihkan."
        }
    }
}

@MainActor
protocol NetworkSimulationService {
    func read() async throws -> NetworkSnapshot
    func backup(_ snapshot: NetworkSnapshot) async throws
    /// Both writes are conditional and atomic. Failure leaves the existing state intact.
    func switchProfile(_ profile: NetworkProfile, expected: NetworkSnapshot) async throws -> NetworkSnapshot
    func restore(_ snapshot: NetworkSnapshot, expected: NetworkSnapshot) async throws
}

@MainActor
final class MockNetworkService: NetworkSimulationService {
    private var current = NetworkSnapshot(profile: nil)
    private var backupSnapshot: NetworkSnapshot?

    func read() async throws -> NetworkSnapshot { current }

    func backup(_ snapshot: NetworkSnapshot) async throws {
        guard snapshot == current else { throw NetworkIssue.changed }
        backupSnapshot = snapshot
    }

    func switchProfile(_ profile: NetworkProfile, expected: NetworkSnapshot) async throws -> NetworkSnapshot {
        guard current == expected else { throw NetworkIssue.changed }
        current = NetworkSnapshot(profile: profile)
        return current
    }

    func restore(_ snapshot: NetworkSnapshot, expected: NetworkSnapshot) async throws {
        guard current == expected, backupSnapshot == snapshot else { throw NetworkIssue.changed }
        current = NetworkSnapshot(profile: snapshot.profile)
    }
}

@MainActor
@Observable
final class NetworkSwitcher {
    enum Activity: String {
        case idle, detecting = "Membaca", backingUp = "Membuat backup"
        case switching = "Mengalihkan simulasi", verifying = "Memverifikasi", restoring = "Memulihkan"
        case recoveryRequired = "Pemulihan diperlukan"
    }

    enum Mode: String, CaseIterable, Identifiable {
        case assisted, simulation
        var id: Self { self }
        var label: String { self == .assisted ? "Assisted" : "Simulasi" }
    }

    private static let shortcutNameKey = "networkSwitcher.approvedShortcutName"
    private static let modeKey = "networkSwitcher.mode"
    private static let enabledKey = "networkSwitcher.enabled"
    private static let profilesKey = "networkSwitcher.profiles"
    private let defaults: UserDefaults
    private let service: any NetworkSimulationService
    private let openShortcutURL: @MainActor (URL) -> Bool
    private let openSystemSettings: @MainActor () -> Bool
    private let readProxyStatus: @Sendable () async -> AssistedProxyStatus?
    enum Destination: String, CaseIterable {
        case work = "Kerja"
        case personal = "Santai"
    }
    private(set) var actions: [String: String]
    private(set) var approvedShortcutName: String
    private(set) var mode: Mode
    private(set) var proxyStatus: AssistedProxyStatus?
    private(set) var proxyCheckedAt: Date?
    private(set) var readingProxyStatus = false
    private var proxyStatusGeneration = UUID()

    private(set) var enabled: Bool
    private(set) var profiles: NetworkProfiles
    private(set) var observed: NetworkSnapshot?
    private(set) var desiredMode: NetworkMode?
    private(set) var activity: Activity = .idle
    private(set) var issue: NetworkIssue?
    private var recovery: (backup: NetworkSnapshot, receipt: NetworkSnapshot)?
    var hasBackup: Bool { recovery != nil }

    init(defaults: UserDefaults, service: any NetworkSimulationService = MockNetworkService(),
         openSystemSettings: @escaping @MainActor () -> Bool = { false },
         readProxyStatus: @escaping @Sendable () async -> AssistedProxyStatus? = { nil },
         openShortcutURL: @escaping @MainActor (URL) -> Bool = { _ in false }) {
        self.defaults = defaults
        self.service = service
        self.openSystemSettings = openSystemSettings
        self.readProxyStatus = readProxyStatus
        self.openShortcutURL = openShortcutURL
        self.actions = defaults.dictionary(forKey: "networkSwitcher.actions") as? [String: String] ?? [:]
        self.approvedShortcutName = defaults.string(forKey: Self.shortcutNameKey) ?? ""
        self.mode = defaults.string(forKey: Self.modeKey).flatMap(Mode.init(rawValue:)) ?? .assisted
        self.enabled = defaults.bool(forKey: Self.enabledKey)
        self.profiles = defaults.data(forKey: Self.profilesKey).flatMap {
            try? JSONDecoder().decode(NetworkProfiles.self, from: $0)
        } ?? NetworkProfiles()
    }

    var busy: Bool { readingProxyStatus || (activity != .idle && activity != .recoveryRequired) }

    func setMode(_ value: Mode) {
        guard enabled, !busy, value != mode else { return }
        mode = value
        defaults.set(value.rawValue, forKey: Self.modeKey)
        invalidateProxyStatus()
    }

    func invalidateProxyStatus() {
        proxyStatusGeneration = UUID()
        proxyStatus = nil
        proxyCheckedAt = nil
    }

    func saveApprovedShortcutName(_ value: String) -> Bool {
        guard enabled, mode == .assisted, !busy else { return false }
        let name = value.trimmingCharacters(in: .whitespaces)
        guard name.utf8.count <= 200, name.rangeOfCharacter(from: .controlCharacters) == nil else { return false }
        approvedShortcutName = name
        defaults.set(name, forKey: Self.shortcutNameKey)
        return true
    }

    private(set) var requestedAction: Destination?

    var workSelected: Bool {
        if let requestedAction { return requestedAction == .work }
        return proxyStatus?.http == true && proxyStatus?.https == true
    }

    func saveActions(work: String, personal: String) -> Bool {
        guard enabled, mode == .assisted, !busy else { return false }
        let names = [work, personal].map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        if names == ["", ""] {
            actions = [:]
        } else {
            guard names.allSatisfy({ !$0.isEmpty && $0.utf8.count <= 200 && $0.rangeOfCharacter(from: .controlCharacters) == nil }),
                  names[0].caseInsensitiveCompare(names[1]) != .orderedSame else { return false }
            actions = ["work": names[0], "personal": names[1]]
        }
        requestedAction = nil
        defaults.set(actions, forKey: "networkSwitcher.actions")
        return true
    }

    func runMode(_ target: Destination) -> Bool {
        guard let name = actions[target == .work ? "work" : "personal"] else { return false }
        guard launch(name) else { return false }
        requestedAction = target
        return true
    }

    func runApprovedShortcut() -> Bool {
        launch(approvedShortcutName)
    }

    private func launch(_ name: String) -> Bool {
        guard enabled, mode == .assisted, !busy, !name.isEmpty else { return false }
        var request = URLComponents()
        request.scheme = "shortcuts"
        request.host = "run-shortcut"
        request.queryItems = [URLQueryItem(name: "name", value: name)]
        guard let url = request.url else { return false }
        invalidateProxyStatus()
        return openShortcutURL(url)
    }

    func openAssistedSettings() -> Bool {
        guard enabled, mode == .assisted, !busy else { return false }
        invalidateProxyStatus()
        return openSystemSettings()
    }

    func checkProxyStatus() async {
        guard enabled, mode == .assisted, !busy else { return }
        let generation = proxyStatusGeneration
        readingProxyStatus = true
        defer { readingProxyStatus = false }
        let status = await readProxyStatus()
        guard !Task.isCancelled, generation == proxyStatusGeneration else { return }
        if status != nil { requestedAction = nil }
        proxyStatus = status
        proxyCheckedAt = .now
    }

    var verifiedMode: NetworkMode? {
        guard enabled, mode == .simulation, activity != .recoveryRequired, let profile = observed?.profile,
              let targets = try? profiles.validated() else { return nil }
        return NetworkMode.allCases.first { targets[$0] == profile }
    }

    func setEnabled(_ value: Bool) {
        guard !busy else { return }
        enabled = value
        defaults.set(value, forKey: Self.enabledKey)
        if !value {
            invalidateProxyStatus()
            observed = nil
            issue = nil
            activity = .idle
            recovery = nil
        }
    }

    func save(_ draft: NetworkProfiles) throws {
        guard enabled, mode == .simulation, !busy else { throw NetworkIssue.unavailable }
        _ = try draft.validated()
        var clean = draft
        if !clean.work.http.enabled { clean.work.http = NetworkProxyDraft() }
        if !clean.work.https.enabled { clean.work.https = NetworkProxyDraft() }
        if !clean.general.http.enabled { clean.general.http = NetworkProxyDraft() }
        if !clean.general.https.enabled { clean.general.https = NetworkProxyDraft() }
        defaults.set(try JSONEncoder().encode(clean), forKey: Self.profilesKey)
        profiles = clean
    }

    func refresh() async {
        guard enabled, mode == .simulation, activity == .idle else { return }
        activity = .detecting
        defer { activity = .idle }
        do {
            observed = try await service.read()
            issue = nil
        } catch {
            observed = nil
            issue = .unavailable
        }
    }

    func initializeSimulation() async { await select(.general, initializing: true) }

    func select(_ mode: NetworkMode, initializing: Bool = false) async {
        guard enabled, self.mode == .simulation, activity == .idle else { return }
        desiredMode = mode
        issue = nil
        activity = .detecting
        defer {
            desiredMode = nil
            if activity != .recoveryRequired { activity = .idle }
        }

        do {
            let targets = try profiles.validated()
            guard let target = targets[mode] else { throw NetworkIssue.unavailable }
            let before = try await service.read()
            observed = before
            if !initializing {
                guard let profile = before.profile else { throw NetworkIssue.unavailable }
                guard targets.values.contains(profile) else { throw NetworkIssue.changed }
            }
            guard before.profile != target else { return }
            activity = .backingUp
            do { try await service.backup(before) }
            catch { throw (error as? NetworkIssue) == .changed ? NetworkIssue.changed : .backupFailed }
            recovery = nil

            activity = .switching
            let receipt = try await service.switchProfile(target, expected: before)
            recovery = (before, receipt)
            activity = .verifying
            if let result = try? await service.read(), result == receipt, result.profile == target {
                observed = result
                return
            }
            await rollBack(before, expected: receipt)
        } catch {
            issue = error as? NetworkIssue ?? .unavailable
            if issue == .changed || issue == .unavailable { observed = nil }
        }
    }

    func restoreBackup() async {
        guard enabled, mode == .simulation, !busy, let recovery else { return }
        await rollBack(recovery.backup, expected: recovery.receipt)
        if activity == .restoring {
            activity = .idle
            issue = nil
        }
    }

    private func rollBack(_ snapshot: NetworkSnapshot, expected: NetworkSnapshot) async {
        activity = .restoring
        do {
            try await service.restore(snapshot, expected: expected)
            let restored = try await service.read()
            guard restored.profile == snapshot.profile else { throw NetworkIssue.verificationFailed }
            observed = restored
            recovery = nil
            issue = .rolledBack
        } catch {
            observed = nil
            activity = .recoveryRequired
            issue = .verificationFailed
        }
    }
}

struct AssistedProxyStatus: Equatable, Sendable {
    let http: Bool?
    let https: Bool?
    let automaticConfiguration: Bool?
    let autoDiscovery: Bool?

    init(flags: [String: Any]) {
        func flag(_ key: CFString) -> Bool? {
            guard let value = flags[key as String] as? NSNumber else { return nil }
            if value == 0 { return false }
            if value == 1 { return true }
            return nil
        }

        http = flag(kSCPropNetProxiesHTTPEnable)
        https = flag(kSCPropNetProxiesHTTPSEnable)
        automaticConfiguration = flag(kSCPropNetProxiesProxyAutoConfigEnable)
        autoDiscovery = flag(kSCPropNetProxiesProxyAutoDiscoveryEnable)
    }

    @concurrent
    static func read() async -> Self? {
        guard let flags = SCDynamicStoreCopyProxies(nil) as? [String: Any] else { return nil }
        return Self(flags: flags)
    }
}
