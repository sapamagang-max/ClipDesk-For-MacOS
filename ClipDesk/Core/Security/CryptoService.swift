import CryptoKit
import Foundation

struct CryptoService: Sendable {
    enum Purpose: UInt8 {
        case smallPayload = 1
        case storeSeal = 2
        case clipboardHistory = 3
        case historyBlob = 4
        case historyThumbnail = 5
        case historySummary = 6
        case folderName = 7
        case savedMetadata = 8
        case savedBlob = 9
        case savedThumbnail = 10
        case workTask = 11
    }

    static let maxSmallPayloadBytes = 64 * 1024
    static let maxHistoryBlobBytes = 26 * 1024 * 1024
    static let envelopeOverhead = 30

    private static func limit(for purpose: Purpose) -> Int {
        switch purpose {
        case .historyBlob, .savedBlob: maxHistoryBlobBytes
        case .historyThumbnail, .savedThumbnail: ImageThumbnail.maxThumbnailBytes
        default: maxSmallPayloadBytes
        }
    }

    private static let envelopeHeader = Data([1, 1]) // format version, key version
    private static let gcmOverhead = 12 + 16 // nonce and authentication tag
    private static let domain = Data("ClipDesk.Envelope".utf8)

    let keys: KeyMaterial

    func seal(_ plaintext: Data, id: UUID, purpose: Purpose) throws -> Data {
        guard plaintext.count <= Self.limit(for: purpose) else {
            throw SecurityFailure.payloadTooLarge
        }
        let sealed = try AES.GCM.seal(plaintext, using: keys.encryption, authenticating: aad(id, purpose))
        guard let combined = sealed.combined else { throw SecurityFailure.corruptPayload }
        return Self.envelopeHeader + combined
    }

    func open(_ envelope: Data, id: UUID, purpose: Purpose) throws -> Data {
        let overhead = Self.envelopeHeader.count + Self.gcmOverhead
        guard envelope.count >= overhead,
              envelope.count <= overhead + Self.limit(for: purpose),
              envelope.starts(with: Self.envelopeHeader)
        else { throw SecurityFailure.corruptPayload }

        do {
            let box = try AES.GCM.SealedBox(combined: envelope.dropFirst(Self.envelopeHeader.count))
            return try AES.GCM.open(box, using: keys.encryption, authenticating: aad(id, purpose))
        } catch {
            throw SecurityFailure.corruptPayload
        }
    }

    /// Callers supply canonical bytes when fingerprinting structured data.
    func fingerprint(_ bytes: Data) -> Data {
        Data(HMAC<SHA256>.authenticationCode(for: bytes, using: keys.authentication))
    }

    func verifiesFingerprint(_ fingerprint: Data, for bytes: Data) -> Bool {
        HMAC<SHA256>.isValidAuthenticationCode(fingerprint, authenticating: bytes, using: keys.authentication)
    }

    private func aad(_ id: UUID, _ purpose: Purpose) -> Data {
        var uuid = id.uuid
        var data = Self.domain + Self.envelopeHeader
        withUnsafeBytes(of: &uuid) { data.append(contentsOf: $0) }
        data.append(purpose.rawValue)
        return data
    }
}
