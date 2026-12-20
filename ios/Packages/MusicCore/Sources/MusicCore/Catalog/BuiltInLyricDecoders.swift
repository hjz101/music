import CommonCrypto
import CryptoKit
import Foundation
import zlib

// MARK: - NetEase EAPI Request Encryption

public enum NeteaseEAPICrypto: Sendable {
    private static let eapiKey = "e82ckenh8dichen8"

    /// Encrypts a JSON payload for a NetEase `/eapi/...` endpoint (AES-128-ECB + MD5 digest).
    /// - Parameter apiPath: The internal API path, e.g. `"/api/song/lyric/v1"`.
    public static func eapi(apiPath: String, payload: Data) -> [String: String] {
        let text = String(decoding: payload, as: UTF8.self)
        let message = "nobody\(apiPath)use\(text)md5forencrypt"
        let digest = Insecure.MD5.hash(data: Data(message.utf8))
            .map { String(format: "%02x", $0) }
            .joined()
        let raw = "\(apiPath)-36cd479b6b5-\(text)-36cd479b6b5-\(digest)"
        let encrypted = aes128ECB(Data(raw.utf8), key: eapiKey)
        return ["params": encrypted.map { String(format: "%02X", $0) }.joined()]
    }

    private static func aes128ECB(_ data: Data, key: String) -> Data {
        let keyData = Data(key.utf8)
        var out = Data(count: data.count + kCCBlockSizeAES128)
        var written = 0
        let options = CCOptions(kCCOptionPKCS7Padding | kCCOptionECBMode)

        let status = out.withUnsafeMutableBytes { outPtr in
            data.withUnsafeBytes { dataPtr in
                keyData.withUnsafeBytes { keyPtr in
                    CCCrypt(
                        CCOperation(kCCEncrypt),
                        CCAlgorithm(kCCAlgorithmAES),
                        options,
                        keyPtr.baseAddress,
                        keyData.count,
                        nil,
                        dataPtr.baseAddress,
                        data.count,
                        outPtr.baseAddress,
                        outPtr.count,
                        &written
                    )
                }
            }
        }
        guard status == kCCSuccess else { return Data() }
        return out.prefix(written)
    }
}

// MARK: - Shared Zlib Inflate Helper

enum BuiltInZlibHelper {
    static func inflate(_ data: Data) -> Data? {
        guard !data.isEmpty else { return nil }
        var stream = z_stream()
        let initStatus = zlib.inflateInit_(
            &stream,
            ZLIB_VERSION,
            Int32(MemoryLayout<z_stream>.size)
        )
        guard initStatus == Z_OK else { return nil }
        defer { zlib.inflateEnd(&stream) }

        return data.withUnsafeBytes { inputBytes in
            stream.next_in = UnsafeMutablePointer<Bytef>(
                mutating: inputBytes.bindMemory(to: Bytef.self).baseAddress
            )
            stream.avail_in = uInt(data.count)
            var result = Data()
            let bufferSize = 64 * 1_024
            var buffer = [UInt8](repeating: 0, count: bufferSize)
            var status: Int32 = Z_OK

            repeat {
                let written = buffer.withUnsafeMutableBytes { outputBytes in
                    stream.next_out = outputBytes.bindMemory(to: Bytef.self).baseAddress
                    stream.avail_out = uInt(bufferSize)
                    status = zlib.inflate(&stream, Z_NO_FLUSH)
                    return bufferSize - Int(stream.avail_out)
                }
                if written > 0 {
                    result.append(contentsOf: buffer.prefix(written))
                }
            } while status == Z_OK

            return status == Z_STREAM_END ? result : nil
        }
    }
}

// MARK: - Kugou KRC & Qishui Word-Timed Lyric Decoder

public enum KugouKRCDecoder: Sendable {
    private static let krcMagic: [UInt8] = [0x6b, 0x72, 0x63, 0x31] // "krc1"
    private static let xorKey: [UInt8] = [
        0x40, 0x47, 0x61, 0x77, 0x5e, 0x32, 0x74, 0x47,
        0x51, 0x36, 0x31, 0x2d, 0xce, 0xd2, 0x6e, 0x69
    ]

    private static let lineHeadRegex = try! NSRegularExpression(pattern: #"^\[(\d+),(\d+)\]"#)
    private static let wordRegex = try! NSRegularExpression(pattern: #"<(\d+),(\d+),\d+>(.*?)(?=<\d+,\d+,\d+>|$)"#)
    private static let offsetLineRegex = try! NSRegularExpression(pattern: #"^\[offset:\s*([+-]?\d+)\s*\]$"#, options: [.caseInsensitive])

    /// Decodes a Base64-encoded Kugou KRC payload (`krc1` + XOR + zlib) into YRC + optional translation.
    public static func decodeKRC(_ base64Content: String) -> LyricPayload? {
        guard let data = Data(base64Encoded: base64Content),
              data.count > 4,
              Array(data.prefix(4)) == krcMagic else {
            return nil
        }
        let xored = Data(data.dropFirst(4).enumerated().map { idx, byte in
            byte ^ xorKey[idx % xorKey.count]
        })
        guard let inflated = BuiltInZlibHelper.inflate(xored),
              let text = String(data: inflated, encoding: .utf8),
              !text.isEmpty else {
            return nil
        }
        return parseKRCText(text)
    }

    /// Parses plain KRC-format text (`[lineStart,lineDur]<offset,wordDur,0>word...`)
    /// into YRC-formatted `LyricPayload` plus optional `[language:...]` translation.
    public static func parseKRCText(_ text: String) -> LyricPayload? {
        let translations = extractKRCTranslations(text)
        var yrcLines: [String] = []
        var fallbackLRC: [String] = []
        var translatedLRC: [String] = []
        var offsetHeader: String?

        for raw in text.components(separatedBy: .newlines) {
            let line = raw
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .replacingOccurrences(of: "\u{feff}", with: "")
            let nsLine = line as NSString
            let fullRange = NSRange(location: 0, length: nsLine.length)
            if offsetHeader == nil,
               let offMatch = offsetLineRegex.firstMatch(in: line, range: fullRange),
               offMatch.numberOfRanges >= 2 {
                let rawVal = nsLine.substring(with: offMatch.range(at: 1))
                offsetHeader = "[offset:\(rawVal)]"
                continue
            }
            guard let head = lineHeadRegex.firstMatch(in: line, range: fullRange),
                  head.numberOfRanges >= 3,
                  let startMs = Int(nsLine.substring(with: head.range(at: 1))),
                  let durMs = Int(nsLine.substring(with: head.range(at: 2))) else {
                continue
            }

            let wordMatches = wordRegex.matches(in: line, range: fullRange)
            guard !wordMatches.isEmpty else { continue }

            var plain = ""
            var timedWords: [String] = []
            for wm in wordMatches {
                guard wm.numberOfRanges >= 4,
                      let offsetMs = Int(nsLine.substring(with: wm.range(at: 1))),
                      let wordDurMs = Int(nsLine.substring(with: wm.range(at: 2))) else {
                    continue
                }
                let wordText = nsLine.substring(with: wm.range(at: 3))
                plain += wordText
                if offsetMs <= Int.max - startMs {
                    timedWords.append("(\(startMs + offsetMs),\(wordDurMs),0)\(wordText)")
                }
            }

            let timestamp = String(format: "[%02d:%02d.%03d]", startMs / 60000, (startMs / 1000) % 60, startMs % 1000)
            let lineIndex = fallbackLRC.count
            if lineIndex < translations.count,
               let trans = translations[lineIndex],
               !trans.isEmpty,
               trans != "//" {
                translatedLRC.append(timestamp + trans)
            }
            fallbackLRC.append(timestamp + plain)
            if timedWords.count == wordMatches.count, !timedWords.isEmpty {
                yrcLines.append("[\(startMs),\(durMs)]\(timedWords.joined())")
            }
        }

        let body = !yrcLines.isEmpty ? yrcLines.joined(separator: "\n") : fallbackLRC.joined(separator: "\n")
        guard !body.isEmpty else { return nil }
        let primary = offsetHeader.map { "\($0)\n\(body)" } ?? body
        return LyricPayload(
            rawLyric: primary,
            translation: translatedLRC.isEmpty ? nil : translatedLRC.joined(separator: "\n")
        )
    }

    private static func extractKRCTranslations(_ text: String) -> [String?] {
        guard let tag = text.range(of: "[language:"),
              let end = text[tag.upperBound...].firstIndex(of: "]"),
              let data = Data(base64Encoded: String(text[tag.upperBound..<end])),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let content = json["content"] as? [[String: Any]],
              let translation = content.first(where: { ($0["type"] as? Int) == 1 }),
              let rows = translation["lyricContent"] as? [Any] else {
            return []
        }
        return rows.map { row in
            ((row as? [Any])?.first as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }
}

// MARK: - QQ Music QRC Word-Timed Lyric Decoder

public enum QQQRCDecoder: Sendable {
    private static let lineRegex = try! NSRegularExpression(pattern: #"^\[(\d+),(\d+)\](.*)$"#)
    private static let wordRegex = try! NSRegularExpression(pattern: #"([^()]*)\((\d+),(\d+)\)"#)
    private static let offsetLineRegex = try! NSRegularExpression(pattern: #"^\[offset:\s*([+-]?\d+)\s*\]$"#, options: [.caseInsensitive])

    /// Decrypts a hex-encoded QQ Music QRC payload (modified 3DES + zlib) and extracts the lyric text.
    public static func decode(_ encryptedHex: String) -> String? {
        guard !encryptedHex.isEmpty,
              let encrypted = data(fromHex: encryptedHex),
              let decrypted = decryptModified3DES(encrypted),
              let inflated = BuiltInZlibHelper.inflate(decrypted),
              let source = String(data: inflated, encoding: .utf8) else {
            return nil
        }
        if let content = extractXMLAttribute(in: source, type: "1")
            ?? extractXMLAttribute(in: source, type: "0") {
            return decodeEntities(content)
        }
        return source.first == "[" ? decodeEntities(source) : nil
    }

    /// Converts QQ QRC `[lineStart,lineDur]word(start,dur)` lines into YRC `[lineStart,lineDur](start,dur,0)word`,
    /// preserving any `[offset:±ms]` timing calibration header.
    public static func normalizeQRCToYRC(_ source: String) -> String {
        var offsetHeader: String?
        let normalizedLines: [String] = source.split(whereSeparator: \.isNewline).compactMap { rawLine -> String? in
            let line = String(rawLine).trimmingCharacters(in: .whitespacesAndNewlines)
            let nsLine = line as NSString
            let fullRange = NSRange(location: 0, length: nsLine.length)
            if offsetHeader == nil,
               let offMatch = offsetLineRegex.firstMatch(in: line, range: fullRange),
               offMatch.numberOfRanges >= 2 {
                offsetHeader = "[offset:\(nsLine.substring(with: offMatch.range(at: 1)))]"
                return nil
            }
            guard let lineMatch = lineRegex.firstMatch(in: line, range: fullRange),
                  lineMatch.numberOfRanges >= 4 else {
                return nil
            }
            let startStr = nsLine.substring(with: lineMatch.range(at: 1))
            let durStr = nsLine.substring(with: lineMatch.range(at: 2))
            let content = nsLine.substring(with: lineMatch.range(at: 3))
            let nsContent = content as NSString
            let wordMatches = wordRegex.matches(in: content, range: NSRange(location: 0, length: nsContent.length))
            guard !wordMatches.isEmpty else { return nil }

            let words = wordMatches.compactMap { wm -> String? in
                guard wm.numberOfRanges >= 4 else { return nil }
                let text = nsContent.substring(with: wm.range(at: 1))
                guard !text.isEmpty else { return nil }
                let wStart = nsContent.substring(with: wm.range(at: 2))
                let wDur = nsContent.substring(with: wm.range(at: 3))
                return "(\(wStart),\(wDur),0)\(text)"
            }.joined()
            guard !words.isEmpty else { return nil }
            return "[\(startStr),\(durStr)]\(words)"
        }
        guard !normalizedLines.isEmpty else { return "" }
        let body = normalizedLines.joined(separator: "\n")
        return offsetHeader.map { "\($0)\n\(body)" } ?? body
    }

    public static func isInstrumental(_ lyric: String) -> Bool {
        let lines = lyric.components(separatedBy: .newlines).filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        return lines.count <= 10 && lines.contains { $0.contains("没有填词的纯音乐") || $0.contains("纯音乐，请欣赏") }
    }

    public static func decodeEntities(_ text: String) -> String {
        var value = text
        for (entity, replacement) in [
            ("&#39;", "'"), ("&apos;", "'"), ("&quot;", "\""),
            ("&lt;", "<"), ("&gt;", ">"), ("&amp;", "&")
        ] {
            value = value.replacingOccurrences(of: entity, with: replacement)
        }
        return value
    }

    private static func extractXMLAttribute(in source: String, type: String) -> String? {
        let pattern = #"<Lyric_1\s+LyricType=\""#
            + NSRegularExpression.escapedPattern(for: type)
            + #"\"\s+LyricContent=\"(.*?)\"\s*/>"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.dotMatchesLineSeparators]),
              let match = regex.firstMatch(in: source, range: NSRange(source.startIndex..., in: source)),
              let range = Range(match.range(at: 1), in: source) else {
            return nil
        }
        return String(source[range])
    }

    private static func data(fromHex value: String) -> Data? {
        guard value.count.isMultiple(of: 2) else { return nil }
        var result = Data(capacity: value.count / 2)
        var index = value.startIndex
        while index < value.endIndex {
            let next = value.index(index, offsetBy: 2)
            guard let byte = UInt8(value[index..<next], radix: 16) else { return nil }
            result.append(byte)
            index = next
        }
        return result
    }

    // Legacy QQ modified 3DES (preserves the two non-standard S-box entries and PC-2 D-half offset).
    private static func decryptModified3DES(_ data: Data) -> Data? {
        guard data.count.isMultiple(of: 8) else { return nil }
        let source = [UInt8](data)
        let keys: [[UInt8]] = [
            Array("!@#)(NHL".utf8),
            Array("123ZXC!@".utf8),
            Array("!@#)(*$%".utf8)
        ]
        var result: [UInt8] = []
        result.reserveCapacity(source.count)

        for offset in stride(from: 0, to: source.count, by: 8) {
            var block = Array(source[offset..<(offset + 8)])
            block = desCrypt(block, key: keys[0], decrypts: true)
            block = desCrypt(block, key: keys[1], decrypts: false)
            block = desCrypt(block, key: keys[2], decrypts: true)
            result.append(contentsOf: block)
        }
        return Data(result)
    }

    private static func desCrypt(_ block: [UInt8], key: [UInt8], decrypts: Bool) -> [UInt8] {
        let input = uint64(wordReversed(block))
        let keyValue = uint64(wordReversed(key))
        var roundKeys = makeRoundKeys(keyValue)
        if decrypts { roundKeys.reverse() }

        let initial = permute(input, inputWidth: 64, table: initialPermutation)
        var left = UInt32(truncatingIfNeeded: initial >> 32)
        var right = UInt32(truncatingIfNeeded: initial)

        for roundKey in roundKeys {
            let prevRight = right
            right = left ^ feistel(right, roundKey: roundKey)
            left = prevRight
        }

        let swapped = (UInt64(right) << 32) | UInt64(left)
        let output = permute(swapped, inputWidth: 64, table: finalPermutation)
        return wordReversed(bytes(output))
    }

    private static func makeRoundKeys(_ key: UInt64) -> [UInt64] {
        let selected = permute(key, inputWidth: 64, table: keyPermutation)
        var left = UInt32((selected >> 28) & 0x0FFF_FFFF)
        var right = UInt32(selected & 0x0FFF_FFFF)
        return rotations.map { rotation in
            left = ((left << rotation) | (left >> (28 - rotation))) & 0x0FFF_FFFF
            right = ((right << rotation) | (right >> (28 - rotation))) & 0x0FFF_FFFF
            return keyCompression.enumerated().reduce(into: UInt64(0)) { result, entry in
                result <<= 1
                if entry.offset < 24 {
                    result |= UInt64((left >> UInt32(28 - entry.element)) & 1)
                } else {
                    let position = entry.element - 27
                    if position <= 28 {
                        result |= UInt64((right >> UInt32(28 - position)) & 1)
                    }
                }
            }
        }
    }

    private static func feistel(_ value: UInt32, roundKey: UInt64) -> UInt32 {
        let expanded = permute(UInt64(value), inputWidth: 32, table: expansion) ^ roundKey
        var substituted: UInt32 = 0
        for boxIndex in 0..<8 {
            let shift = 42 - boxIndex * 6
            let v = Int((expanded >> UInt64(shift)) & 0x3F)
            let row = ((v & 0x20) >> 4) | (v & 1)
            let col = (v >> 1) & 0x0F
            substituted = (substituted << 4) | UInt32(sBoxes[boxIndex][row * 16 + col])
        }
        return UInt32(truncatingIfNeeded: permute(UInt64(substituted), inputWidth: 32, table: functionPermutation))
    }

    private static func permute(_ value: UInt64, inputWidth: Int, table: [Int]) -> UInt64 {
        table.reduce(into: UInt64(0)) { result, pos in
            result <<= 1
            result |= (value >> UInt64(inputWidth - pos)) & 1
        }
    }

    private static func wordReversed(_ bytes: [UInt8]) -> [UInt8] {
        var result: [UInt8] = []
        result.reserveCapacity(bytes.count)
        for offset in stride(from: 0, to: bytes.count, by: 4) {
            result.append(contentsOf: bytes[offset..<min(offset + 4, bytes.count)].reversed())
        }
        return result
    }

    private static func uint64(_ bytes: [UInt8]) -> UInt64 {
        bytes.reduce(into: UInt64(0)) { $0 = ($0 << 8) | UInt64($1) }
    }

    private static func bytes(_ value: UInt64) -> [UInt8] {
        (0..<8).map { UInt8(truncatingIfNeeded: value >> UInt64((7 - $0) * 8)) }
    }

    private static let rotations = [1, 1, 2, 2, 2, 2, 2, 2, 1, 2, 2, 2, 2, 2, 2, 1]
    private static let initialPermutation = [
        58, 50, 42, 34, 26, 18, 10, 2, 60, 52, 44, 36, 28, 20, 12, 4,
        62, 54, 46, 38, 30, 22, 14, 6, 64, 56, 48, 40, 32, 24, 16, 8,
        57, 49, 41, 33, 25, 17, 9, 1, 59, 51, 43, 35, 27, 19, 11, 3,
        61, 53, 45, 37, 29, 21, 13, 5, 63, 55, 47, 39, 31, 23, 15, 7
    ]
    private static let finalPermutation = [
        40, 8, 48, 16, 56, 24, 64, 32, 39, 7, 47, 15, 55, 23, 63, 31,
        38, 6, 46, 14, 54, 22, 62, 30, 37, 5, 45, 13, 53, 21, 61, 29,
        36, 4, 44, 12, 52, 20, 60, 28, 35, 3, 43, 11, 51, 19, 59, 27,
        34, 2, 42, 10, 50, 18, 58, 26, 33, 1, 41, 9, 49, 17, 57, 25
    ]
    private static let keyPermutation = [
        57, 49, 41, 33, 25, 17, 9, 1, 58, 50, 42, 34, 26, 18,
        10, 2, 59, 51, 43, 35, 27, 19, 11, 3, 60, 52, 44, 36,
        63, 55, 47, 39, 31, 23, 15, 7, 62, 54, 46, 38, 30, 22,
        14, 6, 61, 53, 45, 37, 29, 21, 13, 5, 28, 20, 12, 4
    ]
    private static let keyCompression = [
        14, 17, 11, 24, 1, 5, 3, 28, 15, 6, 21, 10,
        23, 19, 12, 4, 26, 8, 16, 7, 27, 20, 13, 2,
        41, 52, 31, 37, 47, 55, 30, 40, 51, 45, 33, 48,
        44, 49, 39, 56, 34, 53, 46, 42, 50, 36, 29, 32
    ]
    private static let expansion = [
        32, 1, 2, 3, 4, 5, 4, 5, 6, 7, 8, 9,
        8, 9, 10, 11, 12, 13, 12, 13, 14, 15, 16, 17,
        16, 17, 18, 19, 20, 21, 20, 21, 22, 23, 24, 25,
        24, 25, 26, 27, 28, 29, 28, 29, 30, 31, 32, 1
    ]
    private static let functionPermutation = [
        16, 7, 20, 21, 29, 12, 28, 17, 1, 15, 23, 26, 5, 18, 31, 10,
        2, 8, 24, 14, 32, 27, 3, 9, 19, 13, 30, 6, 22, 11, 4, 25
    ]
    private static let sBoxes: [[Int]] = [
        [14,4,13,1,2,15,11,8,3,10,6,12,5,9,0,7,0,15,7,4,14,2,13,1,10,6,12,11,9,5,3,8,4,1,14,8,13,6,2,11,15,12,9,7,3,10,5,0,15,12,8,2,4,9,1,7,5,11,3,14,10,0,6,13],
        [15,1,8,14,6,11,3,4,9,7,2,13,12,0,5,10,3,13,4,7,15,2,8,15,12,0,1,10,6,9,11,5,0,14,7,11,10,4,13,1,5,8,12,6,9,3,2,15,13,8,10,1,3,15,4,2,11,6,7,12,0,5,14,9],
        [10,0,9,14,6,3,15,5,1,13,12,7,11,4,2,8,13,7,0,9,3,4,6,10,2,8,5,14,12,11,15,1,13,6,4,9,8,15,3,0,11,1,2,12,5,10,14,7,1,10,13,0,6,9,8,7,4,15,14,3,11,5,2,12],
        [7,13,14,3,0,6,9,10,1,2,8,5,11,12,4,15,13,8,11,5,6,15,0,3,4,7,2,12,1,10,14,9,10,6,9,0,12,11,7,13,15,1,3,14,5,2,8,4,3,15,0,6,10,10,13,8,9,4,5,11,12,7,2,14],
        [2,12,4,1,7,10,11,6,8,5,3,15,13,0,14,9,14,11,2,12,4,7,13,1,5,0,15,10,3,9,8,6,4,2,1,11,10,13,7,8,15,9,12,5,6,3,0,14,11,8,12,7,1,14,2,13,6,15,0,9,10,4,5,3],
        [12,1,10,15,9,2,6,8,0,13,3,4,14,7,5,11,10,15,4,2,7,12,9,5,6,1,13,14,0,11,3,8,9,14,15,5,2,8,12,3,7,0,4,10,1,13,11,6,4,3,2,12,9,5,15,10,11,14,1,7,6,0,8,13],
        [4,11,2,14,15,0,8,13,3,12,9,7,5,10,6,1,13,0,11,7,4,9,1,10,14,3,5,12,2,15,8,6,1,4,11,13,12,3,7,14,10,15,6,8,0,5,9,2,6,11,13,8,1,4,10,7,9,5,0,15,14,2,3,12],
        [13,2,8,4,6,15,11,1,10,9,3,14,5,0,12,7,1,15,13,8,10,3,7,4,12,5,6,11,0,14,9,2,7,11,4,1,9,12,14,2,0,6,10,13,15,3,5,8,2,1,14,7,4,10,8,13,15,12,9,0,3,5,6,11]
    ]
}

// MARK: - Bodian (Kuwo) LRCX Word-Timed Lyric Decoder & Request Signer

public enum BodianLRCXDecoder: Sendable {
    private static let factorRegex = try! NSRegularExpression(pattern: #"\[kuwo:([0-7]+)\]"#)
    private static let lineHeadRegex = try! NSRegularExpression(pattern: #"^\[(\d+):(\d+(?:\.\d+)?)\]"#)
    private static let wordRegex = try! NSRegularExpression(pattern: #"<(-?\d+),(-?\d+)>([^<]*)"#)

    /// Decodes Bodian/Kuwo obfuscated `<a,b>` word timing using octal `[kuwo:NN]` factors.
    public static func decodeWordTiming(_ a: Int, _ b: Int, factors: Int) -> (start: Int, duration: Int)? {
        let startFactor = factors / 10
        let durationFactor = factors % 10
        guard startFactor != 0, durationFactor != 0 else { return nil }
        return (abs((a + b) / (2 * startFactor)), abs((a - b) / (2 * durationFactor)))
    }

    /// Parses Bodian/Kuwo `lrcx` content into YRC word-timed `LyricPayload` plus optional translation.
    public static func decodeLRCX(_ content: String) -> LyricPayload? {
        let nsFull = content as NSString
        let factors: Int = {
            if let match = factorRegex.firstMatch(in: content, range: NSRange(location: 0, length: nsFull.length)),
               match.numberOfRanges >= 2,
               let parsed = Int(nsFull.substring(with: match.range(at: 1)), radix: 8) {
                return parsed
            }
            return 11
        }()

        var lrcLines: [String] = []
        var translationLines: [String] = []
        var yrcLines: [String] = []
        var seenTimes = Set<Int>()
        var allLinesWordTimed = true

        for raw in content.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            let nsLine = line as NSString
            let lineRange = NSRange(location: 0, length: nsLine.length)
            guard let head = lineHeadRegex.firstMatch(in: line, range: lineRange),
                  head.numberOfRanges >= 3,
                  let minutes = Int(nsLine.substring(with: head.range(at: 1))),
                  let seconds = Double(nsLine.substring(with: head.range(at: 2))) else {
                continue
            }

            let startMs = minutes * 60_000 + Int((seconds * 1000).rounded())
            let stamp = nsLine.substring(with: head.range)
            let bodyStart = head.range.location + head.range.length
            let body = nsLine.substring(from: bodyStart)
            let nsBody = body as NSString
            let wordMatches = wordRegex.matches(in: body, range: NSRange(location: 0, length: nsBody.length))
            let plain = wordMatches.isEmpty
                ? body
                : wordMatches.map { nsBody.substring(with: $0.range(at: 3)) }.joined()

            if !seenTimes.insert(startMs).inserted {
                if !plain.trimmingCharacters(in: .whitespaces).isEmpty {
                    translationLines.append(stamp + plain)
                }
                continue
            }

            lrcLines.append(stamp + plain)
            guard allLinesWordTimed, !wordMatches.isEmpty else {
                if wordMatches.isEmpty && !plain.isEmpty {
                    allLinesWordTimed = false
                }
                continue
            }

            var timed: [String] = []
            var endMs = startMs
            for wm in wordMatches {
                guard wm.numberOfRanges >= 4,
                      let a = Int(nsBody.substring(with: wm.range(at: 1))),
                      let b = Int(nsBody.substring(with: wm.range(at: 2))),
                      let timing = decodeWordTiming(a, b, factors: factors) else {
                    allLinesWordTimed = false
                    break
                }
                let wordText = nsBody.substring(with: wm.range(at: 3))
                timed.append("(\(startMs + timing.start),\(timing.duration),0)\(wordText)")
                endMs = max(endMs, startMs + timing.start + timing.duration)
            }
            if allLinesWordTimed, !timed.isEmpty {
                yrcLines.append("[\(startMs),\(max(0, endMs - startMs))]\(timed.joined())")
            }
        }

        let primary = (allLinesWordTimed && !yrcLines.isEmpty)
            ? yrcLines.joined(separator: "\n")
            : lrcLines.joined(separator: "\n")
        guard !primary.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return LyricPayload(
            rawLyric: primary,
            translation: translationLines.isEmpty ? nil : translationLines.joined(separator: "\n")
        )
    }
}

public enum BodianRequestSigner: Sendable {
    public static func sign(path: String, query: String, body: String = "") -> String {
        var seed = "kuwotest" + String(query.filter { $0.isASCII && ($0.isLetter || $0.isNumber) }.sorted())
        if !body.isEmpty {
            seed += md5(body + "kuwotest")
        }
        return md5(seed + path)
    }

    public static func md5(_ text: String) -> String {
        Insecure.MD5.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    public static func formEncode(_ items: [(String, String)]) -> String {
        var allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789")
        allowed.insert(charactersIn: "*-._")
        func encode(_ value: String) -> String {
            value.split(separator: " ", omittingEmptySubsequences: false)
                .map { $0.addingPercentEncoding(withAllowedCharacters: allowed) ?? "" }
                .joined(separator: "+")
        }
        return items.map { "\(encode($0.0))=\(encode($0.1))" }.joined(separator: "&")
    }

    public static func defaultHeaders(deviceID: String) -> [String: String] {
        [
            "User-Agent": "Dart/3.3 (dart:io)",
            "plat": "win",
            "channel": "W1",
            "ver": "1.1.7",
            "svrver": "13",
            "api-ver": "application/json",
            "brand": "Windows",
            "net": "wifi",
            "devid": deviceID,
            "qimei36": deviceID,
            "Content-Type": "application/json"
        ]
    }
}
