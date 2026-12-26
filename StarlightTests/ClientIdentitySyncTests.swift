import Foundation
import Security
import StarlightCore
import XCTest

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

        let sampleKey = try XCTUnwrap(
            SecKeyCreateRandomKey([kSecAttrKeyType: kSecAttrKeyTypeRSA, kSecAttrKeySizeInBits: 2048] as CFDictionary, nil)
        )
        let importAttrs = ClientIdentityStore.privateKeyImportAttributes(service: service, privateKey: sampleKey)
        XCTAssertEqual(importAttrs[kSecAttrSynchronizable] as? Bool, true)
        XCTAssertEqual(importAttrs[kSecAttrAccessible] as? String, kSecAttrAccessibleAfterFirstUnlock as String)
        XCTAssertNotNil(importAttrs[kSecValueRef])
        XCTAssertNil(importAttrs[kSecValueData])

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
        XCTAssertNotNil(loaded.identity)
        store.invalidateCache()
        XCTAssertNotNil(try store.loadOrCreate().identity)

        let probe = Data([0x11, 0x22, 0x33, 0x44])
        let sig = try PairingCrypto.signSecret(probe, with: loaded.privateKey)
        XCTAssertTrue(try PairingCrypto.verifySignature(sig, over: probe, usingCertificateDER: legacyCertDER))

        var syncedUID: CFTypeRef?
        let syncedUIDStatus = SecItemCopyMatching(ClientIdentityStore.scopedQuery([
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrAccount: ClientIdentityStore.uniqueIdAccount(for: service),
            kSecAttrSynchronizable: kCFBooleanTrue!,
            kSecReturnAttributes: true,
            kSecMatchLimit: kSecMatchLimitOne
        ]) as CFDictionary, &syncedUID)
        XCTAssertEqual(syncedUIDStatus, errSecSuccess)
        let uidDict = try XCTUnwrap(syncedUID as? [CFString: Any])
        XCTAssertEqual(uidDict[kSecAttrAccessible] as? String, kSecAttrAccessibleAfterFirstUnlock as String)

        var syncedKey: CFTypeRef?
        let syncedKeyStatus = SecItemCopyMatching(ClientIdentityStore.scopedQuery([
            kSecClass: kSecClassKey,
            kSecAttrApplicationTag: ClientIdentityStore.keyTag(for: service),
            kSecAttrKeyType: kSecAttrKeyTypeRSA,
            kSecAttrKeyClass: kSecAttrKeyClassPrivate,
            kSecAttrSynchronizable: kCFBooleanTrue!,
            kSecReturnAttributes: true,
            kSecMatchLimit: kSecMatchLimitOne
        ]) as CFDictionary, &syncedKey)
        XCTAssertEqual(syncedKeyStatus, errSecSuccess)

        var syncedCert: CFTypeRef?
        let syncedCertStatus = SecItemCopyMatching(ClientIdentityStore.scopedQuery([
            kSecClass: kSecClassCertificate,
            kSecAttrLabel: ClientIdentityStore.certLabel(for: service),
            kSecAttrSynchronizable: kCFBooleanTrue!,
            kSecReturnAttributes: true,
            kSecMatchLimit: kSecMatchLimitOne
        ]) as CFDictionary, &syncedCert)
        XCTAssertEqual(syncedCertStatus, errSecSuccess)

        var remainingLegacy: CFTypeRef?
        let legacyStatus = SecItemCopyMatching(ClientIdentityStore.scopedQuery([
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrAccount: ClientIdentityStore.uniqueIdAccount(for: service),
            kSecAttrSynchronizable: kCFBooleanFalse!,
            kSecMatchLimit: kSecMatchLimitOne
        ]) as CFDictionary, &remainingLegacy)
        XCTAssertEqual(legacyStatus, errSecItemNotFound)
    }

    func testAKeyMigratedAsRawDataIsRepairedOnLoad() throws {
        let service = "com.patrickhere.starlight.relabel.\(UUID().uuidString)"
        let store = ClientIdentityStore(service: service)
        defer { store.deleteAll() }

        var keyError: Unmanaged<CFError>?
        let sourceKey = try XCTUnwrap(
            SecKeyCreateRandomKey([kSecAttrKeyType: kSecAttrKeyTypeRSA, kSecAttrKeySizeInBits: 2048] as CFDictionary, &keyError)
        )
        let keyData = try XCTUnwrap(SecKeyCopyExternalRepresentation(sourceKey, nil) as Data?)
        let rawKeyAdd = ClientIdentityStore.scopedQuery([
            kSecClass: kSecClassKey,
            kSecAttrKeyType: kSecAttrKeyTypeRSA,
            kSecAttrKeyClass: kSecAttrKeyClassPrivate,
            kSecAttrApplicationTag: ClientIdentityStore.keyTag(for: service),
            kSecValueData: keyData,
            kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlock,
            kSecAttrSynchronizable: kCFBooleanTrue!
        ])
        XCTAssertEqual(SecItemAdd(rawKeyAdd as CFDictionary, nil), errSecSuccess)
        let certDER = try SelfSignedX509Builder.buildDER(
            privateKey: sourceKey,
            commonName: "NVIDIA GameStream Client",
            validityDays: 365 * 20
        )
        let cert = try XCTUnwrap(SecCertificateCreateWithData(nil, certDER as CFData))
        XCTAssertEqual(
            SecItemAdd(ClientIdentityStore.certificateAddAttributes(service: service, certificate: cert) as CFDictionary, nil),
            errSecSuccess
        )

        let loaded = try store.loadOrCreate()
        XCTAssertEqual(loaded.certificateDER, certDER)
        XCTAssertNotNil(loaded.identity)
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
