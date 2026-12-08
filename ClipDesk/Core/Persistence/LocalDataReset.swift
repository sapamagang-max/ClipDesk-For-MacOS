import Darwin
import Foundation

enum ResetFailure: Error, Equatable {
    case incomplete
    case unsafePath
}

extension LocalRepository {
    static func resetMarker(for store: URL) -> URL { store.appendingPathExtension("reset-pending") }

    static func resetIsPending(for store: URL) throws -> Bool {
        try Self.entryType(resetMarker(for: store)) != nil
    }

    /// The caller retires the live repository and awaits its queued work before entering this method.
    @concurrent
    static func erase(at location: Location, keychain: any ResettableKeychain) async throws {
        guard let store = try storeURL(location) else {
            try keychain.delete()
            return
        }
        let parent = store.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        guard try entryType(parent) == .typeDirectory else { throw ResetFailure.unsafePath }

        let marker = resetMarker(for: store)
        let assets = store.appendingPathExtension("assets")
        if let type = try entryType(marker), type != .typeRegular { throw ResetFailure.unsafePath }
        if try entryType(marker) == nil {
            try Data([1]).write(to: marker, options: .withoutOverwriting)
        }
        let handle = try FileHandle(forWritingTo: marker)
        try handle.synchronize()
        try handle.close()
        try syncResetDirectory(parent)

        if case .applicationSupport = location { try await DragFiles.shared.purgeExports() }

        // Leave the marker in place on any failure. The next explicit reset retries idempotently.
        for suffix in ["", "-wal", "-shm", "-journal"] {
            let file = URL(fileURLWithPath: store.path + suffix)
            if let type = try entryType(file) {
                guard type == .typeRegular else { throw ResetFailure.unsafePath }
                try FileManager.default.removeItem(at: file)
            }
        }
        if let type = try entryType(assets) {
            guard type == .typeDirectory else { throw ResetFailure.unsafePath }
            try FileManager.default.removeItem(at: assets)
        }
        try syncResetDirectory(parent)
        try keychain.delete()
        try FileManager.default.removeItem(at: marker)
        try syncResetDirectory(parent)
    }

    private static func entryType(_ path: URL) throws -> FileAttributeType? {
        do {
            return try FileManager.default.attributesOfItem(atPath: path.path)[.type] as? FileAttributeType
        } catch let error as CocoaError where error.code == .fileNoSuchFile || error.code == .fileReadNoSuchFile {
            return nil
        }
    }

    private static func syncResetDirectory(_ url: URL) throws {
        let descriptor = openForReset(url.path)
        guard descriptor >= 0 else { throw ResetFailure.incomplete }
        defer { _ = Darwin.close(descriptor) }
        guard fsync(descriptor) == 0 else { throw ResetFailure.incomplete }
    }

    private static func openForReset(_ path: String) -> Int32 {
        Darwin.open(path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
    }
}
