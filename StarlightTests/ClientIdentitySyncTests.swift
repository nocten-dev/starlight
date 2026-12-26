import Foundation
import Security
import XCTest
@testable import Starlight

final class ClientIdentitySyncTests: XCTestCase {
    func testSynchronizableKeychainAttributesAllowICloudKeychainSync() throws {
        let service = "com.patrickhere.starlight.attrtest"
        let ephemeral = try ClientIdentityStore.generateEphemeral(uniqueId: "0123456789ABCDEF")
        let cert = try XCTUnwrap(SecCertificateCreateWithData(nil, ephemeral.certificateDER as CFData))

        let uidAttrs = ClientIdentityStore.uniqueIdAddAttributes(service: service, uniqueId: ephemeral.uniqueId)
        XCTAssertEqual(uidAttrs[kSecAttrSynchronizable] as? Bool, true)
        XCTAssertEqual(uidAttrs[kSecAttrAccessible] as? String, kSecAttrAccessibleAfterFirstUnlock as String)

        let keyParams = ClientIdentityStore.privateKeyGenerationParameters(service: service)
        let privateKeyAttrs = try XCTUnwrap(keyParams[kSecPrivateKeyAttrs] as? [CFString: Any])
        XCTAssertEqual(privateKeyAttrs[kSecAttrSynchronizable] as? Bool, true)
        XCTAssertEqual(privateKeyAttrs[kSecAttrAccessible] as? String, kSecAttrAccessibleAfterFirstUnlock as String)

        let importAttrs = ClientIdentityStore.privateKeyImportAttributes(service: service, keyData: Data([0x01]))
        XCTAssertEqual(importAttrs[kSecAttrSynchronizable] as? Bool, true)
        XCTAssertEqual(importAttrs[kSecAttrAccessible] as? String, kSecAttrAccessibleAfterFirstUnlock as String)

        let certAttrs = ClientIdentityStore.certificateAddAttributes(service: service, certificate: cert)
        XCTAssertEqual(certAttrs[kSecAttrSynchronizable] as? Bool, true)
        XCTAssertEqual(certAttrs[kSecAttrAccessible] as? String, kSecAttrAccessibleAfterFirstUnlock as String)

        let idQuery = ClientIdentityStore.identityQueryAttributes()
        XCTAssertEqual(idQuery[kSecAttrSynchronizable] as? String, kSecAttrSynchronizableAny as String)
    }

    func testLegacyLocalOnlyIdentityMigratesInPlaceToSynchronizableKeychain() throws {
        let service = "com.patrickhere.starlight.migrate.\(UUID().uuidString)"
        let store = ClientIdentityStore(service: service)
        defer { store.deleteAll() }

        let legacyUniqueId = "FEEDFACE12345678"
        let uidStatus = SecItemAdd(
            ClientIdentityStore.uniqueIdAddAttributes(service: service, uniqueId: legacyUniqueId, synchronizable: false) as CFDictionary,
            nil
        )
        XCTAssertEqual(uidStatus, errSecSuccess)

        var keyError: Unmanaged<CFError>?
        let legacyKey = try XCTUnwrap(
            SecKeyCreateRandomKey(
                ClientIdentityStore.privateKeyGenerationParameters(service: service, synchronizable: false) as CFDictionary,
                &keyError
            )
        )
        let legacyCertDER = try SelfSignedX509Builder.buildDER(
            privateKey: legacyKey,
            commonName: "NVIDIA GameStream Client",
            validityDays: 365 * 20
        )
        let legacyCert = try XCTUnwrap(SecCertificateCreateWithData(nil, legacyCertDER as CFData))
        let certStatus = SecItemAdd(
            ClientIdentityStore.certificateAddAttributes(service: service, certificate: legacyCert, synchronizable: false) as CFDictionary,
            nil
        )
        XCTAssertEqual(certStatus, errSecSuccess)

        let loaded = try store.loadOrCreate()
        XCTAssertEqual(loaded.uniqueId, legacyUniqueId)
        XCTAssertEqual(loaded.certificateDER, legacyCertDER)

        let probe = Data([0x11, 0x22, 0x33, 0x44])
        let sig = try PairingCrypto.signSecret(probe, with: loaded.privateKey)
        XCTAssertTrue(try PairingCrypto.verifySignature(sig, over: probe, usingCertificateDER: legacyCertDER))

        var syncedUID: CFTypeRef?
        let syncedUIDStatus = SecItemCopyMatching([
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrAccount: ClientIdentityStore.uniqueIdAccount(for: service),
            kSecAttrSynchronizable: kCFBooleanTrue!,
            kSecReturnAttributes: true,
            kSecMatchLimit: kSecMatchLimitOne
        ] as CFDictionary, &syncedUID)
        XCTAssertEqual(syncedUIDStatus, errSecSuccess)
        let uidDict = try XCTUnwrap(syncedUID as? [CFString: Any])
        XCTAssertEqual(uidDict[kSecAttrAccessible] as? String, kSecAttrAccessibleAfterFirstUnlock as String)

        var syncedKey: CFTypeRef?
        let syncedKeyStatus = SecItemCopyMatching([
            kSecClass: kSecClassKey,
            kSecAttrApplicationTag: ClientIdentityStore.keyTag(for: service),
            kSecAttrKeyType: kSecAttrKeyTypeRSA,
            kSecAttrKeyClass: kSecAttrKeyClassPrivate,
            kSecAttrSynchronizable: kCFBooleanTrue!,
            kSecReturnAttributes: true,
            kSecMatchLimit: kSecMatchLimitOne
        ] as CFDictionary, &syncedKey)
        XCTAssertEqual(syncedKeyStatus, errSecSuccess)

        var syncedCert: CFTypeRef?
        let syncedCertStatus = SecItemCopyMatching([
            kSecClass: kSecClassCertificate,
            kSecAttrLabel: ClientIdentityStore.certLabel(for: service),
            kSecAttrSynchronizable: kCFBooleanTrue!,
            kSecReturnAttributes: true,
            kSecMatchLimit: kSecMatchLimitOne
        ] as CFDictionary, &syncedCert)
        XCTAssertEqual(syncedCertStatus, errSecSuccess)

        var remainingLegacy: CFTypeRef?
        let legacyStatus = SecItemCopyMatching([
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrAccount: ClientIdentityStore.uniqueIdAccount(for: service),
            kSecAttrSynchronizable: kCFBooleanFalse!,
            kSecMatchLimit: kSecMatchLimitOne
        ] as CFDictionary, &remainingLegacy)
        XCTAssertEqual(legacyStatus, errSecItemNotFound)
    }

    func testNewClientIdentityPersistsAsSynchronizableAndLoadsAcrossInstances() throws {
        let service = "com.patrickhere.starlight.newsync.\(UUID().uuidString)"
        let store1 = ClientIdentityStore(service: service)
        defer { store1.deleteAll() }

        let first = try store1.loadOrCreate()
        let store2 = ClientIdentityStore(service: service)
        let second = try store2.loadOrCreate()

        XCTAssertEqual(first.uniqueId, second.uniqueId)
        XCTAssertEqual(first.certificateDER, second.certificateDER)
        XCTAssertEqual(first.certificateSignature, second.certificateSignature)
        XCTAssertEqual(store2.loadExistingUniqueId(), first.uniqueId)
        XCTAssertNotNil(second.identity)
    }
}
