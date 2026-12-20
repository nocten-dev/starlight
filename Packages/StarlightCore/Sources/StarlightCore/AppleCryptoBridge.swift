import CryptoKit
import Foundation

@_cdecl("starlight_aes_gcm_encrypt")
func starlightAesGcmEncrypt(
    _ key: UnsafePointer<UInt8>,
    _ keyLength: Int32,
    _ iv: UnsafePointer<UInt8>,
    _ ivLength: Int32,
    _ inputData: UnsafePointer<UInt8>?,
    _ inputDataLength: Int32,
    _ outputData: UnsafeMutablePointer<UInt8>?,
    _ tag: UnsafeMutablePointer<UInt8>,
    _ tagLength: Int32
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

@_cdecl("starlight_aes_gcm_decrypt")
func starlightAesGcmDecrypt(
    _ key: UnsafePointer<UInt8>,
    _ keyLength: Int32,
    _ iv: UnsafePointer<UInt8>,
    _ ivLength: Int32,
    _ tag: UnsafePointer<UInt8>,
    _ tagLength: Int32,
    _ inputData: UnsafePointer<UInt8>?,
    _ inputDataLength: Int32,
    _ outputData: UnsafeMutablePointer<UInt8>?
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
