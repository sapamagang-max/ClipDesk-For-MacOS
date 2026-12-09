import Foundation
import SwiftData
import XCTest
@testable import ClipDesk

final class RepositoryTests: XCTestCase {
    @MainActor
    func testEncryptionAtRestAndReopen() async throws {
        let directory = try makeDirectory()
        defer { remove(directory) }
        let url = directory.appendingPathComponent("ClipDesk.store")
        let keychain = MemoryKeychain()
        let fixture = "CLIPDESK_SENTINEL_U5T9_ONLY_FIXTURE"
        let repository = try await LocalRepository.open(at: .file(url), keychain: keychain)
        let id = try await repository.saveSmallPayload(Data(fixture.utf8))

        let files = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.isRegularFileKey]).filter { try $0.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true }
        XCTAssertTrue(files.contains { $0.standardizedFileURL == url.standardizedFileURL })
        XCTAssertTrue(files.contains { $0.lastPathComponent.hasSuffix("-wal") })
        for file in files {
            let bytes = try Data(contentsOf: file)
            XCTAssertNil(bytes.range(of: Data(fixture.utf8)))
            XCTAssertNil(bytes.range(of: try XCTUnwrap(fixture.data(using: .utf16LittleEndian))))
        }

        let reopened = try await LocalRepository.open(at: .file(url), keychain: keychain)
        let result = try await reopened.loadSmallPayload(id: id)
        XCTAssertEqual(result, Data(fixture.utf8))
        XCTAssertEqual(keychain.inserts, 1)
    }

    @MainActor
    func testMissingKeyLeavesExistingStoreUnchanged() async throws {
        let directory = try makeDirectory()
        defer { remove(directory) }
        let url = directory.appendingPathComponent("ClipDesk.store")
        let repository = try await LocalRepository.open(at: .file(url), keychain: MemoryKeychain())
        _ = try await repository.saveSmallPayload(Data([1, 2, 3]))
        let before = try snapshot(directory)
        let missing = MemoryKeychain()

        do {
            _ = try await LocalRepository.open(at: .file(url), keychain: missing)
            XCTFail("Existing store accepted without its keys")
        } catch {
            XCTAssertEqual(error as? SecurityFailure, .missingKey)
        }
        XCTAssertEqual(missing.inserts, 0)
        XCTAssertEqual(try snapshot(directory), before)
        withExtendedLifetime(repository) {}
    }

    @MainActor
    func testKeychainReadAndWriteFailureDoNotCreateStore() async throws {
        let directory = try makeDirectory()
        defer { remove(directory) }
        let url = directory.appendingPathComponent("ClipDesk.store")
        let failure = SecurityFailure.keychainUnavailable(-34018)
        let unavailable = MemoryKeychain(readFailure: failure)
        for keychain in [unavailable, MemoryKeychain(writeFailure: failure)] {
            do {
                _ = try await LocalRepository.open(at: .file(url), keychain: keychain)
                XCTFail("Repository opened after Keychain failure")
            } catch {
                XCTAssertEqual(error as? SecurityFailure, failure)
            }
            XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
        }
        XCTAssertEqual(unavailable.inserts, 0)
    }

    @MainActor
    func testDatabaseInitializationFailureDoesNotReplaceExistingFile() async throws {
        let directory = try makeDirectory()
        defer { remove(directory) }
        let url = directory.appendingPathComponent("ClipDesk.store")
        let corrupt = Data("synthetic invalid SQLite fixture".utf8)
        try corrupt.write(to: url)
        let keychain = MemoryKeychain(data: KeyMaterial().encoded)

        do {
            _ = try await LocalRepository.open(at: .file(url), keychain: keychain)
            XCTFail("Invalid store opened")
        } catch {
            XCTAssertEqual(error as? StorageFailure, .unavailable)
        }
        XCTAssertEqual(try Data(contentsOf: url), corrupt)
        XCTAssertEqual(keychain.inserts, 0)
    }

    @MainActor
    func testWrongAuthenticationKeyRejectsExistingStore() async throws {
        let directory = try makeDirectory()
        defer { remove(directory) }
        let url = directory.appendingPathComponent("ClipDesk.store")
        let encryption = Data(repeating: 1, count: 32)
        let original = MemoryKeychain(data: encryption + Data(repeating: 2, count: 32))
        let replaced = MemoryKeychain(data: encryption + Data(repeating: 3, count: 32))
        let repository = try await LocalRepository.open(at: .file(url), keychain: original)
        let id = try await repository.saveSmallPayload(Data([42]))

        do {
            _ = try await LocalRepository.open(at: .file(url), keychain: replaced)
            XCTFail("Store opened with a replacement authentication key")
        } catch {
            XCTAssertEqual(error as? StorageFailure, .invalidStoreSeal)
        }
        XCTAssertEqual(replaced.inserts, 0)
        let originalResult = try await repository.loadSmallPayload(id: id)
        XCTAssertEqual(originalResult, Data([42]))
    }

    @MainActor
    func testTamperedRowFailsClosed() async throws {
        let directory = try makeDirectory()
        defer { remove(directory) }
        let url = directory.appendingPathComponent("ClipDesk.store")
        let keychain = MemoryKeychain()
        let initial = try await LocalRepository.open(at: .file(url), keychain: keychain)
        let id = try await initial.saveSmallPayload(Data([42]))
        try await Self.tamperRecord(in: initial.modelContainer)
        let reopened = try await LocalRepository.open(at: .file(url), keychain: keychain)
        do {
            _ = try await reopened.loadSmallPayload(id: id)
            XCTFail("Tampered ciphertext was decrypted")
        } catch {
            XCTAssertEqual(error as? SecurityFailure, .corruptPayload)
        }
    }

    @concurrent
    private static func tamperRecord(in container: ModelContainer) async throws {
        let context = ModelContext(container)
        let records = try context.fetch(FetchDescriptor<ClipDeskSchemaV1.EncryptedRecord>())
        let record = try XCTUnwrap(records.first)
        var damaged = record.envelope
        damaged[damaged.endIndex - 1] ^= 0xff
        record.envelope = damaged
        try context.save()
    }

    private func makeDirectory() throws -> URL {
        let directory = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        return directory
    }

    private func remove(_ directory: URL) {
        do { try FileManager.default.removeItem(at: directory) } catch { XCTFail("Fixture cleanup failed") }
    }

    private func snapshot(_ directory: URL) throws -> [String: Data] {
        var result: [String: Data] = [:]
        let files = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.isRegularFileKey])
        for file in files {
            guard try file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else { continue }
            result[file.lastPathComponent] = try Data(contentsOf: file)
        }
        return result
    }
}
