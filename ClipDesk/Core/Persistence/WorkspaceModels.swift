import Foundation
import SwiftData

enum ClipDeskSchemaV4: VersionedSchema {
    static let versionIdentifier = Schema.Version(4, 0, 0)
    static var models: [any PersistentModel.Type] {
        ClipDeskSchemaV3.models + [FolderRecord.self, SavedRecord.self]
    }

    @Model
    final class FolderRecord {
        @Attribute(.unique) var id: UUID
        @Attribute(.unique) var nameFingerprint: Data
        var envelope: Data

        init(id: UUID, nameFingerprint: Data, envelope: Data) {
            self.id = id
            self.nameFingerprint = nameFingerprint
            self.envelope = envelope
        }
    }

    @Model
    final class SavedRecord {
        @Attribute(.unique) var id: UUID
        var folderID: UUID?
        var blobID: UUID
        var envelope: Data
        var originalBytes: Int
        var thumbnailBytes: Int
        var favorite: Bool
        var updatedAt: Date

        init(id: UUID, folderID: UUID?, blobID: UUID, envelope: Data, originalBytes: Int,
             thumbnailBytes: Int, favorite: Bool, updatedAt: Date) {
            self.id = id
            self.folderID = folderID
            self.blobID = blobID
            self.envelope = envelope
            self.originalBytes = originalBytes
            self.thumbnailBytes = thumbnailBytes
            self.favorite = favorite
            self.updatedAt = updatedAt
        }
    }
}

enum WorkspaceFailure: Error, Equatable {
    case invalidTitle, invalidFolder, duplicateFolder, invalidText, invalidLink, noteTooLong
    case missingItem, missingFolder, folderChanged, quota, protectedClipboard
}

enum WorkspaceContent: String, Codable, Sendable, CaseIterable, Identifiable {
    case text, link, template
    var id: Self { self }
}

struct SavedDraft: Sendable, Equatable {
    var title = ""
    var note = ""
    var folderID: UUID?
    var favorite = false
    var mode: WorkspaceContent = .text
    var text = ""

    static func containsText(_ value: String) -> Bool {
        value.unicodeScalars.contains { !CharacterSet.whitespacesAndNewlines.contains($0) }
    }
}

struct WorkspaceFolder: Identifiable, Equatable, Sendable {
    let id: UUID?
    let name: String
    let count: Int

    static let defaultName = "Umum"
}

struct SavedEntry: Identifiable, Sendable {
    let id: UUID
    let title: String
    let preview: String
    let note: String
    let kind: String
    let folderID: UUID?
    let folderName: String
    let favorite: Bool
    let updatedAt: Date
    let hasThumbnail: Bool
    let isAvailable: Bool
}

struct SavedEditor: Sendable {
    let draft: SavedDraft
    let canEditContent: Bool
}

enum WorkspaceFilter: String, Sendable, CaseIterable, Identifiable {
    case all, text, image, link, table
    var id: Self { self }
    var label: String {
        switch self {
        case .all: "Semua"
        case .text: "Teks"
        case .image: "Gambar"
        case .link: "Tautan"
        case .table: "Tabel"
        }
    }

    func matches(_ kind: String) -> Bool {
        switch self {
        case .all: true
        case .text: ["Teks", "Teks berformat", "Template"].contains(kind)
        case .image: kind == "Gambar"
        case .link: kind == "Tautan"
        case .table: kind == "Tabel"
        }
    }
}

struct WorkspaceQuery: Equatable, Sendable {
    let terms: [String]
    let filter: WorkspaceFilter

    init(_ raw: String, filter: WorkspaceFilter = .all) {
        terms = Self.normalize(String(raw.prefix(160))).split(whereSeparator: \.isWhitespace).map(String.init)
        self.filter = filter
    }

    static func normalize(_ value: String) -> String {
        value.precomposedStringWithCanonicalMapping.folding(
            options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive],
            locale: Locale(identifier: "en_US_POSIX")
        )
    }

    func matchMetadata(_ fields: [String]) -> [String] {
        guard !terms.isEmpty else { return [] }
        let normalized = fields.map(Self.normalize)
        return terms.filter { term in !normalized.contains(where: { $0.contains(term) }) }
    }

    func matchesPayload(_ payload: ClipboardPayload, remaining: [String]) -> Bool {
        var unmatched = remaining
        for part in payload.items.joined() where
            ["public.utf8-plain-text", "public.utf8-tab-separated-values-text", "public.url"].contains(part.type) {
            if Task.isCancelled { return false }
            if let text = String(data: part.data, encoding: .utf8) {
                let normalized = Self.normalize(text)
                unmatched.removeAll { normalized.contains($0) }
            }
            if unmatched.isEmpty { return true }
        }
        return unmatched.isEmpty
    }
}

struct WorkspacePage<Row: Sendable>: Sendable {
    let rows: [Row]
    let nextOffset: Int?
}
