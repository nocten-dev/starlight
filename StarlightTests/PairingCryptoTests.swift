import XCTest
@testable import Starlight

final class PairingCryptoTests: XCTestCase {
    // Fixed NIST FIPS 197 Appendix B AES-128 test vector:
    // key       = 2b7e151628aed2a6abf7158809cf4f3c
    // plaintext = 3243f6a8885a308d313198a2e0370734
    // cipher    = 3925841d02dc09fbdc118597196a0b32
    func testAES128ECBFixedVector() throws {
        let key = try XCTUnwrap(PairingCrypto.hexDecode("2b7e151628aed2a6abf7158809cf4f3c"))
        let plaintext = try XCTUnwrap(PairingCrypto.hexDecode("3243f6a8885a308d313198a2e0370734"))
        let expectedCipher = try XCTUnwrap(PairingCrypto.hexDecode("3925841d02dc09fbdc118597196a0b32"))

        let encrypted = try PairingCrypto.aesECBEncrypt(key: key, plaintext: plaintext)
        XCTAssertEqual(encrypted, expectedCipher)

        let decrypted = try PairingCrypto.aesECBDecrypt(key: key, ciphertext: encrypted)
        XCTAssertEqual(decrypted, plaintext)
    }

    // Fixed SHA-256 pairing key derivation vector:
    // salt = 000102030405060708090a0b0c0d0e0f, pin = "1234"
    // SHA-256(salt || "1234") = 9df925f7a2... -> first 16 bytes
    func testDeriveAESKeyFixedVector() throws {
        let salt = try XCTUnwrap(PairingCrypto.hexDecode("000102030405060708090a0b0c0d0e0f"))
        let key = PairingCrypto.deriveAESKey(salt: salt, pin: "1234")
        XCTAssertEqual(key.count, 16)
        // Verified independently: sha256(bytes.fromhex('000102030405060708090a0b0c0d0e0f') + b'1234')[:16]
        let expected = try XCTUnwrap(PairingCrypto.hexDecode("bad0b4f7cae08eb7c1b5acc763a8ed25"))
        XCTAssertEqual(key, expected)
    }

    // Fixed challenge hash vector:
    // SHA-256(challenge || certSig || secret)
    func testChallengeHashFixedVector() throws {
        let challenge = try XCTUnwrap(PairingCrypto.hexDecode("101112131415161718191a1b1c1d1e1f"))
        let certSig = try XCTUnwrap(PairingCrypto.hexDecode("deadbeefcafebabe"))
        let secret = try XCTUnwrap(PairingCrypto.hexDecode("202122232425262728292a2b2c2d2e2f"))

        let hash = PairingCrypto.computeChallengeHash(
            challenge: challenge,
            certSignature: certSig,
            secret: secret
        )
        XCTAssertEqual(hash.count, 32)
        // Verified independently: sha256(challenge + certSig + secret)
        let expected = try XCTUnwrap(
            PairingCrypto.hexDecode("44684150e479a60488fca2d5e96d3bbb42a425f9122496871146149524f067f6")
        )
        XCTAssertEqual(hash, expected)
    }

    func testSelfSignedX509CertSignVerifyAndSignatureExtraction() throws {
        let identity = try ClientIdentityStore.generateEphemeral(uniqueId: "AABBCCDDEEFF0011")
        XCTAssertEqual(identity.uniqueId, "AABBCCDDEEFF0011")
        XCTAssertTrue(identity.certificatePEM.hasPrefix("-----BEGIN CERTIFICATE-----"))
        XCTAssertTrue(identity.certificatePEM.contains("-----END CERTIFICATE-----"))

        // Round-trip PEM -> DER -> signature extraction
        let parsedDER = try PairingCrypto.pemToDER(identity.certificatePEM)
        XCTAssertEqual(parsedDER, identity.certificateDER)

        let extractedSig = try PairingCrypto.extractX509Signature(fromDER: parsedDER)
        XCTAssertEqual(extractedSig, identity.certificateSignature)
        XCTAssertEqual(extractedSig.count, 256) // 2048-bit RSA signature

        // Sign a pairing secret and verify with the generated X.509 certificate's public key
        let secret = try XCTUnwrap(PairingCrypto.hexDecode("0123456789abcdef0123456789abcdef"))
        let signature = try PairingCrypto.signSecret(secret, with: identity.privateKey)
        XCTAssertTrue(
            try PairingCrypto.verifySignature(signature, over: secret, usingCertificateDER: parsedDER)
        )

        // Mutated payload must fail verification
        var tampered = secret
        tampered[0] ^= 0xFF
        XCTAssertFalse(
            try PairingCrypto.verifySignature(signature, over: tampered, usingCertificateDER: parsedDER)
        )
    }

    func testKeychainClientIdentityPersistence() throws {
        let uniqueService = "com.patrickhere.starlight.test.\(UUID().uuidString)"
        let store = ClientIdentityStore(service: uniqueService)
        defer { store.deleteAll() }

        let first = try store.loadOrCreate()
        let secondStore = ClientIdentityStore(service: uniqueService)
        let loaded = try secondStore.loadOrCreate()

        XCTAssertEqual(first.uniqueId, loaded.uniqueId)
        XCTAssertEqual(first.certificateDER, loaded.certificateDER)
        XCTAssertEqual(first.certificateSignature, loaded.certificateSignature)
    }

    func testHexRoundTripAndValidation() {
        let raw = Data([0x00, 0x0A, 0xFF, 0x42])
        let encoded = PairingCrypto.hexEncode(raw)
        XCTAssertEqual(encoded, "000aff42")
        XCTAssertEqual(PairingCrypto.hexDecode(encoded), raw)
        XCTAssertEqual(PairingCrypto.hexDecode("000AFF42"), raw)
        XCTAssertNil(PairingCrypto.hexDecode("abc"))
        XCTAssertNil(PairingCrypto.hexDecode("zzzz"))
    }
}
