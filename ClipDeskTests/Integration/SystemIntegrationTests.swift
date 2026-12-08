import AppKit
import Carbon
import XCTest
@testable import ClipDesk

final class SystemIntegrationTests: XCTestCase {
    @MainActor
    private final class FakeShortcut: ShortcutBackend {
        var occupied: ShortcutBinding?
        var failingRelease: UInt32?
        var registrations: [UInt32: ShortcutBinding] = [:]

        func register(_ binding: ShortcutBinding, id: UInt32) throws {
            if occupied == binding { throw ShortcutFailure.registration(Int32(eventHotKeyExistsErr)) }
            registrations[id] = binding
        }

        func unregister(id: UInt32) throws {
            if failingRelease == id { throw ShortcutFailure.registration(-1) }
            registrations[id] = nil
        }
    }

    @MainActor
    private final class FakeLogin: LoginItemBackend {
        var status: LoginItemStatus = .disabled
        var fail = false
        var settingsOpened = false

        func register() throws {
            if fail { throw CocoaError(.featureUnsupported) }
            status = .needsApproval
        }

        func unregister() throws {
            if fail { throw CocoaError(.featureUnsupported) }
            status = .disabled
        }

        func openSettings() { settingsOpened = true }
    }

    @MainActor
    private final class TestDate {
        var value = Date()
    }

    @MainActor
    private final class FixtureBoard: ClipboardBoard {
        var changeCount = 1
        var reads = 0

        func types(maxItems: Int) -> [Set<String>]? {
            reads += 1
            return [["public.utf8-plain-text"]]
        }

        func data(for type: String, item: Int) -> Data? { Data("simulated change".utf8) }
        func write(_ payload: ClipboardPayload) throws -> Int { changeCount += 1; return changeCount }
    }

    @MainActor
    func testShortcutRollbackAndPersistence() throws {
        let name = "clipdesk.test.hotkey." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let backend = FakeShortcut()
        let shortcut = GlobalShortcut(defaults: defaults, backend: backend)
        let initial = shortcut.binding
        let proposed = ShortcutBinding(keyCode: UInt32(kVK_ANSI_P), modifiers: UInt32(controlKey | optionKey))
        shortcut.start()
        XCTAssertEqual(Array(backend.registrations.values), [initial])
        backend.occupied = proposed
        shortcut.configure(proposed, enabled: true)
        XCTAssertEqual(shortcut.binding, initial)
        XCTAssertTrue(shortcut.active)
        XCTAssertEqual(shortcut.failure, .registration(Int32(eventHotKeyExistsErr)))

        backend.occupied = nil
        let registeredID = try XCTUnwrap(backend.registrations.keys.first)
        backend.failingRelease = registeredID
        shortcut.configure(proposed, enabled: true)
        XCTAssertEqual(backend.registrations, [registeredID: initial])
        XCTAssertEqual(shortcut.binding, initial)
        backend.failingRelease = nil
        shortcut.configure(proposed, enabled: true)
        XCTAssertEqual(Array(backend.registrations.values), [proposed])
        shortcut.configure(proposed, enabled: false)
        XCTAssertTrue(backend.registrations.isEmpty)
        let relaunched = GlobalShortcut(defaults: defaults, backend: FakeShortcut())
        relaunched.start()
        XCTAssertEqual(relaunched.binding, proposed)
        XCTAssertFalse(relaunched.active)
        relaunched.configure(.init(keyCode: 49, modifiers: 0), enabled: true)
        XCTAssertEqual(relaunched.failure, .invalid)
        XCTAssertFalse(relaunched.enabled)
    }

    @MainActor
    func testRealHIToolboxExclusiveRejectsDuplicateAndReleasesRegistration() throws {
        let first = CarbonShortcutBackend()
        let second = CarbonShortcutBackend()
        let mask = UInt32(controlKey | optionKey | shiftKey)
        var found: ShortcutBinding?
        for option in ShortcutBinding.choices.reversed() {
            let candidate = ShortcutBinding(keyCode: option.code, modifiers: mask)
            do { try first.register(candidate, id: 1000); found = candidate; break }
            catch ShortcutFailure.registration { continue }
        }
        guard let binding = found else { throw XCTSkip("No fixture shortcut available in this macOS session.") }
        defer {
            do { try first.unregister(id: 1000); try second.unregister(id: 2000) }
            catch { XCTFail("Fixture shortcut could not be unregistered") }
        }
        XCTAssertThrowsError(try second.register(binding, id: 2000))
        try first.unregister(id: 1000)
        try second.register(binding, id: 2000)
        try second.unregister(id: 2000)
    }

    @MainActor
    func testLoginStatusComesFromServiceAndErrorDoesNotChangeSwitch() {
        let backend = FakeLogin()
        let login = LoginItem(backend: backend)
        login.refresh()
        XCTAssertEqual(login.status, .disabled)
        login.setEnabled(true)
        XCTAssertEqual(login.status, .needsApproval)
        login.openSettings()
        XCTAssertTrue(backend.settingsOpened)
        backend.status = .enabled
        login.refresh()
        XCTAssertEqual(login.status, .enabled)
        backend.fail = true
        login.setEnabled(false)
        XCTAssertTrue(login.operationFailed)
        XCTAssertEqual(login.status, .enabled)
        backend.fail = false
        login.setEnabled(false)
        XCTAssertEqual(login.status, .disabled)

        // Read the platform state without changing the current user's login items.
        let actual = LoginItem(backend: SystemLoginItem())
        actual.refresh()
        XCTAssertEqual(actual.status, SystemLoginItem().status)
    }

    @MainActor
    func testTimedPauseWakeAndSessionSwitchDoNotReplayClipboard() async throws {
        let name = "clipdesk.test.session." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let clock = TestDate()
        let board = FixtureBoard()
        let repository = try await LocalRepository.open(at: .memory, keychain: MemoryKeychain())
        let coordinator = AppCoordinator(defaults: defaults, openStore: { _ in repository },
                                         now: { clock.value }, makeClipboard: { board },
                                         inspectPermission: { .allowed })
        coordinator.start()
        coordinator.choose(.history)
        await coordinator.prepareStorageIfNeeded()?.value
        coordinator.checkPermission()
        coordinator.startCapture(allowUnknownSource: true)
        XCTAssertTrue(coordinator.isCapturing)
        coordinator.setPause(minutes: 15)
        XCTAssertFalse(coordinator.isCapturing)
        XCTAssertTrue(coordinator.isPaused)
        coordinator.suspendSession(.display)
        coordinator.suspendSession(.inactive)
        board.changeCount += 1
        clock.value.addTimeInterval(901)
        coordinator.resumeSession(.display)
        XCTAssertEqual(coordinator.monitoringReadiness, .sessionInactive)
        coordinator.resumeSession(.inactive)
        XCTAssertFalse(coordinator.isPaused)
        XCTAssertFalse(coordinator.isCapturing)
        coordinator.checkPermission()
        coordinator.startCapture(allowUnknownSource: true)
        try await Task.sleep(for: .milliseconds(650))
        XCTAssertEqual(board.reads, 0)
        coordinator.setPaused(true)
        coordinator.suspendSession(.sleep)
        coordinator.resumeSession(.sleep)
        XCTAssertTrue(coordinator.isPaused)
        XCTAssertFalse(coordinator.isCapturing)
        coordinator.stop()
    }

    @MainActor
    func testAutomaticCapturePersistsAndRespectsSessionPermissionAndPause() async throws {
        let name = "clipdesk.test.automatic." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let board = FixtureBoard()
        let repository = try await LocalRepository.open(at: .memory, keychain: MemoryKeychain())
        var permission = AppCoordinator.Permission.allowed
        func makeCoordinator() -> AppCoordinator {
            AppCoordinator(defaults: defaults, openStore: { _ in repository }, makeClipboard: { board },
                           inspectPermission: { permission })
        }
        let first = makeCoordinator()
        first.start()
        first.choose(.history)
        await first.prepareStorageIfNeeded()?.value
        XCTAssertFalse(first.isCapturing)
        first.setAutomaticCapture(true)
        XCTAssertTrue(first.isCapturing)
        first.stop()

        let restarted = makeCoordinator()
        restarted.start()
        defer { restarted.stop() }
        await restarted.prepareStorageIfNeeded()?.value
        XCTAssertTrue(restarted.isCapturing)
        restarted.suspendSession(.sleep)
        restarted.suspendSession(.inactive)
        board.changeCount += 1
        restarted.resumeSession(.sleep)
        XCTAssertFalse(restarted.isCapturing)
        permission = .denied
        restarted.resumeSession(.inactive)
        XCTAssertFalse(restarted.isCapturing)
        XCTAssertEqual(restarted.permission, .denied)

        permission = .allowed
        restarted.checkPermission()
        XCTAssertTrue(restarted.isCapturing)
        try await Task.sleep(for: .milliseconds(650))
        XCTAssertEqual(board.reads, 0)
        restarted.setPaused(true)
        restarted.suspendSession(.display)
        restarted.resumeSession(.display)
        XCTAssertFalse(restarted.isCapturing)
        restarted.setPaused(false)
        XCTAssertTrue(restarted.isCapturing)
        restarted.choose(.collectionsOnly)
        XCTAssertFalse(restarted.automaticCapture)
        XCTAssertFalse(makeCoordinator().automaticCapture)
    }

    @MainActor
    func testStorageSettingsConfirmedCountAndExclusionsAreEncrypted() async throws {
        let directory = try directory()
        defer { remove(directory) }
        let path = directory.appendingPathComponent("History.store")
        let keychain = MemoryKeychain()
        let repository = try await LocalRepository.open(at: .file(path), keychain: keychain)
        let older = Date().addingTimeInterval(-2 * 86_400)
        let payload = ClipboardPayload(items: [[.init(type: "public.utf8-plain-text", data: Data("fixture".utf8))]])
        try await repository.capture(payload, at: older)
        let limits = HistoryPreferences(days: 1, count: 100, quotaMiB: 100).limits
        let count = try await repository.historyRemovalCount(for: limits)
        XCTAssertEqual(count, 1)
        do {
            try await repository.applyHistoryLimits(limits, expectedCount: 0)
            XCTFail("Applied destructive change without matching count")
        } catch { XCTAssertEqual(error as? StorageFailure, .historyChanged) }
        let preserved = try await repository.recentHistory()
        XCTAssertEqual(preserved.count, 1)
        try await repository.applyHistoryLimits(limits, expectedCount: count)
        let pruned = try await repository.recentHistory()
        XCTAssertTrue(pruned.isEmpty)

        let marker = "example.synthetic.private-application"
        try await repository.saveExcludedApplications([marker])
        let reopened = try await LocalRepository.open(at: .file(path), keychain: keychain)
        let exclusions = try await reopened.excludedApplications()
        XCTAssertEqual(exclusions, [marker])
        for url in try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.isRegularFileKey]) {
            guard try url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else { continue }
            XCTAssertNil(try Data(contentsOf: url).range(of: Data(marker.utf8)))
        }
        let filter = PrivacyPolicy(additionalExcludedBundleIDs: exclusions, allowsUnknownSource: true, sensitiveHeuristics: false)
        XCTAssertEqual(filter.rejectMetadata(types: [], sourceBundleID: marker, permissionDenied: false), .excludedApplication)
        XCTAssertEqual(filter.rejectMetadata(types: ["org.nspasteboard.ConcealedType"], sourceBundleID: nil,
                                             permissionDenied: false), .protectedMarker)
        XCTAssertEqual(filter.rejectMetadata(types: [], sourceBundleID: nil, permissionDenied: true), .permissionDenied)
        XCTAssertNil(filter.rejectText("OTP: 123456"))
    }

    @MainActor
    func testResetRemovesDatabaseAssetsAndKeyAndDoesNotTouchClipboard() async throws {
        let directory = try directory()
        defer { remove(directory) }
        let name = "clipdesk.test.reset." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        board.clearContents()
        XCTAssertTrue(board.setString("fixture tetap di clipboard", forType: .string))
        let token = board.changeCount
        let url = directory.appendingPathComponent("Reset.store")
        let location = LocalRepository.Location.file(url)
        let keychain = MemoryKeychain()
        let repository = try await LocalRepository.open(at: location, keychain: keychain)
        try await repository.saveDraft(.init(title: "Fixture", text: "Koleksi sintetis"))
        try await repository.saveFolder(name: "Folder sintetis")
        try await repository.saveExcludedApplications(["example.synthetic.exclusion"])
        let unrelated = directory.appendingPathComponent("other.txt")
        try Data([5]).write(to: unrelated)
        try FileManager.default.createSymbolicLink(
            at: url.appendingPathExtension("assets").appendingPathComponent("external"), withDestinationURL: unrelated
        )
        let coordinator = AppCoordinator(defaults: defaults, openStore: { _ in repository },
                                         eraseStore: { try await LocalRepository.erase(at: location, keychain: keychain) },
                                         makeClipboard: { SystemClipboardBoard(pasteboard: board) },
                                         inspectPermission: { .allowed })
        coordinator.start()
        coordinator.panelOpened()
        coordinator.choose(.history)
        await coordinator.prepareStorageIfNeeded()?.value
        coordinator.workspaceHasUnsavedChanges = true
        XCTAssertNil(coordinator.clearAllConfirmed())
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
        coordinator.workspaceHasUnsavedChanges = false
        let reset = try XCTUnwrap(coordinator.clearAllConfirmed())
        await reset.value
        XCTAssertEqual(coordinator.consent, .undecided)
        XCTAssertEqual(coordinator.security, .unchecked)
        XCTAssertNil(try keychain.read())
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.appendingPathExtension("assets").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: unrelated.path))
        XCTAssertEqual(board.changeCount, token)
        XCTAssertEqual(board.string(forType: .string), "fixture tetap di clipboard")
        do {
            _ = try await repository.saveDraft(.init(title: "Sesudah reset", text: "tidak boleh masuk"))
            XCTFail("Retired repository wrote after reset")
        } catch { XCTAssertEqual(error as? ResetFailure, .incomplete) }
        let fresh = try await LocalRepository.open(at: location, keychain: keychain)
        let empty = try await fresh.folders()
        XCTAssertEqual(empty, [.init(id: nil, name: "Umum", count: 0)])
    }

    func testRealKeychainDeletionUsesOnlyItsFixtureAccount() throws {
        let service = "clipdesk.phase5.reset-fixture"
        let first = KeychainService(service: service, account: UUID().uuidString)
        let second = KeychainService(service: service, account: UUID().uuidString)
        defer {
            do { try first.delete(); try second.delete() }
            catch { XCTFail("Isolated fixture Keychain cleanup failed") }
        }
        let fixture = KeyMaterial().encoded
        XCTAssertTrue(try first.insert(fixture))
        XCTAssertTrue(try second.insert(fixture))
        try first.delete()
        XCTAssertNil(try first.read())
        XCTAssertEqual(try second.read(), fixture)
        try first.delete() // A retry after partial reset remains safe.
    }

    @MainActor
    func testInterruptedResetBlocksReopenAndCanRetry() async throws {
        let directory = try directory()
        defer { remove(directory) }
        let url = directory.appendingPathComponent("Interrupted.store")
        let location = LocalRepository.Location.file(url)
        let keychain = MemoryKeychain()
        let repository = try await LocalRepository.open(at: location, keychain: keychain)
        try await repository.saveDraft(.init(title: "Fixture", text: "Interrupted"))
        await repository.retire()
        keychain.setDeletionFailure(true)
        do {
            try await LocalRepository.erase(at: location, keychain: keychain)
            XCTFail("Reset completed despite Keychain failure")
        } catch { XCTAssertEqual(error as? SecurityFailure, .keychainUnavailable(-34018)) }
        XCTAssertTrue(FileManager.default.fileExists(atPath: LocalRepository.resetMarker(for: url).path))
        do {
            _ = try await LocalRepository.open(at: location, keychain: keychain)
            XCTFail("An interrupted reset was opened as a new store")
        } catch { XCTAssertEqual(error as? ResetFailure, .incomplete) }
        keychain.setDeletionFailure(false)
        try await LocalRepository.erase(at: location, keychain: keychain)
        XCTAssertNil(try keychain.read())
        XCTAssertFalse(FileManager.default.fileExists(atPath: LocalRepository.resetMarker(for: url).path))
    }

    private func directory() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
        return url
    }

    private func remove(_ url: URL) {
        do { try FileManager.default.removeItem(at: url) } catch { XCTFail("Fixture cleanup failed") }
    }
}

@MainActor
final class NetworkSimulationTests: XCTestCase {
    private func setup(_ service: any NetworkSimulationService) throws -> (NetworkSwitcher, UserDefaults, String) {
        let name = "clipdesk.network.fixture." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        return (NetworkSwitcher(defaults: defaults, service: service), defaults, name)
    }

    private var profiles: NetworkProfiles {
        NetworkProfiles(work: NetworkProfileDraft(ssid: "Fixture Work",
                                                  http: .init(enabled: true, host: "proxy.example", port: "8080")),
                        general: NetworkProfileDraft(ssid: "Fixture General"))
    }

    func testOptInValidationPersistenceAndVerifiedToggle() async throws {
        let service = MockNetworkService()
        let (network, defaults, name) = try setup(service)
        defer { defaults.removePersistentDomain(forName: name) }
        await network.select(.work)
        XCTAssertFalse(network.enabled)
        XCTAssertNil(network.observed)
        network.setEnabled(true)
        network.setMode(.simulation)

        var invalid = profiles
        invalid.work.http.host = "https://user:password@proxy.example"
        XCTAssertThrowsError(try network.save(invalid)) { XCTAssertEqual($0 as? NetworkIssue, .invalidProxy) }
        invalid = profiles
        invalid.general.ssid = invalid.work.ssid
        XCTAssertThrowsError(try network.save(invalid)) { XCTAssertEqual($0 as? NetworkIssue, .duplicateSSID) }
        try network.save(profiles)
        await network.refresh()
        XCTAssertNil(network.verifiedMode)
        await network.select(.work)
        XCTAssertNil(network.verifiedMode)

        await network.initializeSimulation()
        XCTAssertEqual(network.verifiedMode, .general)
        await network.select(.work)
        XCTAssertEqual(network.verifiedMode, .work)
        let applied = try await service.read()
        XCTAssertEqual(applied.profile?.http?.port, 8080)
        await network.select(.work)
        let unchanged = try await service.read()
        XCTAssertEqual(unchanged, applied)
        await network.restoreBackup()
        XCTAssertEqual(network.verifiedMode, .general)
        network.setEnabled(false)
        XCTAssertNil(network.observed)
        let reopened = NetworkSwitcher(defaults: defaults, service: service)
        XCTAssertEqual(reopened.profiles, profiles)
        XCTAssertFalse(reopened.enabled)
    }

    func testUnrecognizedProfileIsNeverOverwrittenAndDisabledProxyIsNotStored() async throws {
        let service = FailingNetworkSimulation()
        let (network, defaults, name) = try setup(service)
        defer { defaults.removePersistentDomain(forName: name) }
        network.setEnabled(true)
        network.setMode(.simulation)
        var drafts = profiles
        drafts.general.http.host = "unused-proxy.example"
        drafts.general.http.port = "9876"
        try network.save(drafts)
        let data = try XCTUnwrap(defaults.data(forKey: "networkSwitcher.profiles"))
        XCTAssertNil(String(decoding: data, as: UTF8.self).range(of: "unused-proxy.example"))
        XCTAssertEqual(network.profiles.general.http, NetworkProxyDraft())
        await network.initializeSimulation()

        let external = NetworkSnapshot(profile: .init(ssid: "Fixture External", http: nil, https: nil))
        service.current = external
        await network.select(.work)
        XCTAssertEqual(network.issue, .changed)
        XCTAssertNil(network.verifiedMode)
        XCTAssertEqual(service.current, external)
        XCTAssertEqual(service.switchAttempts, 1)
    }

    func testBackupFailureLeavesProfileIntactAndVerificationFailureRollsBack() async throws {
        let service = FailingNetworkSimulation()
        let (network, defaults, name) = try setup(service)
        defer { defaults.removePersistentDomain(forName: name) }
        network.setEnabled(true)
        network.setMode(.simulation)
        try network.save(profiles)
        await network.initializeSimulation()
        let initial = service.current

        service.failBackup = true
        await network.select(.work)
        XCTAssertEqual(network.issue, .backupFailed)
        XCTAssertEqual(service.current, initial)

        service.failBackup = false
        service.onBackup = { [weak network] in await network?.select(.general) }
        service.failVerification = true
        await network.select(.work)
        XCTAssertEqual(network.issue, .rolledBack)
        XCTAssertEqual(network.verifiedMode, .general)
        XCTAssertEqual(service.switchAttempts, 2)

        service.failVerification = true
        service.externalChange = true
        await network.select(.work)
        XCTAssertEqual(network.activity, .recoveryRequired)
        XCTAssertNil(network.verifiedMode)
        XCTAssertNil(service.current.profile)
    }
}

@MainActor
private final class FailingNetworkSimulation: NetworkSimulationService {
    var current = NetworkSnapshot(profile: nil)
    var failBackup = false
    var failVerification = false
    var externalChange = false
    var onBackup: (() async -> Void)?
    private(set) var switchAttempts = 0
    private var failNextRead = false

    func read() async throws -> NetworkSnapshot {
        if failNextRead {
            failNextRead = false
            throw NetworkIssue.verificationFailed
        }
        return current
    }

    func backup(_ snapshot: NetworkSnapshot) async throws {
        if failBackup { throw NetworkIssue.backupFailed }
        await onBackup?()
    }

    func switchProfile(_ profile: NetworkProfile, expected: NetworkSnapshot) async throws -> NetworkSnapshot {
        guard current == expected else { throw NetworkIssue.changed }
        switchAttempts += 1
        let receipt = NetworkSnapshot(profile: profile)
        current = externalChange ? NetworkSnapshot(profile: nil) : receipt
        failNextRead = failVerification
        return receipt
    }

    func restore(_ snapshot: NetworkSnapshot, expected: NetworkSnapshot) async throws {
        guard current == expected else { throw NetworkIssue.changed }
        current = NetworkSnapshot(profile: snapshot.profile)
    }
}

@MainActor
final class AssistedNetworkTests: XCTestCase {
    private actor ProxyFixture {
        var reads = 0

        func read() -> AssistedProxyStatus {
            reads += 1
            return AssistedProxyStatus(flags: [
                "HTTPEnable": 1, "HTTPSEnable": 0, "ProxyAutoConfigEnable": 3,
                "HTTPProxy": "proxy.example"
            ])
        }
    }

    func testSleepInvalidationDiscardsAnInFlightProxyReading() async throws {
        let name = "clipdesk.test.proxy-invalidation." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let started = expectation(description: "Read started")
        let network = NetworkSwitcher(defaults: defaults, readProxyStatus: {
            started.fulfill()
            try? await Task.sleep(for: .milliseconds(150))
            return AssistedProxyStatus(flags: ["HTTPEnable": 1])
        })
        network.setEnabled(true)
        let read = Task { await network.checkProxyStatus() }
        await fulfillment(of: [started], timeout: 2)
        network.invalidateProxyStatus()
        await read.value
        XCTAssertNil(network.proxyStatus)
        XCTAssertNil(network.proxyCheckedAt)
    }

    func testApprovedShortcutOnlyOpensFromExplicitAssistedAction() throws {
        let name = "clipdesk.test.approved-shortcut." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        var requests: [URL] = []
        let network = NetworkSwitcher(defaults: defaults, openShortcutURL: {
            requests.append($0)
            return true
        })
        XCTAssertFalse(network.runApprovedShortcut())
        network.setEnabled(true)
        XCTAssertFalse(network.saveActions(work: "A", personal: "a"))
        XCTAssertFalse(network.saveActions(work: "A", personal: ""))
        XCTAssertTrue(network.saveActions(work: "A", personal: "B"))
        XCTAssertTrue(requests.isEmpty)
        XCTAssertTrue(network.runMode(.work))
        XCTAssertTrue(network.workSelected)
        XCTAssertTrue(network.runMode(.personal))
        XCTAssertFalse(network.workSelected)
        XCTAssertEqual(requests.map { $0.query }, ["name=A", "name=B"])
        requests.removeAll()
        XCTAssertTrue(network.saveActions(work: "", personal: ""))
        XCTAssertFalse(network.runMode(.work))
        XCTAssertNil(network.requestedAction)
        XCTAssertFalse(network.saveApprovedShortcutName("Dua\nbaris"))
        XCTAssertTrue(network.saveApprovedShortcutName("  Jaringan & Uji  "))
        XCTAssertTrue(requests.isEmpty)
        XCTAssertTrue(network.runApprovedShortcut())
        let url = try XCTUnwrap(requests.first)
        let components = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false))
        XCTAssertEqual(components.scheme, "shortcuts")
        XCTAssertEqual(components.host, "run-shortcut")
        XCTAssertEqual(components.queryItems, [URLQueryItem(name: "name", value: "Jaringan & Uji")])
        XCTAssertNil(network.verifiedMode)

        network.setMode(.simulation)
        XCTAssertFalse(network.runApprovedShortcut())
        network.setMode(.assisted)
        XCTAssertTrue(network.saveApprovedShortcutName(""))
        XCTAssertFalse(network.runApprovedShortcut())
        XCTAssertEqual(requests.count, 1)
    }

    func testAssistedChecksAreExplicitAndNeverSetVerifiedMode() async throws {
        let name = "clipdesk.test.assisted." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let fixture = ProxyFixture()
        var opened = 0
        let network = NetworkSwitcher(defaults: defaults, openSystemSettings: {
            opened += 1
            return true
        }, readProxyStatus: { await fixture.read() })

        XCTAssertEqual(network.mode, .assisted)
        await network.checkProxyStatus()
        XCTAssertFalse(network.openAssistedSettings())
        network.setEnabled(true)
        await network.refresh()
        let startupReads = await fixture.reads
        XCTAssertEqual(startupReads, 0)
        XCTAssertEqual(opened, 0)
        await network.checkProxyStatus()
        XCTAssertEqual(network.proxyStatus?.http, true)
        XCTAssertEqual(network.proxyStatus?.https, false)
        XCTAssertNil(network.proxyStatus?.automaticConfiguration)
        XCTAssertNil(network.proxyStatus?.autoDiscovery)
        XCTAssertNotNil(network.proxyCheckedAt)
        XCTAssertNil(network.verifiedMode)

        XCTAssertTrue(network.openAssistedSettings())
        XCTAssertEqual(opened, 1)
        XCTAssertNil(network.proxyCheckedAt)
        network.setMode(.simulation)
        await network.checkProxyStatus()
        XCTAssertFalse(network.openAssistedSettings())
        let finalReads = await fixture.reads
        XCTAssertEqual(finalReads, 1)
        XCTAssertEqual(NetworkSwitcher(defaults: defaults).mode, .simulation)
    }
}
