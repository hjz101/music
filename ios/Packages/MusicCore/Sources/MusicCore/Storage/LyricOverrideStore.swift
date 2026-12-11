import CryptoKit
import Foundation

/// Persists user-imported `.lrc` / plain-text lyrics per track on disk without SwiftData schema changes.
public final class LyricOverrideStore: @unchecked Sendable {
    private let directory: URL

    public init(directory: URL) {
        self.directory = directory
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    @discardableResult
    public func saveLyric(_ rawText: String, for track: Track) throws -> LyricDocument {
        let trimmed = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw CocoaError(.fileReadCorruptFile)
        }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let dest = fileURL(for: track)
        try trimmed.write(to: dest, atomically: true, encoding: .utf8)
        return LRCParser.parse(lyric: trimmed)
    }

    public func loadLyric(for track: Track) -> LyricDocument? {
        let url = fileURL(for: track)
        guard let text = try? String(contentsOf: url, encoding: .utf8),
              !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return nil
        }
        let doc = LRCParser.parse(lyric: text)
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
    }

    private func fileURL(for track: Track) -> URL {
        let key = "\(track.sourceId)::\(track.id)"
        let digest = SHA256.hash(data: Data(key.utf8)).map { String(format: "%02x", $0) }.joined()
        return directory.appendingPathComponent("\(digest).lrc")
    }
}
