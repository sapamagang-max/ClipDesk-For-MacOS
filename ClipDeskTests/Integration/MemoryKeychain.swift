import Foundation
import os
@testable import ClipDesk

struct MemoryKeychain: ResettableKeychain {
    private struct State {
        var data: Data?
        var reads = 0
        var inserts = 0
        var failDeletion = false
    }

    private let state: OSAllocatedUnfairLock<State>
    private let readFailure: SecurityFailure?
    private let writeFailure: SecurityFailure?

    init(data: Data? = nil, readFailure: SecurityFailure? = nil, writeFailure: SecurityFailure? = nil) {
        state = OSAllocatedUnfairLock(initialState: State(data: data))
        self.readFailure = readFailure
        self.writeFailure = writeFailure
    }

    var reads: Int { state.withLock { $0.reads } }
    var inserts: Int { state.withLock { $0.inserts } }

    func read() throws -> Data? {
        try state.withLock {
            $0.reads += 1
            if let readFailure { throw readFailure }
            return $0.data
        }
    }

    func insert(_ data: Data) throws -> Bool {
        try state.withLock {
            $0.inserts += 1
            if let writeFailure { throw writeFailure }
            guard $0.data == nil else { return false }
            $0.data = data
            return true
        }
    }

    func delete() throws {
        try state.withLock {
            if $0.failDeletion { throw SecurityFailure.keychainUnavailable(-34018) }
            $0.data = nil
        }
    }

    func setDeletionFailure(_ enabled: Bool) {
        state.withLock { $0.failDeletion = enabled }
    }
}
