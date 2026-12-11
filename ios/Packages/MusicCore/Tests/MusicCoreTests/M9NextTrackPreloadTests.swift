import Foundation
import Testing
@testable import MusicCore

@Suite("M9.3 Next-Track Preload & Gapless Transition")
struct M9NextTrackPreloadTests {
    @MainActor
    private final class MockBackend: AudioPlayerBackend {
        var onTimeUpdate: (@MainActor (TimeInterval) -> Void)?
        var onDurationUpdate: (@MainActor (TimeInterval) -> Void)?
        var onDidPlayToEnd: (@MainActor () -> Void)?
        var onPlaybackFailed: (@MainActor (String) -> Void)?
        var onRemoteCommand: (@MainActor (RemotePlaybackCommand) -> Void)?

        var loadedSources: [ResolvedMediaSource] = []
        var preloadedSources: [ResolvedMediaSource] = []
        var clearPreloadCount = 0

        func load(source: ResolvedMediaSource) {
            loadedSources.append(source)
        }
        func preload(source: ResolvedMediaSource, cacheKey: String?) {
            preloadedSources.append(source)
        }
        func clearPreload() {
            clearPreloadCount += 1
        }
        func play() {}
        func pause() {}
        func seek(to time: TimeInterval) {}
        func updateNowPlaying(track: Track, elapsed: TimeInterval, duration: TimeInterval, rate: Float) {}
    }

    private final class CountingOriginProvider: MusicSourceProvider, @unchecked Sendable {
        let sourceId = "mf-test"
        let displayName = "MockSource"
        let capabilities: SourceCapabilities = [.resolveMedia]
        private let lock = NSLock()
        private var _resolveCounts: [String: Int] = [:]

        func resolveCount(for trackId: String) -> Int {
            lock.withLock { _resolveCounts[trackId] ?? 0 }
        }

        func search(query: String, page: Int, type: SearchType) async throws -> SearchPage {
            SearchPage(tracks: [], isEnd: true)
        }

        func resolveMedia(track: Track, quality: AudioQuality) async throws -> ResolvedMediaSource {
            lock.withLock { _resolveCounts[track.id, default: 0] += 1 }
            return ResolvedMediaSource(
                url: URL(string: "https://cdn.example.com/\(track.id)-\(quality.rawValue).flac")!,
                quality: quality,
                isLocalFile: false,
                resolverId: "mf-test"
            )
        }

        func fetchLyric(track: Track) async throws -> LyricPayload? { nil }
    }

    private func waitUntil(_ condition: @MainActor () -> Bool, timeout: TimeInterval = 2.0) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if await condition() { return true }
            try? await Task.sleep(nanoseconds: 20_000_000)
        }
        return await condition()
    }

    @Test("Preloads upcoming track near song end and consumes it on advance with zero extra resolve call")
    @MainActor
    func preloadAndConsumeWithoutDuplicateResolve() async {
        let backend = MockBackend()
        let origin = CountingOriginProvider()
        let service = AudioPlayerService(
            backend: backend,
            originProviderLookup: { _ in origin },
            resolversProvider: { [] }
        )

        let t1 = Track(id: "t1", sourceId: "mf-test", sourceKind: .plugin, title: "One", artist: "A", duration: 120)
        let t2 = Track(id: "t2", sourceId: "mf-test", sourceKind: .plugin, title: "Two", artist: "A", duration: 120)
        service.play(tracks: [t1, t2], startIndex: 0)
        await service.waitUntilLoadSettles()
        backend.onDurationUpdate?(120)
        #expect(origin.resolveCount(for: "t1") == 1)
        #expect(origin.resolveCount(for: "t2") == 0)

        // Early in song -> should not preload yet
        backend.onTimeUpdate?(30)
        try? await Task.sleep(nanoseconds: 60_000_000)
        #expect(backend.preloadedSources.isEmpty)

        // Within last 20 seconds -> triggers preload once
        backend.onTimeUpdate?(105)
        let preloaded = await waitUntil({ !backend.preloadedSources.isEmpty })
        #expect(preloaded)
        #expect(origin.resolveCount(for: "t2") == 1)
        #expect(backend.preloadedSources.last?.url.absoluteString.contains("t2-") == true)

        // Track ends -> advances to t2 using preloaded source without re-resolving!
        backend.onDidPlayToEnd?()
        #expect(service.currentTrack?.id == "t2")
        #expect(service.status == .playing)
        #expect(origin.resolveCount(for: "t2") == 1)
        #expect(backend.loadedSources.last?.url.absoluteString.contains("t2-") == true)
    }

    @Test("Does not preload local security-scoped tracks")
    @MainActor
    func skipsLocalSecurityScopedTracks() async {
        let backend = MockBackend()
        var localLookupIds: [String] = []
        let service = AudioPlayerService(
            backend: backend,
            originProviderLookup: { _ in nil },
            resolversProvider: { [] },
            localMediaLookup: { track, _ in
                localLookupIds.append(track.id)
                return ResolvedMediaSource(
                    url: URL(fileURLWithPath: "/tmp/\(track.id).flac"),
                    quality: .flac,
                    isLocalFile: true,
                    resolverId: "local"
                )
            }
        )

        let l1 = Track(id: "l1", sourceId: "local.single", sourceKind: .local, title: "Local 1", artist: "A", duration: 100)
        let l2 = Track(id: "l2", sourceId: "local.single", sourceKind: .local, title: "Local 2", artist: "A", duration: 100)
        service.play(tracks: [l1, l2], startIndex: 0)
        backend.onDurationUpdate?(100)
        backend.onTimeUpdate?(90)
        try? await Task.sleep(nanoseconds: 80_000_000)

        #expect(localLookupIds == ["l1"])
        #expect(backend.preloadedSources.isEmpty)
    }

    @Test("Queue mutation or quality change invalidates preloaded entry and clears backend preload")
    @MainActor
    func invalidatesOnQueueOrQualityChange() async {
        let backend = MockBackend()
        let origin = CountingOriginProvider()
        let service = AudioPlayerService(
            backend: backend,
            originProviderLookup: { _ in origin },
            resolversProvider: { [] }
        )

        let t1 = Track(id: "t1", sourceId: "mf-test", sourceKind: .plugin, title: "One", artist: "A", duration: 100)
        let t2 = Track(id: "t2", sourceId: "mf-test", sourceKind: .plugin, title: "Two", artist: "A", duration: 100)
        let t3 = Track(id: "t3", sourceId: "mf-test", sourceKind: .plugin, title: "Three", artist: "A", duration: 100)
        service.play(tracks: [t1, t2], startIndex: 0)
        await service.waitUntilLoadSettles()
        backend.onDurationUpdate?(100)
        backend.onTimeUpdate?(85)

        #expect(await waitUntil({ !backend.preloadedSources.isEmpty }))
        let clearsBefore = backend.clearPreloadCount

        // Inserting t3 as next track must invalidate t2 preload
        service.enqueueNext(t3)
        #expect(backend.clearPreloadCount > clearsBefore)

        // Triggering time update now preloads t3 instead
        backend.onTimeUpdate?(88)
        #expect(await waitUntil({ backend.preloadedSources.last?.url.absoluteString.contains("t3-") == true }))

        // Changing quality invalidates again
        let clearsBeforeQuality = backend.clearPreloadCount
        service.preferredQuality = .q320k
        #expect(backend.clearPreloadCount > clearsBeforeQuality)
    }

    @Test("Shuffle mode advances to the exact track it preloaded")
    @MainActor
    func shufflePreloadConsistency() async {
        let backend = MockBackend()
        let origin = CountingOriginProvider()
        let service = AudioPlayerService(
            backend: backend,
            originProviderLookup: { _ in origin },
            resolversProvider: { [] }
        )
        service.playMode = .shuffle

        let tracks = (1...6).map { i in
            Track(id: "s\(i)", sourceId: "mf-test", sourceKind: .plugin, title: "Track \(i)", artist: "A", duration: 100)
        }
        service.play(tracks: tracks, startIndex: 0)
        await service.waitUntilLoadSettles()
        backend.onDurationUpdate?(100)
        backend.onTimeUpdate?(88)

        #expect(await waitUntil({ !backend.preloadedSources.isEmpty }))
        let preloadedURL = backend.preloadedSources.last!.url

        backend.onDidPlayToEnd?()
        #expect(backend.loadedSources.last?.url == preloadedURL)
    }
}
