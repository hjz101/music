import CryptoKit
import Foundation

/// Bounded LRU disk cache for fetched online lyrics so offline playback still displays synced & translated lyrics.
public final class LyricCacheStore: @unchecked Sendable {
    public struct CachedEntry: Codable, Equatable, Sendable {
        public let lyric: String
        public let translation: String?
        public let cachedAt: Date
    }

    public static let defaultMaxEntries = 500
    public static let defaultMaxBytes: Int64 = 16 * 1024 * 1024

    private let directory: URL
    private let maxEntries: Int
    private let maxBytes: Int64
    private let lock = NSLock()

    public init(
        directory: URL,
        maxEntries: Int = defaultMaxEntries,
        maxBytes: Int64 = defaultMaxBytes
    ) {
        self.directory = directory
        self.maxEntries = max(10, maxEntries)
        self.maxBytes = max(1024 * 64, maxBytes)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    public func save(payload: LyricPayload, for track: Track) {
        let trimmed = payload.rawLyric.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let entry = CachedEntry(lyric: trimmed, translation: payload.translation, cachedAt: Date())
        guard let data = try? JSONEncoder().encode(entry), Int64(data.count) <= 1_048_576 else { return }

        lock.withLock {
            try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let url = fileURL(for: track)
            try? data.write(to: url, options: .atomic)
            pruneLockedIfNeeded()
        }
    }

    public func loadPayload(for track: Track) -> LyricPayload? {
        lock.withLock {
            let url = fileURL(for: track)
            guard let data = try? Data(contentsOf: url),
                  let entry = try? JSONDecoder().decode(CachedEntry.self, from: data),
                  !entry.lyric.isEmpty else {
                return nil
            }
            // Touch mtime for LRU ordering
            try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: url.path)
            return LyricPayload(rawLyric: entry.lyric, translation: entry.translation)
        }
    }

    public func loadDocument(for track: Track) -> LyricDocument? {
        guard let payload = loadPayload(for: track) else { return nil }
        let doc = LRCParser.parse(lyric: payload.rawLyric, translation: payload.translation)
        return doc.lines.isEmpty ? nil : doc
    }

    public func cachedCount() -> Int {
        lock.withLock {
            let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
            return files.filter { $0.pathExtension == "json" }.count
        }
    }

    public func clearAll() {
        lock.withLock {
            let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
            for file in files {
                try? FileManager.default.removeItem(at: file)
            }
        }
    }

    private func fileURL(for track: Track) -> URL {
        let key = "\(track.sourceId)::\(track.id)"
        let digest = SHA256.hash(data: Data(key.utf8)).map { String(format: "%02x", $0) }.joined()
        return directory.appendingPathComponent("\(digest).json")
    }

    private func pruneLockedIfNeeded() {
        guard let urls = try? FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.contentModificationDateKey, .fileSizeKey],
            options: [.skipsHiddenFiles]
        ) else {
            return
        }
        struct FileMeta {
            let url: URL
            let mtime: Date
            let size: Int64
        }
        var items: [FileMeta] = urls.compactMap { url in
            guard url.pathExtension == "json",
                  let vals = try? url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey]) else {
                return nil
            }
            return FileMeta(
                url: url,
                mtime: vals.contentModificationDate ?? .distantPast,
                size: Int64(vals.fileSize ?? 0)
            )
        }
        var totalBytes = items.reduce(Int64(0)) { $0 + $1.size }
        guard items.count > maxEntries || totalBytes > maxBytes else { return }

        items.sort { $0.mtime < $1.mtime }
        var remaining = items.count
        for item in items {
            guard remaining > maxEntries || totalBytes > maxBytes else { break }
            try? FileManager.default.removeItem(at: item.url)
            remaining -= 1
            totalBytes -= item.size
        }
    }
}
