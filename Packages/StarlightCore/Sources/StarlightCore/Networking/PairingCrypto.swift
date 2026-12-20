import CommonCrypto
import CryptoKit
import Foundation
import Security

public enum PairingCrypto {
    public static func deriveAESKey(salt: Data, pin: String) -> Data {
        var input = Data(capacity: salt.count + pin.utf8.count)
        input.append(salt)
        input.append(Data(pin.utf8))
        let digest = SHA256.hash(data: input)
        return Data(digest.prefix(16))
    }

    public static func aesECBEncrypt(key: Data, plaintext: Data) throws -> Data {
        try aesECB(operation: CCOperation(kCCEncrypt), key: key, input: plaintext)
    }

    public static func aesECBDecrypt(key: Data, ciphertext: Data) throws -> Data {
        try aesECB(operation: CCOperation(kCCDecrypt), key: key, input: ciphertext)
    }

    public static func computeChallengeHash(challenge: Data, certSignature: Data, secret: Data) -> Data {
        var input = Data(capacity: challenge.count + certSignature.count + secret.count)
        input.append(challenge)
        input.append(certSignature)
        input.append(secret)
        return Data(SHA256.hash(data: input))
    }

    public static func constantTimeEqual(_ lhs: Data, _ rhs: Data) -> Bool {
        guard lhs.count == rhs.count else { return false }
        var diff: UInt8 = 0
        for (a, b) in zip(lhs, rhs) {
            diff |= a ^ b
        }
        return diff == 0
    }

    public static func generateRandomBytes(count: Int) throws -> Data {
        guard count > 0 else { return Data() }
        var bytes = Data(count: count)
        let status = bytes.withUnsafeMutableBytes { ptr -> OSStatus in
            guard let base = ptr.baseAddress else { return errSecParam }
            return SecRandomCopyBytes(kSecRandomDefault, count, base)
        }
        guard status == errSecSuccess else {
            throw StreamError.pairingFailed(reason: "Failed to generate secure random bytes.")
        }
        return bytes
    }

    public static func generatePIN() -> String {
        var value: UInt32 = 0
        let status = withUnsafeMutableBytes(of: &value) { ptr -> OSStatus in
            guard let base = ptr.baseAddress else { return errSecParam }
            return SecRandomCopyBytes(kSecRandomDefault, MemoryLayout<UInt32>.size, base)
        }
        if status != errSecSuccess {
            value = UInt32.random(in: 0..<10_000)
        }
        return String(format: "%04u", value % 10_000)
    }

    public static func hexEncode(_ data: Data) -> String {
        let digits = Array("0123456789abcdef".utf8)
        var out = [UInt8]()
        out.reserveCapacity(data.count * 2)
        for byte in data {
            out.append(digits[Int(byte >> 4)])
            out.append(digits[Int(byte & 0x0F)])
        }
        return String(decoding: out, as: UTF8.self)
    }

    public static func hexDecode(_ string: String) -> Data? {
        let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count % 2 == 0 else { return nil }
        let bytes = Array(trimmed.utf8)
        var result = Data(capacity: bytes.count / 2)
        var i = 0
        while i < bytes.count {
            guard let hi = hexNibble(bytes[i]), let lo = hexNibble(bytes[i + 1]) else {
                return nil
            }
            result.append((hi << 4) | lo)
            i += 2
        }
        return result
    }

    public static func pemToDER(_ pem: String) throws -> Data {
        let base64 = pem
            .split(whereSeparator: \.isNewline)
            .filter { !$0.hasPrefix("-----") }
            .joined()
        guard let der = Data(base64Encoded: base64), !der.isEmpty else {
            throw StreamError.pairingFailed(reason: "Invalid PEM certificate encoding.")
        }
        return der
    }

    public static func derToPEM(_ der: Data, label: String = "CERTIFICATE") -> String {
        let base64 = der.base64EncodedString(options: [.lineLength64Characters, .endLineWithLineFeed])
        return "-----BEGIN \(label)-----\n\(base64)\n-----END \(label)-----\n"
    }

    /// Extracts the raw signature bytes from an X.509 certificate's trailing BIT STRING,
    /// matching OpenSSL's X509_get0_signature / ASN1_STRING_get0_data.
    public static func extractX509Signature(fromDER der: Data) throws -> Data {
        var reader = DERReader(data: der)
        let certSeq = try reader.readTLV(expectedTag: 0x30)
        var inner = DERReader(data: certSeq)
        _ = try inner.readTLV(expectedTag: 0x30) // tbsCertificate
        _ = try inner.readTLV(expectedTag: 0x30) // signatureAlgorithm
        let bitString = try inner.readTLV(expectedTag: 0x03) // signatureValue
        guard bitString.count >= 2, bitString[bitString.startIndex] == 0x00 else {
            throw StreamError.pairingFailed(reason: "Malformed X.509 certificate signature.")
        }
        return Data(bitString.dropFirst())
    }

    public static func signSecret(_ secret: Data, with privateKey: SecKey) throws -> Data {
        var error: Unmanaged<CFError>?
        guard let sig = SecKeyCreateSignature(
            privateKey,
            .rsaSignatureMessagePKCS1v15SHA256,
            secret as CFData,
            &error
        ) else {
            throw StreamError.pairingFailed(reason: "Failed to sign pairing secret.")
        }
        return sig as Data
    }

    public static func verifySignature(
        _ signature: Data,
        over data: Data,
        usingCertificateDER certDER: Data
    ) throws -> Bool {
        guard let cert = SecCertificateCreateWithData(nil, certDER as CFData),
              let publicKey = SecCertificateCopyKey(cert) else {
            throw StreamError.pairingFailed(reason: "Could not read host certificate public key.")
        }

        let attrs = SecKeyCopyAttributes(publicKey) as? [CFString: Any]
        let keyType = attrs?[kSecAttrKeyType] as? String
        let algorithm: SecKeyAlgorithm
        if keyType == (kSecAttrKeyTypeECSECPrimeRandom as String) {
            algorithm = .ecdsaSignatureMessageX962SHA256
        } else {
            algorithm = .rsaSignatureMessagePKCS1v15SHA256
        }

        var error: Unmanaged<CFError>?
        let valid = SecKeyVerifySignature(
            publicKey,
            algorithm,
            data as CFData,
            signature as CFData,
            &error
        )
        return valid
    }

    private static func aesECB(operation: CCOperation, key: Data, input: Data) throws -> Data {
        guard key.count == kCCKeySizeAES128 || key.count == kCCKeySizeAES256 else {
            throw StreamError.pairingFailed(reason: "Invalid AES key length.")
        }
        guard !input.isEmpty, input.count % kCCBlockSizeAES128 == 0 else {
            throw StreamError.pairingFailed(reason: "AES-ECB payload must be a multiple of 16 bytes.")
        }

        let outputCapacity = input.count
        var output = Data(count: outputCapacity)
        var outMoved = 0

        let status = key.withUnsafeBytes { keyPtr in
            input.withUnsafeBytes { inPtr in
                output.withUnsafeMutableBytes { outPtr in
                    CCCrypt(
                        operation,
                        CCAlgorithm(kCCAlgorithmAES),
                        CCOptions(kCCOptionECBMode),
                        keyPtr.baseAddress,
                        key.count,
                        nil,
                        inPtr.baseAddress,
                        input.count,
                        outPtr.baseAddress,
                        outputCapacity,
                        &outMoved
                    )
                }
            }
        }

        guard status == kCCSuccess, outMoved == input.count else {
            throw StreamError.pairingFailed(reason: "AES-ECB operation failed.")
        }
        return output
    }

    private static func hexNibble(_ ascii: UInt8) -> UInt8? {
        switch ascii {
        case 48...57: return ascii - 48
        case 65...70: return ascii - 55
        case 97...102: return ascii - 87
        default: return nil
        }
    }
}

private struct DERReader {
    let data: Data
    var offset: Int = 0

    mutating func readTLV(expectedTag: UInt8) throws -> Data {
        guard offset < data.count else {
            throw StreamError.pairingFailed(reason: "Unexpected end of ASN.1 data.")
        }
        let tag = data[data.startIndex + offset]
        guard tag == expectedTag else {
            throw StreamError.pairingFailed(reason: "Unexpected ASN.1 tag.")
        }
        offset += 1

        guard offset < data.count else {
            throw StreamError.pairingFailed(reason: "Truncated ASN.1 length.")
        }
        let firstLen = Int(data[data.startIndex + offset])
        offset += 1

        let length: Int
        if firstLen & 0x80 == 0 {
            length = firstLen
        } else {
            let numBytes = firstLen & 0x7F
            guard numBytes > 0, numBytes <= 4, offset + numBytes <= data.count else {
                throw StreamError.pairingFailed(reason: "Invalid ASN.1 length encoding.")
            }
            var acc = 0
            for _ in 0..<numBytes {
                acc = (acc << 8) | Int(data[data.startIndex + offset])
                offset += 1
            }
            length = acc
        }

        guard offset + length <= data.count else {
            throw StreamError.pairingFailed(reason: "Truncated ASN.1 value.")
        }
        let start = data.startIndex + offset
        let slice = data[start..<(start + length)]
        offset += length
        return Data(slice)
    }
}
