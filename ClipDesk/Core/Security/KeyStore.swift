import CryptoKit
import Foundation
import LocalAuthentication
import Security

enum SecurityFailure: Error, Equatable {
    case keychainUnavailable(OSStatus)
    case missingKey
    case invalidKeyMaterial
    case corruptPayload
    case payloadTooLarge
}

struct KeyMaterial: Sendable {
    let encryption: SymmetricKey
    let authentication: SymmetricKey
    private static let keyBytes = 32

    init() {
        encryption = SymmetricKey(size: .bits256)
        authentication = SymmetricKey(size: .bits256)
    }

    init(encoded: Data) throws {
        guard encoded.count == 2 * Self.keyBytes else {
            throw SecurityFailure.invalidKeyMaterial
        }
        let encryptionBytes = encoded.prefix(Self.keyBytes)
        let authenticationBytes = encoded.suffix(Self.keyBytes)
        guard encryptionBytes != authenticationBytes else {
            throw SecurityFailure.invalidKeyMaterial
        }
        encryption = SymmetricKey(data: encryptionBytes)
        authentication = SymmetricKey(data: authenticationBytes)
    }

    var encoded: Data {
        var data = encryption.withUnsafeBytes { Data($0) }
        authentication.withUnsafeBytes { data.append(contentsOf: $0) }
        return data
    }
}

protocol KeychainClient: Sendable {
    func read() throws -> Data?
    /// Returns false when an item already exists. Never overwrites it.
    func insert(_ data: Data) throws -> Bool
}

protocol ResettableKeychain: KeychainClient {
    func delete() throws
}

struct KeychainService: ResettableKeychain {
    let service: String
    var account = "clipdesk.keys.v1"

    private var query: [String: Any] {
        let context = LAContext()
        context.interactionNotAllowed = true
        return [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecUseDataProtectionKeychain as String: true,
            kSecAttrSynchronizable as String: false,
            kSecUseAuthenticationContext as String: context
        ]
    }

    func read() throws -> Data? {
        var lookup = query
        lookup[kSecReturnData as String] = true
        lookup[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(lookup as CFDictionary, &item)
        switch status {
        case errSecSuccess:
            guard let data = item as? Data else { throw SecurityFailure.invalidKeyMaterial }
            return data
        case errSecItemNotFound:
            return nil
        default:
            throw SecurityFailure.keychainUnavailable(status)
        }
    }

    func insert(_ data: Data) throws -> Bool {
        var entry = query
        entry[kSecValueData as String] = data
        entry[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        let status = SecItemAdd(entry as CFDictionary, nil)
        switch status {
        case errSecSuccess: return true
        case errSecDuplicateItem: return false
        default: throw SecurityFailure.keychainUnavailable(status)
        }
    }

    func delete() throws {
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw SecurityFailure.keychainUnavailable(status)
        }
    }
}

struct KeyStore: Sendable {
    let keychain: any KeychainClient

    func load(existingStore: Bool) throws -> KeyMaterial {
        if let encoded = try keychain.read() {
            return try KeyMaterial(encoded: encoded)
        }
        guard !existingStore else { throw SecurityFailure.missingKey }

        // A single Keychain item keeps the pair atomic across crashes and concurrent launches.
        let keys = KeyMaterial()
        if try keychain.insert(keys.encoded) { return keys }
        guard let winner = try keychain.read() else { throw SecurityFailure.missingKey }
        return try KeyMaterial(encoded: winner)
    }
}
