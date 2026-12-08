import CoreGraphics
import Foundation
import SwiftData

extension LocalRepository {
    private typealias Folder = ClipDeskSchemaV4.FolderRecord
    private typealias Saved = ClipDeskSchemaV4.SavedRecord

    private struct SavedMetadata: Codable {
        let title: String
        let note: String
        let mode: WorkspaceContent?
        let kind: String
        let preview: String
    }

    static let collectionByteLimit = 1_024 * 1024 * 1024
    static let collectionCountLimit = 2_000

    func folders() throws -> [WorkspaceFolder] {
        try requireActive()
        let records = try modelContext.fetch(FetchDescriptor<Folder>())
        let items = try modelContext.fetch(FetchDescriptor<Saved>())
        let counts = Dictionary(grouping: items, by: \.folderID).mapValues(\.count)
        let named = try records.map { record in
            WorkspaceFolder(id: record.id, name: try folderName(record), count: counts[record.id] ?? 0)
        }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        return [WorkspaceFolder(id: nil, name: WorkspaceFolder.defaultName, count: counts[nil] ?? 0)] + named
    }

    @discardableResult
    func saveFolder(name value: String, id existingID: UUID? = nil) throws -> UUID {
        try requireActive()
        let name = value.trimmingCharacters(in: .whitespacesAndNewlines)
        let canonical = WorkspaceQuery.normalize(name)
        guard (1...60).contains(name.count), name.utf8.count <= 1_024 else { throw WorkspaceFailure.invalidFolder }
        let fingerprint = crypto.fingerprint(Data(("folder\0" + canonical).utf8))
        let query = FetchDescriptor<Folder>(predicate: #Predicate { $0.nameFingerprint == fingerprint })
        let alreadyExists = try modelContext.fetch(query).contains { $0.id != existingID }
        if canonical == WorkspaceQuery.normalize(WorkspaceFolder.defaultName) || alreadyExists {
            throw WorkspaceFailure.duplicateFolder
        }
        let id = existingID ?? UUID()
        let envelope = try crypto.seal(Data(name.utf8), id: id, purpose: .folderName)
        if let existingID {
            guard let record = try folder(existingID) else { throw WorkspaceFailure.missingFolder }
            record.envelope = envelope
            record.nameFingerprint = fingerprint
        } else {
            modelContext.insert(Folder(id: id, nameFingerprint: fingerprint, envelope: envelope))
        }
        try saveChanges()
        return id
    }

    func deleteFolder(id: UUID, deleteItems: Bool, expectedCount: Int) throws {
        try requireActive()
        guard let record = try folder(id) else { throw WorkspaceFailure.missingFolder }
        let members = try modelContext.fetch(FetchDescriptor<Saved>(predicate: #Predicate { $0.folderID == id }))
        guard !deleteItems || members.count == expectedCount else { throw WorkspaceFailure.folderChanged }
        let removed = deleteItems ? members.map(\.blobID) : []
        for item in members {
            if deleteItems { modelContext.delete(item) } else { item.folderID = nil }
        }
        modelContext.delete(record)
        try saveChanges()
        for blobID in removed { blobs.remove(id: blobID) }
    }

    @discardableResult
    func saveDraft(_ draft: SavedDraft, id: UUID? = nil, source: ClipboardPayload? = nil) throws -> UUID {
        try requireActive()
        let title = draft.title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (1...120).contains(title.count), title.utf8.count <= 2_048 else { throw WorkspaceFailure.invalidTitle }
        guard draft.note.count <= 2_000, draft.note.utf8.count <= 12_000 else { throw WorkspaceFailure.noteTooLong }
        if let folderID = draft.folderID, try folder(folderID) == nil { throw WorkspaceFailure.missingFolder }

        let item = try id.map(savedItem)
        let previous = try item.map(savedMetadata)
        let payload: ClipboardPayload
        let mode: WorkspaceContent?
        let replacesBlob: Bool
        if let source {
            guard item == nil else { throw WorkspaceFailure.invalidText }
            payload = source
            mode = nil
            replacesBlob = true
        } else if let item, previous?.mode == nil {
            // Captured formats remain intact when editing metadata.
            let updated = SavedMetadata(title: title, note: draft.note, mode: nil,
                                        kind: previous?.kind ?? "", preview: previous?.preview ?? "")
            try replaceSavedMetadata(item, metadata: updated, draft: draft)
            return item.id
        } else {
            payload = try Self.manualPayload(draft)
            mode = draft.mode
            if let item {
                replacesBlob = try savedPayload(item) != payload
            } else {
                replacesBlob = true
            }
        }

        let metadata = SavedMetadata(title: title, note: draft.note, mode: mode,
                                     kind: mode == .template ? "Template" : payload.kind, preview: payload.preview)
        if let item, !replacesBlob {
            try replaceSavedMetadata(item, metadata: metadata, draft: draft)
            return item.id
        }
        return try persistSaved(id: id ?? UUID(), item: item, draft: draft, metadata: metadata, payload: payload)
    }

    func saveHistory(id: UUID, draft: SavedDraft) throws -> UUID {
        try requireActive()
        let payload = try historyPayload(id: id)
        // A captured plain string can be edited later without losing other representations.
        if payload.items.count == 1, let parts = payload.items.first, parts.count == 1,
           let part = parts.first, part.type == "public.utf8-plain-text",
           let text = String(data: part.data, encoding: .utf8), SavedDraft.containsText(text) {
            var editable = draft
            editable.mode = .text
            editable.text = text
            return try saveDraft(editable)
        }
        return try saveDraft(draft, source: payload)
    }

    func editor(id: UUID) throws -> SavedEditor {
        try requireActive()
        let record = try savedItem(id)
        let metadata = try savedMetadata(record)
        var draft = SavedDraft(title: metadata.title, note: metadata.note, folderID: record.folderID,
                              favorite: record.favorite, mode: metadata.mode ?? .text)
        if metadata.mode != nil {
            let payload = try savedPayload(record)
            guard let data = payload.items.first?.first(where: { $0.type == "public.utf8-plain-text" })?.data,
                  let text = String(data: data, encoding: .utf8) else { throw SecurityFailure.corruptPayload }
            draft.text = text
        }
        return SavedEditor(draft: draft, canEditContent: metadata.mode != nil)
    }

    func setFavorite(id: UUID, _ value: Bool) throws {
        try requireActive()
        let record = try savedItem(id)
        record.favorite = value
        record.updatedAt = .now
        try saveChanges()
    }

    func duplicateSaved(id: UUID) throws -> UUID {
        try requireActive()
        let original = try savedItem(id)
        let metadata = try savedMetadata(original)
        let newID = UUID()
        let draft = SavedDraft(title: metadata.title, note: metadata.note, folderID: original.folderID,
                              favorite: original.favorite, mode: metadata.mode ?? .text)
        return try persistSaved(id: newID, item: nil, draft: draft, metadata: metadata,
                                payload: savedPayload(original))
    }

    func deleteSaved(id: UUID) throws {
        try requireActive()
        let item = try savedItem(id)
        let blob = item.blobID
        modelContext.delete(item)
        try saveChanges()
        blobs.remove(id: blob)
    }

    func collectionPayload(id: UUID) throws -> ClipboardPayload {
        try requireActive()
        return try savedPayload(savedItem(id))
    }

    func collectionThumbnail(id: UUID, size: Int = 64) throws -> CGImage? {
        try requireActive()
        let item = try savedItem(id)
        guard item.thumbnailBytes > 0 else { return nil }
        let data = try blobs.read(id: item.blobID, artifact: .thumbnail, expectedBytes: item.thumbnailBytes,
                                  limit: ImageThumbnail.maxThumbnailBytes + CryptoService.envelopeOverhead)
        return ImageThumbnail.displayImage(try crypto.open(data, id: item.blobID, purpose: .savedThumbnail), size: size)
    }

    func searchHistory(_ query: WorkspaceQuery, offset: Int) throws -> WorkspacePage<HistoryEntry> {
        try requireActive()
        let limit = query.terms.isEmpty ? 40 : 16
        var descriptor = FetchDescriptor<ClipDeskSchemaV3.HistoryRecord>(
            sortBy: [.init(\.lastCapturedAt, order: .reverse), .init(\.id)]
        )
        descriptor.fetchOffset = offset
        descriptor.fetchLimit = limit
        let records = try modelContext.fetch(descriptor)
        let rows = try records.compactMap { record -> HistoryEntry? in
            try requireActive()
            let row = try historyEntry(record)
            guard query.filter.matches(row.kind) else { return nil }
            let remaining = query.matchMetadata([row.kind, row.preview])
            if remaining.isEmpty { return row }
            guard row.isAvailable, row.kind != "Gambar",
                  try query.matchesPayload(decodeHistory(record), remaining: remaining) else { return nil }
            return row
        }
        return WorkspacePage(rows: rows, nextOffset: records.count < limit ? nil : offset + limit)
    }

    func searchSaved(_ query: WorkspaceQuery, offset: Int, folderID: UUID?, filterFolder: Bool,
                     favorites: Bool, sortByName: Bool) throws -> WorkspacePage<SavedEntry> {
        try requireActive()
        let limit = query.terms.isEmpty ? 40 : 16
        var descriptor = FetchDescriptor<Saved>(
            predicate: #Predicate { (!filterFolder || $0.folderID == folderID) && (!favorites || $0.favorite) },
            sortBy: [.init(\.updatedAt, order: .reverse), .init(\.id)]
        )
        let folders = try Dictionary(uniqueKeysWithValues: modelContext.fetch(FetchDescriptor<Folder>()).map {
            ($0.id, try folderName($0))
        })
        let candidates: [(Saved, SavedMetadata)]
        if sortByName {
            let titled = try modelContext.fetch(descriptor).map { item in
                try requireActive()
                return (item, try savedMetadata(item).title)
            }.sorted {
                let result = $0.1.localizedStandardCompare($1.1)
                return result == .orderedSame ? $0.0.id.uuidString < $1.0.id.uuidString : result == .orderedAscending
            }
            candidates = try titled.dropFirst(offset).prefix(limit).map { ($0.0, try savedMetadata($0.0)) }
        } else {
            descriptor.fetchOffset = offset
            descriptor.fetchLimit = limit
            candidates = try modelContext.fetch(descriptor).map { ($0, try savedMetadata($0)) }
        }
        let rows = try candidates.compactMap { item, metadata -> SavedEntry? in
            try requireActive()
            guard query.filter.matches(metadata.kind) else { return nil }
            let name = item.folderID.flatMap { folders[$0] } ?? WorkspaceFolder.defaultName
            let available = blobs.contains(id: item.blobID, artifact: .payload, expectedBytes: item.originalBytes)
            let remaining = query.matchMetadata([metadata.title, metadata.note, metadata.preview, metadata.kind, name])
            if !remaining.isEmpty {
                guard available, metadata.kind != "Gambar",
                      try query.matchesPayload(savedPayload(item), remaining: remaining) else { return nil }
            }
            return SavedEntry(id: item.id, title: metadata.title, preview: metadata.preview, note: metadata.note,
                              kind: metadata.kind, folderID: item.folderID, folderName: name, favorite: item.favorite,
                              updatedAt: item.updatedAt, hasThumbnail: item.thumbnailBytes > 0, isAvailable: available)
        }
        return WorkspacePage(rows: rows, nextOffset: candidates.count < limit ? nil : offset + limit)
    }

    private static func manualPayload(_ draft: SavedDraft) throws -> ClipboardPayload {
        let data = Data(draft.text.utf8)
        guard SavedDraft.containsText(draft.text), data.count <= ClipboardPayload.maxTextBytes
        else { throw WorkspaceFailure.invalidText }

        var parts = [ClipboardPayload.Representation(type: "public.utf8-plain-text", data: data)]
        if draft.mode == .link {
            guard let url = URL(string: draft.text), let scheme = url.scheme?.lowercased(),
                  ["https", "http"].contains(scheme), let host = url.host, !host.isEmpty,
                  draft.text.rangeOfCharacter(from: .whitespacesAndNewlines) == nil
            else { throw WorkspaceFailure.invalidLink }
            parts.insert(.init(type: "public.url", data: data), at: 0)
        }
        let payload = ClipboardPayload(items: [parts])
        guard payload.isValid else { throw WorkspaceFailure.invalidText }
        return payload
    }

    private func persistSaved(id: UUID, item: Saved?, draft: SavedDraft, metadata: SavedMetadata,
                              payload: ClipboardPayload) throws -> UUID {
        try requireActive()
        guard payload.isValid else { throw SecurityFailure.corruptPayload }
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        let blobID = UUID()
        let encrypted = try crypto.seal(encoder.encode(payload), id: blobID, purpose: .savedBlob)
        var firstThumbnail: Data?
        for part in payload.items.joined() where ImageThumbnail.types.contains(part.type) {
            guard let source = ImageThumbnail.checkedSource(part.data, type: part.type) else { throw ClipboardFailure.invalidImage }
            if firstThumbnail == nil { firstThumbnail = ImageThumbnail.makePNG(from: source) }
        }
        let thumbnail = try firstThumbnail.map { try crypto.seal($0, id: blobID, purpose: .savedThumbnail) }
        let envelope = try crypto.seal(try JSONEncoder().encode(metadata), id: id, purpose: .savedMetadata)
        try verifySavedQuota(excluding: item?.id, additionalBytes: encrypted.count + (thumbnail?.count ?? 0) + envelope.count)
        try blobs.checkDiskReserve(incoming: encrypted.count + (thumbnail?.count ?? 0) + envelope.count)
        try requireActive()

        let oldBlob = item?.blobID
        do {
            try blobs.put(encrypted, id: blobID, artifact: .payload)
            if let thumbnail { try blobs.put(thumbnail, id: blobID, artifact: .thumbnail) }
            if let item {
                item.blobID = blobID
                item.envelope = envelope
                item.originalBytes = encrypted.count
                item.thumbnailBytes = thumbnail?.count ?? 0
                item.folderID = draft.folderID
                item.favorite = draft.favorite
                item.updatedAt = .now
            } else {
                modelContext.insert(Saved(id: id, folderID: draft.folderID, blobID: blobID, envelope: envelope,
                                          originalBytes: encrypted.count, thumbnailBytes: thumbnail?.count ?? 0,
                                          favorite: draft.favorite, updatedAt: .now))
            }
            try saveChanges()
        } catch {
            modelContext.rollback()
            blobs.remove(id: blobID)
            throw error
        }
        if let oldBlob { blobs.remove(id: oldBlob) }
        return id
    }

    private func replaceSavedMetadata(_ item: Saved, metadata: SavedMetadata, draft: SavedDraft) throws {
        let envelope = try crypto.seal(try JSONEncoder().encode(metadata), id: item.id, purpose: .savedMetadata)
        try verifySavedQuota(excluding: item.id, additionalBytes: item.originalBytes + item.thumbnailBytes + envelope.count)
        item.envelope = envelope
        item.folderID = draft.folderID
        item.favorite = draft.favorite
        item.updatedAt = .now
        try saveChanges()
    }

    private func verifySavedQuota(excluding: UUID?, additionalBytes: Int) throws {
        let records = try modelContext.fetch(FetchDescriptor<Saved>()).filter { $0.id != excluding }
        guard records.count < Self.collectionCountLimit, additionalBytes <= Self.collectionByteLimit
        else { throw WorkspaceFailure.quota }
        var remaining = Self.collectionByteLimit - additionalBytes
        for item in records {
            for size in [item.originalBytes, item.thumbnailBytes, item.envelope.count] {
                guard size >= 0, size <= remaining else { throw WorkspaceFailure.quota }
                remaining -= size
            }
        }
    }

    private func savedItem(_ id: UUID) throws -> Saved {
        guard let item = try modelContext.fetch(FetchDescriptor<Saved>(predicate: #Predicate { $0.id == id })).first
        else { throw WorkspaceFailure.missingItem }
        return item
    }

    private func savedMetadata(_ item: Saved) throws -> SavedMetadata {
        let blobLimit = CryptoService.maxHistoryBlobBytes + CryptoService.envelopeOverhead
        let thumbnailLimit = ImageThumbnail.maxThumbnailBytes + CryptoService.envelopeOverhead
        guard (1...blobLimit).contains(item.originalBytes), (0...thumbnailLimit).contains(item.thumbnailBytes)
        else { throw SecurityFailure.corruptPayload }
        return try JSONDecoder().decode(SavedMetadata.self, from: crypto.open(item.envelope, id: item.id, purpose: .savedMetadata))
    }

    private func savedPayload(_ item: Saved) throws -> ClipboardPayload {
        let data = try blobs.read(id: item.blobID, artifact: .payload, expectedBytes: item.originalBytes,
                                  limit: CryptoService.maxHistoryBlobBytes + CryptoService.envelopeOverhead)
        let payload = try PropertyListDecoder().decode(ClipboardPayload.self, from:
            crypto.open(data, id: item.blobID, purpose: .savedBlob))
        guard payload.isValid else { throw SecurityFailure.corruptPayload }
        return payload
    }

    private func folder(_ id: UUID) throws -> Folder? {
        try modelContext.fetch(FetchDescriptor<Folder>(predicate: #Predicate { $0.id == id })).first
    }

    private func folderName(_ record: Folder) throws -> String {
        let bytes = try crypto.open(record.envelope, id: record.id, purpose: .folderName)
        guard let name = String(data: bytes, encoding: .utf8) else { throw SecurityFailure.corruptPayload }
        return name
    }
}
