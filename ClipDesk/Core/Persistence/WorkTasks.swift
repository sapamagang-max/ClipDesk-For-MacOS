import Foundation
import SwiftData

enum ClipDeskSchemaV5: VersionedSchema {
    static let versionIdentifier = Schema.Version(5, 0, 0)
    static var models: [any PersistentModel.Type] { ClipDeskSchemaV4.models + [TaskRecord.self] }

    @Model
    final class TaskRecord {
        @Attribute(.unique) var id: UUID
        var envelope: Data

        init(id: UUID, envelope: Data) {
            self.id = id
            self.envelope = envelope
        }
    }
}

struct WorkTask: Identifiable, Codable, Equatable, Sendable {
    enum Status: String, CaseIterable, Identifiable, Codable, Sendable {
        case todo, inProgress, waiting, done, canceled
        var id: Self { self }
        var label: String {
            switch self {
            case .todo: "Belum dikerjakan"
            case .inProgress: "Sedang dikerjakan"
            case .waiting: "Menunggu"
            case .done: "Selesai"
            case .canceled: "Dibatalkan"
            }
        }
        var icon: String {
            switch self {
            case .todo: "circle"
            case .inProgress: "circle.lefthalf.filled"
            case .waiting: "clock"
            case .done: "checkmark.circle.fill"
            case .canceled: "xmark.circle"
            }
        }
        var isClosed: Bool { self == .done || self == .canceled }
    }

    enum Priority: Int, CaseIterable, Identifiable, Codable, Sendable {
        case high, normal, low
        var id: Self { self }
        var label: String {
            switch self {
            case .high: "Tinggi"
            case .normal: "Sedang"
            case .low: "Rendah"
            }
        }
    }

    var id = UUID()
    var title = ""
    var note = ""
    var date = Date.now
    var priority = Priority.normal
    var status = Status.todo
}

enum WorkTaskFailure: Error {
    case invalidTitle, noteTooLong, quota, missing
}

extension LocalRepository {
    private typealias TaskRecord = ClipDeskSchemaV5.TaskRecord

    func workTasks() throws -> [WorkTask] {
        try requireActive()
        return try modelContext.fetch(FetchDescriptor<TaskRecord>()).map { record in
            try Task.checkCancellation()
            let data = try crypto.open(record.envelope, id: record.id, purpose: .workTask)
            let task = try JSONDecoder().decode(WorkTask.self, from: data)
            guard task.id == record.id else { throw SecurityFailure.corruptPayload }
            return task
        }
    }

    func saveWorkTask(_ draft: WorkTask, creating: Bool) throws -> WorkTask {
        try requireActive()
        try Task.checkCancellation()
        var task = draft
        task.title = task.title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (1...120).contains(task.title.count), task.title.utf8.count <= 2_048 else {
            throw WorkTaskFailure.invalidTitle
        }
        guard task.note.count <= 1_000, task.note.utf8.count <= 8_000 else { throw WorkTaskFailure.noteTooLong }
        let envelope = try crypto.seal(JSONEncoder().encode(task), id: task.id, purpose: .workTask)
        let id = task.id
        let query = FetchDescriptor<TaskRecord>(predicate: #Predicate { $0.id == id })
        if creating {
            guard try modelContext.fetchCount(FetchDescriptor<TaskRecord>()) < 1_000 else { throw WorkTaskFailure.quota }
            guard try modelContext.fetchCount(query) == 0 else { throw StorageFailure.unavailable }
            modelContext.insert(TaskRecord(id: id, envelope: envelope))
        } else {
            guard let record = try modelContext.fetch(query).first else { throw WorkTaskFailure.missing }
            record.envelope = envelope
        }
        try saveChanges()
        return task
    }

    func deleteWorkTask(id: UUID) throws {
        try requireActive()
        try Task.checkCancellation()
        let query = FetchDescriptor<TaskRecord>(predicate: #Predicate { $0.id == id })
        guard let record = try modelContext.fetch(query).first else { throw WorkTaskFailure.missing }
        modelContext.delete(record)
        try saveChanges()
    }
}
