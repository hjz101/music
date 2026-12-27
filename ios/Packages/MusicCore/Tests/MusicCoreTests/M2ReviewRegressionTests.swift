import Foundation
import SwiftData
import Testing
@testable import MusicCore

private final class M2StubHTTP: HTTPBridgeClient, @unchecked Sendable {
    let handler: @Sendable (HTTPBridgeRequest) async throws -> HTTPBridgeResponse
    init(_ handler: @escaping @Sendable (HTTPBridgeRequest) async throws -> HTTPBridgeResponse) { self.handler = handler }
    func send(_ request: HTTPBridgeRequest) async throws -> HTTPBridgeResponse { try await handler(request) }
}

private final class M2StubTransport: FileDownloadTransport, @unchecked Sendable {
    let handler: @Sendable (URL, [String: String], @escaping @Sendable (Double) -> Void) async throws -> FileDownloadResult
    init(_ handler: @escaping @Sendable (URL, [String: String], @escaping @Sendable (Double) -> Void) async throws -> FileDownloadResult) {
        self.handler = handler
    }
    func download(url: URL, headers: [String: String], onProgress: @escaping @Sendable (Double) -> Void) async throws -> FileDownloadResult {
        try await handler(url, headers, onProgress)
    }
}

private struct M2StubResolver: MediaURLResolver {
    let resolverId: String
    let displayName: String
    let supportedQualitiesByPlatform: [PlatformCode: [AudioQuality]] = [.tx: [.q320k]]
    let urlString: String
    func resolveURL(platform: PlatformCode, track: Track, quality: AudioQuality) async throws -> ResolvedMediaSource {
        ResolvedMediaSource(url: URL(string: urlString)!, quality: quality, resolverId: resolverId)
    }
}

private struct M2StubProvider: MusicSourceProvider {
    let sourceId: String = "mf"
    let displayName: String = "MF"
    let capabilities: SourceCapabilities = [.resolveMedia]
    let urlString: String
    func search(query: String, page: Int, type: SearchType) async throws -> SearchPage { SearchPage(tracks: [], isEnd: true) }
    func resolveMedia(track: Track, quality: AudioQuality) async throws -> ResolvedMediaSource {
        ResolvedMediaSource(url: URL(string: urlString)!, quality: quality, resolverId: sourceId)
    }
    func fetchLyric(track: Track) async throws -> LyricPayload? { nil }
}

private final class AttemptTracker: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    private var capturedURLs: [String] = []
    func next(url: String) -> Int {
        lock.withLock {
            count += 1
            capturedURLs.append(url)
            return count
        }
    }
    var urls: [String] { lock.withLock { capturedURLs } }
}

@MainActor
private func makeM2ReviewContainer() throws -> ModelContainer {
    try ModelContainer(
        for: InstalledPluginRecord.self, FavoriteTrackRecord.self, UserPlaylistRecord.self, PlaybackStateRecord.self, DownloadedTrackRecord.self,
        configurations: ModelConfiguration(isStoredInMemoryOnly: true)
    )
}

@Suite("M2 Review Regression Tests")
struct M2ReviewRegressionTests {
    @Test @MainActor func pauseHandlesURLErrorCancelledAndStaleTaskDoesNotCorruptResume() async throws {
        let container = try makeM2ReviewContainer()
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("m2-rev-dl-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }

        let tracker = AttemptTracker()
        let transport = M2StubTransport { url, _, _ in
            let n = tracker.next(url: url.absoluteString)
            if n == 1 {
                // Simulate real URLSession throwing URLError(.cancelled) after brief delay when cancelled
                do {
                    try await Task.sleep(nanoseconds: 200_000_000)
                } catch {
                    try? await Task.sleep(nanoseconds: 60_000_000)
                    throw URLError(.cancelled)
                }
            }
            let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("ok-\(UUID().uuidString).mp3")
            try Data("OK".utf8).write(to: tmp)
            return FileDownloadResult(tempFileURL: tmp, contentType: "audio/mpeg", expectedLength: 2)
        }

        let manager = DownloadManager(
            modelContext: container.mainContext,
            downloadsDirectory: dir,
            transport: transport,
            playbackResolver: PlaybackResolver(),
            originProviderLookup: { _ in nil },
            resolversProvider: { [M2StubResolver(resolverId: "lx", displayName: "LX", urlString: "https://cdn.test/a.mp3")] }
        )

        let track = Track(id: "t1", sourceId: "mf", sourceKind: .plugin, platformCode: .tx, title: "T1", artist: "A")
        let key = DownloadManager.trackKey(track)
        manager.enqueue(track: track, preferredQuality: .q320k)
        let start = ContinuousClock.now + .seconds(12)
        while tracker.urls.isEmpty && .now < start { try await Task.sleep(for: .milliseconds(10)) }
        try #require(!tracker.urls.isEmpty)

        // Pause triggers cancellation; must stay .paused (never flip to .failed)
        manager.pause(trackKey: key)
        try await Task.sleep(nanoseconds: 100_000_000)
        #expect(manager.activeTasks.first(where: { $0.id == key })?.status == .paused)

        // Explicit resume succeeds cleanly
        manager.resume(trackKey: key)
        try await manager.requireCompletedDownload(for: track)
        #expect(manager.isDownloaded(track) == true)
    }

    @Test @MainActor func downloadManagerHonorsPreferExternalResolversToggle() async throws {
        let container = try makeM2ReviewContainer()
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("m2-rev-pref-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }

        let tracker = AttemptTracker()
        let transport = M2StubTransport { url, _, _ in
            _ = tracker.next(url: url.absoluteString)
            let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("p-\(UUID().uuidString).mp3")
            try Data("OK".utf8).write(to: tmp)
            return FileDownloadResult(tempFileURL: tmp, contentType: "audio/mpeg", expectedLength: 2)
        }

        let manager = DownloadManager(
            modelContext: container.mainContext,
            downloadsDirectory: dir,
            transport: transport,
            playbackResolver: PlaybackResolver(preferExternalResolvers: true),
            originProviderLookup: { _ in M2StubProvider(urlString: "https://origin.test/song.mp3") },
            resolversProvider: { [M2StubResolver(resolverId: "lx", displayName: "LX", urlString: "https://external.test/song.mp3")] }
        )
        manager.preferExternalResolvers = false

        let track = Track(id: "p1", sourceId: "mf", sourceKind: .plugin, platformCode: .tx, title: "P", artist: "A")
        manager.enqueue(track: track, preferredQuality: .q320k)
        let deadline = ContinuousClock.now + .seconds(12)
        while tracker.urls.isEmpty && ContinuousClock.now < deadline {
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        #expect(tracker.urls.first == "https://origin.test/song.mp3")
    }

    @Test func streamCacheEvictionProtectsBothActiveKeyAndExcludingKey() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("m2-rev-lru-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }

        let cache = StreamCacheManager(directory: dir, maxBytes: 250)
        let tA = Track(id: "A", sourceId: "mf", sourceKind: .plugin, platformCode: .tx, title: "A", artist: "X")
        let tB = Track(id: "B", sourceId: "mf", sourceKind: .plugin, platformCode: .tx, title: "B", artist: "X")
        let tC = Track(id: "C", sourceId: "mf", sourceKind: .plugin, platformCode: .tx, title: "C", artist: "X")
        let kA = cache.cacheKey(for: tA, quality: .q320k)
        let kB = cache.cacheKey(for: tB, quality: .q320k)
        let kC = cache.cacheKey(for: tC, quality: .q320k)

        let bytes = Data(repeating: 7, count: 100)
        try cache.storeComplete(data: bytes, forKey: kA, fileExtension: "mp3", contentType: "audio/mpeg", quality: .q320k, resolverId: "lx")
        Thread.sleep(forTimeInterval: 0.02)
        try cache.storeComplete(data: bytes, forKey: kB, fileExtension: "mp3", contentType: "audio/mpeg", quality: .q320k, resolverId: "lx")
        Thread.sleep(forTimeInterval: 0.02)

        // Mark kA as currently playing activeKey, then store kC (which passes excludingKey: kC)
        cache.activeKey = kA
        try cache.storeComplete(data: bytes, forKey: kC, fileExtension: "mp3", contentType: "audio/mpeg", quality: .q320k, resolverId: "lx")

        // kA (activeKey) and kC (excludingKey) must survive; kB must be evicted!
        #expect(cache.completeCachedSource(for: tA, quality: .q320k) != nil)
        #expect(cache.completeCachedSource(for: tC, quality: .q320k) != nil)
        #expect(cache.completeCachedSource(for: tB, quality: .q320k) == nil)
    }

    @Test func cachingResourceLoaderHelpersRewriteRelativeURLAndSlice200Responses() {
        let orig = URL(string: "https://cdn.test/dir/master.php?id=1")!
        let segReq = URL(string: "music-cache://cdn.test/dir/seg0.ts")!
        let resolved = CachingResourceLoaderDelegate.resolveUpstreamURL(requestURL: segReq, fallbackOriginalURL: orig)
        #expect(resolved.absoluteString == "https://cdn.test/dir/seg0.ts")

        // When server ignores Range and sends 200 OK starting at 0, slicing for requestedOffset=4 skips first 4 bytes
        let chunk = Data("0123456789".utf8)
        let sliced = CachingResourceLoaderDelegate.sliceBytesForDelivery(
            chunk: chunk,
            streamOffsetBeforeChunk: 0,
            requestedOffset: 4,
            requestedLength: 3,
            requestsAllToEnd: false
        )
        #expect(sliced == Data("456".utf8))
    }

    @Test func musicFreeEmptyPlatformAndEmptyIdFallBackCleanly() async throws {
        let script = """
        module.exports = {
          platform: "QQ音乐",
          version: "1.0.0",
          async importMusicSheet() {
            return [
              { id: "", songmid: "mid_fallback", title: "Song", artist: "Art", platform: "   " }
            ];
          }
        };
        """
        let adapter = try await MusicFreePluginAdapter(
            pluginId: "mf-empty",
            code: script,
            httpClient: M2StubHTTP { _ in HTTPBridgeResponse(statusCode: 200, body: "{}") },
            userVariablesProvider: { [:] }
        )
        let imported = try await adapter.importPlaylist(urlOrText: "123")
        #expect(imported?.tracks.count == 1)
        #expect(imported?.tracks[0].platformCode == .tx)
        #expect(imported?.tracks[0].id == "mid_fallback")
    }
}
