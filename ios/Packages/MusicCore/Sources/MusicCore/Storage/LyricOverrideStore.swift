import CoreFoundation
import CryptoKit
import Foundation

public enum LyricImportError: Error, LocalizedError, Equatable, Sendable {
    case fileTooLarge(Int)
    case unsupportedEncoding
    case emptyOrUnusableLyrics

    public var errorDescription: String? {
        switch self {
        case .fileTooLarge(let maxKB):
            return "歌词文件过大（上限 \(maxKB) KB）"
        case .unsupportedEncoding:
            return "无法识别歌词文件编码（支持 UTF-8 / UTF-16 / GBK）"
        case .emptyOrUnusableLyrics:
            return "歌词文件为空或不包含有效歌词行"
        }
    }
}

/// Persists user-imported `.lrc` / plain-text lyrics per track on disk without SwiftData schema changes.
public final class LyricOverrideStore: @unchecked Sendable {
    public static let maxFileBytes = 1_048_576 // 1 MB
    private let directory: URL

    public init(directory: URL) {
        self.directory = directory
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    @discardableResult
    public func saveLyric(_ rawText: String, for track: Track) throws -> LyricDocument {
        let trimmed = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        let parsed = LRCParser.parse(lyric: trimmed)
        guard !parsed.lines.isEmpty else {
            throw LyricImportError.emptyOrUnusableLyrics
        }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let dest = fileURL(for: track)
        try trimmed.write(to: dest, atomically: true, encoding: .utf8)
        let transDest = translationFileURL(for: track)
        if FileManager.default.fileExists(atPath: transDest.path) {
            try? FileManager.default.removeItem(at: transDest)
        }
        return parsed
    }

    @discardableResult
    public func saveLyric(payload: LyricPayload, for track: Track) throws -> LyricDocument {
        let trimmed = payload.rawLyric.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedTrans = payload.translation?.trimmingCharacters(in: .whitespacesAndNewlines)
        let effectiveTrans = (trimmedTrans?.isEmpty == false) ? trimmedTrans : nil
        let parsed = LRCParser.parse(lyric: trimmed, translation: effectiveTrans)
        guard !parsed.lines.isEmpty else {
            throw LyricImportError.emptyOrUnusableLyrics
        }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let dest = fileURL(for: track)
        try trimmed.write(to: dest, atomically: true, encoding: .utf8)
        let transDest = translationFileURL(for: track)
        if let effectiveTrans {
            try effectiveTrans.write(to: transDest, atomically: true, encoding: .utf8)
        } else if FileManager.default.fileExists(atPath: transDest.path) {
            try? FileManager.default.removeItem(at: transDest)
        }
        return parsed
    }

    @discardableResult
    public func saveLyric(fromFileURL url: URL, for track: Track) throws -> LyricDocument {
        if let vals = try? url.resourceValues(forKeys: [.fileSizeKey]),
           let size = vals.fileSize,
           size > Self.maxFileBytes {
            throw LyricImportError.fileTooLarge(Self.maxFileBytes / 1024)
        }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let data = try handle.read(upToCount: Self.maxFileBytes + 1) ?? Data()
        if data.count > Self.maxFileBytes {
            throw LyricImportError.fileTooLarge(Self.maxFileBytes / 1024)
        }
        guard let decoded = Self.decodeText(from: data) else {
            throw LyricImportError.unsupportedEncoding
        }
        return try saveLyric(decoded, for: track)
    }

    public static func decodeText(from data: Data) -> String? {
        guard !data.isEmpty else { return nil }
        // Only treat as UTF-16 when a UTF-16 BOM is present; otherwise arbitrary even-length GBK bytes decode as UTF-16 mojibake.
        if data.count >= 2 {
            let b0 = data[data.startIndex]
            let b1 = data[data.index(after: data.startIndex)]
            if (b0 == 0xFF && b1 == 0xFE) || (b0 == 0xFE && b1 == 0xFF) {
                if let utf16 = String(data: data, encoding: .utf16) {
                    return utf16
                }
            }
        }
        if let utf8 = String(data: data, encoding: .utf8) {
            return utf8
        }
        let gb18030 = CFStringConvertEncodingToNSStringEncoding(
            CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)
        )
        if let gbk = String(data: data, encoding: String.Encoding(rawValue: gb18030)) {
            return gbk
        }
        return nil
    }

    public func loadLyric(for track: Track) -> LyricDocument? {
        let url = fileURL(for: track)
        guard let text = try? String(contentsOf: url, encoding: .utf8),
              !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return nil
        }
        let transURL = translationFileURL(for: track)
        let transText = try? String(contentsOf: transURL, encoding: .utf8)
        let effectiveTrans = (transText?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false) ? transText : nil
        let doc = LRCParser.parse(lyric: text, translation: effectiveTrans)
        return doc.lines.isEmpty ? nil : doc
    }

    public func hasCustomLyric(for track: Track) -> Bool {
        FileManager.default.fileExists(atPath: fileURL(for: track).path)
    }

    public func removeLyric(for track: Track) throws {
        let url = fileURL(for: track)
        if FileManager.default.fileExists(atPath: url.path) {
            try FileManager.default.removeItem(at: url)
        }
        let transURL = translationFileURL(for: track)
        if FileManager.default.fileExists(atPath: transURL.path) {
            try? FileManager.default.removeItem(at: transURL)
        }
    }

    public func migrateLyric(from oldTrack: Track, to newTrack: Track) {
        let oldURL = fileURL(for: oldTrack)
        let newURL = fileURL(for: newTrack)
        if oldURL != newURL, FileManager.default.fileExists(atPath: oldURL.path) {
            if FileManager.default.fileExists(atPath: newURL.path) {
                try? FileManager.default.removeItem(at: oldURL)
            } else {
                try? FileManager.default.moveItem(at: oldURL, to: newURL)
            }
        }
        let oldTrans = translationFileURL(for: oldTrack)
        let newTrans = translationFileURL(for: newTrack)
        if oldTrans != newTrans, FileManager.default.fileExists(atPath: oldTrans.path) {
            if FileManager.default.fileExists(atPath: newTrans.path) {
                try? FileManager.default.removeItem(at: oldTrans)
            } else {
                try? FileManager.default.moveItem(at: oldTrans, to: newTrans)
            }
        }
    }

    private func fileURL(for track: Track) -> URL {
        let key = "\(track.sourceId)::\(track.id)"
        let digest = SHA256.hash(data: Data(key.utf8)).map { String(format: "%02x", $0) }.joined()
        return directory.appendingPathComponent("\(digest).lrc")
    }

    private func translationFileURL(for track: Track) -> URL {
        let key = "\(track.sourceId)::\(track.id)"
        let digest = SHA256.hash(data: Data(key.utf8)).map { String(format: "%02x", $0) }.joined()
        return directory.appendingPathComponent("\(digest).trans.lrc")
    }
}
