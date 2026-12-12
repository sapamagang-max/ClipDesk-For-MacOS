import AppKit
import Carbon
import SystemConfiguration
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
final class ProxySwitcherTests: XCTestCase {
    func testFlagsDistinguishEnabledDisabledMixedAndMalformed() throws {
        func status(_ configuration: [String: Any], protocolEnabled: Bool = true) throws -> ProxyStatus {
            ProxyStatus(flags: try XCTUnwrap(ProxyFlags(configuration: configuration, protocolEnabled: protocolEnabled)))
        }
        XCTAssertEqual(try status(["HTTPEnable": 1, "HTTPSEnable": 1]), .enabled)
        XCTAssertEqual(try status(["HTTPEnable": 1]), .mixed)
        XCTAssertEqual(try status(["HTTPSEnable": 1]), .mixed)
        XCTAssertEqual(try status([:]), .disabled)
        XCTAssertEqual(try status(["HTTPEnable": 1, "HTTPSEnable": 1], protocolEnabled: false), .disabled)
        XCTAssertNil(ProxyFlags(configuration: ["HTTPEnable": 2], protocolEnabled: true))
        XCTAssertNil(ProxyFlags(configuration: ["HTTPSEnable": "0"], protocolEnabled: true))
    }

    func testRefreshUsesCurrentSnapshotAndClearsOnExit() async throws {
        let name = "clipdesk.test.proxy-refresh." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let reader = ProxyReadFixture()
        let switcher = ProxySwitcher(defaults: defaults, read: { await reader.read() })
        await switcher.refresh()
        XCTAssertEqual(switcher.status, .unknown)

        switcher.setEnabled(true)
        await switcher.refresh()
        XCTAssertEqual(switcher.status, .disabled)
        await reader.update(.mixed)
        await switcher.refresh()
        XCTAssertEqual(switcher.status, .mixed)
        await reader.update(.permissionRequired)
        await switcher.refresh()
        XCTAssertEqual(switcher.status, .permissionRequired)
        await reader.update(.error)
        await switcher.refresh()
        XCTAssertEqual(switcher.status, .error)
        switcher.setEnabled(false)
        XCTAssertEqual(switcher.status, .unknown)
    }

    func testInvalidationDiscardsPendingSnapshot() async throws {
        let name = "clipdesk.test.proxy-invalidation." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let started = expectation(description: "Reader entered")
        let switcher = ProxySwitcher(defaults: defaults, read: {
            started.fulfill()
            try? await Task.sleep(for: .milliseconds(150))
            return .enabled
        })
        switcher.setEnabled(true)
        let pending = Task { await switcher.refresh() }
        await fulfillment(of: [started], timeout: 2)
        XCTAssertEqual(switcher.status, .updating)
        switcher.invalidate()
        await pending.value
        XCTAssertEqual(switcher.status, .unknown)
    }

    func testLegacyVisibilityMigratesWithoutDeletingSavedPreferences() throws {
        let name = "clipdesk.test.proxy-migration." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.set(true, forKey: "networkSwitcher.enabled")
        let switcher = ProxySwitcher(defaults: defaults)
        XCTAssertTrue(switcher.enabled)
        switcher.setEnabled(false)
        XCTAssertFalse(ProxySwitcher(defaults: defaults).enabled)
        XCTAssertTrue(defaults.bool(forKey: "networkSwitcher.enabled"))
    }

    func testNativeReaderRunsInSignedHostWithoutWritingSettings() async {
        let status = await SystemProxyReader.read()
        switch status {
        case .enabled, .disabled, .mixed:
            print("Proxy native read: current primary service resolved and flags recognized")
        case .permissionRequired:
            print("Proxy native read: permission required")
        case .unknown:
            print("Proxy native read: current primary service or proxy configuration unresolved")
        case .error:
            print("Proxy native read: SystemConfiguration error")
        case .updating, .applying:
            XCTFail("Native reader returned a UI-only state")
        case .recoveryRequired:
            XCTFail("Native reader returned a write-only recovery state")
        }
    }

    func testProxyConfigurationPatchPreservesNonFlagKeys() throws {
        let initial: [String: Any] = [
            "HTTPEnable": 0,
            "HTTPProxy": "proxy.example.invalid",
            "HTTPPort": 8080,
            "HTTPUser": "staff",
            "HTTPSEnable": 0,
            "HTTPSProxy": "proxy.example.invalid",
            "HTTPSPort": 8443,
            "HTTPSUser": "staff",
            "ExceptionsList": ["*.local", "169.254/16"],
            "ExcludeSimpleHostnames": 1,
            "ProxyAutoConfigEnable": 1,
            "ProxyAutoConfigURLString": "https://pac.example.invalid/proxy.pac",
            "ProxyAutoDiscoveryEnable": 1,
            "SOCKSEnable": 0
        ]

        let enabled = ProxyConfigurationPatch.applying(enable: true, to: initial)
        XCTAssertEqual(enabled["HTTPEnable"] as? Int, 1)
        XCTAssertEqual(enabled["HTTPSEnable"] as? Int, 1)
        XCTAssertEqual(enabled["HTTPProxy"] as? String, "proxy.example.invalid")
        XCTAssertEqual(enabled["HTTPPort"] as? Int, 8080)
        XCTAssertEqual(enabled["HTTPUser"] as? String, "staff")
        XCTAssertEqual(enabled["HTTPSProxy"] as? String, "proxy.example.invalid")
        XCTAssertEqual(enabled["HTTPSPort"] as? Int, 8443)
        XCTAssertEqual(enabled["HTTPSUser"] as? String, "staff")
        XCTAssertEqual(enabled["ExceptionsList"] as? [String], ["*.local", "169.254/16"])
        XCTAssertEqual(enabled["ExcludeSimpleHostnames"] as? Int, 1)
        XCTAssertEqual(enabled["ProxyAutoConfigEnable"] as? Int, 1)
        XCTAssertEqual(enabled["ProxyAutoConfigURLString"] as? String, "https://pac.example.invalid/proxy.pac")
        XCTAssertEqual(enabled["ProxyAutoDiscoveryEnable"] as? Int, 1)
        XCTAssertEqual(enabled["SOCKSEnable"] as? Int, 0)

        let disabled = ProxyConfigurationPatch.applying(enable: false, to: enabled)
        XCTAssertEqual(disabled["HTTPEnable"] as? Int, 0)
        XCTAssertEqual(disabled["HTTPSEnable"] as? Int, 0)
        XCTAssertEqual(disabled["HTTPProxy"] as? String, "proxy.example.invalid")
        XCTAssertEqual(disabled["HTTPSPort"] as? Int, 8443)
        XCTAssertEqual(disabled["ExceptionsList"] as? [String], ["*.local", "169.254/16"])
    }

    func testProxyEndpointReadValidation() {
        XCTAssertNil(ProxyEndpoint.read(hostKey: kSCPropNetProxiesHTTPProxy,
                                        portKey: kSCPropNetProxiesHTTPPort,
                                        in: ["HTTPProxy": "   ", "HTTPPort": 8080]))
        XCTAssertNil(ProxyEndpoint.read(hostKey: kSCPropNetProxiesHTTPProxy,
                                        portKey: kSCPropNetProxiesHTTPPort,
                                        in: ["HTTPProxy": "proxy.example.invalid", "HTTPPort": 0]))
        XCTAssertNil(ProxyEndpoint.read(hostKey: kSCPropNetProxiesHTTPProxy,
                                        portKey: kSCPropNetProxiesHTTPPort,
                                        in: ["HTTPProxy": "proxy.example.invalid", "HTTPPort": 65_536]))
        let valid = ProxyEndpoint.read(hostKey: kSCPropNetProxiesHTTPProxy,
                                       portKey: kSCPropNetProxiesHTTPPort,
                                       in: ["HTTPProxy": " proxy.example.invalid ", "HTTPPort": 8080])
        XCTAssertEqual(valid, ProxyEndpoint(host: "proxy.example.invalid", port: 8080))
        XCTAssertTrue(valid?.isComplete == true)
    }

    func testRollbackGuardChecksLocationServiceAndExternalChanges() {
        let off = ProxyFlags(http: false, https: false)
        let on = ProxyFlags(http: true, https: true)
        let mixed = ProxyFlags(http: true, https: false)
        let matchingSnapshot = ProxySnapshot(locationID: "loc-1", serviceID: "svc-1", flags: on)

        XCTAssertTrue(ProxyConfigurationPatch.shouldAttemptRollback(
            current: matchingSnapshot,
            expectedLocationID: "loc-1",
            expectedServiceID: "svc-1",
            previousFlags: off,
            targetFlags: on,
            applySucceeded: false
        ))
        XCTAssertFalse(ProxyConfigurationPatch.shouldAttemptRollback(
            current: matchingSnapshot,
            expectedLocationID: "loc-1",
            expectedServiceID: "svc-1",
            previousFlags: off,
            targetFlags: on,
            applySucceeded: true
        ))
        XCTAssertFalse(ProxyConfigurationPatch.shouldAttemptRollback(
            current: ProxySnapshot(locationID: "loc-2", serviceID: "svc-1", flags: on),
            expectedLocationID: "loc-1",
            expectedServiceID: "svc-1",
            previousFlags: off,
            targetFlags: on,
            applySucceeded: false
        ))
        XCTAssertFalse(ProxyConfigurationPatch.shouldAttemptRollback(
            current: ProxySnapshot(locationID: "loc-1", serviceID: "svc-1", flags: mixed),
            expectedLocationID: "loc-1",
            expectedServiceID: "svc-1",
            previousFlags: off,
            targetFlags: on,
            applySucceeded: false
        ))
        XCTAssertFalse(ProxyConfigurationPatch.shouldAttemptRollback(
            current: ProxySnapshot(locationID: "loc-1", serviceID: "svc-1", flags: off),
            expectedLocationID: "loc-1",
            expectedServiceID: "svc-1",
            previousFlags: off,
            targetFlags: on,
            applySucceeded: false
        ))
    }

    func testWriteWorkModeTransitionsNoticesRollbackAndAuthorizationLifecycle() async throws {
        let name = "clipdesk.test.proxy-write." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }

        let http = ProxyEndpoint(host: "proxy.example.invalid", port: 8080)
        let https = ProxyEndpoint(host: "proxy.example.invalid", port: 8443)
        let incompleteOff = ProxySnapshot(locationID: "loc-1", serviceID: "svc-1", serviceName: "Wi-Fi",
                                          flags: ProxyFlags(http: false, https: false))
        let readyOff = ProxySnapshot(locationID: "loc-1", serviceID: "svc-1", serviceName: "Wi-Fi",
                                     flags: ProxyFlags(http: false, https: false),
                                     httpEndpoint: http, httpsEndpoint: https)
        let readyOn = ProxySnapshot(locationID: "loc-1", serviceID: "svc-1", serviceName: "Wi-Fi",
                                    flags: ProxyFlags(http: true, https: true),
                                    httpEndpoint: http, httpsEndpoint: https)

        let backend = MockProxyWriteBackend(snapshot: incompleteOff)
        let switcher = ProxySwitcher(
            defaults: defaults,
            backend: backend,
            wifiBackend: MockWiFiContextBackend(),
            helperManager: MockProxyHelperManager()
        )
        switcher.setEnabled(true)
        await switcher.refresh()
        XCTAssertEqual(switcher.status, .disabled)
        XCTAssertFalse(switcher.hasCompleteWorkEndpoints)

        // Turning ON without configured endpoints fails locally before requesting authorization.
        await switcher.setWorkMode(true)
        XCTAssertEqual(switcher.status, .disabled)
        XCTAssertEqual(switcher.notice, .endpointsIncomplete)
        let writesAfterIncomplete = await backend.writeCount
        XCTAssertEqual(writesAfterIncomplete, 0)

        await backend.setSnapshot(readyOff)
        await switcher.refresh()
        XCTAssertTrue(switcher.hasCompleteWorkEndpoints)

        // Cancelled authorization keeps baseline and reports cancellation.
        await backend.setNextOutcome(.cancelledOrDenied)
        await switcher.setWorkMode(true)
        XCTAssertEqual(switcher.status, .disabled)
        XCTAssertEqual(switcher.notice, .authorizationCancelled)

        // Popover closing for SecurityAgent while applying must not discard the write result.
        let enteredWrite = expectation(description: "Write entered")
        await backend.setWriteBarrier(entered: enteredWrite, outcome: .succeeded(readyOn))
        let writeTask = Task { await switcher.setWorkMode(true) }
        await fulfillment(of: [enteredWrite], timeout: 2)
        XCTAssertEqual(switcher.status, .applying)
        switcher.invalidate(reason: .panelClosed)
        await backend.releaseWriteBarrier()
        await writeTask.value
        XCTAssertEqual(switcher.status, .enabled)
        XCTAssertNil(switcher.notice)

        // External conflict updates snapshot.
        await backend.setNextOutcome(.conflicted(readyOff))
        await switcher.setWorkMode(false)
        XCTAssertEqual(switcher.status, .disabled)
        XCTAssertEqual(switcher.notice, .changedExternally)

        // Rollback preserves previous snapshot with notice.
        await backend.setNextOutcome(.rolledBack(readyOff))
        await switcher.setWorkMode(true)
        XCTAssertEqual(switcher.status, .disabled)
        XCTAssertEqual(switcher.notice, .writeFailedReverted)

        // Unrecoverable failure requires manual recovery.
        await backend.setNextOutcome(.recoveryRequired(nil))
        await switcher.setWorkMode(true)
        XCTAssertEqual(switcher.status, .recoveryRequired)
        XCTAssertEqual(switcher.notice, .recoveryRequired)
        XCTAssertFalse(switcher.canToggleWorkMode)

        // Sleep/lock invalidates cached authorization.
        switcher.invalidate(reason: .sessionSuspended)
        XCTAssertEqual(switcher.status, .unknown)
        let authInvalidations = await backend.authInvalidationCount
        XCTAssertEqual(authInvalidations, 1)
    }

    func testLegacySandboxMigrationCopiesStoreAndPrefsWithoutResurrectingAfterReset() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let legacyStoreDir = root.appendingPathComponent("Legacy/Application Support/ClipDesk/Store", isDirectory: true)
        let legacyAssetsDir = legacyStoreDir.appendingPathComponent("ClipDesk.store.assets", isDirectory: true)
        let legacyPrefsURL = root.appendingPathComponent("Legacy/Preferences/com.example.clipdesk.plist")
        let destStoreDir = root.appendingPathComponent("Live/Application Support/ClipDesk/Store", isDirectory: true)

        try FileManager.default.createDirectory(at: legacyAssetsDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: legacyPrefsURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("SQLite format 3\0fixture".utf8).write(to: legacyStoreDir.appendingPathComponent("ClipDesk.store"))
        try Data("wal".utf8).write(to: legacyStoreDir.appendingPathComponent("ClipDesk.store-wal"))
        try Data("blob".utf8).write(to: legacyAssetsDir.appendingPathComponent("item.bin"))

        let plist: [String: Any] = [
            "clipdesk.captureConsent": "history",
            "clipdesk.automaticCapture": true,
            "proxySwitcher.showStatus": true,
            "NSWindow Frame Main": "0 0 100 100"
        ]
        let plistData = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
        try plistData.write(to: legacyPrefsURL)

        let suite = "clipdesk.test.legacy-migration." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        LegacySandboxMigration.migrate(
            legacyStoreDirectory: legacyStoreDir,
            legacyPreferencesURL: legacyPrefsURL,
            destinationStoreDirectory: destStoreDir,
            defaults: defaults
        )

        XCTAssertTrue(defaults.bool(forKey: LegacySandboxMigration.migratedKey))
        XCTAssertEqual(defaults.string(forKey: AppCoordinator.consentKey), "history")
        XCTAssertTrue(defaults.bool(forKey: "proxySwitcher.showStatus"))
        XCTAssertNil(defaults.object(forKey: "NSWindow Frame Main"))
        XCTAssertEqual(try Data(contentsOf: destStoreDir.appendingPathComponent("ClipDesk.store")),
                       Data("SQLite format 3\0fixture".utf8))
        XCTAssertEqual(try Data(contentsOf: destStoreDir.appendingPathComponent("ClipDesk.store.assets/item.bin")),
                       Data("blob".utf8))
        // Legacy source files remain intact as a backup.
        XCTAssertTrue(FileManager.default.fileExists(atPath: legacyStoreDir.appendingPathComponent("ClipDesk.store").path))

        // Simulate Clear All removing the live store while keeping the migration marker.
        try FileManager.default.removeItem(at: destStoreDir)
        defaults.removeObject(forKey: AppCoordinator.consentKey)
        LegacySandboxMigration.migrate(
            legacyStoreDirectory: legacyStoreDir,
            legacyPreferencesURL: legacyPrefsURL,
            destinationStoreDirectory: destStoreDir,
            defaults: defaults
        )
        XCTAssertFalse(FileManager.default.fileExists(atPath: destStoreDir.appendingPathComponent("ClipDesk.store").path))
        XCTAssertNil(defaults.string(forKey: AppCoordinator.consentKey))
    }

    func testLegacySandboxMigrationDoesNotOverwriteExistingDestinationStore() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let legacyStoreDir = root.appendingPathComponent("Legacy/Store", isDirectory: true)
        let destStoreDir = root.appendingPathComponent("Live/Store", isDirectory: true)
        let legacyPrefsURL = root.appendingPathComponent("Legacy/prefs.plist")
        try FileManager.default.createDirectory(at: legacyStoreDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: destStoreDir, withIntermediateDirectories: true)
        try Data("legacy".utf8).write(to: legacyStoreDir.appendingPathComponent("ClipDesk.store"))
        try Data("live".utf8).write(to: destStoreDir.appendingPathComponent("ClipDesk.store"))

        let suite = "clipdesk.test.legacy-existing." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        LegacySandboxMigration.migrate(
            legacyStoreDirectory: legacyStoreDir,
            legacyPreferencesURL: legacyPrefsURL,
            destinationStoreDirectory: destStoreDir,
            defaults: defaults
        )

        XCTAssertEqual(try Data(contentsOf: destStoreDir.appendingPathComponent("ClipDesk.store")),
                       Data("live".utf8))
        XCTAssertTrue(defaults.bool(forKey: LegacySandboxMigration.migratedKey))
    }

    func testProxyConfigurationPatchApplyingEndpointsPreservesFlagsAndExceptions() {
        let initial: [String: Any] = [
            "HTTPEnable": 0,
            "HTTPSEnable": 0,
            "ExceptionsList": ["*.local"],
            "ExcludeSimpleHostnames": 1
        ]
        let updated = ProxyConfigurationPatch.applyingEndpoints(
            httpHost: " proxy.example.invalid ", httpPort: 8080,
            httpsHost: "proxy.example.invalid", httpsPort: 8443,
            to: initial
        )
        XCTAssertEqual(updated["HTTPEnable"] as? Int, 0)
        XCTAssertEqual(updated["HTTPSEnable"] as? Int, 0)
        XCTAssertEqual(updated["HTTPProxy"] as? String, "proxy.example.invalid")
        XCTAssertEqual(updated["HTTPPort"] as? Int, 8080)
        XCTAssertEqual(updated["HTTPSProxy"] as? String, "proxy.example.invalid")
        XCTAssertEqual(updated["HTTPSPort"] as? Int, 8443)
        XCTAssertEqual(updated["ExceptionsList"] as? [String], ["*.local"])
        XCTAssertEqual(updated["ExcludeSimpleHostnames"] as? Int, 1)
    }

    func testOfficeWiFiEvaluationDetectsAlignmentAndMismatches() {
        let unauthorized = WiFiSnapshot(authorization: .notDetermined, ssid: nil, powerOn: true)
        XCTAssertEqual(OfficeWiFiEvaluator.evaluate(wifi: unauthorized, officeSSID: "SAT_WIFI", proxyStatus: .disabled),
                       .unavailable)

        let disconnected = WiFiSnapshot(authorization: .authorized, ssid: nil, powerOn: false)
        XCTAssertEqual(OfficeWiFiEvaluator.evaluate(wifi: disconnected, officeSSID: "SAT_WIFI", proxyStatus: .disabled),
                       .disconnected)

        let officeWiFi = WiFiSnapshot(authorization: .authorized, ssid: "SAT_WIFI", powerOn: true)
        XCTAssertEqual(OfficeWiFiEvaluator.evaluate(wifi: officeWiFi, officeSSID: "SAT_WIFI", proxyStatus: .enabled),
                       .alignedOffice(ssid: "SAT_WIFI"))
        XCTAssertEqual(OfficeWiFiEvaluator.evaluate(wifi: officeWiFi, officeSSID: "SAT_WIFI", proxyStatus: .disabled),
                       .officeWithoutProxy(ssid: "SAT_WIFI"))
        XCTAssertTrue(OfficeWiFiStatus.officeWithoutProxy(ssid: "SAT_WIFI").hasMismatchWarning)

        let kostWiFi = WiFiSnapshot(authorization: .authorized, ssid: "KOST_WIFI", powerOn: true)
        XCTAssertEqual(OfficeWiFiEvaluator.evaluate(wifi: kostWiFi, officeSSID: "SAT_WIFI", proxyStatus: .enabled),
                       .externalWithProxy(ssid: "KOST_WIFI"))
        XCTAssertTrue(OfficeWiFiStatus.externalWithProxy(ssid: "KOST_WIFI").hasMismatchWarning)
        XCTAssertEqual(OfficeWiFiEvaluator.evaluate(wifi: kostWiFi, officeSSID: "SAT_WIFI", proxyStatus: .disabled),
                       .externalNormal(ssid: "KOST_WIFI"))
    }

    func testProxySwitcherWiFiPermissionConnectHelperRegistrationAndEndpointEditor() async throws {
        let name = "clipdesk.test.proxy-wifi-helper." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }

        let initial = ProxySnapshot(locationID: "loc-1", serviceID: "svc-1", serviceName: "Wi-Fi",
                                    flags: ProxyFlags(http: false, https: false), exceptionsCount: 2)
        let configured = ProxySnapshot(locationID: "loc-1", serviceID: "svc-1", serviceName: "Wi-Fi",
                                       flags: ProxyFlags(http: false, https: false),
                                       httpEndpoint: ProxyEndpoint(host: "proxy.example.invalid", port: 8080),
                                       httpsEndpoint: ProxyEndpoint(host: "proxy.example.invalid", port: 8443),
                                       exceptionsCount: 2)
        let backend = MockProxyWriteBackend(snapshot: initial)
        let wifi = MockWiFiContextBackend()
        let helper = MockProxyHelperManager()
        let switcher = ProxySwitcher(defaults: defaults, backend: backend, wifiBackend: wifi, helperManager: helper)
        switcher.setEnabled(true)
        await switcher.refresh()

        XCTAssertEqual(switcher.officeSSID, "SAT_WIFI")
        XCTAssertEqual(switcher.exceptionsCount, 2)
        XCTAssertEqual(switcher.wifiSnapshot.authorization, .notDetermined)
        XCTAssertEqual(switcher.helperStatus, .notRegistered)

        await switcher.requestWiFiLocationPermission()
        XCTAssertEqual(switcher.wifiSnapshot.authorization, .authorized)
        XCTAssertEqual(switcher.officeWiFiStatus, .externalNormal(ssid: "KOST_WIFI"))

        await switcher.connectToOfficeWiFi()
        XCTAssertEqual(switcher.wifiConnectMessage, "Wi-Fi SAT_WIFI tidak berada dalam jangkauan saat ini.")

        switcher.enableBackgroundHelper()
        XCTAssertEqual(switcher.helperStatus, .requiresApproval)
        XCTAssertTrue(helper.openedLoginItems)

        helper.setStatus(.enabled)
        switcher.refreshHelperStatus()
        XCTAssertEqual(switcher.helperStatus, .enabled)

        await backend.setNextOutcome(.succeeded(configured))
        let saved = await switcher.updateEndpoints(
            httpHost: "proxy.example.invalid", httpPort: 8080,
            httpsHost: "proxy.example.invalid", httpsPort: 8443
        )
        XCTAssertTrue(saved)
        XCTAssertTrue(switcher.hasCompleteWorkEndpoints)
    }

    func testWorkModeAutomaticallySwitchesBetweenOfficeAndGuestWiFi() async throws {
        let name = "clipdesk.test.proxy-wifi-autoswitch." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }

        let http = ProxyEndpoint(host: "proxy.example.invalid", port: 8080)
        let https = ProxyEndpoint(host: "proxy.example.invalid", port: 8443)
        let readyOff = ProxySnapshot(locationID: "loc-1", serviceID: "svc-1", serviceName: "Wi-Fi",
                                     flags: ProxyFlags(http: false, https: false),
                                     httpEndpoint: http, httpsEndpoint: https)
        let readyOn = ProxySnapshot(locationID: "loc-1", serviceID: "svc-1", serviceName: "Wi-Fi",
                                    flags: ProxyFlags(http: true, https: true),
                                    httpEndpoint: http, httpsEndpoint: https)

        let backend = MockProxyWriteBackend(snapshot: readyOff)
        let wifi = MockWiFiContextBackend()
        wifi.setState(authorization: .authorized, ssid: "SAT Guest", available: ["SAT Guest", "SAT_WIFI"])
        let helper = MockProxyHelperManager()
        let switcher = ProxySwitcher(defaults: defaults, backend: backend, wifiBackend: wifi, helperManager: helper)
        switcher.setEnabled(true)
        await switcher.refresh()

        XCTAssertEqual(switcher.officeSSID, "SAT_WIFI")
        XCTAssertEqual(switcher.guestSSID, "SAT Guest")
        XCTAssertTrue(switcher.autoSwitchWiFi)
        XCTAssertEqual(switcher.officeWiFiStatus, .externalNormal(ssid: "SAT Guest"))

        // Mode Kerja ON: switches to SAT_WIFI and enables HTTP/HTTPS proxy.
        await backend.setNextOutcome(.succeeded(readyOn))
        await switcher.setWorkMode(true)
        XCTAssertEqual(switcher.status, .enabled)
        XCTAssertEqual(wifi.connectAttempts, ["SAT_WIFI"])
        XCTAssertEqual(switcher.wifiSnapshot.ssid, "SAT_WIFI")
        XCTAssertEqual(switcher.officeWiFiStatus, .alignedOffice(ssid: "SAT_WIFI"))

        // Mode Kerja OFF: switches back to SAT Guest and disables proxy.
        await backend.setNextOutcome(.succeeded(readyOff))
        await switcher.setWorkMode(false)
        XCTAssertEqual(switcher.status, .disabled)
        XCTAssertEqual(wifi.connectAttempts, ["SAT_WIFI", "SAT Guest"])
        XCTAssertEqual(switcher.wifiSnapshot.ssid, "SAT Guest")
        XCTAssertEqual(switcher.officeWiFiStatus, .externalNormal(ssid: "SAT Guest"))

        // Disabling auto-switch keeps Wi-Fi untouched on subsequent toggles.
        switcher.setAutoSwitchWiFi(false)
        await backend.setNextOutcome(.succeeded(readyOn))
        await switcher.setWorkMode(true)
        XCTAssertEqual(wifi.connectAttempts, ["SAT_WIFI", "SAT Guest"])

        // Off-site on KOST_WIFI stays untouched when turning Mode Kerja OFF.
        switcher.setAutoSwitchWiFi(true)
        wifi.setState(authorization: .authorized, ssid: "KOST_WIFI", available: ["KOST_WIFI"])
        await backend.setNextOutcome(.succeeded(readyOff))
        await switcher.setWorkMode(false)
        XCTAssertEqual(wifi.connectAttempts, ["SAT_WIFI", "SAT Guest"])
        XCTAssertNil(switcher.wifiConnectMessage)
    }

    func testWorkModeHandlesKeychainAccessRequiredAndAssociationFailure() async throws {
        let name = "clipdesk.test.proxy-wifi-failures." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }

        let http = ProxyEndpoint(host: "proxy.example.invalid", port: 8080)
        let https = ProxyEndpoint(host: "proxy.example.invalid", port: 8443)
        let readyOff = ProxySnapshot(locationID: "loc-1", serviceID: "svc-1", serviceName: "Wi-Fi",
                                     flags: ProxyFlags(http: false, https: false),
                                     httpEndpoint: http, httpsEndpoint: https)
        let readyOn = ProxySnapshot(locationID: "loc-1", serviceID: "svc-1", serviceName: "Wi-Fi",
                                    flags: ProxyFlags(http: true, https: true),
                                    httpEndpoint: http, httpsEndpoint: https)

        let backend = MockProxyWriteBackend(snapshot: readyOff)
        let wifi = MockWiFiContextBackend()
        wifi.setState(authorization: .authorized, ssid: "SAT Guest", available: ["SAT Guest", "SAT_WIFI"])
        let switcher = ProxySwitcher(defaults: defaults, backend: backend, wifiBackend: wifi, helperManager: MockProxyHelperManager())
        switcher.setEnabled(true)
        await switcher.refresh()

        wifi.setNextConnectOutcome(.keychainAccessRequired("SAT_WIFI"))
        await backend.setNextOutcome(.succeeded(readyOn))
        await switcher.setWorkMode(true)
        XCTAssertEqual(switcher.status, .enabled)
        XCTAssertEqual(switcher.wifiSnapshot.ssid, "SAT Guest")
        XCTAssertEqual(switcher.wifiConnectMessage?.contains("Always Allow"), true)

        wifi.setNextConnectOutcome(.associationFailed("SAT_WIFI", code: -3906))
        await switcher.connectToOfficeWiFi()
        XCTAssertEqual(switcher.wifiConnectMessage?.contains("-3906"), true)

        wifi.setNextConnectOutcome(.locationRequired)
        await backend.setNextOutcome(.succeeded(readyOn))
        await switcher.setWorkMode(true)
        XCTAssertEqual(switcher.wifiConnectMessage?.contains("Layanan Lokasi"), true)
    }

    func testSystemHelperInstallUninstallAndDiagnostics() async throws {
        let name = "clipdesk.test.proxy-system-helper-diag." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }

        let http = ProxyEndpoint(host: "proxy.example.invalid", port: 8080)
        let https = ProxyEndpoint(host: "proxy.example.invalid", port: 8443)
        let readyOff = ProxySnapshot(locationID: "loc-1", serviceID: "svc-1", serviceName: "Wi-Fi",
                                     flags: ProxyFlags(http: false, https: false),
                                     httpEndpoint: http, httpsEndpoint: https)

        let backend = MockProxyWriteBackend(snapshot: readyOff)
        let wifi = MockWiFiContextBackend()
        wifi.setState(authorization: .authorized, ssid: "SAT Guest", available: ["SAT Guest", "SAT_WIFI"])
        let helper = MockProxyHelperManager()
        let switcher = ProxySwitcher(defaults: defaults, backend: backend, wifiBackend: wifi, helperManager: helper)
        switcher.setEnabled(true)

        await switcher.installSystemHelper()
        XCTAssertEqual(switcher.helperStatus, .enabled)
        XCTAssertTrue(switcher.isSystemHelperInstalled)
        XCTAssertEqual(switcher.helperReachable, true)

        await switcher.runDiagnostics()
        XCTAssertEqual(switcher.wifiDiagnostics?.targetSSID, "SAT_WIFI")
        XCTAssertEqual(switcher.wifiDiagnostics?.currentSSID, "SAT Guest")
        XCTAssertEqual(switcher.wifiDiagnostics?.targetDetected, true)

        await switcher.uninstallSystemHelper()
        XCTAssertEqual(switcher.helperStatus, .notRegistered)
        XCTAssertFalse(switcher.isSystemHelperInstalled)
        XCTAssertEqual(switcher.helperReachable, false)
    }
}

private actor ProxyReadFixture {
    private var status: ProxyStatus = .disabled

    func read() -> ProxyStatus { status }
    func update(_ value: ProxyStatus) { status = value }
}

private actor MockProxyWriteBackend: ProxyBackend {
    private var snapshot: ProxySnapshot
    private var nextOutcome: ProxyWriteOutcome?
    private var barrier: (entered: XCTestExpectation, outcome: ProxyWriteOutcome)?
    private var barrierContinuation: CheckedContinuation<Void, Never>?
    private(set) var writeCount = 0
    private nonisolated(unsafe) var authInvalidations = 0
    private let lock = NSLock()

    init(snapshot: ProxySnapshot) {
        self.snapshot = snapshot
    }

    var authInvalidationCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return authInvalidations
    }

    func setSnapshot(_ value: ProxySnapshot) { snapshot = value }
    func setNextOutcome(_ outcome: ProxyWriteOutcome) { nextOutcome = outcome }

    func setWriteBarrier(entered: XCTestExpectation, outcome: ProxyWriteOutcome) {
        barrier = (entered, outcome)
    }

    func releaseWriteBarrier() {
        barrierContinuation?.resume()
        barrierContinuation = nil
    }

    func readSnapshot() async -> ProxySnapshot {
        snapshot
    }

    func writeWorkMode(_ enable: Bool, expected: ProxySnapshot) async -> ProxyWriteOutcome {
        writeCount += 1
        if let activeBarrier = barrier {
            barrier = nil
            await withCheckedContinuation { continuation in
                barrierContinuation = continuation
                activeBarrier.entered.fulfill()
            }
            if case .succeeded(let updated) = activeBarrier.outcome { snapshot = updated }
            return activeBarrier.outcome
        }
        let outcome = nextOutcome ?? .succeeded(expected)
        nextOutcome = nil
        if case .succeeded(let updated) = outcome { snapshot = updated }
        if case .conflicted(let updated) = outcome { snapshot = updated }
        if case .rolledBack(let updated) = outcome { snapshot = updated }
        return outcome
    }

    func writeEndpoints(httpHost: String, httpPort: Int, httpsHost: String, httpsPort: Int,
                        expected: ProxySnapshot) async -> ProxyWriteOutcome {
        let outcome = nextOutcome ?? .succeeded(expected)
        nextOutcome = nil
        if case .succeeded(let updated) = outcome { snapshot = updated }
        return outcome
    }

    nonisolated func invalidateAuthorization() {
        lock.lock()
        authInvalidations += 1
        lock.unlock()
    }
}

private final class MockWiFiContextBackend: WiFiContextBackend, @unchecked Sendable {
    private let lock = NSLock()
    private var authorization: WiFiLocationAuthorization = .notDetermined
    private var ssid: String? = "KOST_WIFI"
    private var availableNetworks: Set<String> = []
    private var recordedConnectAttempts: [String] = []
    private var forcedOutcome: WiFiConnectOutcome?

    var connectAttempts: [String] {
        lock.withLock { recordedConnectAttempts }
    }

    func setNextConnectOutcome(_ outcome: WiFiConnectOutcome?) {
        lock.withLock { forcedOutcome = outcome }
    }

    func setState(authorization: WiFiLocationAuthorization, ssid: String?, available: Set<String>) {
        lock.withLock {
            self.authorization = authorization
            self.ssid = ssid
            self.availableNetworks = available
        }
    }

    func readSnapshot() async -> WiFiSnapshot {
        lock.withLock {
            WiFiSnapshot(authorization: authorization,
                         ssid: authorization == .authorized ? ssid : nil,
                         powerOn: true,
                         interfaceName: "en0")
        }
    }

    @MainActor
    func requestLocationPermission() async -> WiFiLocationAuthorization {
        lock.withLock {
            authorization = .authorized
            return .authorized
        }
    }

    func connectToNetwork(ssid: String) async -> WiFiConnectOutcome {
        lock.withLock {
            recordedConnectAttempts.append(ssid)
            if let forced = forcedOutcome {
                forcedOutcome = nil
                return forced
            }
            if self.ssid == ssid { return .alreadyConnected }
            if availableNetworks.contains(ssid) {
                self.ssid = ssid
                return .connected
            }
            return .notInRange(ssid)
        }
    }

    func diagnose(targetSSID: String) async -> WiFiDiagnosticReport {
        lock.withLock {
            WiFiDiagnosticReport(
                locationServicesEnabled: true,
                authorization: authorization,
                interfaceName: "en0",
                powerOn: true,
                currentSSID: authorization == .authorized ? ssid : nil,
                targetSSID: targetSSID,
                targetDetected: availableNetworks.contains(targetSSID),
                targetSecurityLabel: availableNetworks.contains(targetSSID) ? "WPA2/WPA3 Enterprise (802.1X)" : nil,
                hasSavedEAPMetadata: availableNetworks.contains(targetSSID)
            )
        }
    }

    func startMonitoring(onChange: @escaping @Sendable () -> Void) {}
    func stopMonitoring() {}
}

private final class MockProxyHelperManager: ProxyHelperManaging, @unchecked Sendable {
    private let lock = NSLock()
    private var _status: ProxyHelperStatus = .notRegistered
    private var _openedLoginItems = false
    private var _systemDaemonInstalled = false

    var isSystemDaemonInstalled: Bool {
        lock.withLock { _systemDaemonInstalled }
    }

    var status: ProxyHelperStatus {
        lock.lock()
        defer { lock.unlock() }
        return _status
    }

    var openedLoginItems: Bool {
        lock.lock()
        defer { lock.unlock() }
        return _openedLoginItems
    }

    func setStatus(_ value: ProxyHelperStatus) {
        lock.lock()
        _status = value
        lock.unlock()
    }

    func ping() async -> Bool {
        status == .enabled
    }

    func installSystemLaunchDaemon() async -> Bool {
        lock.withLock {
            _systemDaemonInstalled = true
            _status = .enabled
            return true
        }
    }

    func uninstallSystemLaunchDaemon() async -> Bool {
        lock.withLock {
            _systemDaemonInstalled = false
            _status = .notRegistered
            return true
        }
    }

    func register() throws {
        lock.lock()
        _status = .requiresApproval
        lock.unlock()
        throw NSError(domain: "SMAppServiceErrorDomain", code: 1)
    }

    func unregister() throws {
        lock.lock()
        _status = .notRegistered
        lock.unlock()
    }

    @MainActor
    func openLoginItemsSettings() {
        lock.lock()
        _openedLoginItems = true
        lock.unlock()
    }

    func writeFlags(enable: Bool, expectedLocationID: String, expectedServiceID: String,
                    expectedHTTP: Bool, expectedHTTPS: Bool) async -> ProxyHelperWriteAttempt { .unavailable }
    func restoreConfiguration(expectedLocationID: String, expectedServiceID: String, expectedTargetHTTP: Bool,
                              expectedTargetHTTPS: Bool, previousConfigurationData: Data,
                              previousProtocolEnabled: Bool) async -> Bool { false }
    func writeEndpoints(httpHost: String, httpPort: Int, httpsHost: String, httpsPort: Int,
                        expectedLocationID: String, expectedServiceID: String) async -> ProxyHelperResultCode? { nil }
    func switchWiFiNetwork(interfaceName: String, ssid: String) async -> ProxyHelperWiFiOutcome { .unavailable }
}
