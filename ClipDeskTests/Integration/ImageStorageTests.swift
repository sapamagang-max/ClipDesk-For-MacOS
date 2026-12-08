import AppKit
import ImageIO
import SwiftData
import XCTest
@testable import ClipDesk

final class ImageStorageTests: XCTestCase {
    @MainActor
    func testBrowserCopyImageWithHTMLWrapperIsStoredAsImage() async throws {
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let engine = ClipboardEngine(board: SystemClipboardBoard(pasteboard: board),
                                     privacy: PrivacyPolicy(allowsUnknownSource: true))
        engine.start()
        let png = try fixtureImage(type: "public.png", width: 80, height: 60)
        let item = NSPasteboardItem()
        item.setData(png, forType: .png)
        item.setString("<img src='https://example.invalid/image'>", forType: .html)
        item.setString("https://example.invalid/image", forType: .URL)
        board.clearContents()
        XCTAssertTrue(board.writeObjects([item]))
        let payload = try XCTUnwrap(engine.next(permission: true, frontmost: { "com.google.Chrome" })?.0)
        XCTAssertEqual(payload.items, [[.init(type: "public.png", data: png)]])
        let repo = try await LocalRepository.open(at: .memory, keychain: MemoryKeychain())
        try await repo.capture(payload, at: .now)
        let rows = try await repo.recentHistory()
        XCTAssertEqual(rows.first?.kind, "Gambar")
        XCTAssertEqual(rows.first?.hasThumbnail, true)
    }

    @MainActor
    func testEncryptedThumbnailAndOriginalImageRoundTrip() async throws {
        let directory = try temporaryDirectory()
        defer { cleanup(directory) }
        let store = directory.appendingPathComponent("History.store")
        let image = try fixtureImage(type: "public.png", width: 700, height: 350)
        let tiff = try fixtureImage(type: "public.tiff", width: 9, height: 8)
        let jpeg = try fixtureImage(type: "public.jpeg", width: 9, height: 8)
        let payload = ClipboardPayload(items: [
            [.init(type: "public.png", data: image), .init(type: "public.tiff", data: tiff)],
            [.init(type: "public.jpeg", data: jpeg)]
        ])
        let key = MemoryKeychain()
        let repository = try await LocalRepository.open(at: .file(store), keychain: key)
        try await repository.capture(payload, at: .now)
        let entries = try await repository.recentHistory()
        let item = try XCTUnwrap(entries.first)
        XCTAssertEqual(item.kind, "Gambar")
        XCTAssertTrue(item.hasThumbnail)

        let display = try await repository.thumbnail(id: item.id)
        XCTAssertEqual(display?.width, 64)
        XCTAssertEqual(display?.height, 32)

        let encryptedThumbnail = try Data(contentsOf: artifact(store, item.id, "Thumbnails", "thumbenc"))
        let material = try XCTUnwrap(key.read())
        let crypto = CryptoService(keys: try KeyMaterial(encoded: material))
        let thumbnail = try crypto.open(encryptedThumbnail, id: item.id, purpose: .historyThumbnail)
        let thumbnailSource = try XCTUnwrap(ImageThumbnail.checkedSource(thumbnail, type: "public.png"))
        let thumbnailImage = try XCTUnwrap(CGImageSourceCreateImageAtIndex(thumbnailSource, 0, nil))
        XCTAssertEqual(max(thumbnailImage.width, thumbnailImage.height), 256)
        XCTAssertLessThanOrEqual(thumbnail.count, ImageThumbnail.maxThumbnailBytes)
        XCTAssertThrowsError(try crypto.open(encryptedThumbnail, id: item.id, purpose: .historyBlob))
        let encryptedOriginal = try Data(contentsOf: artifact(store, item.id, "Blobs", "clipenc"))
        XCTAssertNil(encryptedOriginal.range(of: image))
        XCTAssertNil(encryptedThumbnail.range(of: thumbnail))

        let reopened = try await LocalRepository.open(at: .file(store), keychain: key)
        let restored = try await reopened.historyPayload(id: item.id)
        XCTAssertEqual(restored, payload)
        let privateBoard = NSPasteboard.withUniqueName()
        defer { privateBoard.releaseGlobally() }
        let adapter = SystemClipboardBoard(pasteboard: privateBoard)
        _ = try adapter.write(restored)
        XCTAssertEqual(adapter.data(for: "public.png", item: 0), image)
        XCTAssertEqual(adapter.data(for: "public.tiff", item: 0), tiff)
        XCTAssertEqual(adapter.data(for: "public.jpeg", item: 1), jpeg)
        let savedID = try await reopened.saveHistory(id: item.id, draft: .init(title: "Fixture gambar"))
        try await reopened.deleteHistory(id: nil)
        try await reopened.maintainHistory(now: Date().addingTimeInterval(7_200))
        let collectionPayload = try await reopened.collectionPayload(id: savedID)
        let collectionThumbnail = try await reopened.collectionThumbnail(id: savedID)
        XCTAssertEqual(collectionPayload, payload)
        XCTAssertEqual(collectionThumbnail?.width, 64)

        let noImages = ClipboardEngine(board: adapter, privacy: PrivacyPolicy(allowsUnknownSource: true),
                                      savesImages: false)
        noImages.start()
        _ = try adapter.write(restored)
        XCTAssertNil(noImages.next(permission: true, frontmost: { nil }))
    }

    @MainActor
    func testDragCreatesReadableJPEGFileURLFromHistoryAndCollection() async throws {
        let directory = try temporaryDirectory()
        defer { cleanup(directory) }
        let repo = try await LocalRepository.open(at: .memory, keychain: MemoryKeychain())
        for type in ["public.png", "public.jpeg", "public.tiff"] {
            let original = try fixtureImage(type: type, width: 420, height: 180)
            try await repo.capture(ClipboardPayload(items: [[.init(type: type, data: original)]]), at: .now)
            let rows = try await repo.recentHistory()
            let id = try XCTUnwrap(rows.first?.id)
            let savedID = try await repo.saveHistory(id: id, draft: .init(title: "Gambar sintetis"))
            for saved in [false, true] {
                let files = DragFiles(directory: directory.appendingPathComponent("drag"))
                let data = try await repo.dragImageJPEG(id: saved ? savedID : id, saved: saved)
                let url = try await files.create(data)
                let board = NSPasteboard.withUniqueName()
                defer { board.releaseGlobally() }
                XCTAssertTrue(board.writeObjects([url as NSURL]))
                let transferred = try XCTUnwrap(board.string(forType: .fileURL))
                XCTAssertEqual(URL(string: transferred), url)
                XCTAssertEqual(url.pathExtension, "jpg")
                let attrs = try FileManager.default.attributesOfItem(atPath: url.path)
                XCTAssertEqual(attrs[.posixPermissions] as? Int, 0o600)
                let bytes = try Data(contentsOf: url)
                let source = try XCTUnwrap(ImageThumbnail.checkedSource(bytes, type: "public.jpeg"))
                let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
                XCTAssertEqual(image.width, 420)
                XCTAssertEqual(image.height, 180)
                if type == "public.jpeg" { XCTAssertEqual(bytes, original) }
                await files.cleanupAfterLaunch()
                XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
            }
        }
    }

    @MainActor
    func testRejectsMalformedMismatchedAndOversizedImages() async throws {
        XCTAssertFalse(ImageThumbnail.dimensionsAllowed(width: Int.max, height: Int.max))
        XCTAssertFalse(ImageThumbnail.dimensionsAllowed(width: 12_000, height: 12_000))
        XCTAssertTrue(ImageThumbnail.dimensionsAllowed(width: 8_000, height: 5_000))
        let small = try fixtureImage(type: "public.png", width: 3, height: 1)
        let wide = try fixtureImage(type: "public.png", width: 12_001, height: 1)
        let repository = try await LocalRepository.open(at: .memory, keychain: MemoryKeychain())
        for (type, bytes) in [("public.png", Data([1, 2, 3])), ("public.tiff", small), ("public.png", wide)] {
            let payload = ClipboardPayload(items: [[.init(type: type, data: bytes)]])
            do {
                try await repository.capture(payload, at: .now)
                XCTFail("Invalid image entered history")
            } catch {
                XCTAssertEqual(error as? ClipboardFailure, .invalidImage)
            }
        }
        XCTAssertFalse(ClipboardPayload(items: [[.init(type: "public.png",
            data: Data(count: ImageThumbnail.maxImageBytes + 1))]]).isValid)
        let entries = try await repository.recentHistory()
        XCTAssertTrue(entries.isEmpty)
    }

    @MainActor
    func testQuotaAndTTLRemoveOldestWithoutEvictingForOversizedItem() async throws {
        let directory = try temporaryDirectory()
        defer { cleanup(directory) }
        let store = directory.appendingPathComponent("History.store")
        let now = Date()
        let limits = HistoryLimits(count: 2, bytes: 1_024, lifetime: 600)
        let repo = try await LocalRepository.open(at: .file(store), keychain: MemoryKeychain(), limits: limits, now: now)
        try await repo.capture(text("old"), at: now)
        let originalItems = try await repo.recentHistory()
        let original = try XCTUnwrap(originalItems.first)
        let originalFile = artifact(store, original.id, "Blobs", "clipenc")
        XCTAssertTrue(FileManager.default.fileExists(atPath: originalFile.path))

        try await repo.capture(text("current"), at: now.addingTimeInterval(1))
        do {
            try await repo.capture(text(String(repeating: "x", count: 2_048)), at: now.addingTimeInterval(2))
            XCTFail("An oversized item was stored")
        } catch {
            XCTAssertEqual(error as? StorageFailure, .historyFull)
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: originalFile.path))
        try await repo.capture(text("new"), at: now.addingTimeInterval(3))
        let retained = try await repo.recentHistory()
        XCTAssertEqual(retained.map(\.preview), ["new", "current"])
        XCTAssertFalse(FileManager.default.fileExists(atPath: originalFile.path))
        try await repo.maintainHistory(now: now.addingTimeInterval(602))
        let afterTTL = try await repo.recentHistory()
        XCTAssertEqual(afterTTL.map(\.preview), ["new"])

        // A separate budget with room for one entry verifies byte eviction independently of count.
        let oneItemBytes = try FileManager.default.attributesOfItem(
            atPath: artifact(store, try XCTUnwrap(afterTTL.first).id, "Blobs", "clipenc").path
        )[.size] as? Int ?? 0
        let byteOnly = try await LocalRepository.open(at: .memory, keychain: MemoryKeychain(),
            limits: HistoryLimits(count: 50, bytes: oneItemBytes + 170, lifetime: 600))
        try await byteOnly.capture(text("one"), at: now)
        try await byteOnly.capture(text("two"), at: now.addingTimeInterval(1))
        let byteRetained = try await byteOnly.recentHistory()
        XCTAssertEqual(byteRetained.map(\.preview), ["two"])
    }

    @MainActor
    func testRecoveryKeepsCommittedDataAndLeavesMissingBlobVisible() async throws {
        let directory = try temporaryDirectory()
        defer { cleanup(directory) }
        let store = directory.appendingPathComponent("History.store")
        let now = Date()
        let key = MemoryKeychain()
        let repo = try await LocalRepository.open(at: .file(store), keychain: key, now: now)
        try await repo.capture(text("committed"), at: now)
        let entries = try await repo.recentHistory()
        let committed = try XCTUnwrap(entries.first)
        let stale = now.addingTimeInterval(-7_200)
        let orphan = artifact(store, UUID(), "Blobs", "clipenc")
        let staged = artifact(store, UUID(), "Staging", "tmpenc")
        let fresh = artifact(store, UUID(), "Staging", "tmpenc")
        let kept = artifact(store, committed.id, "Blobs", "clipenc")
        let outside = directory.appendingPathComponent("outside.synthetic")
        let link = artifact(store, UUID(), "Blobs", "clipenc")
        for file in [orphan, staged, fresh, outside] {
            try Data([0x01, 0x01, 0x02]).write(to: file)
        }
        for file in [orphan, staged, kept, outside] {
            try FileManager.default.setAttributes([.modificationDate: stale], ofItemAtPath: file.path)
        }
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: outside)

        let reopened = try await LocalRepository.open(at: .file(store), keychain: key, now: now)
        XCTAssertFalse(FileManager.default.fileExists(atPath: orphan.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: staged.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: fresh.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: outside.path))
        let restored = try await reopened.historyPayload(id: committed.id)
        XCTAssertEqual(restored, text("committed"))

        try FileManager.default.removeItem(at: kept)
        let recoverable = try await reopened.recentHistory()
        XCTAssertEqual(recoverable.first?.id, committed.id)
        XCTAssertEqual(recoverable.first?.isAvailable, false)
        do {
            _ = try await reopened.historyPayload(id: committed.id)
            XCTFail("A missing blob was restored")
        } catch {
            XCTAssertEqual(error as? StorageFailure, .missingBlob)
        }
        try FileManager.default.createSymbolicLink(at: kept, withDestinationURL: outside)
        let withLink = try await reopened.recentHistory()
        XCTAssertEqual(withLink.first?.isAvailable, false)
        do {
            _ = try await reopened.historyPayload(id: committed.id)
            XCTFail("Followed a substituted blob symlink")
        } catch {
            XCTAssertEqual(error as? StorageFailure, .unavailable)
        }
    }

    @MainActor
    func testPartialArtifactWriteRollsBackAndLargeTextPrivacyStillApplies() async throws {
        let directory = try temporaryDirectory()
        defer { cleanup(directory) }
        let store = directory.appendingPathComponent("History.store")
        let repo = try await LocalRepository.open(at: .file(store), keychain: MemoryKeychain())
        let thumbnailFolder = store.appendingPathExtension("assets").appendingPathComponent("Thumbnails")
        try FileManager.default.removeItem(at: thumbnailFolder)
        try Data([0]).write(to: thumbnailFolder)

        let png = try fixtureImage(type: "public.png", width: 10, height: 10)
        let withImage = ClipboardPayload(items: [[.init(type: "public.png", data: png)]])
        do {
            try await repo.capture(withImage, at: .now)
            XCTFail("Capture committed after a partial artifact write")
        } catch {
            XCTAssertEqual(error as? StorageFailure, .unavailable)
        }
        let blobFolder = store.appendingPathExtension("assets").appendingPathComponent("Blobs")
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: blobFolder.path).isEmpty)
        let entries = try await repo.recentHistory()
        XCTAssertTrue(entries.isEmpty)

        let large = String(repeating: "f", count: 900_000)
        let sensitive = text(large + "\nOTP: 123456")
        do {
            try await repo.capture(sensitive, at: .now)
            XCTFail("Large textual representation bypassed the privacy filter")
        } catch {
            XCTAssertEqual(error as? ClipboardFailure, .sensitiveContent)
        }
        let valid = text(large)
        try await repo.capture(valid, at: .now)
        let finalEntries = try await repo.recentHistory()
        let id = try XCTUnwrap(finalEntries.first?.id)
        let restored = try await repo.historyPayload(id: id)
        XCTAssertEqual(restored, valid)
    }

    @MainActor
    func testStressBoundsHistoryAfterTwoThousandCaptures() async throws {
        let now = Date()
        let repo = try await LocalRepository.open(at: .memory, keychain: MemoryKeychain(), now: now)
        for index in 0..<2_005 {
            try await repo.capture(text("stress \(index)"), at: now.addingTimeInterval(Double(index) / 10))
        }
        let recent = try await repo.recentHistory()
        let historyCount = try await Self.historyCount(in: repo.modelContainer)
        XCTAssertEqual(historyCount, 2_000)
        XCTAssertEqual(recent.count, 40)
        XCTAssertEqual(recent.first?.preview, "stress 2004")
        try await repo.maintainHistory(now: now.addingTimeInterval(7 * 24 * 3600 + 300))
        let expired = try await repo.recentHistory()
        XCTAssertTrue(expired.isEmpty)
    }

    @concurrent private static func historyCount(in container: ModelContainer) async throws -> Int {
        try ModelContext(container).fetchCount(FetchDescriptor<ClipDeskSchemaV3.HistoryRecord>())
    }

    private func text(_ string: String) -> ClipboardPayload {
        ClipboardPayload(items: [[.init(type: "public.utf8-plain-text", data: Data(string.utf8))]])
    }

    private func fixtureImage(type: String, width: Int, height: Int) throws -> Data {
        let context = try XCTUnwrap(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                            bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(red: 0.1, green: 0.5, blue: 0.8, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let buffer = try XCTUnwrap(CFDataCreateMutable(nil, 0))
        let destination = try XCTUnwrap(CGImageDestinationCreateWithData(buffer, type as CFString, 1, nil))
        CGImageDestinationAddImage(destination, try XCTUnwrap(context.makeImage()), nil)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        return buffer as Data
    }

    private func temporaryDirectory() throws -> URL {
        let path = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: path, withIntermediateDirectories: false)
        return path
    }

    private func cleanup(_ directory: URL) {
        do { try FileManager.default.removeItem(at: directory) } catch { XCTFail("Fixture cleanup failed") }
    }

    private func artifact(_ store: URL, _ id: UUID, _ folder: String, _ ext: String) -> URL {
        store.appendingPathExtension("assets").appendingPathComponent(folder).appendingPathComponent(id.uuidString)
            .appendingPathExtension(ext)
    }
}
