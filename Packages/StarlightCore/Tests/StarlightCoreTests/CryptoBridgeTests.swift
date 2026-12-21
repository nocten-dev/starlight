import XCTest
@testable import StarlightCore

final class CryptoBridgeTests: XCTestCase {
    override func setUp() {
        super.setUp()
        AppleCryptoBridge.register()
    }

    func testAesGcmRoundTripThroughCBridge() {
        let ctx = PltCreateCryptoContext(1)
        XCTAssertNotNil(ctx)
        defer { PltDestroyCryptoContext(ctx) }

        var key = [UInt8](repeating: 0x42, count: 16)
        var iv = [UInt8](repeating: 0x11, count: 12)
        var plaintext = Array("starlight-core".utf8)
        var ciphertext = [UInt8](repeating: 0, count: plaintext.count)
        var tag = [UInt8](repeating: 0, count: 16)
        var outLen: Int32 = 0

        let encrypted = PltEncryptMessage(
            ctx,
            ALGORITHM_AES_GCM,
            CIPHER_FLAG_NO_REPLAY_CHECK,
            &key, Int32(key.count),
            &iv, Int32(iv.count),
            &tag, Int32(tag.count),
            &plaintext, Int32(plaintext.count),
            &ciphertext, &outLen
        )
        XCTAssertTrue(encrypted)
        XCTAssertEqual(Int(outLen), plaintext.count)

        var decrypted = [UInt8](repeating: 0, count: plaintext.count)
        var decLen: Int32 = 0
        let decryptedOK = PltDecryptMessage(
            ctx,
            ALGORITHM_AES_GCM,
            CIPHER_FLAG_NO_REPLAY_CHECK,
            0, 1,
            &key, Int32(key.count),
            &iv, Int32(iv.count),
            &tag, Int32(tag.count),
            &ciphertext, outLen,
            &decrypted, &decLen
        )
        XCTAssertTrue(decryptedOK)
        XCTAssertEqual(decrypted, plaintext)
    }
}
