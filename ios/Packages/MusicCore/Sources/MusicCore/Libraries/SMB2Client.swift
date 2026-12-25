import Foundation
import Network

// MARK: - Errors & Models

public enum SMB2Error: Error, LocalizedError, Equatable, Sendable {
    case invalidEndpoint(String)
    case connectionFailed(String)
    case timeout
    case malformedPacket(String)
    case unsupportedDialect(UInt16)
    case authenticationFailed(String)
    case encryptionRequired
    case ntStatus(UInt32, String)
    case notConnected
    case invalidPath

    public var errorDescription: String? {
        switch self {
        case .invalidEndpoint(let detail):
            return "SMB 地址无效：\(detail)（格式示例：smb://192.168.1.10/music）"
        case .connectionFailed(let detail):
            return "无法连接到 SMB 服务器：\(LogRedactor.redact(detail))"
        case .timeout:
            return "SMB 连接或读取超时，请确认设备处于同一局域网且 445 端口可达"
        case .malformedPacket(let detail):
            return "SMB2 协议数据包异常：\(detail)"
        case .unsupportedDialect(let dialect):
            return String(format: "服务器不支持 SMB2/3 协议版本（0x%04X）", dialect)
        case .authenticationFailed(let detail):
            return "SMB 登录认证失败：\(detail)"
        case .encryptionRequired:
            return "该 SMB 共享强制要求 SMB3 会话加密。请在 NAS 共享设置中允许局域网 SMB2/3 非加密访问（或将加密级别设为“可选/自动”），或者在系统「文件」App 中挂载该共享后通过“本地曲库 → 关联文件夹”导入。"
        case .ntStatus(let code, let context):
            return String(format: "SMB 操作失败（%@, NTSTATUS 0x%08X）", context, code)
        case .notConnected:
            return "SMB 会话尚未建立"
        case .invalidPath:
            return "SMB 路径无效或包含非法跳转字符"
        }
    }
}

public struct SMB2Endpoint: Equatable, Sendable {
    public let host: String
    public let port: UInt16
    public let share: String
    public let baseSubpath: String

    public init(host: String, port: UInt16 = 445, share: String, baseSubpath: String = "") {
        self.host = host
        self.port = port
        self.share = share
        self.baseSubpath = baseSubpath
    }

    /// Parses `smb://host[:port]/share[/optional/subpath]` combined with optional `basePath`.
    public static func parse(baseURL: URL, basePath: String = "/") throws -> SMB2Endpoint {
        let scheme = (baseURL.scheme ?? "").lowercased()
        guard scheme == "smb" else {
            throw SMB2Error.invalidEndpoint("仅支持 smb:// 协议")
        }
        guard let host = baseURL.host, !host.isEmpty else {
            throw SMB2Error.invalidEndpoint("缺少主机地址")
        }
        let port: UInt16
        if let rawPort = baseURL.port {
            guard (1...65535).contains(rawPort) else {
                throw SMB2Error.invalidEndpoint("端口号无效")
            }
            port = UInt16(rawPort)
        } else {
            port = 445
        }

        let urlSegments = baseURL.path.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
        let extraSegments = basePath.split(separator: "/", omittingEmptySubsequences: true).map(String.init)

        let share: String
        let subSegments: [String]
        if let first = urlSegments.first {
            share = first
            let urlSub = Array(urlSegments.dropFirst())
            if !extraSegments.isEmpty && urlSub.isEmpty {
                subSegments = extraSegments
            } else if !extraSegments.isEmpty {
                // If extraSegments starts with urlSub, prefer extraSegments; otherwise append.
                if extraSegments.starts(with: urlSub) {
                    subSegments = extraSegments
                } else {
                    subSegments = urlSub + extraSegments
                }
            } else {
                subSegments = urlSub
            }
        } else if let first = extraSegments.first {
            share = first
            subSegments = Array(extraSegments.dropFirst())
        } else {
            throw SMB2Error.invalidEndpoint("缺少共享目录名称（例如 smb://192.168.1.10/music）")
        }

        for seg in [share] + subSegments {
            if seg == "." || seg == ".." || seg.contains("\\") {
                throw SMB2Error.invalidPath
            }
        }

        return SMB2Endpoint(
            host: host,
            port: port,
            share: share,
            baseSubpath: subSegments.joined(separator: "/")
        )
    }

    public var treeConnectUNC: String {
        "\\\\\(host)\\\(share)"
    }
}

public struct SMB2DirectoryEntry: Equatable, Hashable, Sendable {
    public let name: String
    public let size: Int64
    public let fileAttributes: UInt32
    public let isDirectory: Bool

    public init(name: String, size: Int64, fileAttributes: UInt32) {
        self.name = name
        self.size = size
        self.fileAttributes = fileAttributes
        self.isDirectory = (fileAttributes & 0x0000_0010) != 0
    }
}

public struct SMB2FileId: Equatable, Hashable, Sendable {
    public let persistent: UInt64
    public let volatile: UInt64

    public init(persistent: UInt64, volatile: UInt64) {
        self.persistent = persistent
        self.volatile = volatile
    }

    public init?(data: Data, offset: Int) {
        guard offset >= 0, offset + 16 <= data.count else { return nil }
        self.persistent = SMB2Binary.readUInt64LE(data, at: offset)
        self.volatile = SMB2Binary.readUInt64LE(data, at: offset + 8)
    }

    public var rawData: Data {
        var out = Data(capacity: 16)
        SMB2Binary.appendUInt64LE(&out, persistent)
        SMB2Binary.appendUInt64LE(&out, volatile)
        return out
    }
}

public struct SMB2OpenFile: Equatable, Sendable {
    public let fileId: SMB2FileId
    public let fileSize: Int64
    public let fileAttributes: UInt32

    public init(fileId: SMB2FileId, fileSize: Int64, fileAttributes: UInt32) {
        self.fileId = fileId
        self.fileSize = fileSize
        self.fileAttributes = fileAttributes
    }
}

// MARK: - Little-Endian Binary Helpers

public enum SMB2Binary {
    @inline(__always)
    public static func appendUInt16LE(_ data: inout Data, _ v: UInt16) {
        var le = v.littleEndian
        withUnsafeBytes(of: &le) { data.append(contentsOf: $0) }
    }

    @inline(__always)
    public static func appendUInt32LE(_ data: inout Data, _ v: UInt32) {
        var le = v.littleEndian
        withUnsafeBytes(of: &le) { data.append(contentsOf: $0) }
    }

    @inline(__always)
    public static func appendUInt64LE(_ data: inout Data, _ v: UInt64) {
        var le = v.littleEndian
        withUnsafeBytes(of: &le) { data.append(contentsOf: $0) }
    }

    @inline(__always)
    public static func readUInt16LE(_ data: Data, at offset: Int) -> UInt16 {
        let base = data.startIndex + offset
        return UInt16(data[base]) | (UInt16(data[base + 1]) << 8)
    }

    @inline(__always)
    public static func readUInt32LE(_ data: Data, at offset: Int) -> UInt32 {
        let base = data.startIndex + offset
        return UInt32(data[base])
            | (UInt32(data[base + 1]) << 8)
            | (UInt32(data[base + 2]) << 16)
            | (UInt32(data[base + 3]) << 24)
    }

    @inline(__always)
    public static func readUInt64LE(_ data: Data, at offset: Int) -> UInt64 {
        let lo = UInt64(readUInt32LE(data, at: offset))
        let hi = UInt64(readUInt32LE(data, at: offset + 4))
        return lo | (hi << 32)
    }

    @inline(__always)
    public static func readInt64LE(_ data: Data, at offset: Int) -> Int64 {
        Int64(bitPattern: readUInt64LE(data, at: offset))
    }

    public static func utf16LE(_ string: String) -> Data {
        var out = Data(capacity: string.utf16.count * 2)
        for unit in string.utf16 {
            appendUInt16LE(&out, unit)
        }
        return out
    }

    public static func decodeUTF16LE(_ data: Data) -> String {
        let count = data.count / 2
        guard count > 0 else { return "" }
        var units: [UInt16] = []
        units.reserveCapacity(count)
        let base = data.startIndex
        for i in 0..<count {
            let lo = UInt16(data[base + i * 2])
            let hi = UInt16(data[base + i * 2 + 1])
            units.append(lo | (hi << 8))
        }
        return String(decoding: units, as: UTF16.self)
    }
}

// MARK: - Pure-Swift MD4, MD5, HMAC-MD5 & NTLMv2

public enum SMB2Crypto {
    /// Pure-Swift RFC 1320 MD4 hash (16 bytes).
    public static func md4(_ data: Data) -> Data {
        var msg = [UInt8](data)
        let bitLen = UInt64(msg.count) &* 8
        msg.append(0x80)
        while (msg.count % 64) != 56 {
            msg.append(0x00)
        }
        for shift in stride(from: 0, to: 64, by: 8) {
            msg.append(UInt8(truncatingIfNeeded: bitLen >> shift))
        }

        var a: UInt32 = 0x6745_2301
        var b: UInt32 = 0xEFCD_AB89
        var c: UInt32 = 0x98BA_DCFE
        var d: UInt32 = 0x1032_5476

        @inline(__always) func rotl(_ x: UInt32, _ s: UInt32) -> UInt32 {
            (x << s) | (x >> (32 - s))
        }
        @inline(__always) func f(_ x: UInt32, _ y: UInt32, _ z: UInt32) -> UInt32 {
            (x & y) | ((~x) & z)
        }
        @inline(__always) func g(_ x: UInt32, _ y: UInt32, _ z: UInt32) -> UInt32 {
            (x & y) | (x & z) | (y & z)
        }
        @inline(__always) func h(_ x: UInt32, _ y: UInt32, _ z: UInt32) -> UInt32 {
            x ^ y ^ z
        }

        var x = [UInt32](repeating: 0, count: 16)
        for chunkStart in stride(from: 0, to: msg.count, by: 64) {
            for i in 0..<16 {
                let idx = chunkStart + i * 4
                x[i] = UInt32(msg[idx])
                    | (UInt32(msg[idx + 1]) << 8)
                    | (UInt32(msg[idx + 2]) << 16)
                    | (UInt32(msg[idx + 3]) << 24)
            }

            let aa = a, bb = b, cc = c, dd = d

            // Round 1
            for i in [0, 4, 8, 12] {
                a = rotl(a &+ f(b, c, d) &+ x[i], 3)
                d = rotl(d &+ f(a, b, c) &+ x[i + 1], 7)
                c = rotl(c &+ f(d, a, b) &+ x[i + 2], 11)
                b = rotl(b &+ f(c, d, a) &+ x[i + 3], 19)
            }

            // Round 2
            let k2: UInt32 = 0x5A82_7999
            for i in 0..<4 {
                a = rotl(a &+ g(b, c, d) &+ x[i] &+ k2, 3)
                d = rotl(d &+ g(a, b, c) &+ x[i + 4] &+ k2, 5)
                c = rotl(c &+ g(d, a, b) &+ x[i + 8] &+ k2, 9)
                b = rotl(b &+ g(c, d, a) &+ x[i + 12] &+ k2, 13)
            }

            // Round 3
            let k3: UInt32 = 0x6ED9_EBA1
            for i in [0, 2, 1, 3] {
                a = rotl(a &+ h(b, c, d) &+ x[i] &+ k3, 3)
                d = rotl(d &+ h(a, b, c) &+ x[i + 8] &+ k3, 9)
                c = rotl(c &+ h(d, a, b) &+ x[i + 4] &+ k3, 11)
                b = rotl(b &+ h(c, d, a) &+ x[i + 12] &+ k3, 15)
            }

            a = a &+ aa
            b = b &+ bb
            c = c &+ cc
            d = d &+ dd
        }

        var out = Data(capacity: 16)
        SMB2Binary.appendUInt32LE(&out, a)
        SMB2Binary.appendUInt32LE(&out, b)
        SMB2Binary.appendUInt32LE(&out, c)
        SMB2Binary.appendUInt32LE(&out, d)
        return out
    }

    /// Pure-Swift RFC 1321 MD5 hash (16 bytes).
    public static func md5(_ data: Data) -> Data {
        var msg = [UInt8](data)
        let bitLen = UInt64(msg.count) &* 8
        msg.append(0x80)
        while (msg.count % 64) != 56 {
            msg.append(0x00)
        }
        for shift in stride(from: 0, to: 64, by: 8) {
            msg.append(UInt8(truncatingIfNeeded: bitLen >> shift))
        }

        let s: [UInt32] = [
            7, 12, 17, 22, 7, 12, 17, 22, 7, 12, 17, 22, 7, 12, 17, 22,
            5, 9, 14, 20, 5, 9, 14, 20, 5, 9, 14, 20, 5, 9, 14, 20,
            4, 11, 16, 23, 4, 11, 16, 23, 4, 11, 16, 23, 4, 11, 16, 23,
            6, 10, 15, 21, 6, 10, 15, 21, 6, 10, 15, 21, 6, 10, 15, 21
        ]
        let k: [UInt32] = [
            0xD76A_A478, 0xE8C7_B756, 0x2420_70DB, 0xC1BD_CEEE,
            0xF57C_0FAF, 0x4787_C62A, 0xA830_4613, 0xFD46_9501,
            0x6980_98D8, 0x8B44_F7AF, 0xFFFF_5BB1, 0x895C_D7BE,
            0x6B90_1122, 0xFD98_7193, 0xA679_438E, 0x49B4_0821,
            0xF61E_2562, 0xC040_B340, 0x265E_5A51, 0xE9B6_C7AA,
            0xD62F_105D, 0x0244_1453, 0xD8A1_E681, 0xE7D3_FBC8,
            0x21E1_CDE6, 0xC337_07D6, 0xF4D5_0D87, 0x455A_14ED,
            0xA9E3_E905, 0xFCEF_A3F8, 0x676F_02D9, 0x8D2A_4C8A,
            0xFFFA_3942, 0x8771_F681, 0x6D9D_6122, 0xFDE5_380C,
            0xA4BE_EA44, 0x4BDE_CFA9, 0xF6BB_4B60, 0xBEBF_BC70,
            0x289B_7EC6, 0xEAA1_27FA, 0xD4EF_3085, 0x0488_1D05,
            0xD9D4_D039, 0xE6DB_99E5, 0x1FA2_7CF8, 0xC4AC_5665,
            0xF429_2244, 0x432A_FF97, 0xAB94_23A7, 0xFC93_A039,
            0x655B_59C3, 0x8F0C_CC92, 0xFFEF_F47D, 0x8584_5DD1,
            0x6FA8_7E4F, 0xFE2C_E6E0, 0xA301_4314, 0x4E08_11A1,
            0xF753_7E82, 0xBD3A_F235, 0x2AD7_D2BB, 0xEB86_D391
        ]

        var a0: UInt32 = 0x6745_2301
        var b0: UInt32 = 0xEFCD_AB89
        var c0: UInt32 = 0x98BA_DCFE
        var d0: UInt32 = 0x1032_5476

        var m = [UInt32](repeating: 0, count: 16)
        for chunkStart in stride(from: 0, to: msg.count, by: 64) {
            for i in 0..<16 {
                let idx = chunkStart + i * 4
                m[i] = UInt32(msg[idx])
                    | (UInt32(msg[idx + 1]) << 8)
                    | (UInt32(msg[idx + 2]) << 16)
                    | (UInt32(msg[idx + 3]) << 24)
            }
            var a = a0, b = b0, c = c0, d = d0
            for i in 0..<64 {
                let f: UInt32
                let g: Int
                if i < 16 {
                    f = (b & c) | ((~b) & d)
                    g = i
                } else if i < 32 {
                    f = (d & b) | ((~d) & c)
                    g = (5 * i + 1) % 16
                } else if i < 48 {
                    f = b ^ c ^ d
                    g = (3 * i + 5) % 16
                } else {
                    f = c ^ (b | (~d))
                    g = (7 * i) % 16
                }
                let sum = a &+ f &+ k[i] &+ m[g]
                a = d
                d = c
                c = b
                b = b &+ ((sum << s[i]) | (sum >> (32 - s[i])))
            }
            a0 = a0 &+ a
            b0 = b0 &+ b
            c0 = c0 &+ c
            d0 = d0 &+ d
        }

        var out = Data(capacity: 16)
        SMB2Binary.appendUInt32LE(&out, a0)
        SMB2Binary.appendUInt32LE(&out, b0)
        SMB2Binary.appendUInt32LE(&out, c0)
        SMB2Binary.appendUInt32LE(&out, d0)
        return out
    }

    /// Pure-Swift RFC 2104 HMAC-MD5 (16 bytes).
    public static func hmacMD5(key: Data, message: Data) -> Data {
        let blockSize = 64
        var keyBytes = [UInt8](key.count > blockSize ? md5(key) : key)
        if keyBytes.count < blockSize {
            keyBytes.append(contentsOf: repeatElement(0, count: blockSize - keyBytes.count))
        }
        var ipad = Data(capacity: blockSize + message.count)
        var opad = Data(capacity: blockSize + 16)
        for byte in keyBytes {
            ipad.append(byte ^ 0x36)
            opad.append(byte ^ 0x5C)
        }
        ipad.append(message)
        let inner = md5(ipad)
        opad.append(inner)
        return md5(opad)
    }

    /// NTLM NT hash: `MD4(UTF16LE(password))`.
    public static func ntHash(password: String) -> Data {
        md4(SMB2Binary.utf16LE(password))
    }

    /// NTLMv2 ResponseKeyNT: `HMAC-MD5(ntHash(password), UTF16LE(user.uppercased() + domain))`.
    public static func ntlmv2Hash(username: String, domain: String, password: String) -> Data {
        let key = ntHash(password: password)
        let identity = SMB2Binary.utf16LE(username.uppercased() + domain)
        return hmacMD5(key: key, message: identity)
    }

    /// NTLMv2 `NTProofStr = HMAC-MD5(responseKeyNT, serverChallenge || tempBlob)`.
    public static func ntProofStr(responseKeyNT: Data, serverChallenge: Data, tempBlob: Data) -> Data {
        var payload = Data(capacity: serverChallenge.count + tempBlob.count)
        payload.append(serverChallenge)
        payload.append(tempBlob)
        return hmacMD5(key: responseKeyNT, message: payload)
    }

    public static func randomBytes(count: Int) -> Data {
        var bytes = [UInt8](repeating: 0, count: count)
        for i in 0..<count {
            bytes[i] = UInt8.random(in: 0...255)
        }
        return Data(bytes)
    }

    public static func windowsFileTime(from date: Date = Date()) -> UInt64 {
        let secondsSince1601 = date.timeIntervalSince1970 + 11_644_473_600.0
        guard secondsSince1601 > 0 else { return 0 }
        return UInt64(secondsSince1601 * 10_000_000.0)
    }
}

// MARK: - NTLMSSP & SPNEGO Framing

public struct NTLMChallenge: Equatable, Sendable {
    public let serverChallenge: Data
    public let flags: UInt32
    public let targetName: String
    public let targetInfo: Data

    public init(serverChallenge: Data, flags: UInt32, targetName: String, targetInfo: Data) {
        self.serverChallenge = serverChallenge
        self.flags = flags
        self.targetName = targetName
        self.targetInfo = targetInfo
    }
}

public enum NTLMSSP {
    private static let signature = Data("NTLMSSP\0".utf8)
    private static let ntlmOID = Data([0x06, 0x0A, 0x2B, 0x06, 0x01, 0x04, 0x01, 0x82, 0x37, 0x02, 0x02, 0x0A])
    private static let spnegoOID = Data([0x06, 0x06, 0x2B, 0x06, 0x01, 0x05, 0x05, 0x02])

    public static func buildNegotiateMessage() -> Data {
        var out = Data(capacity: 32)
        out.append(signature)
        SMB2Binary.appendUInt32LE(&out, 0x0000_0001) // Type 1 Negotiate
        let flags: UInt32 =
            0x0000_0001 // NTLMSSP_NEGOTIATE_UNICODE
            | 0x0000_0004 // NTLMSSP_REQUEST_TARGET
            | 0x0000_0200 // NTLMSSP_NEGOTIATE_NTLM
            | 0x0008_0000 // NTLMSSP_NEGOTIATE_EXTENDED_SESSIONSECURITY
            | 0x0080_0000 // NTLMSSP_NEGOTIATE_TARGET_INFO
            | 0x2000_0000 // NTLMSSP_NEGOTIATE_128
            | 0x8000_0000 // NTLMSSP_NEGOTIATE_56
        SMB2Binary.appendUInt32LE(&out, flags)
        // DomainNameFields (8B zeros) + WorkstationFields (8B zeros)
        out.append(Data(repeating: 0, count: 16))
        return out
    }

    public static func parseChallengeMessage(_ securityBuffer: Data) -> NTLMChallenge? {
        guard let range = securityBuffer.range(of: signature) else { return nil }
        let msg = Data(securityBuffer[range.lowerBound...])
        guard msg.count >= 32 else { return nil }
        let msgType = SMB2Binary.readUInt32LE(msg, at: 8)
        guard msgType == 2 else { return nil }

        let targetNameLen = Int(SMB2Binary.readUInt16LE(msg, at: 12))
        let targetNameOff = Int(SMB2Binary.readUInt32LE(msg, at: 16))
        let flags = SMB2Binary.readUInt32LE(msg, at: 20)
        let serverChallenge = Data(msg[24..<32])

        var targetName = ""
        if targetNameLen > 0, targetNameOff >= 32, targetNameOff + targetNameLen <= msg.count {
            targetName = SMB2Binary.decodeUTF16LE(Data(msg[targetNameOff..<(targetNameOff + targetNameLen)]))
        }

        var targetInfo = Data()
        if msg.count >= 48 {
            let targetInfoLen = Int(SMB2Binary.readUInt16LE(msg, at: 40))
            let targetInfoOff = Int(SMB2Binary.readUInt32LE(msg, at: 44))
            if targetInfoLen > 0, targetInfoOff >= 48, targetInfoOff + targetInfoLen <= msg.count {
                targetInfo = Data(msg[targetInfoOff..<(targetInfoOff + targetInfoLen)])
            }
        }

        return NTLMChallenge(
            serverChallenge: serverChallenge,
            flags: flags,
            targetName: targetName,
            targetInfo: targetInfo
        )
    }

    public static func buildTempBlob(
        timestampFileTime: UInt64,
        clientChallenge: Data,
        targetInfo: Data
    ) -> Data {
        var blob = Data()
        blob.append(0x01) // RespType
        blob.append(0x01) // HiRespType
        SMB2Binary.appendUInt16LE(&blob, 0) // Reserved1
        SMB2Binary.appendUInt32LE(&blob, 0) // Reserved2
        SMB2Binary.appendUInt64LE(&blob, timestampFileTime)
        let cc = clientChallenge.count == 8 ? clientChallenge : Data(repeating: 0, count: 8)
        blob.append(cc)
        SMB2Binary.appendUInt32LE(&blob, 0) // Reserved3
        if targetInfo.isEmpty {
            SMB2Binary.appendUInt32LE(&blob, 0) // MsvAvEOL
        } else {
            blob.append(targetInfo)
        }
        SMB2Binary.appendUInt32LE(&blob, 0) // Reserved4
        return blob
    }

    public static func buildAuthenticateMessage(
        challenge: NTLMChallenge,
        username: String,
        password: String,
        domain: String? = nil,
        workstation: String = "XINRAN-IOS",
        clientChallenge: Data? = nil,
        timestampFileTime: UInt64? = nil
    ) -> Data {
        let trimmedUser = username.trimmingCharacters(in: .whitespacesAndNewlines)
        let isAnonymous = trimmedUser.isEmpty && password.isEmpty

        let effectiveDomain: String
        let effectiveUser: String
        if let explicitDomain = domain {
            effectiveDomain = explicitDomain
            effectiveUser = trimmedUser
        } else if let sepIdx = trimmedUser.firstIndex(of: "\\") {
            effectiveDomain = String(trimmedUser[..<sepIdx])
            effectiveUser = String(trimmedUser[trimmedUser.index(after: sepIdx)...])
        } else {
            effectiveDomain = challenge.targetName
            effectiveUser = trimmedUser
        }

        let lmResponse: Data
        let ntResponse: Data
        let domainBytes: Data
        let userBytes: Data
        let workstationBytes: Data

        if isAnonymous {
            lmResponse = Data([0x00])
            ntResponse = Data()
            domainBytes = Data()
            userBytes = Data()
            workstationBytes = Data()
        } else {
            let cc = (clientChallenge?.count == 8 ? clientChallenge! : SMB2Crypto.randomBytes(count: 8))
            let ts = timestampFileTime ?? SMB2Crypto.windowsFileTime()
            let responseKeyNT = SMB2Crypto.ntlmv2Hash(
                username: effectiveUser,
                domain: effectiveDomain,
                password: password
            )
            let tempBlob = buildTempBlob(
                timestampFileTime: ts,
                clientChallenge: cc,
                targetInfo: challenge.targetInfo
            )
            let proof = SMB2Crypto.ntProofStr(
                responseKeyNT: responseKeyNT,
                serverChallenge: challenge.serverChallenge,
                tempBlob: tempBlob
            )
            var nt = Data(capacity: proof.count + tempBlob.count)
            nt.append(proof)
            nt.append(tempBlob)
            ntResponse = nt

            var lmInput = Data(capacity: challenge.serverChallenge.count + cc.count)
            lmInput.append(challenge.serverChallenge)
            lmInput.append(cc)
            var lm = SMB2Crypto.hmacMD5(key: responseKeyNT, message: lmInput)
            lm.append(cc)
            lmResponse = lm

            domainBytes = SMB2Binary.utf16LE(effectiveDomain)
            userBytes = SMB2Binary.utf16LE(effectiveUser)
            workstationBytes = SMB2Binary.utf16LE(workstation)
        }

        let headerSize = 64
        var cursor = headerSize

        func field(_ payload: Data) -> (len: UInt16, offset: UInt32) {
            let off = UInt32(cursor)
            cursor += payload.count
            return (UInt16(payload.count), off)
        }

        let domainField = field(domainBytes)
        let userField = field(userBytes)
        let wsField = field(workstationBytes)
        let lmField = field(lmResponse)
        let ntField = field(ntResponse)
        let sessionKeyOffset = UInt32(cursor)

        var out = Data(capacity: cursor)
        out.append(signature)
        SMB2Binary.appendUInt32LE(&out, 0x0000_0003) // Type 3 Authenticate

        func appendSecBuf(_ f: (len: UInt16, offset: UInt32)) {
            SMB2Binary.appendUInt16LE(&out, f.len)
            SMB2Binary.appendUInt16LE(&out, f.len)
            SMB2Binary.appendUInt32LE(&out, f.offset)
        }

        appendSecBuf(lmField)
        appendSecBuf(ntField)
        appendSecBuf(domainField)
        appendSecBuf(userField)
        appendSecBuf(wsField)
        appendSecBuf((0, sessionKeyOffset))

        var flags: UInt32 =
            0x0000_0001 // UNICODE
            | 0x0000_0200 // NTLM
            | 0x0008_0000 // EXTENDED_SESSIONSECURITY
            | 0x0080_0000 // TARGET_INFO
            | 0x2000_0000 // 128-bit
            | 0x8000_0000 // 56-bit
        if isAnonymous {
            flags |= 0x0000_0800 // NTLMSSP_ANONYMOUS
        }
        SMB2Binary.appendUInt32LE(&out, flags)

        out.append(domainBytes)
        out.append(userBytes)
        out.append(workstationBytes)
        out.append(lmResponse)
        out.append(ntResponse)
        return out
    }

    /// Wraps an NTLM Type 1 Negotiate token in a minimal SPNEGO GSS-API `NegTokenInit`.
    public static func wrapSPNEGONegotiate(_ ntlmToken: Data) -> Data {
        let mechTypes = derTag(0xA0, derTag(0x30, ntlmOID))
        let mechToken = derTag(0xA2, derTag(0x04, ntlmToken))
        let negTokenInit = derTag(0xA0, derTag(0x30, mechTypes + mechToken))
        return derTag(0x60, spnegoOID + negTokenInit)
    }

    /// Wraps an NTLM Type 3 Authenticate token in a minimal SPNEGO `NegTokenResp`.
    public static func wrapSPNEGOAuthenticate(_ ntlmToken: Data) -> Data {
        let responseToken = derTag(0xA2, derTag(0x04, ntlmToken))
        return derTag(0xA1, derTag(0x30, responseToken))
    }

    private static func derTag(_ tag: UInt8, _ content: Data) -> Data {
        var out = Data()
        out.append(tag)
        let len = content.count
        if len < 0x80 {
            out.append(UInt8(len))
        } else if len <= 0xFF {
            out.append(0x81)
            out.append(UInt8(len))
        } else {
            out.append(0x82)
            out.append(UInt8((len >> 8) & 0xFF))
            out.append(UInt8(len & 0xFF))
        }
        out.append(content)
        return out
    }
}

// MARK: - SMB2 Wire Header & Directory Parser

public enum SMB2Command: UInt16, Sendable {
    case negotiate = 0x0000
    case sessionSetup = 0x0001
    case logoff = 0x0002
    case treeConnect = 0x0003
    case treeDisconnect = 0x0004
    case create = 0x0005
    case close = 0x0006
    case read = 0x0008
    case queryDirectory = 0x000E
}

public enum SMB2Status {
    public static let success: UInt32 = 0x0000_0000
    public static let moreProcessingRequired: UInt32 = 0xC000_0016
    public static let noMoreFiles: UInt32 = 0x8000_0006
    public static let endOfFile: UInt32 = 0xC000_0011
    public static let accessDenied: UInt32 = 0xC000_0022
    public static let logonFailure: UInt32 = 0xC000_006D
    public static let badNetworkName: UInt32 = 0xC000_00CC
    public static let objectNameNotFound: UInt32 = 0xC000_0034
    public static let objectPathNotFound: UInt32 = 0xC000_003A
}

public struct SMB2Header: Equatable, Sendable {
    public static let protocolSignature = Data([0xFE, 0x53, 0x4D, 0x42])
    public static let transformSignature = Data([0xFD, 0x53, 0x4D, 0x42])
    public static let size = 64

    public var creditCharge: UInt16
    public var status: UInt32
    public var command: UInt16
    public var credits: UInt16
    public var flags: UInt32
    public var nextCommand: UInt32
    public var messageId: UInt64
    public var processId: UInt32
    public var treeId: UInt32
    public var sessionId: UInt64
    public var signature: Data

    public init(
        creditCharge: UInt16 = 1,
        status: UInt32 = 0,
        command: UInt16,
        credits: UInt16 = 32,
        flags: UInt32 = 0,
        nextCommand: UInt32 = 0,
        messageId: UInt64 = 0,
        processId: UInt32 = 0,
        treeId: UInt32 = 0,
        sessionId: UInt64 = 0,
        signature: Data = Data(repeating: 0, count: 16)
    ) {
        self.creditCharge = creditCharge
        self.status = status
        self.command = command
        self.credits = credits
        self.flags = flags
        self.nextCommand = nextCommand
        self.messageId = messageId
        self.processId = processId
        self.treeId = treeId
        self.sessionId = sessionId
        self.signature = signature.count == 16 ? signature : Data(repeating: 0, count: 16)
    }

    public func encode() -> Data {
        var out = Data(capacity: Self.size)
        out.append(Self.protocolSignature)
        SMB2Binary.appendUInt16LE(&out, UInt16(Self.size))
        SMB2Binary.appendUInt16LE(&out, creditCharge)
        SMB2Binary.appendUInt32LE(&out, status)
        SMB2Binary.appendUInt16LE(&out, command)
        SMB2Binary.appendUInt16LE(&out, credits)
        SMB2Binary.appendUInt32LE(&out, flags)
        SMB2Binary.appendUInt32LE(&out, nextCommand)
        SMB2Binary.appendUInt64LE(&out, messageId)
        SMB2Binary.appendUInt32LE(&out, processId)
        SMB2Binary.appendUInt32LE(&out, treeId)
        SMB2Binary.appendUInt64LE(&out, sessionId)
        out.append(signature)
        return out
    }

    public static func decode(_ data: Data) throws -> SMB2Header {
        guard data.count >= 4 else {
            throw SMB2Error.malformedPacket("响应包长度不足 4 字节")
        }
        let magic = Data(data.prefix(4))
        if magic == transformSignature {
            throw SMB2Error.encryptionRequired
        }
        guard magic == protocolSignature else {
            throw SMB2Error.malformedPacket("非 SMB2 协议魔数")
        }
        guard data.count >= Self.size else {
            throw SMB2Error.malformedPacket("SMB2 头部不足 64 字节")
        }
        let structSize = SMB2Binary.readUInt16LE(data, at: 4)
        guard structSize == 64 else {
            throw SMB2Error.malformedPacket("SMB2 头部 StructureSize 异常：\(structSize)")
        }
        return SMB2Header(
            creditCharge: SMB2Binary.readUInt16LE(data, at: 6),
            status: SMB2Binary.readUInt32LE(data, at: 8),
            command: SMB2Binary.readUInt16LE(data, at: 12),
            credits: SMB2Binary.readUInt16LE(data, at: 14),
            flags: SMB2Binary.readUInt32LE(data, at: 16),
            nextCommand: SMB2Binary.readUInt32LE(data, at: 20),
            messageId: SMB2Binary.readUInt64LE(data, at: 24),
            processId: SMB2Binary.readUInt32LE(data, at: 32),
            treeId: SMB2Binary.readUInt32LE(data, at: 36),
            sessionId: SMB2Binary.readUInt64LE(data, at: 40),
            signature: Data(data[48..<64])
        )
    }

    /// Wraps an SMB2 packet in a 4-byte NetBIOS Session Service header (`0x00` + 24-bit BE length).
    public static func wrapNetBIOSFrame(_ smbPacket: Data) -> Data {
        let len = smbPacket.count
        var out = Data(capacity: 4 + len)
        out.append(0x00)
        out.append(UInt8((len >> 16) & 0xFF))
        out.append(UInt8((len >> 8) & 0xFF))
        out.append(UInt8(len & 0xFF))
        out.append(smbPacket)
        return out
    }
}

public enum SMB2DirectoryParser {
    /// Parses `FileIdBothDirectoryInformation` (InformationClass 0x25) entries.
    public static func parseFileIdBothDirectoryInfo(_ data: Data) -> [SMB2DirectoryEntry] {
        var entries: [SMB2DirectoryEntry] = []
        var offset = 0
        // Guard against malformed loops
        var guardIterations = 0
        while offset + 104 <= data.count && guardIterations < 100_000 {
            guardIterations += 1
            let nextEntryOffset = Int(SMB2Binary.readUInt32LE(data, at: offset))
            let endOfFile = SMB2Binary.readInt64LE(data, at: offset + 40)
            let fileAttributes = SMB2Binary.readUInt32LE(data, at: offset + 56)
            let fileNameLength = Int(SMB2Binary.readUInt32LE(data, at: offset + 60))

            let nameStart = offset + 104
            let nameEnd = nameStart + fileNameLength
            if fileNameLength > 0, nameEnd <= data.count {
                let nameSlice = Data(data[data.index(data.startIndex, offsetBy: nameStart)..<data.index(data.startIndex, offsetBy: nameEnd)])
                let name = SMB2Binary.decodeUTF16LE(nameSlice)
                if !name.isEmpty && name != "." && name != ".." {
                    entries.append(
                        SMB2DirectoryEntry(
                            name: name,
                            size: max(0, endOfFile),
                            fileAttributes: fileAttributes
                        )
                    )
                }
            }

            if nextEntryOffset == 0 {
                break
            }
            let next = offset + nextEntryOffset
            if next <= offset || next >= data.count {
                break
            }
            offset = next
        }
        return entries
    }
}

// MARK: - TCP Transport over Network.NWConnection

private final class OnceGate: @unchecked Sendable {
    private let lock = NSLock()
    private var fired = false
    private var timeoutWorkItem: DispatchWorkItem?

    func scheduleTimeout(
        on queue: DispatchQueue,
        after seconds: TimeInterval,
        handler: @escaping @Sendable () -> Void
    ) {
        let item = DispatchWorkItem { [weak self] in
            guard let self, self.tryFire() else { return }
            handler()
        }
        let shouldSchedule: Bool = lock.withLock {
            if fired { return false }
            timeoutWorkItem = item
            return true
        }
        if shouldSchedule {
            queue.asyncAfter(deadline: .now() + seconds, execute: item)
        }
    }

    func tryFire() -> Bool {
        let (didFire, itemToCancel): (Bool, DispatchWorkItem?) = lock.withLock {
            if fired { return (false, nil) }
            fired = true
            let item = timeoutWorkItem
            timeoutWorkItem = nil
            return (true, item)
        }
        itemToCancel?.cancel()
        return didFire
    }
}

private final class SMB2TCPTransport: @unchecked Sendable {
    private let queue = DispatchQueue(label: "com.hjz101.music.smb2.tcp")
    private var connection: NWConnection?
    private let timeoutSeconds: TimeInterval

    init(timeoutSeconds: TimeInterval = 15) {
        self.timeoutSeconds = max(3, timeoutSeconds)
    }

    func connect(host: String, port: UInt16) async throws {
        guard let nwPort = NWEndpoint.Port(rawValue: port) else {
            throw SMB2Error.invalidEndpoint("端口 \(port) 无效")
        }
        let conn = NWConnection(host: NWEndpoint.Host(host), port: nwPort, using: .tcp)
        self.connection = conn

        let gate = OnceGate()
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            gate.scheduleTimeout(on: queue, after: timeoutSeconds) {
                conn.cancel()
                cont.resume(throwing: SMB2Error.timeout)
            }

            conn.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    if gate.tryFire() {
                        cont.resume(returning: ())
                    }
                case .failed(let error):
                    if gate.tryFire() {
                        cont.resume(throwing: SMB2Error.connectionFailed(error.localizedDescription))
                    }
                case .waiting:
                    break
                case .cancelled:
                    if gate.tryFire() {
                        cont.resume(throwing: SMB2Error.connectionFailed("连接已取消"))
                    }
                default:
                    break
                }
            }
            conn.start(queue: queue)
        }
    }

    func sendFrame(_ smbPacket: Data) async throws {
        guard let conn = connection else { throw SMB2Error.notConnected }
        let frame = SMB2Header.wrapNetBIOSFrame(smbPacket)
        let gate = OnceGate()
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            gate.scheduleTimeout(on: queue, after: timeoutSeconds) {
                conn.cancel()
                cont.resume(throwing: SMB2Error.timeout)
            }

            conn.send(content: frame, completion: .contentProcessed { error in
                if gate.tryFire() {
                    if let error {
                        cont.resume(throwing: SMB2Error.connectionFailed(error.localizedDescription))
                    } else {
                        cont.resume(returning: ())
                    }
                }
            })
        }
    }

    func receiveFrame() async throws -> Data {
        let nbHeader = try await receiveExact(length: 4)
        let length = (Int(nbHeader[1]) << 16) | (Int(nbHeader[2]) << 8) | Int(nbHeader[3])
        guard length >= 4, length <= 16 * 1024 * 1024 else {
            throw SMB2Error.malformedPacket("NetBIOS 帧长度非法：\(length)")
        }
        return try await receiveExact(length: length)
    }

    private func receiveExact(length: Int) async throws -> Data {
        guard let conn = connection else { throw SMB2Error.notConnected }
        var accumulated = Data()
        accumulated.reserveCapacity(length)

        while accumulated.count < length {
            let remaining = length - accumulated.count
            let chunk = try await receiveChunk(conn: conn, maxLength: remaining)
            if chunk.isEmpty {
                throw SMB2Error.connectionFailed("对端意外关闭连接")
            }
            accumulated.append(chunk)
        }
        return accumulated
    }

    private func receiveChunk(conn: NWConnection, maxLength: Int) async throws -> Data {
        let gate = OnceGate()
        return try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Data, Error>) in
            gate.scheduleTimeout(on: queue, after: timeoutSeconds) {
                conn.cancel()
                cont.resume(throwing: SMB2Error.timeout)
            }

            conn.receive(minimumIncompleteLength: 1, maximumLength: maxLength) { data, _, isComplete, error in
                if gate.tryFire() {
                    if let error {
                        cont.resume(throwing: SMB2Error.connectionFailed(error.localizedDescription))
                    } else if let data, !data.isEmpty {
                        cont.resume(returning: data)
                    } else if isComplete {
                        cont.resume(returning: Data())
                    } else {
                        cont.resume(throwing: SMB2Error.connectionFailed("收到空数据帧"))
                    }
                }
            }
        }
    }

    func close() {
        connection?.cancel()
        connection = nil
    }
}

// MARK: - SMB2Client Actor

/// Pure-Swift SMB2/3 direct NAS client over TCP (`Network.NWConnection`).
public actor SMB2Client {
    public static let globalCapEncryption: UInt32 = 0x0000_0040
    public static let sessionFlagEncryptData: UInt16 = 0x0004
    public static let shareFlagEncryptData: UInt32 = 0x0000_0080

    public let endpoint: SMB2Endpoint
    private let username: String
    private let password: String
    private let timeoutSeconds: TimeInterval

    private var transport: SMB2TCPTransport?
    private var nextMessageId: UInt64 = 0
    private var sessionId: UInt64 = 0
    private var treeId: UInt32 = 0
    private var dialectRevision: UInt16 = 0
    private var serverCapabilities: UInt32 = 0
    private var maxReadSize: Int = 65_536
    private var maxTransactSize: Int = 65_536
    private var isConnected = false

    public init(
        endpoint: SMB2Endpoint,
        username: String = "",
        password: String = "",
        timeoutSeconds: TimeInterval = 15
    ) {
        self.endpoint = endpoint
        self.username = username
        self.password = password
        self.timeoutSeconds = timeoutSeconds
    }

    public func connect() async throws {
        if isConnected { return }
        disconnect()

        let tcp = SMB2TCPTransport(timeoutSeconds: timeoutSeconds)
        try await tcp.connect(host: endpoint.host, port: endpoint.port)
        self.transport = tcp
        self.nextMessageId = 0
        self.sessionId = 0
        self.treeId = 0

        do {
            try await negotiate()
            try await sessionSetup()
            try await treeConnect()
            isConnected = true
        } catch {
            disconnect()
            throw error
        }
    }

    public func disconnect() {
        transport?.close()
        transport = nil
        isConnected = false
        sessionId = 0
        treeId = 0
    }

    /// Lists files and subdirectories at a path relative to the mounted share root (using `/` or `\`).
    public func listDirectory(relativePath: String) async throws -> [SMB2DirectoryEntry] {
        try await ensureConnected()
        let smbPath = Self.normalizeSMBRelativePath(relativePath)
        let dirFile = try await create(path: smbPath, isDirectory: true)

        do {
            var allEntries: [SMB2DirectoryEntry] = []
            var isFirst = true
            var pageCount = 0
            while pageCount < 256 {
                pageCount += 1
                let (entries, hasMore) = try await queryDirectoryPage(fileId: dirFile.fileId, restart: isFirst)
                allEntries.append(contentsOf: entries)
                isFirst = false
                if !hasMore { break }
            }
            try? await closeFile(fileId: dirFile.fileId)
            return allEntries
        } catch {
            try? await closeFile(fileId: dirFile.fileId)
            throw error
        }
    }

    /// Opens a remote file and returns its `SMB2FileId` and total byte length.
    public func openFile(relativePath: String) async throws -> SMB2OpenFile {
        try await ensureConnected()
        let smbPath = Self.normalizeSMBRelativePath(relativePath)
        guard !smbPath.isEmpty else { throw SMB2Error.invalidPath }
        return try await create(path: smbPath, isDirectory: false)
    }

    /// Reads a chunk from an already-opened file handle.
    public func readChunk(fileId: SMB2FileId, offset: UInt64, length: Int) async throws -> Data {
        try await ensureConnected()
        let clampedLen = max(1, min(length, min(maxReadSize, 262_144)))
        let creditCharge: UInt16 = dialectRevision >= 0x0210
            ? UInt16(max(1, (clampedLen - 1) / 65_536 + 1))
            : 1

        var body = Data(capacity: 49)
        SMB2Binary.appendUInt16LE(&body, 49) // StructureSize
        body.append(0x50) // Padding
        body.append(0x00) // Flags
        SMB2Binary.appendUInt32LE(&body, UInt32(clampedLen))
        SMB2Binary.appendUInt64LE(&body, offset)
        body.append(fileId.rawData)
        SMB2Binary.appendUInt32LE(&body, 0) // MinimumCount
        SMB2Binary.appendUInt32LE(&body, 0) // Channel
        SMB2Binary.appendUInt32LE(&body, 0) // RemainingBytes
        SMB2Binary.appendUInt16LE(&body, 0) // ReadChannelInfoOffset
        SMB2Binary.appendUInt16LE(&body, 0) // ReadChannelInfoLength
        body.append(0x00) // 1-byte Buffer

        let (respHeader, respPacket) = try await exchange(
            command: .read,
            body: body,
            creditCharge: creditCharge
        )

        if respHeader.status == SMB2Status.endOfFile {
            return Data()
        }
        try checkStatus(respHeader.status, context: "READ")
        guard respPacket.count >= SMB2Header.size + 16 else {
            throw SMB2Error.malformedPacket("READ 响应体长度不足")
        }
        let dataOffset = Int(respPacket[SMB2Header.size + 2])
        let dataLength = Int(SMB2Binary.readUInt32LE(respPacket, at: SMB2Header.size + 4))
        guard dataLength >= 0, dataOffset >= SMB2Header.size, dataOffset + dataLength <= respPacket.count else {
            throw SMB2Error.malformedPacket("READ 响应数据偏移越界")
        }
        return Data(respPacket[dataOffset..<(dataOffset + dataLength)])
    }

    /// Convenience one-shot range read (opens, reads up to `length` bytes across chunks, closes).
    public func readFile(relativePath: String, offset: UInt64, length: Int) async throws -> Data {
        let opened = try await openFile(relativePath: relativePath)
        do {
            var result = Data()
            result.reserveCapacity(min(length, Int(max(0, opened.fileSize - Int64(offset)))))
            var cursor = offset
            var remaining = length
            while remaining > 0 {
                let chunk = try await readChunk(fileId: opened.fileId, offset: cursor, length: remaining)
                if chunk.isEmpty { break }
                result.append(chunk)
                cursor += UInt64(chunk.count)
                remaining -= chunk.count
            }
            try? await closeFile(fileId: opened.fileId)
            return result
        } catch {
            try? await closeFile(fileId: opened.fileId)
            throw error
        }
    }

    public func closeFile(fileId: SMB2FileId) async throws {
        guard isConnected, transport != nil else { return }
        var body = Data(capacity: 24)
        SMB2Binary.appendUInt16LE(&body, 24) // StructureSize
        SMB2Binary.appendUInt16LE(&body, 0) // Flags
        SMB2Binary.appendUInt32LE(&body, 0) // Reserved
        body.append(fileId.rawData)
        _ = try? await exchange(command: .close, body: body)
    }

    // MARK: - Protocol Handshake

    private func ensureConnected() async throws {
        if !isConnected || transport == nil {
            try await connect()
        }
    }

    private func negotiate() async throws {
        let dialects: [UInt16] = [0x0202, 0x0210, 0x0300, 0x0302]
        var body = Data(capacity: 36 + dialects.count * 2)
        SMB2Binary.appendUInt16LE(&body, 36) // StructureSize
        SMB2Binary.appendUInt16LE(&body, UInt16(dialects.count))
        SMB2Binary.appendUInt16LE(&body, 0x0001) // Signing enabled (not required)
        SMB2Binary.appendUInt16LE(&body, 0) // Reserved
        SMB2Binary.appendUInt32LE(&body, 0) // Capabilities (do not advertise encryption)
        body.append(SMB2Crypto.randomBytes(count: 16)) // ClientGuid
        SMB2Binary.appendUInt64LE(&body, 0) // ClientStartTime / NegotiateContextOffset
        for d in dialects {
            SMB2Binary.appendUInt16LE(&body, d)
        }

        let (header, packet) = try await exchange(command: .negotiate, body: body, creditCharge: 0)
        try checkStatus(header.status, context: "NEGOTIATE")
        guard packet.count >= SMB2Header.size + 40 else {
            throw SMB2Error.malformedPacket("NEGOTIATE 响应长度不足")
        }

        let dialect = SMB2Binary.readUInt16LE(packet, at: SMB2Header.size + 4)
        guard dialects.contains(dialect) else {
            throw SMB2Error.unsupportedDialect(dialect)
        }
        let capabilities = SMB2Binary.readUInt32LE(packet, at: SMB2Header.size + 24)
        let maxTransact = Int(SMB2Binary.readUInt32LE(packet, at: SMB2Header.size + 28))
        let maxRead = Int(SMB2Binary.readUInt32LE(packet, at: SMB2Header.size + 32))

        self.dialectRevision = dialect
        self.serverCapabilities = capabilities
        self.maxTransactSize = max(16_384, min(maxTransact, 1_048_576))
        self.maxReadSize = max(16_384, min(maxRead, 1_048_576))
    }

    private func sessionSetup() async throws {
        // Round 1: NTLMSSP Negotiate (Type 1) wrapped in SPNEGO
        let type1 = NTLMSSP.wrapSPNEGONegotiate(NTLMSSP.buildNegotiateMessage())
        let (hdr1, pkt1) = try await sendSessionSetup(securityBuffer: type1)
        if hdr1.status == SMB2Status.logonFailure {
            throw SMB2Error.authenticationFailed("用户名或密码错误")
        }
        guard hdr1.status == SMB2Status.moreProcessingRequired else {
            try checkStatus(hdr1.status, context: "SESSION_SETUP(1)")
            // Server completed anonymous auth in 1 round
            self.sessionId = hdr1.sessionId
            try verifySessionNotEncrypted(packet: pkt1)
            return
        }

        self.sessionId = hdr1.sessionId
        let secBuf1 = try extractSessionSecurityBuffer(from: pkt1)
        guard let challenge = NTLMSSP.parseChallengeMessage(secBuf1) else {
            throw SMB2Error.authenticationFailed("服务器未返回有效的 NTLM Challenge")
        }

        // Round 2: NTLMv2 Authenticate (Type 3) or Guest/Anonymous
        let type3Raw = NTLMSSP.buildAuthenticateMessage(
            challenge: challenge,
            username: username,
            password: password
        )
        let type3 = NTLMSSP.wrapSPNEGOAuthenticate(type3Raw)
        let (hdr2, pkt2) = try await sendSessionSetup(securityBuffer: type3)
        if hdr2.status == SMB2Status.logonFailure {
            throw SMB2Error.authenticationFailed("用户名或密码被拒绝")
        }
        if hdr2.status == SMB2Status.accessDenied && (serverCapabilities & Self.globalCapEncryption) != 0 {
            throw SMB2Error.encryptionRequired
        }
        try checkStatus(hdr2.status, context: "SESSION_SETUP(2)")
        self.sessionId = hdr2.sessionId
        try verifySessionNotEncrypted(packet: pkt2)
    }

    private func sendSessionSetup(securityBuffer: Data) async throws -> (SMB2Header, Data) {
        var body = Data(capacity: 24 + securityBuffer.count)
        SMB2Binary.appendUInt16LE(&body, 25) // StructureSize
        body.append(0x00) // Flags
        body.append(0x01) // SecurityMode (signing enabled)
        SMB2Binary.appendUInt32LE(&body, 0) // Capabilities
        SMB2Binary.appendUInt32LE(&body, 0) // Channel
        SMB2Binary.appendUInt16LE(&body, UInt16(SMB2Header.size + 24)) // SecurityBufferOffset
        SMB2Binary.appendUInt16LE(&body, UInt16(securityBuffer.count))
        SMB2Binary.appendUInt64LE(&body, 0) // PreviousSessionId
        body.append(securityBuffer)
        return try await exchange(command: .sessionSetup, body: body)
    }

    private func extractSessionSecurityBuffer(from packet: Data) throws -> Data {
        guard packet.count >= SMB2Header.size + 8 else {
            throw SMB2Error.malformedPacket("SESSION_SETUP 响应长度不足")
        }
        let offset = Int(SMB2Binary.readUInt16LE(packet, at: SMB2Header.size + 4))
        let length = Int(SMB2Binary.readUInt16LE(packet, at: SMB2Header.size + 6))
        guard offset >= SMB2Header.size, offset + length <= packet.count else {
            throw SMB2Error.malformedPacket("SESSION_SETUP SecurityBuffer 越界")
        }
        return Data(packet[offset..<(offset + length)])
    }

    private func verifySessionNotEncrypted(packet: Data) throws {
        guard packet.count >= SMB2Header.size + 4 else { return }
        let sessionFlags = SMB2Binary.readUInt16LE(packet, at: SMB2Header.size + 2)
        if (sessionFlags & Self.sessionFlagEncryptData) != 0 {
            throw SMB2Error.encryptionRequired
        }
    }

    private func treeConnect() async throws {
        let pathData = SMB2Binary.utf16LE(endpoint.treeConnectUNC)
        var body = Data(capacity: 8 + pathData.count)
        SMB2Binary.appendUInt16LE(&body, 9) // StructureSize
        SMB2Binary.appendUInt16LE(&body, 0) // Flags/Reserved
        SMB2Binary.appendUInt16LE(&body, UInt16(SMB2Header.size + 8)) // PathOffset
        SMB2Binary.appendUInt16LE(&body, UInt16(pathData.count))
        body.append(pathData)

        let (header, packet) = try await exchange(command: .treeConnect, body: body)
        if header.status == SMB2Status.accessDenied && (serverCapabilities & Self.globalCapEncryption) != 0 {
            throw SMB2Error.encryptionRequired
        }
        if header.status == SMB2Status.badNetworkName {
            throw SMB2Error.invalidEndpoint("共享名称「\(endpoint.share)」不存在")
        }
        try checkStatus(header.status, context: "TREE_CONNECT")
        self.treeId = header.treeId

        if packet.count >= SMB2Header.size + 8 {
            let shareFlags = SMB2Binary.readUInt32LE(packet, at: SMB2Header.size + 4)
            if (shareFlags & Self.shareFlagEncryptData) != 0 {
                throw SMB2Error.encryptionRequired
            }
        }
    }

    private func create(path: String, isDirectory: Bool) async throws -> SMB2OpenFile {
        let nameData = SMB2Binary.utf16LE(path)
        var body = Data(capacity: 56 + max(1, nameData.count))
        SMB2Binary.appendUInt16LE(&body, 57) // StructureSize
        body.append(0x00) // SecurityFlags
        body.append(0x00) // RequestedOplockLevel
        SMB2Binary.appendUInt32LE(&body, 0x0000_0002) // ImpersonationLevel = Impersonation
        SMB2Binary.appendUInt64LE(&body, 0) // SmbCreateFlags
        SMB2Binary.appendUInt64LE(&body, 0) // Reserved
        let desiredAccess: UInt32 = isDirectory ? 0x0010_0081 : 0x0012_0089
        SMB2Binary.appendUInt32LE(&body, desiredAccess)
        SMB2Binary.appendUInt32LE(&body, 0) // FileAttributes
        SMB2Binary.appendUInt32LE(&body, 0x0000_0007) // ShareAccess: R | W | D
        SMB2Binary.appendUInt32LE(&body, 0x0000_0001) // CreateDisposition: FILE_OPEN
        let createOptions: UInt32 = isDirectory ? 0x0000_0001 : 0x0000_0040
        SMB2Binary.appendUInt32LE(&body, createOptions)
        SMB2Binary.appendUInt16LE(&body, UInt16(SMB2Header.size + 56)) // NameOffset
        SMB2Binary.appendUInt16LE(&body, UInt16(nameData.count))
        SMB2Binary.appendUInt32LE(&body, 0) // CreateContextsOffset
        SMB2Binary.appendUInt32LE(&body, 0) // CreateContextsLength
        if nameData.isEmpty {
            body.append(0x00) // Mandatory 1-byte buffer when NameLength == 0 (MS-SMB2 2.2.13)
        } else {
            body.append(nameData)
        }

        let (header, packet) = try await exchange(command: .create, body: body)
        if header.status == SMB2Status.accessDenied && (serverCapabilities & Self.globalCapEncryption) != 0 {
            throw SMB2Error.encryptionRequired
        }
        try checkStatus(header.status, context: "CREATE(\(path.isEmpty ? "/" : path))")
        guard packet.count >= SMB2Header.size + 80 else {
            throw SMB2Error.malformedPacket("CREATE 响应长度不足")
        }
        let endOfFile = SMB2Binary.readInt64LE(packet, at: SMB2Header.size + 48)
        let fileAttributes = SMB2Binary.readUInt32LE(packet, at: SMB2Header.size + 56)
        guard let fileId = SMB2FileId(data: packet, offset: SMB2Header.size + 64) else {
            throw SMB2Error.malformedPacket("无法解析 CREATE FileId")
        }
        return SMB2OpenFile(fileId: fileId, fileSize: max(0, endOfFile), fileAttributes: fileAttributes)
    }

    private func queryDirectoryPage(fileId: SMB2FileId, restart: Bool) async throws -> ([SMB2DirectoryEntry], Bool) {
        let pattern = SMB2Binary.utf16LE("*")
        let outBufLen = min(maxTransactSize, 65_536)
        var body = Data(capacity: 32 + pattern.count)
        SMB2Binary.appendUInt16LE(&body, 33) // StructureSize
        body.append(0x25) // FileIdBothDirectoryInformation
        body.append(restart ? 0x01 : 0x00) // SMB2_RESTART_SCANS
        SMB2Binary.appendUInt32LE(&body, 0) // FileIndex
        body.append(fileId.rawData)
        SMB2Binary.appendUInt16LE(&body, UInt16(SMB2Header.size + 32)) // FileNameOffset
        SMB2Binary.appendUInt16LE(&body, UInt16(pattern.count))
        SMB2Binary.appendUInt32LE(&body, UInt32(outBufLen))
        body.append(pattern)

        let (header, packet) = try await exchange(command: .queryDirectory, body: body)
        if header.status == SMB2Status.noMoreFiles {
            return ([], false)
        }
        try checkStatus(header.status, context: "QUERY_DIRECTORY")
        guard packet.count >= SMB2Header.size + 8 else {
            throw SMB2Error.malformedPacket("QUERY_DIRECTORY 响应长度不足")
        }
        let bufOffset = Int(SMB2Binary.readUInt16LE(packet, at: SMB2Header.size + 2))
        let bufLength = Int(SMB2Binary.readUInt32LE(packet, at: SMB2Header.size + 4))
        guard bufOffset >= SMB2Header.size, bufOffset + bufLength <= packet.count else {
            throw SMB2Error.malformedPacket("QUERY_DIRECTORY 缓冲区越界")
        }
        let slice = Data(packet[bufOffset..<(bufOffset + bufLength)])
        let entries = SMB2DirectoryParser.parseFileIdBothDirectoryInfo(slice)
        return (entries, !slice.isEmpty)
    }

    private func exchange(
        command: SMB2Command,
        body: Data,
        creditCharge: UInt16 = 1
    ) async throws -> (SMB2Header, Data) {
        guard let transport else { throw SMB2Error.notConnected }
        let msgId = nextMessageId
        nextMessageId += UInt64(max(1, creditCharge))

        let header = SMB2Header(
            creditCharge: creditCharge,
            command: command.rawValue,
            credits: 32,
            messageId: msgId,
            treeId: treeId,
            sessionId: sessionId
        )
        var packet = header.encode()
        packet.append(body)

        try await transport.sendFrame(packet)
        let responsePacket = try await transport.receiveFrame()
        let responseHeader = try SMB2Header.decode(responsePacket)
        return (responseHeader, responsePacket)
    }

    private func checkStatus(_ status: UInt32, context: String) throws {
        if status == SMB2Status.success { return }
        if status == SMB2Status.accessDenied && (serverCapabilities & Self.globalCapEncryption) != 0 {
            throw SMB2Error.encryptionRequired
        }
        throw SMB2Error.ntStatus(status, context)
    }

    public static func normalizeSMBRelativePath(_ raw: String) -> String {
        let unified = raw
            .replacingOccurrences(of: "\\", with: "/")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let parts = unified.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
        return parts.joined(separator: "\\")
    }
}
