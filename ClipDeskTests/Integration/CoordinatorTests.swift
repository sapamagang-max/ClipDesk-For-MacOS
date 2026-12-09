import Foundation
import XCTest
@testable import ClipDesk

final class CoordinatorTests: XCTestCase {
    @MainActor
    private final class PermissionFixture {
        var checks = 0
        var snapshot: AppCoordinator.Permission = .denied

        func inspect() -> AppCoordinator.Permission {
            checks += 1
            return snapshot
        }
    }

    @MainActor
    func testExplicitConsentPersistsAndStartupDoesNotPrepareStorage() async throws {
        let suite = "clipdesk.test.preferences." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let keychain = MemoryKeychain()
        let coordinator = makeCoordinator(defaults, keychain: keychain)
        coordinator.start()
        XCTAssertEqual(coordinator.consent, .undecided)
        XCTAssertEqual(coordinator.monitoringReadiness, .notConsented)
        XCTAssertNil(coordinator.prepareStorageIfNeeded())
        XCTAssertEqual(keychain.reads, 0)
        coordinator.checkPermission()
        XCTAssertEqual(coordinator.permission, .unchecked)

        coordinator.choose(.collectionsOnly)
        await coordinator.prepareStorageIfNeeded()?.value
        XCTAssertEqual(coordinator.security, .ready)
        XCTAssertEqual(coordinator.monitoringReadiness, .notConsented)
        coordinator.choose(.history)
        XCTAssertEqual(coordinator.monitoringReadiness, .awaitingPermission)
        XCTAssertEqual(coordinator.permission, .unchecked)

        let reloadedDefaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let relaunched = makeCoordinator(reloadedDefaults, keychain: keychain)
        relaunched.start()
        XCTAssertEqual(relaunched.consent, .history)
        XCTAssertEqual(relaunched.security, .unchecked)
        XCTAssertEqual(keychain.reads, 1)
    }

    @MainActor
    func testPauseSurvivesRelaunchAndRequiresExplicitResume() async throws {
        let suite = "clipdesk.test.preferences." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let keychain = MemoryKeychain()
        let initial = makeCoordinator(defaults, keychain: keychain)
        initial.start()
        initial.choose(.history)
        await initial.prepareStorageIfNeeded()?.value
        initial.reportPermission(.allowed)
        XCTAssertEqual(initial.monitoringReadiness, .ready)
        initial.setPaused(true)
        XCTAssertEqual(initial.monitoringReadiness, .paused)
        initial.stop()
        XCTAssertEqual(initial.monitoringReadiness, .stopped)

        let relaunched = makeCoordinator(try XCTUnwrap(UserDefaults(suiteName: suite)), keychain: keychain)
        relaunched.start()
        await relaunched.prepareStorageIfNeeded()?.value
        relaunched.reportPermission(.allowed)
        XCTAssertEqual(relaunched.monitoringReadiness, .paused)
        relaunched.setPaused(false)
        XCTAssertEqual(relaunched.monitoringReadiness, .ready)
        XCTAssertFalse(defaults.bool(forKey: AppCoordinator.pauseKey))
    }

    @MainActor
    func testPermissionDeniedDoesNotPromptOrRetryAutomatically() async throws {
        let suite = "clipdesk.test.preferences." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let permission = PermissionFixture()
        let storage = MemoryKeychain()
        let coordinator = AppCoordinator(
            defaults: defaults,
            openStore: { _ in try await LocalRepository.open(at: .memory, keychain: storage) },
            inspectPermission: permission.inspect
        )
        coordinator.start()
        coordinator.choose(.history)
        await coordinator.prepareStorageIfNeeded()?.value
        XCTAssertEqual(permission.checks, 0)

        coordinator.checkPermission()
        XCTAssertEqual(coordinator.monitoringReadiness, .permissionDenied)
        coordinator.setPaused(true)
        coordinator.setPaused(false)
        XCTAssertEqual(coordinator.monitoringReadiness, .permissionDenied)
        XCTAssertEqual(permission.checks, 1)

        permission.snapshot = .requiresUserAction
        coordinator.checkPermission()
        XCTAssertEqual(coordinator.monitoringReadiness, .awaitingPermission)
        permission.snapshot = .allowed
        coordinator.checkPermission()
        XCTAssertEqual(coordinator.monitoringReadiness, .ready)
        coordinator.choose(.collectionsOnly)
        coordinator.checkPermission()
        XCTAssertEqual(permission.checks, 3)
        XCTAssertEqual(coordinator.permission, .unchecked)
        XCTAssertEqual(coordinator.monitoringReadiness, .notConsented)
    }

    @MainActor
    func testSecurityAndStorageFailuresBlockReadiness() async throws {
        let suite = "clipdesk.test.preferences." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let failures: [(any Error, AppCoordinator.SecurityReadiness)] = [
            (SecurityFailure.keychainUnavailable(-34018), .keychainUnavailable(-34018)),
            (SecurityFailure.missingKey, .missingKey),
            (StorageFailure.invalidStoreSeal, .corruptData),
            (StorageFailure.unavailable, .storageUnavailable)
        ]
        for (failure, expected) in failures {
            defaults.set(AppCoordinator.Consent.history.rawValue, forKey: AppCoordinator.consentKey)
            let coordinator = AppCoordinator(defaults: defaults, openStore: { _ in throw failure },
                                             inspectPermission: { .allowed })
            coordinator.start()
            await coordinator.prepareStorageIfNeeded()?.value
            coordinator.checkPermission()
            XCTAssertEqual(coordinator.security, expected)
            XCTAssertEqual(coordinator.monitoringReadiness, .securityUnavailable)
            XCTAssertNil(coordinator.prepareStorageIfNeeded())
            await coordinator.retryStorage()?.value
            XCTAssertEqual(coordinator.security, expected)
        }
    }

    @MainActor
    func testStopCancelsStoragePreparation() async throws {
        let suite = "clipdesk.test.preferences." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let keychain = MemoryKeychain()
        let coordinator = AppCoordinator(
            defaults: defaults,
            openStore: { _ in
                try await Task.sleep(for: .seconds(60))
                return try await LocalRepository.open(at: .memory, keychain: keychain)
            },
            inspectPermission: { .unchecked }
        )
        coordinator.start()
        coordinator.choose(.history)
        let task = try XCTUnwrap(coordinator.prepareStorageIfNeeded())
        coordinator.stop()
        await task.value
        XCTAssertTrue(task.isCancelled)
        XCTAssertEqual(coordinator.security, .unchecked)
        XCTAssertEqual(keychain.reads, 0)
    }

    @MainActor
    func testExpandedWindowMaintainsRepositoryWhenPopoverClosesAndDeletesSingleItem() async throws {
        let suite = "clipdesk.test.expanded." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let keychain = MemoryKeychain()
        let coordinator = makeCoordinator(defaults, keychain: keychain)
        coordinator.start()
        coordinator.choose(.history)
        await coordinator.prepareStorageIfNeeded()?.value
        coordinator.panelOpened()
        let repo = try XCTUnwrap(coordinator.workspaceRepository)

        try await repo.capture(ClipboardPayload(items: [[.init(type: "public.utf8-plain-text", data: Data("Pertama".utf8))]]),
                               at: Date(timeIntervalSince1970: 10), sensitiveHeuristics: false)
        try await repo.capture(ClipboardPayload(items: [[.init(type: "public.utf8-plain-text", data: Data("Kedua".utf8))]]),
                               at: Date(timeIntervalSince1970: 20), sensitiveHeuristics: false)
        let before = try await repo.recentHistory()
        XCTAssertEqual(before.count, 2)

        coordinator.expandedOpened()
        coordinator.panelClosed()
        XCTAssertNotNil(coordinator.workspaceRepository)

        let firstID = try XCTUnwrap(before.first?.id)
        coordinator.deleteHistory(id: firstID)
        try await Task.sleep(for: .milliseconds(80))
        let after = try await repo.recentHistory()
        XCTAssertEqual(after.count, 1)
        XCTAssertNotEqual(after.first?.id, firstID)

        coordinator.expandedClosed()
        XCTAssertNil(coordinator.workspaceRepository)
    }

    @MainActor
    private func makeCoordinator(_ defaults: UserDefaults, keychain: MemoryKeychain) -> AppCoordinator {
        AppCoordinator(
            defaults: defaults,
            openStore: { _ in try await LocalRepository.open(at: .memory, keychain: keychain) },
            inspectPermission: { .allowed }
        )
    }
}
