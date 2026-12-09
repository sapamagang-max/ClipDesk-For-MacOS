import AppKit
import Observation
import XCTest
@testable import ClipDesk

final class WorkspaceTests: XCTestCase {
    @MainActor
    func testFolderCRUDAndMoveToGeneral() async throws {
        let repository = try await LocalRepository.open(at: .memory, keychain: MemoryKeychain())
        let folder = try await repository.saveFolder(name: "  Proyék  ")
        do {
            _ = try await repository.saveFolder(name: "PROYE\u{301}K")
            XCTFail("Duplicate folder accepted")
        } catch { XCTAssertEqual(error as? WorkspaceFailure, .duplicateFolder) }
        do {
            _ = try await repository.saveFolder(name: "umum")
            XCTFail("Reserved folder reused")
        } catch { XCTAssertEqual(error as? WorkspaceFailure, .duplicateFolder) }

        let id = try await repository.saveDraft(.init(title: "  Ringkasan  ", note: "Fixture",
                                                      folderID: folder, text: " Salam\n "))
        try await repository.saveFolder(name: "Bahan", id: folder)
        let filtered = try await repository.searchSaved(.init("bahan ring"), offset: 0, folderID: folder,
                                                       filterFolder: true, favorites: false, sortByName: false)
        XCTAssertEqual(filtered.rows.map(\.title), ["Ringkasan"])
        try await repository.deleteFolder(id: folder, deleteItems: false, expectedCount: 1)
        let moved = try await repository.editor(id: id)
        XCTAssertNil(moved.draft.folderID)
        XCTAssertEqual(moved.draft.text, " Salam\n ")
        let folders = try await repository.folders()
        XCTAssertEqual(folders, [WorkspaceFolder(id: nil, name: "Umum", count: 1)])
    }

    @MainActor
    func testFolderDeletionChecksConfirmedCount() async throws {
        let repository = try await LocalRepository.open(at: .memory, keychain: MemoryKeychain())
        let folder = try await repository.saveFolder(name: "Fixture")
        let id = try await repository.saveDraft(.init(title: "Satu", folderID: folder, text: "Isi"))
        do {
            try await repository.deleteFolder(id: folder, deleteItems: true, expectedCount: 0)
            XCTFail("Deletion accepted stale count")
        } catch { XCTAssertEqual(error as? WorkspaceFailure, .folderChanged) }
        let before = try await repository.editor(id: id)
        XCTAssertEqual(before.draft.folderID, folder)
        try await repository.deleteFolder(id: folder, deleteItems: true, expectedCount: 1)
        do {
            _ = try await repository.collectionPayload(id: id)
            XCTFail("Deleted item reopened")
        } catch { XCTAssertEqual(error as? WorkspaceFailure, .missingItem) }
    }

    @MainActor
    func testEditorFavoriteDuplicateMoveLinkAndStaticTemplate() async throws {
        let repository = try await LocalRepository.open(at: .memory, keychain: MemoryKeychain())
        let folder = try await repository.saveFolder(name: "Templat")
        var draft = SavedDraft(title: "  Halo  ", mode: .template, text: "{{nama}}\n  ")
        let id = try await repository.saveDraft(draft)
        let duplicate = try await repository.duplicateSaved(id: id)
        XCTAssertNotEqual(duplicate, id)
        draft.mode = .link
        draft.text = "https://example.invalid/fixture"
        draft.folderID = folder
        draft.note = "Catatan"
        try await repository.saveDraft(draft, id: id)
        try await repository.setFavorite(id: id, true)
        let payload = try await repository.collectionPayload(id: id)
        XCTAssertEqual(payload.items.first?.map(\.type), ["public.url", "public.utf8-plain-text"])
        let template = try await repository.collectionPayload(id: duplicate)
        XCTAssertEqual(template.items.first?.first?.data, Data("{{nama}}\n  ".utf8))
        let favorites = try await repository.searchSaved(.init("catatan", filter: .link), offset: 0, folderID: folder,
                                                        filterFolder: true, favorites: true, sortByName: true)
        XCTAssertEqual(favorites.rows.map(\.id), [id])
        try await repository.deleteSaved(id: duplicate)
        _ = try await repository.collectionPayload(id: id)
    }

    @MainActor
    func testValidationAndNameSort() async throws {
        let repository = try await LocalRepository.open(at: .memory, keychain: MemoryKeychain())
        let failures: [(SavedDraft, WorkspaceFailure)] = [
            (.init(title: "   ", text: "valid"), .invalidTitle),
            (.init(title: String(repeating: "a", count: 121), text: "valid"), .invalidTitle),
            (.init(title: "Valid", folderID: UUID(), text: "valid"), .missingFolder),
            (.init(title: "Valid", text: " \n "), .invalidText),
            (.init(title: "Valid", mode: .link, text: "file:///example"), .invalidLink)
        ]
        for (draft, expected) in failures {
            do {
                _ = try await repository.saveDraft(draft)
                XCTFail("Invalid draft accepted")
            } catch { XCTAssertEqual(error as? WorkspaceFailure, expected) }
        }
        try await repository.saveDraft(.init(title: "Zulu", text: "Isi Z"))
        try await repository.saveDraft(.init(title: "Alfa", text: "Isi A"))
        let sorted = try await repository.searchSaved(.init(""), offset: 0, folderID: nil,
                                                     filterFolder: false, favorites: false, sortByName: true)
        XCTAssertEqual(sorted.rows.map(\.title), ["Alfa", "Zulu"])
    }

    @MainActor
    func testSearchPagesFilterUnicodeAndCancel() async throws {
        let repository = try await LocalRepository.open(at: .memory, keychain: MemoryKeychain())
        let old = Date()
        let hidden = String(repeating: "abc ", count: 80) + "Cafe\u{301} TARGET"
        let payload = text(hidden)
        try await repository.capture(payload, at: old)
        for index in 0..<20 {
            try await repository.capture(text("Fixture \(index)"), at: old.addingTimeInterval(Double(index + 1)))
        }
        let query = WorkspaceQuery("CAFÉ tar", filter: .text)
        let first = try await repository.searchHistory(query, offset: 0)
        XCTAssertTrue(first.rows.isEmpty)
        let offset = try XCTUnwrap(first.nextOffset)
        let second = try await repository.searchHistory(query, offset: offset)
        XCTAssertEqual(second.rows.count, 1)
        XCTAssertFalse(second.rows[0].preview.contains("TARGET"))
        XCTAssertNil(second.nextOffset)
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await repository.searchHistory(query, offset: 0)
        }
        do {
            _ = try await task.value
            XCTFail("Cancelled search completed")
        } catch { XCTAssertTrue(error is CancellationError) }
    }

    @MainActor
    func testFullSizeSyntheticWorkspaceSearchBenchmark() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer {
            do { try FileManager.default.removeItem(at: directory) }
            catch { XCTFail("Temporary benchmark fixture cleanup failed") }
        }
        let url = directory.appendingPathComponent("benchmark.store")
        let keychain = MemoryKeychain()
        let clock = ContinuousClock()
        let now = Date.now
        let filler = String(repeating: "contoh ", count: 45)
        var commits: [Duration] = []
        do {
            let seed = try await LocalRepository.open(at: .file(url), keychain: keychain, now: now)
            for index in 0..<2_000 {
                let word = index.isMultiple(of: 20) ? "carihistory" : "netral"
                let payload = text("\(index) \(filler) \(word)")
                let start = clock.now
                try await seed.capture(payload, at: now.addingTimeInterval(Double(index) / 100))
                if index >= 1_970 { commits.append(start.duration(to: clock.now)) }
            }
            for index in 0..<1_000 {
                let word = index.isMultiple(of: 20) ? "carikoleksi" : "netral"
                _ = try await seed.saveDraft(.init(title: "Fixture \(index)", text: "\(filler) \(word)"))
            }
        }
        let repo = try await LocalRepository.open(at: .file(url), keychain: keychain, now: now)
        typealias Metrics = (first: Duration, all: Duration, matches: Int)
        func measure<Row: Sendable>(_ page: (Int) async throws -> WorkspacePage<Row>) async throws -> Metrics {
            let start = clock.now
            var first: Duration?
            var offset: Int? = 0
            var matches = 0
            while let current = offset {
                let result = try await page(current)
                matches += result.rows.count
                if matches > 0 && first == nil { first = start.duration(to: clock.now) }
                offset = result.nextOffset
            }
            return (try XCTUnwrap(first), start.duration(to: clock.now), matches)
        }
        let history = WorkspaceQuery("carihistory", filter: .text)
        let saved = WorkspaceQuery("carikoleksi", filter: .text)
        var historyRuns: [Metrics] = []
        var savedRuns: [Metrics] = []
        for _ in 0..<8 {
            historyRuns.append(try await measure { try await repo.searchHistory(history, offset: $0) })
            savedRuns.append(try await measure {
                try await repo.searchSaved(saved, offset: $0, folderID: nil, filterFolder: false,
                                           favorites: false, sortByName: false)
            })
        }
        XCTAssertTrue(historyRuns.allSatisfy { $0.matches == 100 })
        XCTAssertTrue(savedRuns.allSatisfy { $0.matches == 50 })

        func milliseconds(_ interval: Duration) -> Int64 {
            let parts = interval.components
            return parts.seconds * 1_000 + parts.attoseconds / 1_000_000_000_000_000
        }
        func p95(_ intervals: [Duration]) -> Int64 {
            milliseconds(intervals.sorted()[Int(ceil(Double(intervals.count) * 0.95)) - 1])
        }
        for (name, runs) in [("history", historyRuns), ("saved", savedRuns)] {
            let initial = try XCTUnwrap(runs.first)
            let warm = runs.dropFirst()
            print("PHASE6 search \(name): first run \(milliseconds(initial.first))/\(milliseconds(initial.all)) ms first/all; warm p95 \(p95(warm.map(\.first)))/\(p95(warm.map(\.all))) ms first/all, n=\(warm.count)")
        }
        print("PHASE6 repository text commit: p95 \(p95(commits)) ms, n=\(commits.count)")
    }

    @MainActor
    func testSavedSurvivesExpiryClearAndSweepAndEncryptsAllFields() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer {
            do { try FileManager.default.removeItem(at: directory) } catch { XCTFail("Fixture cleanup failed") }
        }
        let url = directory.appendingPathComponent("workspace.store")
        let key = MemoryKeychain()
        let now = Date()
        let repository = try await LocalRepository.open(at: .file(url), keychain: key, now: now)
        let secretFields = ["SENTINEL_FOLDER_77F2", "SENTINEL_TITLE_77F2", "SENTINEL_NOTE_77F2", "SENTINEL_TEXT_77F2"]
        let folder = try await repository.saveFolder(name: secretFields[0])
        let payload = text(secretFields[3])
        try await repository.capture(payload, at: now)
        let entries = try await repository.recentHistory()
        let entry = try XCTUnwrap(entries.first)
        let id = try await repository.saveHistory(id: entry.id, draft: .init(
            title: secretFields[1], note: secretFields[2], folderID: folder, favorite: true
        ))
        try await repository.maintainHistory(now: now.addingTimeInterval(8 * 24 * 3600))
        let expiredEntries = try await repository.recentHistory()
        XCTAssertTrue(expiredEntries.isEmpty)
        try await repository.capture(text("Another"), at: now)
        try await repository.deleteHistory(id: nil)
        let reopened = try await LocalRepository.open(at: .file(url), keychain: key, now: now)
        let savedPayload = try await reopened.collectionPayload(id: id)
        XCTAssertEqual(savedPayload, payload)
        let scanned = try regularFiles(directory)
        XCTAssertTrue(scanned.contains { $0.pathExtension == "clipenc" })
        for file in scanned {
            let data = try Data(contentsOf: file)
            for field in secretFields {
                XCTAssertNil(data.range(of: Data(field.utf8)))
                XCTAssertNil(data.range(of: try XCTUnwrap(field.data(using: .utf16LittleEndian))))
            }
        }
    }

    @MainActor
    func testCopySavedInCollectionsModeWithoutHistoryPermission() async throws {
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let repository = try await LocalRepository.open(at: .memory, keychain: MemoryKeychain())
        let id = try await repository.saveDraft(.init(title: "Fixture", text: "Teks sintetis"))
        let suite = "clipdesk.workspace.test." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let coordinator = AppCoordinator(defaults: defaults, openStore: { _ in repository },
                                         makeClipboard: { SystemClipboardBoard(pasteboard: board) },
                                         inspectPermission: { .denied })
        coordinator.start()
        coordinator.panelOpened()
        coordinator.choose(.collectionsOnly)
        await coordinator.prepareStorageIfNeeded()?.value
        try await coordinator.copySaved(id: id)
        XCTAssertEqual(board.string(forType: .string), "Teks sintetis")
        XCTAssertFalse(coordinator.isCapturing)
        coordinator.workspaceHasUnsavedChanges = true
        XCTAssertFalse(coordinator.allowPanelClose())
        XCTAssertTrue(coordinator.workspaceDismissRequested)
        coordinator.panelClosed()
        XCTAssertFalse(coordinator.workspaceHasUnsavedChanges)
        XCTAssertNil(coordinator.workspaceRepository)
    }

    @MainActor
    func testReopeningPanelPublishesCollectionAvailability() async throws {
        let repository = try await LocalRepository.open(at: .memory, keychain: MemoryKeychain())
        let item = try await repository.saveDraft(.init(title: "Fixture", text: "Teks sintetis"))
        let suite = "clipdesk.workspace.reopen." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let coordinator = AppCoordinator(defaults: defaults, openStore: { _ in repository },
                                         inspectPermission: { .denied })
        coordinator.start()
        coordinator.panelOpened()
        coordinator.choose(.collectionsOnly)
        await coordinator.prepareStorageIfNeeded()?.value
        coordinator.panelClosed()

        let available = expectation(description: "Panel observes repository availability on reopen")
        withObservationTracking {
            XCTAssertNil(coordinator.workspaceRepository)
        } onChange: {
            available.fulfill()
        }
        coordinator.panelOpened()
        await fulfillment(of: [available], timeout: 1)
        let reopened = try XCTUnwrap(coordinator.workspaceRepository)
        let page = try await reopened.searchSaved(.init(""), offset: 0, folderID: nil,
                                                 filterFolder: false, favorites: false, sortByName: false)
        XCTAssertEqual(page.rows.map(\.id), [item])
    }

    @MainActor
    func testWorkTasksPersistEncryptedAndCanBeCompletedOrDeleted() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer {
            do { try FileManager.default.removeItem(at: directory) }
            catch { XCTFail("Temporary task fixture cleanup failed") }
        }
        let url = directory.appendingPathComponent("tasks.store")
        let keychain = MemoryKeychain()
        let title = "TASK_TITLE_SENTINEL_345673"
        let note = "TASK_NOTE_SENTINEL_395322"
        let repository = try await LocalRepository.open(at: .file(url), keychain: keychain)
        var task = WorkTask(title: title, note: note, priority: .high, status: .waiting)
        let saved = try await repository.saveWorkTask(task, creating: true)
        XCTAssertEqual(saved, task)
        task.status = .done
        let updated = try await repository.saveWorkTask(task, creating: false)
        XCTAssertEqual(updated, task)

        let reopened = try await LocalRepository.open(at: .file(url), keychain: keychain)
        let loaded = try await reopened.workTasks()
        XCTAssertEqual(loaded, [task])
        for file in try regularFiles(directory) {
            let bytes = try Data(contentsOf: file)
            XCTAssertNil(bytes.range(of: Data(title.utf8)))
            XCTAssertNil(bytes.range(of: Data(note.utf8)))
        }
        try await reopened.deleteWorkTask(id: task.id)
        let remaining = try await reopened.workTasks()
        XCTAssertTrue(remaining.isEmpty)
    }

    func testGridNavigationAdaptsToColumnCountAcrossAllDirections() {
        // Popover width ~354pt with minWidth 126, spacing 7 -> 2 columns.
        XCTAssertEqual(WorkspaceGridNavigation.columnCount(availableWidth: 354, minimumCardWidth: 126, spacing: 7), 2)
        // Expanded window width ~520pt with minWidth 156, spacing 10 -> 3 columns.
        XCTAssertEqual(WorkspaceGridNavigation.columnCount(availableWidth: 520, minimumCardWidth: 156, spacing: 10), 3)
        // Narrow fallback -> 1 column.
        XCTAssertEqual(WorkspaceGridNavigation.columnCount(availableWidth: 100, minimumCardWidth: 126, spacing: 7), 1)

        // 7 items in 2 columns: [0,1], [2,3], [4,5], [6]
        XCTAssertEqual(WorkspaceGridNavigation.nextIndex(current: nil, direction: .down, count: 7, columns: 2), 0)
        XCTAssertEqual(WorkspaceGridNavigation.nextIndex(current: 0, direction: .right, count: 7, columns: 2), 1)
        XCTAssertEqual(WorkspaceGridNavigation.nextIndex(current: 1, direction: .right, count: 7, columns: 2), 2)
        XCTAssertEqual(WorkspaceGridNavigation.nextIndex(current: 2, direction: .left, count: 7, columns: 2), 1)
        XCTAssertEqual(WorkspaceGridNavigation.nextIndex(current: 1, direction: .down, count: 7, columns: 2), 3)
        XCTAssertEqual(WorkspaceGridNavigation.nextIndex(current: 5, direction: .down, count: 7, columns: 2), 6)
        XCTAssertEqual(WorkspaceGridNavigation.nextIndex(current: 6, direction: .up, count: 7, columns: 2), 4)
        XCTAssertEqual(WorkspaceGridNavigation.nextIndex(current: 1, direction: .up, count: 7, columns: 2), 1)

        // 7 items in 3 columns: [0,1,2], [3,4,5], [6]
        XCTAssertEqual(WorkspaceGridNavigation.nextIndex(current: 1, direction: .down, count: 7, columns: 3), 4)
        XCTAssertEqual(WorkspaceGridNavigation.nextIndex(current: 4, direction: .right, count: 7, columns: 3), 5)
        XCTAssertEqual(WorkspaceGridNavigation.nextIndex(current: 5, direction: .down, count: 7, columns: 3), 6)
        XCTAssertEqual(WorkspaceGridNavigation.nextIndex(current: 6, direction: .up, count: 7, columns: 3), 3)
        XCTAssertNil(WorkspaceGridNavigation.nextIndex(current: 0, direction: .down, count: 0, columns: 3))
    }

    private func text(_ string: String) -> ClipboardPayload {
        ClipboardPayload(items: [[.init(type: "public.utf8-plain-text", data: Data(string.utf8))]])
    }

    private func regularFiles(_ root: URL) throws -> [URL] {
        let iterator = try XCTUnwrap(FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.isRegularFileKey]))
        return try iterator.compactMap {
            guard let file = $0 as? URL, try file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true
            else { return nil }
            return file
        }
    }
}
