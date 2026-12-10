import CommonCrypto
import CryptoKit
import Foundation

enum NativeCryptoBridge {
    static func execute(op: String, payloadJSON: String) -> String {
        guard let data = payloadJSON.data(using: .utf8),
              let dict = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            return ""
        }

        switch op.lowercased() {
        case "md5":
            let text = dict["text"] as? String ?? ""
            let digest = Insecure.MD5.hash(data: Data(text.utf8))
            return digest.map { String(format: "%02x", $0) }.joined()

        case "sha1":
            let text = dict["text"] as? String ?? ""
            let digest = Insecure.SHA1.hash(data: Data(text.utf8))
            return digest.map { String(format: "%02x", $0) }.joined()

        case "sha256":
            let text = dict["text"] as? String ?? ""
            let digest = SHA256.hash(data: Data(text.utf8))
            return digest.map { String(format: "%02x", $0) }.joined()

        case "hmac_sha256":
            let text = dict["text"] as? String ?? ""
            let key = dict["key"] as? String ?? ""
            let mac = HMAC<SHA256>.authenticationCode(
                for: Data(text.utf8),
                using: SymmetricKey(data: Data(key.utf8))
            )
            return mac.map { String(format: "%02x", $0) }.joined()

        case "aes_encrypt":
            let text = dict["text"] as? String ?? ""
            let keyData = decodeBytes(dict["key"] as? String ?? "", enc: dict["keyEnc"] as? String ?? "utf8")
            let ivData = decodeBytes(dict["iv"] as? String ?? "", enc: dict["ivEnc"] as? String ?? "utf8")
            let mode = (dict["mode"] as? String ?? "cbc").lowercased()
            let output = aesCrypt(operation: CCOperation(kCCEncrypt), data: Data(text.utf8), key: keyData, iv: ivData, isECB: mode == "ecb")
            return output.map { String(format: "%02x", $0) }.joined()

        case "aes_decrypt":
            let cipherB64 = dict["cipherBase64"] as? String ?? ""
            let cipherData = Data(base64Encoded: cipherB64) ?? Data()
            let keyData = decodeBytes(dict["key"] as? String ?? "", enc: dict["keyEnc"] as? String ?? "utf8")
            let ivData = decodeBytes(dict["iv"] as? String ?? "", enc: dict["ivEnc"] as? String ?? "utf8")
            let mode = (dict["mode"] as? String ?? "cbc").lowercased()
            let output = aesCrypt(operation: CCOperation(kCCDecrypt), data: cipherData, key: keyData, iv: ivData, isECB: mode == "ecb")
            return output.map { String(format: "%02x", $0) }.joined()

        default:
            return ""
        }
    }

    private static func decodeBytes(_ value: String, enc: String) -> Data {
        switch enc.lowercased() {
        case "hex":
            var bytes = Data()
            var index = value.startIndex
            while index < value.endIndex {
                let next = value.index(index, offsetBy: 2, limitedBy: value.endIndex) ?? value.endIndex
                if let byte = UInt8(value[index..<next], radix: 16) {
                    bytes.append(byte)
                }
                index = next
            }
            return bytes
        case "base64":
            return Data(base64Encoded: value) ?? Data()
        default:
            return Data(value.utf8)
        }
    }

    private static func aesCrypt(operation: CCOperation, data: Data, key: Data, iv: Data, isECB: Bool) -> Data {
        var paddedKey = key
        let validLengths = [kCCKeySizeAES128, kCCKeySizeAES192, kCCKeySizeAES256]
        if !validLengths.contains(paddedKey.count) {
            if paddedKey.count < kCCKeySizeAES128 {
                paddedKey.append(Data(count: kCCKeySizeAES128 - paddedKey.count))
            } else if paddedKey.count < kCCKeySizeAES256 {
                paddedKey = paddedKey.prefix(kCCKeySizeAES128)
            } else {
                paddedKey = paddedKey.prefix(kCCKeySizeAES256)
            }
        }
        var paddedIV = iv
        if paddedIV.count < kCCBlockSizeAES128 {
            paddedIV.append(Data(count: kCCBlockSizeAES128 - paddedIV.count))
        } else if paddedIV.count > kCCBlockSizeAES128 {
            paddedIV = paddedIV.prefix(kCCBlockSizeAES128)
        }

        var outBuffer = Data(count: data.count + kCCBlockSizeAES128)
        let outLength = outBuffer.count
        var numBytesOut: size_t = 0
        let options = CCOptions(kCCOptionPKCS7Padding) | (isECB ? CCOptions(kCCOptionECBMode) : 0)

        let status: CCCryptorStatus = outBuffer.withUnsafeMutableBytes { outPtr in
            data.withUnsafeBytes { dataPtr in
                paddedKey.withUnsafeBytes { keyPtr in
                    paddedIV.withUnsafeBytes { ivPtr in
                        CCCrypt(
                            operation,
                            CCAlgorithm(kCCAlgorithmAES),
                            options,
                            keyPtr.baseAddress,
                            paddedKey.count,
                            isECB ? nil : ivPtr.baseAddress,
                            dataPtr.baseAddress,
                            data.count,
                            outPtr.baseAddress,
                            outLength,
                            &numBytesOut
                        )
                    }
                }
            }
        }

        guard status == kCCSuccess else { return Data() }
        return outBuffer.prefix(numBytesOut)
    }
}
