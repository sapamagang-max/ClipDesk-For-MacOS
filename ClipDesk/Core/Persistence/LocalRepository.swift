import CoreGraphics
import Foundation
import ImageIO
import SwiftData

enum StorageFailure: Error, Equatable {
    case unavailable
    case invalidStoreSeal
    case duplicateRecord
    case historyFull
    case diskFull
    case missingBlob
    case historyChanged
}

enum ClipDeskSchemaV1: VersionedSchema {
    static let versionIdentifier = Schema.Version(1, 0, 0)
    static var models: [any PersistentModel.Type] { [EncryptedRecord.self, StoreSeal.self] }

    @Model
    final class EncryptedRecord {
        @Attribute(.unique) var id: UUID
        var envelope: Data

        init(id: UUID, envelope: Data) {
            self.id = id
            self.envelope = envelope
        }
    }

    @Model
    final class StoreSeal {
        @Attribute(.unique) var id: UUID
        var envelope: Data

        init(id: UUID, envelope: Data) {
            self.id = id
            self.envelope = envelope
        }
    }
}

enum ClipDeskSchemaV2: VersionedSchema {
    static let versionIdentifier = Schema.Version(2, 0, 0)
    static var models: [any PersistentModel.Type] { ClipDeskSchemaV1.models + [HistoryRecord.self] }

    @Model
    final class HistoryRecord {
        @Attribute(.unique) var id: UUID
        @Attribute(.unique) var fingerprint: Data
        var envelope: Data
        var firstCapturedAt: Date
        var lastCapturedAt: Date
        var count: Int

        init(id: UUID, fingerprint: Data, envelope: Data, capturedAt: Date) {
            self.id = id
            self.fingerprint = fingerprint
            self.envelope = envelope
            firstCapturedAt = capturedAt
            lastCapturedAt = capturedAt
            count = 1
        }
    }
}

enum ClipDeskSchemaV3: VersionedSchema {
    static let versionIdentifier = Schema.Version(3, 0, 0)
    static var models: [any PersistentModel.Type] { ClipDeskSchemaV1.models + [HistoryRecord.self] }

    @Model
    final class HistoryRecord {
        @Attribute(.unique) var id: UUID
        @Attribute(.unique) var fingerprint: Data
        var envelope: Data
        var firstCapturedAt: Date
        var lastCapturedAt: Date
        var count: Int
        var payloadBytes: Int = 0
        var thumbnailBytes: Int = 0

        init(id: UUID, fingerprint: Data, envelope: Data, capturedAt: Date,
             payloadBytes: Int, thumbnailBytes: Int) {
            self.id = id
            self.fingerprint = fingerprint
            self.envelope = envelope
            self.firstCapturedAt = capturedAt
            self.lastCapturedAt = capturedAt
            self.count = 1
            self.payloadBytes = payloadBytes
            self.thumbnailBytes = thumbnailBytes
        }
    }
}

struct HistoryLimits: Sendable {
    var count = 2_000
    var bytes = 500 * 1024 * 1024
    var lifetime: TimeInterval = 7 * 24 * 60 * 60
}

struct HistoryEntry: Identifiable, Sendable {
    let id: UUID
    let preview: String
    let kind: String
    let lastCapturedAt: Date
    let count: Int
    let hasThumbnail: Bool
    let isAvailable: Bool
}

enum ClipDeskMigrationPlan: SchemaMigrationPlan {
    static var schemas: [any VersionedSchema.Type] { [ClipDeskSchemaV1.self, ClipDeskSchemaV2.self, ClipDeskSchemaV3.self, ClipDeskSchemaV4.self, ClipDeskSchemaV5.self] }
    static var stages: [MigrationStage] {
        [
            .lightweight(fromVersion: ClipDeskSchemaV1.self, toVersion: ClipDeskSchemaV2.self),
            .lightweight(fromVersion: ClipDeskSchemaV2.self, toVersion: ClipDeskSchemaV3.self),
            .lightweight(fromVersion: ClipDeskSchemaV3.self, toVersion: ClipDeskSchemaV4.self),
            .lightweight(fromVersion: ClipDeskSchemaV4.self, toVersion: ClipDeskSchemaV5.self)
        ]
    }
}

actor LocalRepository: ModelActor {
    enum Location: Sendable {
        case applicationSupport
        case file(URL)
        case memory
    }

    nonisolated let modelExecutor: any ModelExecutor
    nonisolated let modelContainer: ModelContainer

    let crypto: CryptoService
    private var limits: HistoryLimits
    private var retired = false
    var blobs: HistoryBlobStore
    private var trackedCount = 0
    private var trackedBytes = 0
    private var nextPrune = Date.distantPast

    private struct HistorySummary: Codable {
        let preview: String
        let kind: String
    }
    private static let sealChallenge = Data("ClipDesk.StoreSeal.v1".utf8)
    private static let sealID = UUID(uuid: (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1))

    private init(container: ModelContainer, crypto: CryptoService, url: URL?, limits: HistoryLimits) {
        modelContainer = container
        let context = ModelContext(container)
        context.autosaveEnabled = false
        modelExecutor = DefaultSerialModelExecutor(modelContext: context)
        self.crypto = crypto
        self.blobs = HistoryBlobStore(storeURL: url)
        self.limits = limits
    }

    @concurrent
    static func open(at location: Location, keychain: any KeychainClient,
                     limits: HistoryLimits = HistoryLimits(), now: Date = .now) async throws -> LocalRepository {
        try Task.checkCancellation()
        let url = try storeURL(location)
        if let url, try resetIsPending(for: url) { throw ResetFailure.incomplete }
        let existed = try url.map { url in
            let databaseExists = try isExistingStore(url)
            if !databaseExists {
                do {
                    _ = try FileManager.default.attributesOfItem(atPath: url.appendingPathExtension("assets").path)
                    // Existing blobs with a missing database are a recovery case, never a new install.
                    throw StorageFailure.unavailable
                } catch let error as CocoaError where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile {
                    return false
                }
            }
            return databaseExists
        } ?? false
        let crypto = CryptoService(keys: try KeyStore(keychain: keychain).load(existingStore: existed))
        try Task.checkCancellation()

        let schema = Schema(versionedSchema: ClipDeskSchemaV5.self)
        let container: ModelContainer
        do {
            let configuration: ModelConfiguration
            if let url {
                try FileManager.default.createDirectory(
                    at: url.deletingLastPathComponent(),
                    withIntermediateDirectories: true,
                    attributes: [.posixPermissions: 0o700]
                )
                configuration = ModelConfiguration(schema: schema, url: url, cloudKitDatabase: .none)
            } else {
                configuration = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
            }
            container = try ModelContainer(for: schema, migrationPlan: ClipDeskMigrationPlan.self,
                                           configurations: [configuration])
        } catch {
            throw StorageFailure.unavailable
        }
        let repository = LocalRepository(container: container, crypto: crypto, url: url, limits: limits)
        try await repository.verifyStoreSeal()
        try await repository.maintainHistory(now: now)
        try Task.checkCancellation()
        return repository
    }

    func retire() {
        retired = true
        modelContext.rollback()
    }

    func requireActive() throws {
        try Task.checkCancellation()
        guard !retired else { throw ResetFailure.incomplete }
    }

    func excludedApplications() throws -> Set<String> {
        try requireActive()
        guard let data = try loadSmallPayload(id: Self.exclusionsID) else { return [] }
        return Set(try JSONDecoder().decode([String].self, from: data))
    }

    func saveExcludedApplications(_ values: Set<String>) throws {
        try requireActive()
        guard values.count <= 100, values.allSatisfy({ !$0.isEmpty && $0.utf8.count <= 256 })
        else { throw StorageFailure.unavailable }
        let id = Self.exclusionsID
        let envelope = try crypto.seal(JSONEncoder().encode(values.sorted()), id: id, purpose: .smallPayload)
        if let record = try record(id) { record.envelope = envelope }
        else { modelContext.insert(ClipDeskSchemaV1.EncryptedRecord(id: id, envelope: envelope)) }
        try saveChanges()
    }

    private static let exclusionsID = UUID(uuid: (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 2))

    func historyRemovalCount(for requested: HistoryLimits, now: Date = .now) throws -> Int {
        try requireActive()
        return try expiredAndExcess(now: now, limits: requested, keeping: nil).removed.count
    }

    func applyHistoryLimits(_ requested: HistoryLimits, expectedCount: Int, now: Date = .now) throws {
        try requireActive()
        let plan = try expiredAndExcess(now: now, limits: requested, keeping: nil)
        guard plan.removed.count == expectedCount else { throw StorageFailure.historyChanged }
        try removeHistory(plan.removed)
        limits = requested
        trackedCount = plan.count
        trackedBytes = plan.bytes
        nextPrune = now.addingTimeInterval(900)
    }

    func saveSmallPayload(_ plaintext: Data, id: UUID = UUID()) throws -> UUID {
        try requireActive()
        guard try record(id) == nil else { throw StorageFailure.duplicateRecord }
        let envelope = try crypto.seal(plaintext, id: id, purpose: .smallPayload)
        modelContext.insert(ClipDeskSchemaV1.EncryptedRecord(id: id, envelope: envelope))
        try saveChanges()
        return id
    }

    func loadSmallPayload(id: UUID) throws -> Data? {
        try requireActive()
        guard let record = try record(id) else { return nil }
        return try crypto.open(record.envelope, id: id, purpose: .smallPayload)
    }

    func capture(_ payload: ClipboardPayload, at date: Date, sensitiveHeuristics: Bool = true) throws {
        try requireActive()
        guard payload.isValid else { throw SecurityFailure.corruptPayload }

        let privacy = PrivacyPolicy(sensitiveHeuristics: sensitiveHeuristics)
        var firstImage: CGImageSource?
        for part in payload.items.joined() {
            try requireActive()
            if ImageThumbnail.types.contains(part.type) {
                guard let source = ImageThumbnail.checkedSource(part.data, type: part.type) else {
                    throw ClipboardFailure.invalidImage
                }
                if firstImage == nil { firstImage = source }
            } else {
                let text = String(data: part.data, encoding: .utf8) ?? String(data: part.data, encoding: .isoLatin1) ?? ""
                guard privacy.rejectText(text) == nil else { throw ClipboardFailure.sensitiveContent }
            }
        }

        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        let bytes = try encoder.encode(payload)
        let rawBytes = payload.items.joined().reduce(0) { $0 + $1.data.count }
        // Keep stable fingerprints for Phase 2 candidates. Larger transactions hash the binary encoding.
        let fingerprint: Data
        if rawBytes <= ClipboardPayload.legacyMaxBytes {
            let legacyEncoder = JSONEncoder()
            legacyEncoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
            fingerprint = crypto.fingerprint(try legacyEncoder.encode(payload))
        } else {
            fingerprint = crypto.fingerprint(bytes)
        }

        let descriptor = FetchDescriptor<ClipDeskSchemaV3.HistoryRecord>(
            predicate: #Predicate { $0.fingerprint == fingerprint }
        )
        if let existing = try modelContext.fetch(descriptor).first {
            guard try decodeHistory(existing) == payload else { throw SecurityFailure.corruptPayload }
            existing.lastCapturedAt = max(date, existing.lastCapturedAt)
            if existing.count < Int.max { existing.count += 1 }
            do {
                try pruneHistory(now: date, keeping: existing.id)
            } catch {
                modelContext.rollback()
                throw error
            }
            return
        }

        let id = UUID()
        let summary = HistorySummary(preview: payload.preview, kind: payload.kind)
        let summaryEnvelope = try crypto.seal(JSONEncoder().encode(summary), id: id, purpose: .historySummary)
        let payloadEnvelope = try crypto.seal(bytes, id: id, purpose: .historyBlob)
        let thumbnailEnvelope = try firstImage.flatMap(ImageThumbnail.makePNG).map {
            try crypto.seal($0, id: id, purpose: .historyThumbnail)
        }
        let thumbnailBytes = thumbnailEnvelope?.count ?? 0
        let total = summaryEnvelope.count + payloadEnvelope.count + thumbnailBytes
        guard total <= limits.bytes, limits.count > 0 else { throw StorageFailure.historyFull }
        try blobs.checkDiskReserve(incoming: total)
        try requireActive()

        do {
            try blobs.put(payloadEnvelope, id: id, artifact: .payload)
            if let thumbnailEnvelope { try blobs.put(thumbnailEnvelope, id: id, artifact: .thumbnail) }
            modelContext.insert(ClipDeskSchemaV3.HistoryRecord(
                id: id, fingerprint: fingerprint, envelope: summaryEnvelope, capturedAt: date,
                payloadBytes: payloadEnvelope.count, thumbnailBytes: thumbnailBytes
            ))
            try pruneHistory(now: date, keeping: id, insertedBytes: total)
        } catch {
            modelContext.rollback()
            blobs.remove(id: id)
            throw error
        }
    }

    func recentHistory() throws -> [HistoryEntry] {
        try requireActive()
        var descriptor = FetchDescriptor<ClipDeskSchemaV3.HistoryRecord>(
            sortBy: [.init(\.lastCapturedAt, order: .reverse), .init(\.id)]
        )
        descriptor.fetchLimit = 40
        return try modelContext.fetch(descriptor).map(historyEntry)
    }

    func historyEntry(_ record: ClipDeskSchemaV3.HistoryRecord) throws -> HistoryEntry {
        let summary: HistorySummary
        if record.payloadBytes == 0 {
            let payload = try decodeHistory(record)
            summary = HistorySummary(preview: payload.preview, kind: payload.kind)
        } else {
            let bytes = try crypto.open(record.envelope, id: record.id, purpose: .historySummary)
            summary = try JSONDecoder().decode(HistorySummary.self, from: bytes)
        }
        return HistoryEntry(id: record.id, preview: summary.preview, kind: summary.kind,
                            lastCapturedAt: record.lastCapturedAt, count: record.count,
                            hasThumbnail: record.thumbnailBytes > 0,
                            isAvailable: record.payloadBytes == 0 || blobs.contains(
                                id: record.id, artifact: .payload, expectedBytes: record.payloadBytes
                            ))
    }

    func thumbnail(id: UUID, size: Int = 64) throws -> CGImage? {
        try requireActive()
        guard let record = try historyRecord(id), record.thumbnailBytes > 0 else { return nil }
        let bytes = try blobs.read(id: id, artifact: .thumbnail, expectedBytes: record.thumbnailBytes,
                                   limit: ImageThumbnail.maxThumbnailBytes + CryptoService.envelopeOverhead)
        return ImageThumbnail.displayImage(try crypto.open(bytes, id: id, purpose: .historyThumbnail), size: size)
    }

    func deleteHistory(id: UUID?) throws {
        try requireActive()
        let records: [ClipDeskSchemaV3.HistoryRecord]
        if let id {
            records = try historyRecord(id).map { [$0] } ?? []
        } else {
            records = try modelContext.fetch(FetchDescriptor<ClipDeskSchemaV3.HistoryRecord>())
        }
        try removeHistory(records)
    }

    func maintainHistory(now: Date = .now) throws {
        try requireActive()
        try pruneHistory(now: now, force: true)
        let records = try modelContext.fetch(FetchDescriptor<ClipDeskSchemaV3.HistoryRecord>())
        let saved = try modelContext.fetch(FetchDescriptor<ClipDeskSchemaV4.SavedRecord>())
        try blobs.sweep(payloads: Set(records.filter { $0.payloadBytes > 0 }.map(\.id)).union(saved.map(\.blobID)),
                        thumbnails: Set(records.filter { $0.thumbnailBytes > 0 }.map(\.id))
                            .union(saved.filter { $0.thumbnailBytes > 0 }.map(\.blobID)),
                        olderThan: now.addingTimeInterval(-3_600))
    }

    private func pruneHistory(now: Date, keeping: UUID? = nil, insertedBytes: Int? = nil, force: Bool = false) throws {
        let projectedCount = trackedCount + (insertedBytes == nil ? 0 : 1)
        let projectedBytes = trackedBytes + (insertedBytes ?? 0)
        if !force, now < nextPrune, projectedCount <= limits.count, projectedBytes <= limits.bytes {
            if modelContext.hasChanges { try saveChanges() }
            trackedCount = projectedCount
            trackedBytes = projectedBytes
            return
        }
        let plan = try expiredAndExcess(now: now, limits: limits, keeping: keeping)
        try removeHistory(plan.removed)
        trackedCount = plan.count
        trackedBytes = plan.bytes
        nextPrune = now.addingTimeInterval(900)
    }

    private func expiredAndExcess(now: Date, limits: HistoryLimits, keeping: UUID?) throws
        -> (removed: [ClipDeskSchemaV3.HistoryRecord], count: Int, bytes: Int) {
        let ordering = [SortDescriptor<ClipDeskSchemaV3.HistoryRecord>(\.lastCapturedAt),
                        SortDescriptor<ClipDeskSchemaV3.HistoryRecord>(\.id)]
        let records = try modelContext.fetch(FetchDescriptor(sortBy: ordering))
        let expiry = now.addingTimeInterval(-limits.lifetime)
        var removed = records.filter { $0.id != keeping && $0.lastCapturedAt <= expiry }
        let survivors = records.filter { $0.id == keeping || $0.lastCapturedAt > expiry }
        var count = survivors.count
        var bytes = survivors.reduce(0) { $0 + storedBytes($1) }
        for record in survivors where record.id != keeping && (count > limits.count || bytes > limits.bytes) {
            removed.append(record)
            count -= 1
            bytes -= storedBytes(record)
        }
        return (removed, count, bytes)
    }

    private func storedBytes(_ record: ClipDeskSchemaV3.HistoryRecord) -> Int {
        // Bound values before adding so corrupted metadata cannot overflow quota accounting.
        let cap = CryptoService.maxHistoryBlobBytes + CryptoService.envelopeOverhead
        return record.envelope.count + max(0, min(record.payloadBytes, cap))
            + max(0, min(record.thumbnailBytes, ImageThumbnail.maxThumbnailBytes + CryptoService.envelopeOverhead))
    }

    private func removeHistory(_ records: [ClipDeskSchemaV3.HistoryRecord]) throws {
        let removedCount = records.count
        let removedBytes = records.reduce(0) { $0 + storedBytes($1) }
        let ids = records.filter { $0.payloadBytes > 0 }.map(\.id)
        for record in records { modelContext.delete(record) }
        if modelContext.hasChanges { try saveChanges() }
        trackedCount = max(0, trackedCount - removedCount)
        trackedBytes = max(0, trackedBytes - removedBytes)
        for id in ids { blobs.remove(id: id) }
    }

    func historyPayload(id: UUID) throws -> ClipboardPayload {
        try requireActive()
        guard let record = try historyRecord(id) else { throw ClipboardFailure.missingItem }
        return try decodeHistory(record)
    }

    private func historyRecord(_ id: UUID) throws -> ClipDeskSchemaV3.HistoryRecord? {
        let descriptor = FetchDescriptor<ClipDeskSchemaV3.HistoryRecord>(predicate: #Predicate { $0.id == id })
        return try modelContext.fetch(descriptor).first
    }

    func decodeHistory(_ record: ClipDeskSchemaV3.HistoryRecord) throws -> ClipboardPayload {
        let payload: ClipboardPayload
        if record.payloadBytes == 0 {
            let bytes = try crypto.open(record.envelope, id: record.id, purpose: .clipboardHistory)
            payload = try JSONDecoder().decode(ClipboardPayload.self, from: bytes)
        } else {
            let bytes = try blobs.read(id: record.id, artifact: .payload, expectedBytes: record.payloadBytes,
                                       limit: CryptoService.maxHistoryBlobBytes + CryptoService.envelopeOverhead)
            payload = try PropertyListDecoder().decode(ClipboardPayload.self, from: crypto.open(
                bytes, id: record.id, purpose: .historyBlob
            ))
        }
        guard payload.isValid else { throw SecurityFailure.corruptPayload }
        return payload
    }

    private func verifyStoreSeal() throws {
        try requireActive()
        var descriptor = FetchDescriptor<ClipDeskSchemaV1.StoreSeal>()
        descriptor.fetchLimit = 2
        let seals: [ClipDeskSchemaV1.StoreSeal]
        do {
            seals = try modelContext.fetch(descriptor)
        } catch {
            throw StorageFailure.unavailable
        }

        if let seal = seals.first {
            guard seals.count == 1, seal.id == Self.sealID,
                  let fingerprint = try? crypto.open(seal.envelope, id: seal.id, purpose: .storeSeal),
                  crypto.verifiesFingerprint(fingerprint, for: Self.sealChallenge)
            else { throw StorageFailure.invalidStoreSeal }
            return
        }

        // Recover only an empty store interrupted before its first committed seal.
        var records = FetchDescriptor<ClipDeskSchemaV1.EncryptedRecord>()
        records.fetchLimit = 1
        var history = FetchDescriptor<ClipDeskSchemaV3.HistoryRecord>()
        history.fetchLimit = 1
        var saved = FetchDescriptor<ClipDeskSchemaV4.SavedRecord>()
        saved.fetchLimit = 1
        var folders = FetchDescriptor<ClipDeskSchemaV4.FolderRecord>()
        folders.fetchLimit = 1
        var tasks = FetchDescriptor<ClipDeskSchemaV5.TaskRecord>()
        tasks.fetchLimit = 1
        do {
            guard try modelContext.fetch(records).isEmpty, try modelContext.fetch(history).isEmpty,
                  try modelContext.fetch(saved).isEmpty, try modelContext.fetch(folders).isEmpty,
                  try modelContext.fetch(tasks).isEmpty
            else { throw StorageFailure.invalidStoreSeal }
        } catch is StorageFailure {
            throw StorageFailure.invalidStoreSeal
        } catch {
            throw StorageFailure.unavailable
        }
        let envelope = try crypto.seal(crypto.fingerprint(Self.sealChallenge), id: Self.sealID, purpose: .storeSeal)
        modelContext.insert(ClipDeskSchemaV1.StoreSeal(id: Self.sealID, envelope: envelope))
        try saveChanges()
    }

    private func record(_ id: UUID) throws -> ClipDeskSchemaV1.EncryptedRecord? {
        var descriptor = FetchDescriptor<ClipDeskSchemaV1.EncryptedRecord>(predicate: #Predicate { $0.id == id })
        descriptor.fetchLimit = 1
        do {
            return try modelContext.fetch(descriptor).first
        } catch {
            throw StorageFailure.unavailable
        }
    }

    func saveChanges() throws {
        do {
            try modelContext.save()
        } catch {
            modelContext.rollback()
            throw StorageFailure.unavailable
        }
    }

    static func storeURL(_ location: Location) throws -> URL? {
        switch location {
        case .memory: return nil
        case .file(let url): return url
        case .applicationSupport:
            guard let directory = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            else { throw StorageFailure.unavailable }
            return directory.appendingPathComponent("ClipDesk/Store/ClipDesk.store")
        }
    }

    private static func isExistingStore(_ url: URL) throws -> Bool {
        var hasStore = false
        for suffix in ["", "-wal", "-shm", "-journal"] {
            do {
                let attributes = try FileManager.default.attributesOfItem(atPath: url.path + suffix)
                guard attributes[.type] as? FileAttributeType == .typeRegular else {
                    throw StorageFailure.unavailable
                }
                if suffix.isEmpty {
                    hasStore = true
                } else if !hasStore {
                    // A missing primary file is not a new store when SQLite sidecars remain.
                    throw StorageFailure.unavailable
                }
            } catch let error as CocoaError where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile {
                continue
            } catch {
                throw StorageFailure.unavailable
            }
        }
        guard hasStore else { return false }
        do {
            let file = try FileHandle(forReadingFrom: url)
            let header = Data("SQLite format 3\0".utf8)
            let actualHeader = try file.read(upToCount: header.count)
            try file.close()
            guard actualHeader == header else { throw StorageFailure.unavailable }
        } catch {
            throw StorageFailure.unavailable
        }
        return true
    }
}
