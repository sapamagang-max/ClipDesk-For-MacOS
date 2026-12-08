import AppKit
import XCTest
@testable import ClipDesk

final class DirectPasteTests: XCTestCase {
    @MainActor
    private final class Backend: PasteEventBackend {
        var frontmostPID: pid_t? = 1
        var hasPermission = false
        var secureInput = false
        var requested = 0
        var delivered: [pid_t] = []

        func requestPermission() { requested += 1 }
        func sendPaste(to pid: pid_t) -> Bool { delivered.append(pid); return true }
    }

    @MainActor
    func testOptInAndPermissionAreExplicit() throws {
        let name = "clipdesk.test.direct-paste." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let backend = Backend()
        let paste = DirectPaste(defaults: defaults, backend: backend, ownPID: 1)
        XCTAssertFalse(paste.isEnabled)
        paste.setEnabled(true)
        XCTAssertFalse(paste.isEnabled)
        XCTAssertEqual(backend.requested, 0)
        XCTAssertFalse(paste.schedule(pid: 2, targetExists: { true }, clipboardUnchanged: { true }))
        paste.requestPermission()
        XCTAssertEqual(backend.requested, 1)
        backend.hasPermission = true
        paste.setEnabled(true)
        XCTAssertTrue(paste.isEnabled)
        XCTAssertTrue(DirectPaste(defaults: defaults, backend: backend, ownPID: 1).isEnabled)
    }

    @MainActor
    func testTargetsOnlyTheOriginalAppAfterClose() async throws {
        let name = "clipdesk.test.direct-paste." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let backend = Backend()
        backend.hasPermission = true
        let paste = DirectPaste(defaults: defaults, backend: backend, ownPID: 1)
        paste.setEnabled(true)
        XCTAssertTrue(paste.schedule(pid: 2, targetExists: { true }, clipboardUnchanged: { true }))
        XCTAssertTrue(backend.delivered.isEmpty)
        let first = try XCTUnwrap(paste.deliverAfterClosingPanel())
        backend.frontmostPID = 2
        await first.value
        XCTAssertEqual(backend.delivered, [2])
        XCTAssertEqual(paste.notice, .sent)

        XCTAssertTrue(paste.schedule(pid: 2, targetExists: { true }, clipboardUnchanged: { true }))
        backend.frontmostPID = 3
        await paste.deliverAfterClosingPanel()?.value
        XCTAssertEqual(backend.delivered, [2])
        XCTAssertEqual(paste.notice, .unavailableTarget)

        backend.frontmostPID = 2
        XCTAssertTrue(paste.schedule(pid: 2, targetExists: { true }, clipboardUnchanged: { false }))
        await paste.deliverAfterClosingPanel()?.value
        XCTAssertEqual(backend.delivered, [2])
        XCTAssertEqual(paste.notice, .clipboardChanged)

        XCTAssertTrue(paste.schedule(pid: 2, targetExists: { true }, clipboardUnchanged: { true }))
        backend.secureInput = true
        await paste.deliverAfterClosingPanel()?.value
        XCTAssertEqual(backend.delivered, [2])
        XCTAssertEqual(paste.notice, .secureInput)
    }

    @MainActor
    func testCoordinatorWritesBeforeSchedulingAndExplicitCopyNeverPastes() async throws {
        let name = "clipdesk.test.direct-paste.coordinator." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let repository = try await LocalRepository.open(at: .memory, keychain: MemoryKeychain())
        let id = try await repository.saveDraft(.init(title: "Fixture", text: "Teks sintetis"))
        let coordinator = AppCoordinator(defaults: defaults, openStore: { _ in repository },
                                         makeClipboard: { SystemClipboardBoard(pasteboard: board) },
                                         inspectPermission: { .allowed })
        var scheduled = 0
        var requestedClose = 0
        coordinator.scheduleDirectPaste = { isCurrent in
            XCTAssertTrue(isCurrent())
            XCTAssertEqual(board.string(forType: .string), "Teks sintetis")
            scheduled += 1
            return true
        }
        coordinator.closePanel = { requestedClose += 1 }
        coordinator.setCloseAfterCopy(false)
        coordinator.start()
        coordinator.panelOpened()
        coordinator.choose(.collectionsOnly)
        await coordinator.prepareStorageIfNeeded()?.value

        try await coordinator.copySaved(id: id)
        XCTAssertEqual(scheduled, 0)
        XCTAssertEqual(requestedClose, 0)
        try await coordinator.copySaved(id: id, pasteWhenEnabled: true)
        XCTAssertEqual(scheduled, 1)
        XCTAssertEqual(requestedClose, 1)
        coordinator.stop()
    }
}
