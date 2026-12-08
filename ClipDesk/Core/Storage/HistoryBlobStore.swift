import Foundation
import Darwin

/// Owned by the repository actor. Only authenticated envelopes cross this storage boundary.
struct HistoryBlobStore {
    enum Artifact: String, CaseIterable, Hashable {
        case payload = "clipenc"
        case thumbnail = "thumbenc"

        var directory: String { self == .payload ? "Blobs" : "Thumbnails" }
    }

    private let root: URL?
    private var memory: [Artifact: [UUID: Data]] = [:]
    private static let reserveBytes = 250 * 1024 * 1024

    init(storeURL: URL?) {
        self.root = storeURL?.appendingPathExtension("assets")
    }

    func checkDiskReserve(incoming: Int) throws {
        guard let root else { return }
        let volume = root.deletingLastPathComponent()
        let values = try volume.resourceValues(forKeys: [.volumeAvailableCapacityKey])
        guard let free = values.volumeAvailableCapacity, free >= Self.reserveBytes + incoming else {
            throw StorageFailure.diskFull
        }
    }

    mutating func put(_ encrypted: Data, id: UUID, artifact: Artifact) throws {
        guard let root else {
            memory[artifact, default: [:]][id] = encrypted
            return
        }
        let staging = try directory("Staging", under: root)
        let destinationFolder = try directory(artifact.directory, under: root)
        let temporary = staging.appendingPathComponent(UUID().uuidString + ".tmpenc")
        let destination = destinationFolder.appendingPathComponent(filename(id, artifact))
        var removeTemporary = false
        defer { if removeTemporary { try? FileManager.default.removeItem(at: temporary) } }
        let fd = open(temporary.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw ioFailure() }
        removeTemporary = true
        let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        do {
            try file.write(contentsOf: encrypted)
            try file.synchronize()
            try file.close()
        } catch let error as CocoaError where error.code == .fileWriteOutOfSpace {
            throw StorageFailure.diskFull
        }
        // Same-volume, exclusive rename prevents accidentally overwriting a committed file.
        guard renamex_np(temporary.path, destination.path, UInt32(RENAME_EXCL)) == 0 else { throw ioFailure() }
        removeTemporary = false
        try synchronizeDirectory(destinationFolder)
    }

    func read(id: UUID, artifact: Artifact, expectedBytes: Int, limit: Int) throws -> Data {
        guard (1...limit).contains(expectedBytes) else { throw SecurityFailure.corruptPayload }
        guard let root else {
            guard let data = memory[artifact]?[id], data.count == expectedBytes else {
                throw StorageFailure.missingBlob
            }
            return data
        }
        let folder = try directory(artifact.directory, under: root, create: false)
        let url = folder.appendingPathComponent(filename(id, artifact))
        let fd = open(url.path, O_RDONLY | O_NONBLOCK | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else {
            if errno == ENOENT { throw StorageFailure.missingBlob }
            throw ioFailure()
        }
        let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
              info.st_size == expectedBytes,
              let data = try file.read(upToCount: expectedBytes + 1), data.count == expectedBytes
        else { throw SecurityFailure.corruptPayload }
        return data
    }

    func contains(id: UUID, artifact: Artifact, expectedBytes: Int) -> Bool {
        guard let root else { return memory[artifact]?[id]?.count == expectedBytes }
        guard let folder = try? directory(artifact.directory, under: root, create: false) else { return false }
        let url = folder.appendingPathComponent(filename(id, artifact))
        var info = stat()
        return lstat(url.path, &info) == 0 && info.st_mode & S_IFMT == S_IFREG && info.st_size == expectedBytes
    }

    mutating func remove(id: UUID) {
        for artifact in Artifact.allCases {
            if let root, let folder = try? directory(artifact.directory, under: root, create: false) {
                // This only unlinks a UUID leaf. If interrupted, the next sweep retries it.
                try? FileManager.default.removeItem(at: folder.appendingPathComponent(filename(id, artifact)))
            } else if root == nil {
                memory[artifact]?[id] = nil
            }
        }
    }

    func sweep(payloads: Set<UUID>, thumbnails: Set<UUID>, olderThan cutoff: Date) throws {
        guard let root else { return }
        for (name, suffix, retained) in [
            ("Staging", "tmpenc", Set<UUID>()),
            (Artifact.payload.directory, Artifact.payload.rawValue, payloads),
            (Artifact.thumbnail.directory, Artifact.thumbnail.rawValue, thumbnails)
        ] {
            let folder = try directory(name, under: root)
            let entries = try FileManager.default.contentsOfDirectory(
                at: folder, includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey, .contentModificationDateKey]
            )
            for file in entries {
                guard file.pathExtension == suffix,
                      let id = UUID(uuidString: file.deletingPathExtension().lastPathComponent),
                      !retained.contains(id) else { continue }
                let values = try file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .contentModificationDateKey])
                guard values.isRegularFile == true, values.isSymbolicLink != true,
                      let modified = values.contentModificationDate, modified < cutoff else { continue }
                try FileManager.default.removeItem(at: file)
            }
        }
    }

    private func directory(_ name: String, under root: URL, create: Bool = true) throws -> URL {
        let folder = root.appendingPathComponent(name, isDirectory: true)
        for url in [root, folder] {
            var info = stat()
            if lstat(url.path, &info) != 0 {
                guard errno == ENOENT else { throw ioFailure() }
                guard create else { throw StorageFailure.missingBlob }
                if mkdir(url.path, 0o700) != 0 && errno != EEXIST { throw ioFailure() }
                guard lstat(url.path, &info) == 0 else { throw ioFailure() }
            }
            guard info.st_mode & S_IFMT == S_IFDIR else { throw StorageFailure.unavailable }
        }
        return folder
    }

    private func filename(_ id: UUID, _ artifact: Artifact) -> String {
        id.uuidString + "." + artifact.rawValue
    }

    private func synchronizeDirectory(_ url: URL) throws {
        let fd = open(url.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { throw ioFailure() }
        defer { _ = close(fd) }
        guard fsync(fd) == 0 else { throw ioFailure() }
    }

    private func ioFailure() -> StorageFailure {
        errno == ENOSPC ? .diskFull : .unavailable
    }
}
