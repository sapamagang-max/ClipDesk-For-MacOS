import Foundation
import XCTest
@testable import ClipDesk

final class CryptoTests: XCTestCase {
    func testRoundTripAndFreshNonce() throws {
        let crypto = CryptoService(keys: KeyMaterial())
        let id = UUID()
        let payload = Data("Fixture sintetis 🧪\n".utf8)
        let first = try crypto.seal(payload, id: id, purpose: .smallPayload)
        let second = try crypto.seal(payload, id: id, purpose: .smallPayload)

        XCTAssertNotEqual(first[2..<14], second[2..<14])
        XCTAssertEqual(try crypto.open(first, id: id, purpose: .smallPayload), payload)
        XCTAssertEqual(try crypto.open(second, id: id, purpose: .smallPayload), payload)
    }

    func testKeySeparation() throws {
        let material = KeyMaterial()
        XCTAssertNotEqual(material.encoded.prefix(32), material.encoded.suffix(32))
        XCTAssertThrowsError(try KeyMaterial(encoded: Data(repeating: 1, count: 64)))

        let encryption = Data(repeating: 1, count: 32)
        let first = CryptoService(keys: try KeyMaterial(encoded: encryption + Data(repeating: 2, count: 32)))
        let second = CryptoService(keys: try KeyMaterial(encoded: encryption + Data(repeating: 3, count: 32)))
        let id = UUID()
        let payload = Data("synthetic".utf8)
        let envelope = try first.seal(payload, id: id, purpose: .smallPayload)
        let fingerprint = first.fingerprint(payload)
        XCTAssertEqual(try second.open(envelope, id: id, purpose: .smallPayload), payload)
        XCTAssertTrue(first.verifiesFingerprint(fingerprint, for: payload))
        XCTAssertFalse(second.verifiesFingerprint(fingerprint, for: payload))
        XCTAssertNotEqual(first.fingerprint(payload), second.fingerprint(payload))
    }

    func testAADRejectsWrongIDAndPurpose() throws {
        let crypto = CryptoService(keys: KeyMaterial())
        let id = UUID()
        let sealed = try crypto.seal(Data([1, 2, 3]), id: id, purpose: .smallPayload)
        assertCorrupt(try crypto.open(sealed, id: UUID(), purpose: .smallPayload))
        assertCorrupt(try crypto.open(sealed, id: id, purpose: .storeSeal))
    }

    func testMalformedTamperedAndOversizedEnvelope() throws {
        let crypto = CryptoService(keys: KeyMaterial())
        let id = UUID()
        let sealed = try crypto.seal(Data([1, 2, 3]), id: id, purpose: .smallPayload)
        for index in [0, 1, 2, sealed.endIndex - 1] {
            var modified = sealed
            modified[index] ^= 0xff
            assertCorrupt(try crypto.open(modified, id: id, purpose: .smallPayload))
        }
        for malformed in [Data(), Data(sealed.prefix(20)), sealed + Data([1])] {
            assertCorrupt(try crypto.open(malformed, id: id, purpose: .smallPayload))
        }
        let oversized = Data(count: CryptoService.maxSmallPayloadBytes + 1)
        XCTAssertThrowsError(try crypto.seal(oversized, id: id, purpose: .smallPayload)) {
            XCTAssertEqual($0 as? SecurityFailure, .payloadTooLarge)
        }
    }

    private func assertCorrupt(_ operation: @autoclosure () throws -> Data) {
        XCTAssertThrowsError(try operation()) {
            XCTAssertEqual($0 as? SecurityFailure, .corruptPayload)
        }
    }
}
