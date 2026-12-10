import Foundation
import Testing
@testable import MusicCore

@Suite("StreamCacheManager")
struct StreamCacheManagerTests {
    private func makeTrack(_ id: String) -> Track {
        Track(id: id, sourceId: "mf", sourceKind: .plugin, platformCode: .tx, title: "Song \(id)", artist: "A")
    }

    @Test func completeCachedSourceReturnsLocalFileAndTouchesLastAccess() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("sc-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }

        let cache = StreamCacheManager(directory: dir, maxBytes: 1024)
        let track = makeTrack("1")
        let key = cache.cacheKey(for: track, quality: .flac)
        let payload = Data("FAKE_FLAC_PAYLOAD".utf8)
        try cache.storeComplete(
            data: payload,
            forKey: key,
            fileExtension: "flac",
            contentType: "audio/flac",
            quality: .flac,
            resolverId: "lx"
        )

        #expect(cache.currentUsageBytes() == Int64(payload.count))
        let hit = try #require(cache.completeCachedSource(for: track, quality: .flac))
        #expect(hit.isLocalFile == true)
        #expect(hit.resolverId == "cache")
        #expect(try Data(contentsOf: hit.url) == payload)
    }

    @Test func lruEvictionDeletesOldestAccessedAndProtectsExcludedKey() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("sc-lru-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }

        let cache = StreamCacheManager(directory: dir, maxBytes: 250)
        let t1 = makeTrack("1")
        let t2 = makeTrack("2")
        let t3 = makeTrack("3")
        let k1 = cache.cacheKey(for: t1, quality: .q320k)
        let k2 = cache.cacheKey(for: t2, quality: .q320k)
        let k3 = cache.cacheKey(for: t3, quality: .q320k)

        let bytes100 = Data(repeating: 0xAB, count: 100)
        try cache.storeComplete(data: bytes100, forKey: k1, fileExtension: "mp3", contentType: "audio/mpeg", quality: .q320k, resolverId: "lx")
        Thread.sleep(forTimeInterval: 0.02)
        try cache.storeComplete(data: bytes100, forKey: k2, fileExtension: "mp3", contentType: "audio/mpeg", quality: .q320k, resolverId: "lx")
        Thread.sleep(forTimeInterval: 0.02)
        // Touch t1 so t2 becomes least-recently-used
        _ = cache.completeCachedSource(for: t1, quality: .q320k)
        Thread.sleep(forTimeInterval: 0.02)
        // Storing t3 pushes total to 300 > 250 -> should evict k2 (oldest), keeping k1 & k3
        try cache.storeComplete(data: bytes100, forKey: k3, fileExtension: "mp3", contentType: "audio/mpeg", quality: .q320k, resolverId: "lx")

        #expect(cache.currentUsageBytes() <= 250)
        #expect(cache.completeCachedSource(for: t2, quality: .q320k) == nil)
        #expect(cache.completeCachedSource(for: t1, quality: .q320k) != nil)
        #expect(cache.completeCachedSource(for: t3, quality: .q320k) != nil)

        // Protecting k1 during aggressive eviction keeps k1 alive
        cache.setMaxBytes(100, excludingKey: k1)
        #expect(cache.completeCachedSource(for: t1, quality: .q320k) != nil)
        #expect(cache.completeCachedSource(for: t3, quality: .q320k) == nil)
    }

    @Test func isCacheableRejectsHLSAndLocalFilesAndRewritesScheme() {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("sc-chk-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let cache = StreamCacheManager(directory: dir)

        let hls = ResolvedMediaSource(url: URL(string: "https://cdn.test/live/index.m3u8")!, quality: .q320k, resolverId: "lx")
        let local = ResolvedMediaSource(url: URL(fileURLWithPath: "/tmp/a.flac"), quality: .flac, isLocalFile: true, resolverId: "offline")
        let flac = ResolvedMediaSource(url: URL(string: "https://cdn.test/audio/song.flac?k=1")!, quality: .flac, resolverId: "lx")

        #expect(cache.isCacheable(source: hls) == false)
        #expect(cache.isCacheable(source: local) == false)
        #expect(cache.isCacheable(source: flac) == true)

        let rewritten = cache.makeCachingURL(from: flac.url)
        #expect(rewritten?.scheme == StreamCacheManager.cacheScheme)
        #expect(rewritten?.host == "cdn.test")
        #expect(rewritten?.path == "/audio/song.flac")
    }

    @Test func clearAllRemovesAllCachedFilesAndResetsUsage() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("sc-clr-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let cache = StreamCacheManager(directory: dir)
        let t1 = makeTrack("clr")
        try cache.storeComplete(
            data: Data(repeating: 1, count: 64),
            forKey: cache.cacheKey(for: t1, quality: .q320k),
            fileExtension: "mp3",
            contentType: "audio/mpeg",
            quality: .q320k,
            resolverId: "lx"
        )
        #expect(cache.currentUsageBytes() == 64)
        try cache.clearAll()
        #expect(cache.currentUsageBytes() == 0)
        #expect(cache.completeCachedSource(for: t1, quality: .q320k) == nil)
    }
}
