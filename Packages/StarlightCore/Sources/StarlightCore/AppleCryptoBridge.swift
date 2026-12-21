import CryptoKit
import Foundation

public enum AppleCryptoBridge {
    private static let registered: Void = {
        starlight_set_aes_gcm_bridge(
            { key, keyLength, iv, ivLength, inputData, inputDataLength, outputData, tag, tagLength in
                guard let key, let iv, let tag else { return false }
                return encrypt(
                    key: key,
                    keyLength: keyLength,
                    iv: iv,
                    ivLength: ivLength,
                    inputData: inputData,
                    inputDataLength: inputDataLength,
                    outputData: outputData,
                    tag: tag,
                    tagLength: tagLength
                )
            },
            { key, keyLength, iv, ivLength, tag, tagLength, inputData, inputDataLength, outputData in
                guard let key, let iv, let tag else { return false }
                return decrypt(
                    key: key,
                    keyLength: keyLength,
                    iv: iv,
                    ivLength: ivLength,
                    tag: tag,
                    tagLength: tagLength,
                    inputData: inputData,
                    inputDataLength: inputDataLength,
                    outputData: outputData
                )
            }
        )
    }()

    public static func register() {
        _ = registered
    }

    private static func encrypt(
        key: UnsafePointer<UInt8>,
        keyLength: Int32,
        iv: UnsafePointer<UInt8>,
        ivLength: Int32,
        inputData: UnsafePointer<UInt8>?,
        inputDataLength: Int32,
        outputData: UnsafeMutablePointer<UInt8>?,
        tag: UnsafeMutablePointer<UInt8>,
        tagLength: Int32
    ) -> Bool {
        guard keyLength == 16 || keyLength == 24 || keyLength == 32,
              ivLength > 0,
              inputDataLength >= 0,
              tagLength == 16 else {
            return false
        }

        let keyData = Data(bytes: key, count: Int(keyLength))
        let ivData = Data(bytes: iv, count: Int(ivLength))
        let plaintext: Data
        if inputDataLength > 0, let inputData {
            plaintext = Data(bytes: inputData, count: Int(inputDataLength))
        } else {
            plaintext = Data()
        }

        do {
            let symmetricKey = SymmetricKey(data: keyData)
            let nonce = try AES.GCM.Nonce(data: ivData)
            let sealed = try AES.GCM.seal(plaintext, using: symmetricKey, nonce: nonce)
            if inputDataLength > 0, let outputData {
                sealed.ciphertext.copyBytes(to: outputData, count: Int(inputDataLength))
            }
            sealed.tag.copyBytes(to: tag, count: Int(tagLength))
            return true
        } catch {
            return false
        }
    }

    private static func decrypt(
        key: UnsafePointer<UInt8>,
        keyLength: Int32,
        iv: UnsafePointer<UInt8>,
        ivLength: Int32,
        tag: UnsafePointer<UInt8>,
        tagLength: Int32,
        inputData: UnsafePointer<UInt8>?,
        inputDataLength: Int32,
        outputData: UnsafeMutablePointer<UInt8>?
    ) -> Bool {
        guard keyLength == 16 || keyLength == 24 || keyLength == 32,
              ivLength > 0,
              inputDataLength >= 0,
              tagLength == 16 else {
            return false
        }

        let keyData = Data(bytes: key, count: Int(keyLength))
        let ivData = Data(bytes: iv, count: Int(ivLength))
        let tagData = Data(bytes: tag, count: Int(tagLength))
        let ciphertext: Data
        if inputDataLength > 0, let inputData {
            ciphertext = Data(bytes: inputData, count: Int(inputDataLength))
        } else {
            ciphertext = Data()
        }

        do {
            let symmetricKey = SymmetricKey(data: keyData)
            let nonce = try AES.GCM.Nonce(data: ivData)
            let sealed = try AES.GCM.SealedBox(nonce: nonce, ciphertext: ciphertext, tag: tagData)
            let plaintext = try AES.GCM.open(sealed, using: symmetricKey)
            if inputDataLength > 0, let outputData {
                plaintext.copyBytes(to: outputData, count: Int(inputDataLength))
            }
            return true
        } catch {
            return false
        }
    }
}
