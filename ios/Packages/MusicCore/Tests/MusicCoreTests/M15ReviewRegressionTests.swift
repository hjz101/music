import Foundation
import SwiftData
import Testing
@testable import MusicCore
import MusicWidgetShared

@Suite("M15 Pro Review Regression Tests")
struct M15ReviewRegressionTests {
    @MainActor
    private final class GaplessSpyBackend: AudioPlayerBackend {
        var onTimeUpdate: (@MainActor (TimeInterval) -> Void)?
        var onDurationUpdate: (@MainActor (TimeInterval) -> Void)?
        var onDidPlayToEnd: (@MainActor () -> Void)?
        var onPlaybackFailed: (@MainActor (String) -> Void)?
        var onRemoteCommand: (@MainActor (RemotePlaybackCommand) -> Void)?

        var pauseCount = 0
        var preloadCalls: [(url: URL, enqueueInQueue: Bool)] = []
        var clearPreloadCount = 0
        var emitSyncDurationOnLoad: TimeInterval?

        func load(source: ResolvedMediaSource) {
            if let dur = emitSyncDurationOnLoad {
                onDurationUpdate?(dur)
            }
        }
        func preload(source: ResolvedMediaSource, cacheKey: String?, enqueueInQueue: Bool) {
            preloadCalls.append((source.url, enqueueInQueue))
        }
        func clearPreload() { clearPreloadCount += 1 }
        func play() {}
        func pause() { pauseCount += 1 }
        func seek(to time: TimeInterval) {}
        func updateNowPlaying(track: Track, elapsed: TimeInterval, duration: TimeInterval, rate: Float) {}
    }

    private final class CountingHTTPClient: HTTPBridgeClient, @unchecked Sendable {
        var urls: [URL] = []
        func send(_ request: HTTPBridgeRequest) async throws -> HTTPBridgeResponse {
            urls.append(request.url)
            return HTTPBridgeResponse(
                statusCode: 200,
                headers: [:],
                body: #"{"subsonic-response":{"status":"ok","playlist":{"id":"pl-chunk","name":"Big","songCount":55}}}"#
            )
        }
    }

    @Test("SharedImportInbox preserves extension on >120-char filenames and aligns supported audio formats")
    func shareFilenamePreservesExtensionAndAlignedAudioFormats() {
        let longStem = String(repeating: "a", count: 160)
        let sanitized = SharedImportInbox.sanitizeFileName("\(longStem).flac", fallbackExt: "flac")
        #expect(sanitized.count <= 120)
        #expect(sanitized.hasSuffix(".flac"))

        #expect(SharedImportInbox.classifyFileExtension("flac") == .audioFile)
        #expect(SharedImportInbox.classifyFileExtension("ogg") == nil)
        #expect(SharedImportInbox.classifyFileExtension("opus") == nil)
        #expect(SharedImportInbox.classifyFileExtension("caf") == nil)
    }

    @MainActor
    @Test("Gapless promotion keeps synchronous .loading duration, skips pause, respects crossfade, and stops on failure")
    func gaplessPromotionDurationPauseAndFailureGuards() async {
        let backend = GaplessSpyBackend()
        let service = AudioPlayerService(
            backend: backend,
            playbackResolver: PlaybackResolver(),
            originProviderLookup: { _ in nil },
            resolversProvider: { [] },
            localMediaLookup: { track, quality in
                ResolvedMediaSource(url: URL(fileURLWithPath: "/tmp/\(track.id).mp3"), quality: quality, isLocalFile: true, resolverId: "mock")
            },
            cachedMediaLookup: { track, quality in
                ResolvedMediaSource(url: URL(fileURLWithPath: "/tmp/\(track.id).mp3"), quality: quality, isLocalFile: true, resolverId: "mock")
            }
        )
        service.nextTrackPreloadEnabled = true

        let t1 = Track(id: "t1", sourceId: "s", sourceKind: .plugin, title: "One", artist: "A", duration: 100)
        let t2 = Track(id: "t2", sourceId: "s", sourceKind: .plugin, title: "Two", artist: "A", duration: nil)
        service.play(tracks: [t1, t2], startIndex: 0)

        // Preload near end with crossfade OFF -> enqueueInQueue must be true
        backend.onTimeUpdate?(92)
        #expect(backend.preloadCalls.last?.enqueueInQueue == true)

        // Advance to preloaded t2 with synchronous readyToPlay duration emitted during .loading
        let pausesBeforeAdvance = backend.pauseCount
        backend.emitSyncDurationOnLoad = 215.0
        backend.onDidPlayToEnd?()
        #expect(backend.pauseCount == pausesBeforeAdvance) // gapless reuse must NOT call backend.pause()
        #expect(service.duration == 215.0) // duration emitted during .loading must NOT be dropped

        // With crossfade > 0, preload still warms asset but MUST NOT enqueue into AVQueuePlayer
        backend.emitSyncDurationOnLoad = nil
        service.crossfadeDuration = 3.0
        service.play(tracks: [t1, t2], startIndex: 0)
        backend.preloadCalls.removeAll()
        backend.onTimeUpdate?(92)
        #expect(backend.preloadCalls.last?.enqueueInQueue == false)

        // Playback failure must pause backend and clear preload
        let pausesBeforeFail = backend.pauseCount
        let clearsBeforeFail = backend.clearPreloadCount
        backend.onPlaybackFailed?("stream dropped")
        #expect(backend.pauseCount > pausesBeforeFail)
        #expect(backend.clearPreloadCount > clearsBeforeFail)
    }

    @Test("OpenSubsonic chunks >40 track playlist updates and re-signs coverArt after persistence sanitization")
    func openSubsonicChunkingAndCoverArtResign() async throws {
        let secrets = InMemorySecretStore()
        try secrets.set("pw123", forKey: "remote.nav-c.password")
        let client = CountingHTTPClient()
        let config = RemoteSourceConfig(
            id: "nav-c",
            name: "Navidrome",
            kind: .opensubsonic,
            baseURL: URL(string: "https://nav.example.com")!,
            username: "bob"
        )
        let provider = OpenSubsonicProvider(
            config: config,
            secretStore: secrets,
            httpClient: client,
            saltGenerator: { "salt001" }
        )

        let ids = (1...55).map { "song-\($0)" }
        _ = try await provider.createRemotePlaylist(name: "Big", songIds: ids)
        // 40 in createPlaylist.view + 15 in follow-up updatePlaylist.view
        #expect(client.urls.count == 2)
        #expect(client.urls[0].path.hasSuffix("/rest/createPlaylist.view"))
        #expect(client.urls[1].path.hasSuffix("/rest/updatePlaylist.view"))

        // Persisting a track strips salted artworkURL, but coverArtURL(for:) re-signs from rawPayload["coverArt"]
        let track = Track(
            id: "s-9",
            sourceId: "nav-c",
            sourceKind: .opensubsonic,
            title: "Cover Test",
            artist: "Bob",
            artworkURL: URL(string: "https://nav.example.com/rest/getCoverArt.view?id=al-9&t=abc&s=xyz"),
            rawPayload: ["coverArt": .string("al-9")]
        )
        let persisted = track.sanitizedForPersistence()
        #expect(persisted.artworkURL == nil)
        let resigned = provider.coverArtURL(for: persisted)
        #expect(resigned?.path.hasSuffix("/rest/getCoverArt.view") == true)
        #expect(resigned?.query?.contains("id=al-9") == true)
    }

    @MainActor
    @Test("LibraryStore.addFavoritesBatch inserts unique tracks in one transaction")
    func batchFavoriteInsertDeduplicates() throws {
        let schema = Schema([
            FavoriteTrackRecord.self,
            UserPlaylistRecord.self,
            PlaybackStateRecord.self,
            PlayHistoryRecord.self,
            DailyListenRecord.self
        ])
        let container = try ModelContainer(for: schema, configurations: [ModelConfiguration(isStoredInMemoryOnly: true)])
        let store = LibraryStore(modelContext: container.mainContext)
        let a = Track(id: "a", sourceId: "nav", sourceKind: .opensubsonic, title: "A", artist: "X")
        let b = Track(id: "b", sourceId: "nav", sourceKind: .opensubsonic, title: "B", artist: "Y")

        let added1 = store.addFavoritesBatch([a, a, b])
        #expect(added1 == 2)
        #expect(store.favorites.count == 2)
        let added2 = store.addFavoritesBatch([a, b])
        #expect(added2 == 0)
    }
}
