import CryptoKit
import Foundation
import Security

public struct ClientIdentityMaterial: @unchecked Sendable {
    public let uniqueId: String
    public let certificateDER: Data
    public let certificatePEM: String
    public let certificateSignature: Data
    public let privateKey: SecKey
    public let identity: SecIdentity?

    public init(
        uniqueId: String,
        certificateDER: Data,
        certificatePEM: String,
        certificateSignature: Data,
        privateKey: SecKey,
        identity: SecIdentity?
    ) {
        self.uniqueId = uniqueId
        self.certificateDER = certificateDER
        self.certificatePEM = certificatePEM
        self.certificateSignature = certificateSignature
        self.privateKey = privateKey
        self.identity = identity
    }
}

public final class ClientIdentityStore: @unchecked Sendable {
    public static let defaultService = "com.patrickhere.starlight.identity"
    private static let keyTagSuffix = ".clientkey"
    private static let certLabelSuffix = ".clientcert"
    private static let uniqueIdAccountSuffix = ".uniqueid"
    private static let commonName = "NVIDIA GameStream Client"

    private let service: String
    private let lock = NSLock()
    private var cached: ClientIdentityMaterial?

    public init(service: String = ClientIdentityStore.defaultService) {
        self.service = service
    }

    public init(ephemeral: ClientIdentityMaterial) {
        self.service = Self.defaultService
        self.cached = ephemeral
    }

    public func invalidateCache() {
        lock.withLock {
            cached = nil
        }
    }

    public func loadExistingUniqueId() -> String? {
        lock.withLock {
            if let cached {
                return cached.uniqueId
            }
            return loadUniqueId(synchronizable: true) ?? loadUniqueId(synchronizable: false)
        }
    }

    public func loadExistingCertFingerprint() -> String? {
        lock.withLock {
            let der = cached?.certificateDER
                ?? ((try? loadCertificate(synchronizable: true)) ?? (try? loadCertificate(synchronizable: false)))
                    .flatMap { SecCertificateCopyData($0) as Data }
            return der.map { Self.fingerprint(of: $0) }
        }
    }

    public static func fingerprint(of certDER: Data) -> String {
        SHA256.hash(data: certDER).map { String(format: "%02x", $0) }.joined()
    }

    public func loadOrCreate() throws -> ClientIdentityMaterial {
        try lock.withLock {
            if let cached {
                return cached
            }

            let uniqueId = try loadOrMigrateUniqueId()

            if let privateKey = try loadPrivateKey(synchronizable: true),
               let cert = try loadCertificate(synchronizable: true),
               let certDER = SecCertificateCopyData(cert) as Data? {
                var material = try makeMaterial(uniqueId: uniqueId, privateKey: privateKey, certDER: certDER)
                if material.identity == nil, readdSyncedKey(privateKey) {
                    material = try makeMaterial(uniqueId: uniqueId, privateKey: privateKey, certDER: certDER)
                }
                cached = material
                return material
            }

            if let legacyKey = try loadPrivateKey(synchronizable: false),
               let legacyCert = try loadCertificate(synchronizable: false),
               let legacyCertDER = SecCertificateCopyData(legacyCert) as Data? {
                let migrated = migrateLegacyKeyAndCert(legacyKey: legacyKey, legacyCert: legacyCert)
                let finalKey = migrated ? ((try? loadPrivateKey(synchronizable: true)) ?? legacyKey) : legacyKey
                let finalCert = migrated ? ((try? loadCertificate(synchronizable: true)) ?? legacyCert) : legacyCert
                let finalDER = (SecCertificateCopyData(finalCert) as Data?) ?? legacyCertDER
                let material = try makeMaterial(uniqueId: uniqueId, privateKey: finalKey, certDER: finalDER)
                cached = material
                return material
            }

            deleteStoredKeyAndCert(synchronizable: nil)
            let created = try generateAndPersistKeyAndCert(uniqueId: uniqueId)
            cached = created
            return created
        }
    }

    public func deleteAll() {
        lock.withLock {
            cached = nil
            deleteStoredKeyAndCert(synchronizable: nil)
            let uidQuery = Self.scopedQuery([
                kSecClass: kSecClassGenericPassword,
                kSecAttrService: service,
                kSecAttrAccount: Self.uniqueIdAccount(for: service),
                kSecAttrSynchronizable: kSecAttrSynchronizableAny
            ])
            SecItemDelete(uidQuery as CFDictionary)
        }
    }

    public static func generateEphemeral(uniqueId: String = "0123456789ABCDEF") throws -> ClientIdentityMaterial {
        let attributes: [CFString: Any] = [
            kSecAttrKeyType: kSecAttrKeyTypeRSA,
            kSecAttrKeySizeInBits: 2048
        ]
        var error: Unmanaged<CFError>?
        guard let privateKey = SecKeyCreateRandomKey(attributes as CFDictionary, &error) else {
            throw StreamError.pairingFailed(reason: "Could not generate client RSA key.")
        }
        let certDER = try SelfSignedX509Builder.buildDER(
            privateKey: privateKey,
            commonName: Self.commonName,
            validityDays: 365 * 20
        )
        let certPEM = PairingCrypto.derToPEM(certDER)
        let sig = try PairingCrypto.extractX509Signature(fromDER: certDER)
        return ClientIdentityMaterial(
            uniqueId: uniqueId,
            certificateDER: certDER,
            certificatePEM: certPEM,
            certificateSignature: sig,
            privateKey: privateKey,
            identity: nil
        )
    }

    public static func keyTag(for service: String) -> Data {
        Data((service + keyTagSuffix).utf8)
    }

    public static func certLabel(for service: String) -> String {
        service + certLabelSuffix
    }

    public static func uniqueIdAccount(for service: String) -> String {
        service + uniqueIdAccountSuffix
    }

    public static func scopedQuery(_ base: [CFString: Any]) -> [CFString: Any] {
        #if os(macOS)
        var query = base
        query[kSecUseDataProtectionKeychain] = true
        return query
        #else
        return base
        #endif
    }

    public static func uniqueIdAddAttributes(service: String, uniqueId: String, synchronizable: Bool = true) -> [CFString: Any] {
        scopedQuery([
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrAccount: uniqueIdAccount(for: service),
            kSecValueData: Data(uniqueId.utf8),
            kSecAttrAccessible: synchronizable
                ? kSecAttrAccessibleAfterFirstUnlock
                : kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
            kSecAttrSynchronizable: synchronizable ? kCFBooleanTrue! : kCFBooleanFalse!
        ])
    }

    public static func privateKeyGenerationParameters(service: String, synchronizable: Bool = true) -> [CFString: Any] {
        let privateKeyAttrs: [CFString: Any] = [
            kSecAttrIsPermanent: true,
            kSecAttrApplicationTag: keyTag(for: service),
            kSecAttrAccessible: synchronizable
                ? kSecAttrAccessibleAfterFirstUnlock
                : kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
            kSecAttrSynchronizable: synchronizable ? kCFBooleanTrue! : kCFBooleanFalse!
        ]
        return scopedQuery([
            kSecAttrKeyType: kSecAttrKeyTypeRSA,
            kSecAttrKeySizeInBits: 2048,
            kSecPrivateKeyAttrs: privateKeyAttrs
        ])
    }

    // added as raw key data the key never pairs with its certificate, so
    // there is no TLS identity. a SecKey ref gets the attributes it needs
    public static func privateKeyImportAttributes(service: String, privateKey: SecKey, synchronizable: Bool = true) -> [CFString: Any] {
        scopedQuery([
            kSecClass: kSecClassKey,
            kSecValueRef: privateKey,
            kSecAttrApplicationTag: keyTag(for: service),
            kSecAttrAccessible: synchronizable
                ? kSecAttrAccessibleAfterFirstUnlock
                : kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
            kSecAttrSynchronizable: synchronizable ? kCFBooleanTrue! : kCFBooleanFalse!
        ])
    }

    public static func certificateAddAttributes(service: String, certificate: SecCertificate, synchronizable: Bool = true) -> [CFString: Any] {
        scopedQuery([
            kSecClass: kSecClassCertificate,
            kSecValueRef: certificate,
            kSecAttrLabel: certLabel(for: service),
            kSecAttrAccessible: synchronizable
                ? kSecAttrAccessibleAfterFirstUnlock
                : kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
            kSecAttrSynchronizable: synchronizable ? kCFBooleanTrue! : kCFBooleanFalse!
        ])
    }

    public static func identityQueryAttributes() -> [CFString: Any] {
        scopedQuery([
            kSecClass: kSecClassIdentity,
            kSecAttrSynchronizable: kSecAttrSynchronizableAny,
            kSecReturnRef: true,
            kSecMatchLimit: kSecMatchLimitAll
        ])
    }

    private func makeMaterial(uniqueId: String, privateKey: SecKey, certDER: Data) throws -> ClientIdentityMaterial {
        let certPEM = PairingCrypto.derToPEM(certDER)
        let sig = try PairingCrypto.extractX509Signature(fromDER: certDER)
        let identity = loadIdentity(matching: certDER)
        return ClientIdentityMaterial(
            uniqueId: uniqueId,
            certificateDER: certDER,
            certificatePEM: certPEM,
            certificateSignature: sig,
            privateKey: privateKey,
            identity: identity
        )
    }

    private func loadOrMigrateUniqueId() throws -> String {
        if let synced = loadUniqueId(synchronizable: true) {
            return synced
        }
        if let legacy = loadUniqueId(synchronizable: false) {
            let addStatus = SecItemAdd(
                Self.uniqueIdAddAttributes(service: service, uniqueId: legacy, synchronizable: true) as CFDictionary,
                nil
            )
            if addStatus == errSecSuccess || addStatus == errSecDuplicateItem {
                deleteUniqueId(synchronizable: false)
            }
            if addStatus == errSecDuplicateItem, let synced = loadUniqueId(synchronizable: true) {
                return synced
            }
            return legacy
        }
        return try createAndStoreUniqueId()
    }

    private func loadUniqueId(synchronizable: Bool) -> String? {
        let query = Self.scopedQuery([
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrAccount: Self.uniqueIdAccount(for: service),
            kSecAttrSynchronizable: synchronizable ? kCFBooleanTrue! : kCFBooleanFalse!,
            kSecReturnData: true,
            kSecMatchLimit: kSecMatchLimitOne
        ])
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        guard status == errSecSuccess, let data = item as? Data else {
            return nil
        }
        return String(data: data, encoding: .utf8)
    }

    private func deleteUniqueId(synchronizable: Bool) {
        let query = Self.scopedQuery([
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrAccount: Self.uniqueIdAccount(for: service),
            kSecAttrSynchronizable: synchronizable ? kCFBooleanTrue! : kCFBooleanFalse!
        ])
        SecItemDelete(query as CFDictionary)
    }

    private func createAndStoreUniqueId() throws -> String {
        let raw = try PairingCrypto.generateRandomBytes(count: 8)
        let uid = PairingCrypto.hexEncode(raw).uppercased()
        let syncStatus = SecItemAdd(
            Self.uniqueIdAddAttributes(service: service, uniqueId: uid, synchronizable: true) as CFDictionary,
            nil
        )
        if syncStatus == errSecDuplicateItem, let synced = loadUniqueId(synchronizable: true) {
            return synced
        }
        if syncStatus == errSecSuccess || syncStatus == errSecDuplicateItem {
            return uid
        }
        if syncStatus == errSecMissingEntitlement {
            let localStatus = SecItemAdd(
                Self.uniqueIdAddAttributes(service: service, uniqueId: uid, synchronizable: false) as CFDictionary,
                nil
            )
            if localStatus == errSecSuccess || localStatus == errSecDuplicateItem {
                return uid
            }
        }
        throw StreamError.pairingFailed(reason: "Could not save client identifier to the Keychain (status \(syncStatus)).")
    }

    private func loadPrivateKey(synchronizable: Bool) throws -> SecKey? {
        let query = Self.scopedQuery([
            kSecClass: kSecClassKey,
            kSecAttrApplicationTag: Self.keyTag(for: service),
            kSecAttrKeyType: kSecAttrKeyTypeRSA,
            kSecAttrKeyClass: kSecAttrKeyClassPrivate,
            kSecAttrSynchronizable: synchronizable ? kCFBooleanTrue! : kCFBooleanFalse!,
            kSecReturnRef: true,
            kSecMatchLimit: kSecMatchLimitOne
        ])
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        try Self.throwIfUnreadable(status)
        guard status == errSecSuccess, let ref = item else { return nil }
        return (ref as! SecKey)
    }

    private func loadCertificate(synchronizable: Bool) throws -> SecCertificate? {
        let query = Self.scopedQuery([
            kSecClass: kSecClassCertificate,
            kSecAttrLabel: Self.certLabel(for: service),
            kSecAttrSynchronizable: synchronizable ? kCFBooleanTrue! : kCFBooleanFalse!,
            kSecReturnRef: true,
            kSecMatchLimit: kSecMatchLimitOne
        ])
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        try Self.throwIfUnreadable(status)
        guard status == errSecSuccess, let ref = item else { return nil }
        return (ref as! SecCertificate)
    }

    // a locked or busy keychain is not a missing key: making a new one here would
    // replace the paired key on every device that syncs it
    public static func throwIfUnreadable(_ status: OSStatus) throws {
        guard status != errSecSuccess, status != errSecItemNotFound else { return }
        throw StreamError.pairingFailed(reason: "Could not read the client key from the Keychain (status \(status)). Try again in a moment.")
    }

    private func loadIdentity(matching certDER: Data) -> SecIdentity? {
        var items: CFTypeRef?
        let status = SecItemCopyMatching(Self.identityQueryAttributes() as CFDictionary, &items)
        guard status == errSecSuccess, let identities = items as? [SecIdentity] else {
            return nil
        }
        for identity in identities {
            var cert: SecCertificate?
            if SecIdentityCopyCertificate(identity, &cert) == errSecSuccess,
               let cert,
               (SecCertificateCopyData(cert) as Data) == certDER {
                return identity
            }
        }
        return nil
    }

    private func deleteStoredKeyAndCert(synchronizable: Bool?) {
        let syncAttr: CFTypeRef
        if let synchronizable {
            syncAttr = synchronizable ? kCFBooleanTrue! : kCFBooleanFalse!
        } else {
            syncAttr = kSecAttrSynchronizableAny
        }

        let keyQuery = Self.scopedQuery([
            kSecClass: kSecClassKey,
            kSecAttrApplicationTag: Self.keyTag(for: service),
            kSecAttrSynchronizable: syncAttr
        ])
        SecItemDelete(keyQuery as CFDictionary)

        let certQuery = Self.scopedQuery([
            kSecClass: kSecClassCertificate,
            kSecAttrLabel: Self.certLabel(for: service),
            kSecAttrSynchronizable: syncAttr
        ])
        SecItemDelete(certQuery as CFDictionary)
    }

    private static func detachedCopy(of privateKey: SecKey) -> SecKey? {
        guard let keyData = SecKeyCopyExternalRepresentation(privateKey, nil) else { return nil }
        let attributes: [CFString: Any] = [
            kSecAttrKeyType: kSecAttrKeyTypeRSA,
            kSecAttrKeyClass: kSecAttrKeyClassPrivate
        ]
        return SecKeyCreateWithData(keyData, attributes as CFDictionary, nil)
    }

    // build 28 migrated the key as raw data, which left no identity and made
    // hosts see an unpaired client. add it again the way that works
    private func readdSyncedKey(_ privateKey: SecKey) -> Bool {
        guard let copy = Self.detachedCopy(of: privateKey),
              let keyData = SecKeyCopyExternalRepresentation(privateKey, nil) as Data? else {
            return false
        }
        let query = Self.scopedQuery([
            kSecClass: kSecClassKey,
            kSecAttrApplicationTag: Self.keyTag(for: service),
            kSecAttrKeyClass: kSecAttrKeyClassPrivate,
            kSecAttrSynchronizable: kCFBooleanTrue!
        ])
        guard SecItemDelete(query as CFDictionary) == errSecSuccess else { return false }
        if SecItemAdd(Self.privateKeyImportAttributes(service: service, privateKey: copy) as CFDictionary, nil) == errSecSuccess {
            return true
        }
        var fallback = query
        fallback[kSecValueData] = keyData
        fallback[kSecAttrKeyType] = kSecAttrKeyTypeRSA
        fallback[kSecAttrAccessible] = kSecAttrAccessibleAfterFirstUnlock
        SecItemAdd(fallback as CFDictionary, nil)
        return false
    }

    private func migrateLegacyKeyAndCert(legacyKey: SecKey, legacyCert: SecCertificate) -> Bool {
        guard let copy = Self.detachedCopy(of: legacyKey) else {
            return false
        }

        let keyAttrs = Self.privateKeyImportAttributes(service: service, privateKey: copy, synchronizable: true)
        let keyStatus = SecItemAdd(keyAttrs as CFDictionary, nil)
        guard keyStatus == errSecSuccess || keyStatus == errSecDuplicateItem else {
            return false
        }

        let certAttrs = Self.certificateAddAttributes(service: service, certificate: legacyCert, synchronizable: true)
        let certStatus = SecItemAdd(certAttrs as CFDictionary, nil)
        guard certStatus == errSecSuccess || certStatus == errSecDuplicateItem else {
            deleteStoredKeyAndCert(synchronizable: true)
            return false
        }

        deleteStoredKeyAndCert(synchronizable: false)
        return true
    }

    private func generateAndPersistKeyAndCert(uniqueId: String) throws -> ClientIdentityMaterial {
        let (privateKey, usedSynchronizable) = try createStoredPrivateKey()

        let certDER: Data
        do {
            certDER = try SelfSignedX509Builder.buildDER(
                privateKey: privateKey,
                commonName: Self.commonName,
                validityDays: 365 * 20
            )
        } catch {
            deleteStoredKeyAndCert(synchronizable: usedSynchronizable)
            throw error
        }

        guard let secCert = SecCertificateCreateWithData(nil, certDER as CFData) else {
            deleteStoredKeyAndCert(synchronizable: usedSynchronizable)
            throw StreamError.pairingFailed(reason: "Could not build client certificate.")
        }

        let certAttrs = Self.certificateAddAttributes(
            service: service,
            certificate: secCert,
            synchronizable: usedSynchronizable
        )
        let certStatus = SecItemAdd(certAttrs as CFDictionary, nil)
        guard certStatus == errSecSuccess || certStatus == errSecDuplicateItem else {
            deleteStoredKeyAndCert(synchronizable: usedSynchronizable)
            throw StreamError.pairingFailed(reason: "Could not save client certificate to the Keychain (status \(certStatus)).")
        }

        return try makeMaterial(uniqueId: uniqueId, privateKey: privateKey, certDER: certDER)
    }

    private func createStoredPrivateKey() throws -> (SecKey, Bool) {
        var syncError: Unmanaged<CFError>?
        if let key = SecKeyCreateRandomKey(
            Self.privateKeyGenerationParameters(service: service, synchronizable: true) as CFDictionary,
            &syncError
        ) {
            return (key, true)
        }
        let err = syncError?.takeRetainedValue() as Error?
        let nsErr = err as NSError?
        if nsErr?.code == Int(errSecMissingEntitlement) {
            var localError: Unmanaged<CFError>?
            if let localKey = SecKeyCreateRandomKey(
                Self.privateKeyGenerationParameters(service: service, synchronizable: false) as CFDictionary,
                &localError
            ) {
                return (localKey, false)
            }
        }
        let detail = err?.localizedDescription ?? "Keychain error"
        throw StreamError.pairingFailed(reason: "Could not save client private key to the Keychain (\(detail)).")
    }
}

public enum SelfSignedX509Builder {
    // OID 1.2.840.113549.1.1.11 (sha256WithRSAEncryption)
    private static let oidSHA256WithRSA: [UInt8] = [0x2A, 0x86, 0x48, 0x86, 0xF7, 0x0D, 0x01, 0x01, 0x0B]
    // OID 1.2.840.113549.1.1.1 (rsaEncryption)
    private static let oidRSAEncryption: [UInt8] = [0x2A, 0x86, 0x48, 0x86, 0xF7, 0x0D, 0x01, 0x01, 0x01]
    // OID 2.5.4.3 (commonName)
    private static let oidCommonName: [UInt8] = [0x55, 0x04, 0x03]

    public static func buildDER(privateKey: SecKey, commonName: String, validityDays: Int) throws -> Data {
        guard let publicKey = SecKeyCopyPublicKey(privateKey) else {
            throw StreamError.pairingFailed(reason: "Could not derive public key.")
        }
        var exportError: Unmanaged<CFError>?
        guard let pkcs1PublicKey = SecKeyCopyExternalRepresentation(publicKey, &exportError) as Data? else {
            throw StreamError.pairingFailed(reason: "Could not export public key.")
        }

        var serialBytes = try PairingCrypto.generateRandomBytes(count: 8)
        serialBytes[0] &= 0x7F
        if serialBytes[0] == 0 {
            serialBytes[0] = 0x01
        }

        let version = derExplicitTag(0, content: derInteger(Data([0x02])))
        let serial = derInteger(serialBytes)
        let sha256AlgId = derSequence(derOID(oidSHA256WithRSA) + derNull())
        let name = derName(commonName: commonName)

        let now = Date()
        let notBefore = now.addingTimeInterval(-86_400)
        let notAfter = now.addingTimeInterval(TimeInterval(validityDays) * 86_400)
        let validity = derSequence(derTime(notBefore) + derTime(notAfter))

        let rsaAlgId = derSequence(derOID(oidRSAEncryption) + derNull())
        let spki = derSequence(rsaAlgId + derBitString(pkcs1PublicKey))

        let tbsCertificate = derSequence(
            version +
            serial +
            sha256AlgId +
            name +
            validity +
            name +
            spki
        )

        var signError: Unmanaged<CFError>?
        guard let signature = SecKeyCreateSignature(
            privateKey,
            .rsaSignatureMessagePKCS1v15SHA256,
            tbsCertificate as CFData,
            &signError
        ) as Data? else {
            throw StreamError.pairingFailed(reason: "Could not sign self-signed client certificate.")
        }

        return derSequence(tbsCertificate + sha256AlgId + derBitString(signature))
    }

    private static func derName(commonName: String) -> Data {
        let attrTypeAndValue = derSequence(derOID(oidCommonName) + derUTF8String(commonName))
        let rdn = derTLV(tag: 0x31, content: attrTypeAndValue)
        return derSequence(rdn)
    }

    private static func derTime(_ date: Date) -> Data {
        let calendar = Calendar(identifier: .gregorian)
        let tz = TimeZone(secondsFromGMT: 0)!
        let comps = calendar.dateComponents(in: tz, from: date)
        let year = comps.year ?? 2026
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.timeZone = tz
        formatter.locale = Locale(identifier: "en_US_POSIX")
        if year >= 1950 && year <= 2049 {
            formatter.dateFormat = "yyMMddHHmmss'Z'"
            return derTLV(tag: 0x17, content: Data(formatter.string(from: date).utf8))
        } else {
            formatter.dateFormat = "yyyyMMddHHmmss'Z'"
            return derTLV(tag: 0x18, content: Data(formatter.string(from: date).utf8))
        }
    }

    private static func derSequence(_ content: Data) -> Data {
        derTLV(tag: 0x30, content: content)
    }

    private static func derExplicitTag(_ tagNumber: UInt8, content: Data) -> Data {
        derTLV(tag: 0xA0 | tagNumber, content: content)
    }

    private static func derInteger(_ raw: Data) -> Data {
        var bytes = raw
        while bytes.count > 1 && bytes.first == 0x00 && (bytes[bytes.startIndex + 1] & 0x80) == 0 {
            bytes.removeFirst()
        }
        if let first = bytes.first, first & 0x80 != 0 {
            bytes.insert(0x00, at: 0)
        }
        return derTLV(tag: 0x02, content: bytes)
    }

    private static func derBitString(_ content: Data) -> Data {
        var payload = Data([0x00])
        payload.append(content)
        return derTLV(tag: 0x03, content: payload)
    }

    private static func derNull() -> Data {
        Data([0x05, 0x00])
    }

    private static func derOID(_ bytes: [UInt8]) -> Data {
        derTLV(tag: 0x06, content: Data(bytes))
    }

    private static func derUTF8String(_ text: String) -> Data {
        derTLV(tag: 0x0C, content: Data(text.utf8))
    }

    private static func derTLV(tag: UInt8, content: Data) -> Data {
        var out = Data([tag])
        let len = content.count
        if len < 0x80 {
            out.append(UInt8(len))
        } else if len <= 0xFF {
            out.append(0x81)
            out.append(UInt8(len))
        } else if len <= 0xFFFF {
            out.append(0x82)
            out.append(UInt8((len >> 8) & 0xFF))
            out.append(UInt8(len & 0xFF))
        } else {
            out.append(0x83)
            out.append(UInt8((len >> 16) & 0xFF))
            out.append(UInt8((len >> 8) & 0xFF))
            out.append(UInt8(len & 0xFF))
        }
        out.append(content)
        return out
    }
}
