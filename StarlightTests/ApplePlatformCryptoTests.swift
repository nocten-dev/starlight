import XCTest
@testable import Starlight

final class ApplePlatformCryptoTests: XCTestCase {
    func testAESGCMRoundTripTamperAndReplayProtection() throws {
        let encCtx = try XCTUnwrap(PltCreateCryptoContext(0))
        let decCtx = try XCTUnwrap(PltCreateCryptoContext(2))
        defer {
            PltDestroyCryptoContext(encCtx)
            PltDestroyCryptoContext(decCtx)
        }

        var key: [UInt8] = Array(0..<16)
        var iv: [UInt8] = Array(16..<28)
        var plaintext = Array("Starlight control channel packet".utf8)
        var ciphertext = [UInt8](repeating: 0, count: plaintext.count)
        var tag = [UInt8](repeating: 0, count: 16)
        var outLen: Int32 = 0

        let encrypted = PltEncryptMessage(
            encCtx,
            ALGORITHM_AES_GCM,
            0,
            &key, Int32(key.count),
            &iv, Int32(iv.count),
            &tag, Int32(tag.count),
            &plaintext, Int32(plaintext.count),
            &ciphertext, &outLen
        )
        XCTAssertTrue(encrypted)
        XCTAssertEqual(Int(outLen), plaintext.count)
        XCTAssertNotEqual(ciphertext, plaintext)

        // First decrypt with seq 10 succeeds.
        var decrypted = [UInt8](repeating: 0, count: plaintext.count)
        var decLen: Int32 = 0
        let ok1 = PltDecryptMessage(
            decCtx,
            ALGORITHM_AES_GCM,
            0,
            0,
            10,
            &key, Int32(key.count),
            &iv, Int32(iv.count),
            &tag, Int32(tag.count),
            &ciphertext, Int32(ciphertext.count),
            &decrypted, &decLen
        )
        XCTAssertTrue(ok1)
        XCTAssertEqual(decrypted, plaintext)

        // Replayed packet with same seq 10 must be rejected.
        let replay = PltDecryptMessage(
            decCtx,
            ALGORITHM_AES_GCM,
            0,
            0,
            10,
            &key, Int32(key.count),
            &iv, Int32(iv.count),
            &tag, Int32(tag.count),
            &ciphertext, Int32(ciphertext.count),
            &decrypted, &decLen
        )
        XCTAssertFalse(replay)

        // Tampered tag with fresh seq 11 must be rejected.
        var badTag = tag
        badTag[0] ^= 0x01
        let tampered = PltDecryptMessage(
            decCtx,
            ALGORITHM_AES_GCM,
            0,
            0,
            11,
            &key, Int32(key.count),
            &iv, Int32(iv.count),
            &badTag, Int32(badTag.count),
            &ciphertext, Int32(ciphertext.count),
            &decrypted, &decLen
        )
        XCTAssertFalse(tampered)
    }

    func testAESCBCRoundTripWithFinishFlag() throws {
        let encCtx = try XCTUnwrap(PltCreateCryptoContext(0))
        let decCtx = try XCTUnwrap(PltCreateCryptoContext(0))
        defer {
            PltDestroyCryptoContext(encCtx)
            PltDestroyCryptoContext(decCtx)
        }

        var key: [UInt8] = Array(0..<16)
        var iv: [UInt8] = Array(100..<116)
        var plaintext = Array("Opus audio frame payload!".utf8)
        var ciphertext = [UInt8](repeating: 0, count: ((plaintext.count / 16) + 1) * 16)
        var encLen: Int32 = 0

        let encOK = PltEncryptMessage(
            encCtx,
            ALGORITHM_AES_CBC,
            CIPHER_FLAG_RESET_IV | CIPHER_FLAG_FINISH,
            &key, Int32(key.count),
            &iv, Int32(iv.count),
            nil, 0,
            &plaintext, Int32(plaintext.count),
            &ciphertext, &encLen
        )
        XCTAssertTrue(encOK)
        XCTAssertEqual(encLen % 16, 0)

        var decrypted = [UInt8](repeating: 0, count: Int(encLen) + 16)
        var decLen: Int32 = 0
        let decOK = PltDecryptMessage(
            decCtx,
            ALGORITHM_AES_CBC,
            CIPHER_FLAG_RESET_IV | CIPHER_FLAG_FINISH,
            0,
            1,
            &key, Int32(key.count),
            &iv, Int32(iv.count),
            nil, 0,
            &ciphertext, encLen,
            &decrypted, &decLen
        )
        XCTAssertTrue(decOK)
        XCTAssertEqual(Array(decrypted.prefix(Int(decLen))), plaintext)
    }

    func testStreamErrorMappingsArePlainLanguage() {
        let offline = StreamError.from(urlError: URLError(.cannotConnectToHost), hostName: "Desk PC", overHTTPS: false)
        XCTAssertEqual(offline, .hostOffline(hostName: "Desk PC"))
        XCTAssertEqual(offline.title, "Host Offline")

        let notPaired = StreamError.from(urlError: URLError(.clientCertificateRejected), hostName: "Desk PC", overHTTPS: true)
        XCTAssertEqual(notPaired, .notPaired(hostName: "Desk PC"))

        let blocked = StreamError.from(terminationCode: ML_ERROR_NO_VIDEO_TRAFFIC)
        XCTAssertEqual(blocked.title, "Network Ports Blocked")

        let graceful = StreamError.from(terminationCode: ML_ERROR_GRACEFUL_TERMINATION)
        XCTAssertEqual(graceful.title, "Stream Ended")
    }
}
