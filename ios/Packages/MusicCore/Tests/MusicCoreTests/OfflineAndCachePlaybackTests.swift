import Foundation
import Testing
@testable import MusicCore

@MainActor
private final class CacheAwareMockBackend: AudioPlayerBackend {
    var onTimeUpdate: (@MainActor (TimeInterval) -> Void)?
    var onDurationUpdate: (@MainActor (TimeInterval) -> Void)?
    var onDidPlayToEnd: (@MainActor () -> Void)?
    var onPlaybackFailed: (@MainActor (String) -> Void)?
    var onRemoteCommand: (@MainActor (RemotePlaybackCommand) -> Void)?

    var loaded: [(source: ResolvedMediaSource, cacheKey: String?)] = []

    func load(source: ResolvedMediaSource) {
        loaded.append((source, nil))
    }

    func load(source: ResolvedMediaSource, cacheKey: String?) {
        loaded.append((source, cacheKey))
    }

    func play() {}
    func pause() {}
    func seek(to time: TimeInterval) {}
    func updateNowPlaying(track: Track, elapsed: TimeInterval, duration: TimeInterval, rate: Float) {}
}

private final class CallCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    func inc() { lock.withLock { count += 1 } }
    var value: Int { lock.withLock { count } }
}

private struct TrackingResolver: MediaURLResolver {
    let resolverId: String = "lx"
    let displayName: String = "LX"
    let supportedQualitiesByPlatform: [PlatformCode: [AudioQuality]] = [.tx: [.flac, .q320k]]
    let counter: CallCounter
    let shouldFail: Bool

    func resolveURL(platform: PlatformCode, track: Track, quality: AudioQuality) async throws -> ResolvedMediaSource {
        counter.inc()
        if shouldFail {
            throw PluginError.executionFailed("offline - no network")
        }
        return ResolvedMediaSource(url: URL(string: "https://cdn.test/\(track.id).flac")!, quality: quality, resolverId: resolverId)
    }
}

@Suite("Offline & Cache Playback Priority")
struct OfflineAndCachePlaybackTests {
    private let track = Track(id: "t1", sourceId: "mf", sourceKind: .plugin, platformCode: .tx, title: "Song", artist: "A")

    @Test @MainActor func downloadedTrackPlaysOfflineWithoutInvokingResolvers() async throws {
        let backend = CacheAwareMockBackend()
        let counter = CallCounter()
        let failingResolver = TrackingResolver(counter: counter, shouldFail: true)
        let offlineSource = ResolvedMediaSource(
            url: URL(fileURLWithPath: "/tmp/offline.flac"),
            quality: .flac,
            isLocalFile: true,
            resolverId: "offline"
        )

        let service = AudioPlayerService(
            backend: backend,
            playbackResolver: PlaybackResolver(),
            originProviderLookup: { _ in nil },
            resolversProvider: { [failingResolver] },
            localMediaLookup: { _, _ in offlineSource }
        )

        service.play(tracks: [track], startIndex: 0)
        let deadline = Date().addingTimeInterval(2.0)
        while service.status != .playing && Date() < deadline {
            try await Task.sleep(nanoseconds: 20_000_000)
        }

        #expect(service.status == .playing)
        #expect(service.activeResolverId == "offline")
        #expect(counter.value == 0)
        #expect(backend.loaded.first?.source.isLocalFile == true)
    }

    @Test @MainActor func completeStreamCacheTakesPrecedenceOverLiveResolverWhenNotDownloaded() async throws {
        let backend = CacheAwareMockBackend()
        let counter = CallCounter()
        let failingResolver = TrackingResolver(counter: counter, shouldFail: true)
        let cachedSource = ResolvedMediaSource(
            url: URL(fileURLWithPath: "/tmp/cached.mp3"),
            quality: .q320k,
            isLocalFile: true,
            resolverId: "cache"
        )

        let service = AudioPlayerService(
            backend: backend,
            playbackResolver: PlaybackResolver(),
            originProviderLookup: { _ in nil },
            resolversProvider: { [failingResolver] },
            localMediaLookup: { _, _ in cachedSource }
        )

        service.play(tracks: [track], startIndex: 0)
        let deadline = Date().addingTimeInterval(2.0)
        while service.status != .playing && Date() < deadline {
            try await Task.sleep(nanoseconds: 20_000_000)
        }

        #expect(service.status == .playing)
        #expect(service.activeResolverId == "cache")
        #expect(counter.value == 0)
    }

    @Test @MainActor func cacheMissFallsThroughToLiveResolverWithCacheKey() async throws {
        let backend = CacheAwareMockBackend()
        let counter = CallCounter()
        let liveResolver = TrackingResolver(counter: counter, shouldFail: false)

        let service = AudioPlayerService(
            backend: backend,
            playbackResolver: PlaybackResolver(),
            originProviderLookup: { _ in nil },
            resolversProvider: { [liveResolver] },
            localMediaLookup: { _, _ in nil },
            cacheKeyProvider: { track, quality in "key-\(track.id)-\(quality.rawValue)" }
        )

        service.play(tracks: [track], startIndex: 0)
        let deadline = Date().addingTimeInterval(2.0)
        while service.status != .playing && Date() < deadline {
            try await Task.sleep(nanoseconds: 20_000_000)
        }

        #expect(service.status == .playing)
        #expect(counter.value == 1)
        #expect(backend.loaded.first?.cacheKey == "key-t1-flac")
    }
}
