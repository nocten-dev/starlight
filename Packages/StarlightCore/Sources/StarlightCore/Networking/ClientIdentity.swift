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

    public func loadOrCreate() throws -> ClientIdentityMaterial {
        lock.lock()
        defer { lock.unlock() }

        if let cached {
            return cached
        }

        let uniqueId = try loadUniqueId() ?? createAndStoreUniqueId()

        if let privateKey = loadPrivateKey(),
           let cert = loadCertificate(),
           let certDER = SecCertificateCopyData(cert) as Data? {
            let certPEM = PairingCrypto.derToPEM(certDER)
            let sig = try PairingCrypto.extractX509Signature(fromDER: certDER)
            let identity = loadIdentity(matching: certDER)
            let material = ClientIdentityMaterial(
                uniqueId: uniqueId,
                certificateDER: certDER,
                certificatePEM: certPEM,
                certificateSignature: sig,
                privateKey: privateKey,
                identity: identity
            )
            cached = material
            return material
        }

        deleteStoredKeyAndCert()
        let created = try generateAndPersistKeyAndCert(uniqueId: uniqueId)
        cached = created
        return created
    }

    public func deleteAll() {
        lock.lock()
        defer { lock.unlock() }
        cached = nil
        deleteStoredKeyAndCert()
        let uidQuery = scopedQuery([
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrAccount: service + Self.uniqueIdAccountSuffix
        ])
        SecItemDelete(uidQuery as CFDictionary)
    }

    /// Generates an in-memory RSA-2048 keypair and self-signed X.509 certificate without touching Keychain.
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

    private var keyTag: Data {
        Data((service + Self.keyTagSuffix).utf8)
    }

    private var certLabel: String {
        service + Self.certLabelSuffix
    }

    private func scopedQuery(_ base: [CFString: Any]) -> [CFString: Any] {
        #if os(macOS)
        var query = base
        query[kSecUseDataProtectionKeychain] = true
        return query
        #else
        return base
        #endif
    }

    private func loadUniqueId() -> String? {
        let query = scopedQuery([
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrAccount: service + Self.uniqueIdAccountSuffix,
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

    private func createAndStoreUniqueId() throws -> String {
        let raw = try PairingCrypto.generateRandomBytes(count: 8)
        let uid = PairingCrypto.hexEncode(raw).uppercased()
        let attrs = scopedQuery([
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrAccount: service + Self.uniqueIdAccountSuffix,
            kSecValueData: Data(uid.utf8),
            kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        ])
        let status = SecItemAdd(attrs as CFDictionary, nil)
        guard status == errSecSuccess || status == errSecDuplicateItem else {
            throw StreamError.pairingFailed(reason: "Could not save client identifier to the Keychain (status \(status)).")
        }
        return uid
    }

    private func loadPrivateKey() -> SecKey? {
        let query = scopedQuery([
            kSecClass: kSecClassKey,
            kSecAttrApplicationTag: keyTag,
            kSecAttrKeyType: kSecAttrKeyTypeRSA,
            kSecAttrKeyClass: kSecAttrKeyClassPrivate,
            kSecReturnRef: true,
            kSecMatchLimit: kSecMatchLimitOne
        ])
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        guard status == errSecSuccess, let ref = item else { return nil }
        return (ref as! SecKey)
    }

    private func loadCertificate() -> SecCertificate? {
        let query = scopedQuery([
            kSecClass: kSecClassCertificate,
            kSecAttrLabel: certLabel,
            kSecReturnRef: true,
            kSecMatchLimit: kSecMatchLimitOne
        ])
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        guard status == errSecSuccess, let ref = item else { return nil }
        return (ref as! SecCertificate)
    }

    private func loadIdentity(matching certDER: Data) -> SecIdentity? {
        let query = scopedQuery([
            kSecClass: kSecClassIdentity,
            kSecReturnRef: true,
            kSecMatchLimit: kSecMatchLimitAll
        ])
        var items: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &items)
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

    private func deleteStoredKeyAndCert() {
        let keyQuery = scopedQuery([
            kSecClass: kSecClassKey,
            kSecAttrApplicationTag: keyTag
        ])
        SecItemDelete(keyQuery as CFDictionary)

        let certQuery = scopedQuery([
            kSecClass: kSecClassCertificate,
            kSecAttrLabel: certLabel
        ])
        SecItemDelete(certQuery as CFDictionary)
    }

    private func generateAndPersistKeyAndCert(uniqueId: String) throws -> ClientIdentityMaterial {
        let privateKeyAttrs: [CFString: Any] = [
            kSecAttrIsPermanent: true,
            kSecAttrApplicationTag: keyTag,
            kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        ]
        let keyParams = scopedQuery([
            kSecAttrKeyType: kSecAttrKeyTypeRSA,
            kSecAttrKeySizeInBits: 2048,
            kSecPrivateKeyAttrs: privateKeyAttrs
        ])

        var error: Unmanaged<CFError>?
        guard let privateKey = SecKeyCreateRandomKey(keyParams as CFDictionary, &error) else {
            let detail = (error?.takeRetainedValue() as Error?)?.localizedDescription ?? "Keychain error"
            throw StreamError.pairingFailed(reason: "Could not save client private key to the Keychain (\(detail)).")
        }

        let certDER: Data
        do {
            certDER = try SelfSignedX509Builder.buildDER(
                privateKey: privateKey,
                commonName: Self.commonName,
                validityDays: 365 * 20
            )
        } catch {
            deleteStoredKeyAndCert()
            throw error
        }

        guard let secCert = SecCertificateCreateWithData(nil, certDER as CFData) else {
            deleteStoredKeyAndCert()
            throw StreamError.pairingFailed(reason: "Could not build client certificate.")
        }

        let certAttrs = scopedQuery([
            kSecClass: kSecClassCertificate,
            kSecValueRef: secCert,
            kSecAttrLabel: certLabel,
            kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        ])
        let certStatus = SecItemAdd(certAttrs as CFDictionary, nil)
        guard certStatus == errSecSuccess || certStatus == errSecDuplicateItem else {
            deleteStoredKeyAndCert()
            throw StreamError.pairingFailed(reason: "Could not save client certificate to the Keychain (status \(certStatus)).")
        }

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
