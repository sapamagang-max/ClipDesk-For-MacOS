import SQLite3
import AppKit
import SwiftData
import XCTest
@testable import ClipDesk

final class ClipboardEngineTests: XCTestCase {
    @MainActor
    private final class Board: ClipboardBoard {
        var changeCount = 4
        var values: [[String: Data]] = []
        var reads = 0
        var metadataReads = 0
        var changesWhileReading = false
        var failWrite = false

        func types(maxItems: Int) -> [Set<String>]? {
            metadataReads += 1
            return values.map { Set($0.keys) }
        }

        func data(for type: String, item: Int) -> Data? {
            reads += 1
            if changesWhileReading { changeCount += 1 }
            return values[item][type]
        }

        func write(_ payload: ClipboardPayload) throws -> Int {
            if failWrite { throw ClipboardFailure.writeFailed }
            replace(payload.items.map { Dictionary(uniqueKeysWithValues: $0.map { ($0.type, $0.data) }) })
            return changeCount
        }

        func replace(_ values: [[String: Data]]) {
            self.values = values
            changeCount += 1
        }
    }

    @MainActor
    func testBaselinePauseDenialAndSelfWrite() throws {
        let board = Board()
        let type = "public.utf8-plain-text"
        board.replace([[type: Data("lama".utf8)]])
        let engine = ClipboardEngine(board: board, privacy: PrivacyPolicy(allowsUnknownSource: true))
        XCTAssertNil(engine.next(permission: true, frontmost: { nil }))
        engine.start()
        XCTAssertNil(engine.next(permission: true, frontmost: { nil }))
        XCTAssertEqual(board.reads, 0)
        board.replace([[type: Data("  contoh 🧪\n ".utf8)]])
        let first = try XCTUnwrap(engine.next(permission: true, frontmost: { nil })?.0)
        try engine.restore(first)
        XCTAssertNil(engine.next(permission: true, frontmost: { nil }))
        board.replace([[type: Data("berikutnya".utf8)]])
        XCTAssertEqual(engine.next(permission: true, frontmost: { nil })?.0.preview, "berikutnya")

        engine.stop()
        board.replace([[type: Data("selama jeda".utf8)]])
        engine.start()
        XCTAssertNil(engine.next(permission: true, frontmost: { nil }))
        board.replace([[type: Data("ditolak".utf8)]])
        let n = board.metadataReads
        XCTAssertNil(engine.next(permission: false, frontmost: { nil }))
        XCTAssertNil(engine.next(permission: true, frontmost: { nil }))
        XCTAssertEqual(board.metadataReads, n)
    }

    @MainActor
    func testSkipsProtectedFileSensitiveAndUnstableTransactions() throws {
        let board = Board()
        let text = "public.utf8-plain-text"
        let bytes = Data("fixture".utf8)
        let engine = ClipboardEngine(board: board, privacy: PrivacyPolicy(allowsUnknownSource: true))
        engine.start()
        for forbidden in ["org.nspasteboard.ConcealedType", "public.file-url",
                          "com.apple.NSFilePromiseItemMetaData", "NSFilenamesPboardType"] {
            board.replace([[text: bytes], [text: bytes, forbidden: bytes]])
            XCTAssertNil(engine.next(permission: true, frontmost: { nil }))
            XCTAssertEqual(board.reads, 0)
        }
        board.replace(Array(repeating: [text: bytes], count: 11))
        XCTAssertNil(engine.next(permission: true, frontmost: { nil }))
        XCTAssertEqual(board.reads, 0)
        board.replace([[text: bytes]])
        XCTAssertNil(engine.next(permission: true, frontmost: { "com.apple.Passwords" }))
        XCTAssertEqual(board.reads, 0)
        board.replace([[text: Data("OTP: 123456".utf8)]])
        XCTAssertNil(engine.next(permission: true, frontmost: { nil }))
        board.replace([[text: bytes], ["unrecognized.example": bytes]])
        XCTAssertNil(engine.next(permission: true, frontmost: { nil }))
        board.replace([[text: bytes]])
        board.changesWhileReading = true
        XCTAssertNil(engine.next(permission: true, frontmost: { nil }))
        board.changesWhileReading = false

        let strict = ClipboardEngine(board: board)
        strict.start()
        board.replace([[text: bytes]])
        let reads = board.reads
        XCTAssertNil(strict.next(permission: true, frontmost: { "example.synthetic.frontmost" }))
        XCTAssertEqual(board.reads, reads)

        board.failWrite = true
        XCTAssertThrowsError(try engine.restore(.init(items: [[.init(type: text, data: bytes)]]))) {
            XCTAssertEqual($0 as? ClipboardFailure, .writeFailed)
        }
    }

    @MainActor
    func testPrivatePasteboardRoundTripAndMultipleRepresentations() throws {
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let adapter = SystemClipboardBoard(pasteboard: board)
        let engine = ClipboardEngine(board: adapter, privacy: PrivacyPolicy(allowsUnknownSource: true))
        let text = "  judul\t🧪\nbaris\tdua\n"
        let payload = ClipboardPayload(items: [
            [
                .init(type: "public.html", data: Data("<table><tr><td>fixture</td></tr></table>".utf8)),
                .init(type: "public.rtf", data: Data(#"{\rtf1 fixture}"#.utf8)),
                .init(type: "public.utf8-plain-text", data: Data(text.utf8))
            ],
            [
                .init(type: "public.url", data: Data("https://example.invalid/fixture".utf8)),
                .init(type: "public.utf8-plain-text", data: Data("https://example.invalid/fixture".utf8))
            ]
        ])
        engine.start()
        let writeToken = try adapter.write(payload)
        XCTAssertEqual(writeToken, board.changeCount)
        let captured = try XCTUnwrap(engine.next(permission: true, frontmost: { nil })?.0)
        XCTAssertEqual(captured, payload)
        XCTAssertEqual(captured.kind, "Tabel")
        try engine.restore(captured)
        XCTAssertNil(engine.next(permission: true, frontmost: { nil }))
        XCTAssertEqual(board.pasteboardItems?.first?.string(forType: .string), text)
        XCTAssertEqual(board.pasteboardItems?.last?.string(forType: .URL), "https://example.invalid/fixture")
    }

    @MainActor
    func testHistoryDeduplicatesKeepsOrderingAndRestoresEncryptedBytes() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer {
            do { try FileManager.default.removeItem(at: directory) }
            catch { XCTFail("Temporary fixture cleanup failed") }
        }
        let url = directory.appendingPathComponent("history.store")
        let keychain = MemoryKeychain()
        let sentinel = "CLIPDESK_HISTORY_SYNTHETIC_7FX3"
        let first = ClipboardPayload(items: [[.init(type: "public.utf8-plain-text", data: Data(sentinel.utf8))]])
        let second = ClipboardPayload(items: [[.init(type: "public.utf8-plain-text", data: Data("other".utf8))]])

        let repo = try await LocalRepository.open(at: .file(url), keychain: keychain)
        let base = Date()
        try await repo.capture(first, at: base)
        try await repo.capture(second, at: base.addingTimeInterval(1))
        try await repo.capture(first, at: base.addingTimeInterval(2))
        for file in try regularFiles(in: directory) {
            let contents = try Data(contentsOf: file)
            XCTAssertNil(contents.range(of: Data(sentinel.utf8)))
            XCTAssertNil(contents.range(of: Data(first.items[0][0].data.base64EncodedString().utf8)))
        }

        let reopened = try await LocalRepository.open(at: .file(url), keychain: keychain)
        let entries = try await reopened.recentHistory()
        XCTAssertEqual(entries.map(\.count), [2, 1])
        XCTAssertEqual(entries.map(\.lastCapturedAt), [base.addingTimeInterval(2), base.addingTimeInterval(1)])
        let selected = try XCTUnwrap(entries.first)
        let restored = try await reopened.historyPayload(id: selected.id)
        XCTAssertEqual(restored, first)
        try await reopened.deleteHistory(id: selected.id)
        let remaining = try await reopened.recentHistory()
        XCTAssertEqual(remaining.count, 1)
        try await reopened.deleteHistory(id: nil)
        let cleared = try await reopened.recentHistory()
        XCTAssertTrue(cleared.isEmpty)
    }

    @MainActor
    func testCoordinatorReportsWriteFailureAndCanRetry() async throws {
        let name = "clipdesk.capture.tests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let repository = try await LocalRepository.open(at: .memory, keychain: MemoryKeychain())
        let fixture = ClipboardPayload(items: [[
            .init(type: "public.utf8-plain-text", data: Data("synthetic copy".utf8))
        ]])
        try await repository.capture(fixture, at: Date())
        let entries = try await repository.recentHistory()
        let entry = try XCTUnwrap(entries.first)
        let board = Board()
        let coordinator = AppCoordinator(defaults: defaults, openStore: { _ in repository },
                                         makeClipboard: { board }, inspectPermission: { .allowed })
        coordinator.start()
        coordinator.panelOpened()
        coordinator.choose(.history)
        await coordinator.prepareStorageIfNeeded()?.value
        coordinator.checkPermission()
        XCTAssertFalse(coordinator.isCapturing)
        XCTAssertEqual(board.metadataReads, 0)
        coordinator.startCapture(allowUnknownSource: false)
        XCTAssertFalse(coordinator.isCapturing)

        board.failWrite = true
        let failure = try XCTUnwrap(coordinator.copyHistory(id: entry.id))
        await failure.value
        XCTAssertEqual(coordinator.historyNotice, .copyFailed)
        XCTAssertTrue(board.values.isEmpty)

        board.failWrite = false
        let retry = try XCTUnwrap(coordinator.copyHistory(id: entry.id))
        await retry.value
        XCTAssertEqual(coordinator.historyNotice, .copied)
        XCTAssertEqual(board.values.first?["public.utf8-plain-text"], fixture.items.first?.first?.data)
        coordinator.stop()
        XCTAssertTrue(coordinator.history.isEmpty)
    }

    @MainActor
    func testMigrationPreservesV1EncryptedRecordAndV2History() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer {
            do { try FileManager.default.removeItem(at: directory) }
            catch { XCTFail("Temporary fixture cleanup failed") }
        }
        let url = directory.appendingPathComponent("migration.store")
        let keys = KeyMaterial()
        let id = UUID()
        let fixture = Data("Phase 1 fixture".utf8)
        try await Self.createV1Store(url: url, keys: keys, id: id, fixture: fixture)
        let repo = try await LocalRepository.open(at: .file(url), keychain: MemoryKeychain(data: keys.encoded))
        let result = try await repo.loadSmallPayload(id: id)
        XCTAssertEqual(result, fixture)

        let v2URL = directory.appendingPathComponent("v2.store")
        let oldPayload = ClipboardPayload(items: [[.init(type: "public.utf8-plain-text", data: fixture)]])
        try await Self.createV1Store(url: v2URL, keys: keys, id: id, fixture: fixture, history: oldPayload)
        let migrated = try await LocalRepository.open(at: .file(v2URL), keychain: MemoryKeychain(data: keys.encoded))
        try await migrated.capture(oldPayload, at: .now)
        let entries = try await migrated.recentHistory()
        XCTAssertEqual(entries.map(\.count), [2])
        let legacy = try await migrated.historyPayload(id: id)
        XCTAssertEqual(legacy, oldPayload)
    }

    @MainActor
    func testMigrationPreservesV3EncryptedBlobAndRejectsMissingKey() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer {
            do { try FileManager.default.removeItem(at: directory) }
            catch { XCTFail("Temporary migration fixture cleanup failed") }
        }
        let url = directory.appendingPathComponent("v3.store")
        let id = UUID()
        let keys = KeyMaterial()
        let date = Date.now
        let fixture = ClipboardPayload(items: [[.init(type: "public.utf8-plain-text",
                                                     data: Data("Fixture Phase 3".utf8))]])
        try await Self.createV3Store(url: url, keys: keys, id: id, date: date, fixture: fixture)
        // Snapshot a closed, standalone database. SwiftData can checkpoint the live WAL
        // while its writer is being released, independently of the missing-key operation.
        let probe = directory.appendingPathComponent("probe", isDirectory: true)
        try FileManager.default.createDirectory(at: probe, withIntermediateDirectories: false)
        let snapshot = probe.appendingPathComponent("v3.store")
        try Self.snapshotDatabase(url, to: snapshot)
        try FileManager.default.copyItem(at: url.appendingPathExtension("assets"),
                                         to: snapshot.appendingPathExtension("assets"))
        let originals = try regularFiles(in: probe).reduce(into: [URL: Data]()) {
            $0[$1] = try Data(contentsOf: $1)
        }
        let missing = MemoryKeychain()
        do {
            _ = try await LocalRepository.open(at: .file(snapshot), keychain: missing)
            XCTFail("Legacy store opened without its key")
        } catch {
            XCTAssertEqual(error as? SecurityFailure, .missingKey)
        }
        XCTAssertEqual(missing.inserts, 0)
        XCTAssertEqual(Set(try regularFiles(in: probe)), Set(originals.keys))
        for (file, bytes) in originals {
            XCTAssertEqual(try Data(contentsOf: file), bytes)
        }

        let keychain = MemoryKeychain(data: keys.encoded)
        let migrated = try await LocalRepository.open(at: .file(url), keychain: keychain, now: date)
        let entries = try await migrated.recentHistory()
        XCTAssertEqual(entries.map(\.id), [id])
        XCTAssertEqual(entries.first?.lastCapturedAt, date)
        let savedID = try await migrated.saveHistory(id: id, draft: .init(title: "Fixture migrasi"))
        let reopened = try await LocalRepository.open(at: .file(url), keychain: keychain, now: date)
        let history = try await reopened.historyPayload(id: id)
        let saved = try await reopened.collectionPayload(id: savedID)
        XCTAssertEqual(history, fixture)
        XCTAssertEqual(saved, fixture)
        XCTAssertEqual(keychain.inserts, 0)
    }

    private static func snapshotDatabase(_ source: URL, to destination: URL) throws {
        var connection: OpaquePointer?
        let opened = sqlite3_open_v2(source.path, &connection, SQLITE_OPEN_READONLY, nil)
        defer { sqlite3_close(connection) }
        guard opened == SQLITE_OK else { throw StorageFailure.unavailable }
        sqlite3_busy_timeout(connection, 2_000)
        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }
        guard sqlite3_prepare_v2(connection, "VACUUM INTO ?", -1, &statement, nil) == SQLITE_OK,
              destination.path.withCString({ path in
                  sqlite3_bind_text(statement, 1, path, -1, nil) == SQLITE_OK && sqlite3_step(statement) == SQLITE_DONE
              }) else {
            throw NSError(domain: "ClipDeskMigrationFixture", code: Int(sqlite3_errcode(connection)),
                          userInfo: [NSLocalizedDescriptionKey: String(cString: sqlite3_errmsg(connection))])
        }
    }

    @concurrent private static func createV3Store(url: URL, keys: KeyMaterial, id: UUID,
                                                  date: Date, fixture: ClipboardPayload) async throws {
        let schema = Schema(versionedSchema: ClipDeskSchemaV3.self)
        let config = ModelConfiguration(schema: schema, url: url, cloudKitDatabase: .none)
        let container = try ModelContainer(for: schema, configurations: [config])
        let context = ModelContext(container)
        let crypto = CryptoService(keys: keys)
        try insertFixtureSeal(in: context, crypto: crypto)
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        let payload = try encoder.encode(fixture)
        let summary = try JSONEncoder().encode(["preview": fixture.preview, "kind": fixture.kind])
        let envelope = try crypto.seal(payload, id: id, purpose: .historyBlob)
        var blobs = HistoryBlobStore(storeURL: url)
        try blobs.put(envelope, id: id, artifact: .payload)
        context.insert(ClipDeskSchemaV3.HistoryRecord(
            id: id, fingerprint: crypto.fingerprint(payload),
            envelope: try crypto.seal(summary, id: id, purpose: .historySummary), capturedAt: date,
            payloadBytes: envelope.count, thumbnailBytes: 0
        ))
        try context.save()
    }

    private func regularFiles(in directory: URL) throws -> [URL] {
        let iterator = try XCTUnwrap(FileManager.default.enumerator(at: directory,
                                                                   includingPropertiesForKeys: [.isRegularFileKey]))
        return try iterator.compactMap { entry in
            guard let file = entry as? URL,
                  try file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else { return nil }
            return file
        }
    }

    @concurrent private static func createV1Store(url: URL, keys: KeyMaterial, id: UUID, fixture: Data,
                                                    history: ClipboardPayload? = nil) async throws {
        let schema = history == nil ? Schema(versionedSchema: ClipDeskSchemaV1.self)
            : Schema(versionedSchema: ClipDeskSchemaV2.self)
        let config = ModelConfiguration(schema: schema, url: url, cloudKitDatabase: .none)
        let container = try ModelContainer(for: schema, configurations: [config])
        let context = ModelContext(container)
        let crypto = CryptoService(keys: keys)
        try insertFixtureSeal(in: context, crypto: crypto)
        context.insert(ClipDeskSchemaV1.EncryptedRecord(id: id, envelope: try crypto.seal(
            fixture, id: id, purpose: .smallPayload
        )))
        if let history {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
            let bytes = try encoder.encode(history)
            context.insert(ClipDeskSchemaV2.HistoryRecord(
                id: id, fingerprint: crypto.fingerprint(bytes),
                envelope: try crypto.seal(bytes, id: id, purpose: .clipboardHistory),
                capturedAt: .now
            ))
        }
        try context.save()
    }

    private static func insertFixtureSeal(in context: ModelContext, crypto: CryptoService) throws {
        let sealID = UUID(uuid: (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1))
        let challenge = Data("ClipDesk.StoreSeal.v1".utf8)
        context.insert(ClipDeskSchemaV1.StoreSeal(id: sealID, envelope: try crypto.seal(
            crypto.fingerprint(challenge), id: sealID, purpose: .storeSeal
        )))
    }

}
