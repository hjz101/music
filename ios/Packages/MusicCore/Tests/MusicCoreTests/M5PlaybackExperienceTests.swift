import Foundation
import SwiftData
import Testing
@testable import MusicCore

private final class M5MockBackend: AudioPlayerBackend {
    var onTimeUpdate: (@MainActor (TimeInterval) -> Void)?
    var onDurationUpdate: (@MainActor (TimeInterval) -> Void)?
    var onDidPlayToEnd: (@MainActor () -> Void)?
    var onPlaybackFailed: (@MainActor (String) -> Void)?
    var onRemoteCommand: (@MainActor (RemotePlaybackCommand) -> Void)?

    var rates: [Float] = []
    var volumes: [Float] = []
    var lastNowPlayingRate: Float = 0

    func load(source: ResolvedMediaSource) {}
    func play() {}
    func pause() {}
    func seek(to time: TimeInterval) {}
    func updateNowPlaying(track: Track, elapsed: TimeInterval, duration: TimeInterval, rate: Float) {
        lastNowPlayingRate = rate
    }
    func setPlaybackRate(_ rate: Float) { rates.append(rate) }
    func setVolume(_ volume: Float) { volumes.append(volume) }
}

@Suite("M5 Playback Experience & Stats Tests")
struct M5PlaybackExperienceTests {
    private func sampleTracks() -> [Track] {
        [
            Track(id: "t1", sourceId: "local", sourceKind: .local, title: "Alpha", artist: "Artist A"),
            Track(id: "t2", sourceId: "local", sourceKind: .local, title: "Beta", artist: "Artist B"),
            Track(id: "t3", sourceId: "local", sourceKind: .local, title: "Gamma", artist: "Artist A")
        ]
    }

    @Test("Playback rate clamps to [0.5, 2.0] and syncs backend and NowPlaying")
    @MainActor
    func playbackRateClampsAndSyncs() {
        let backend = M5MockBackend()
        let service = AudioPlayerService(
            backend: backend,
            originProviderLookup: { _ in nil },
            resolversProvider: { [] },
            localMediaLookup: { t, q in ResolvedMediaSource(url: URL(fileURLWithPath: "/tmp/\(t.id).mp3"), quality: q, resolverId: "local") }
        )
        service.play(tracks: sampleTracks(), startIndex: 0)

        service.playbackRate = 1.5
        #expect(service.playbackRate == 1.5)
        #expect(backend.rates.last == 1.5)
        #expect(backend.lastNowPlayingRate == 1.5)

        service.playbackRate = 5.0
        #expect(service.playbackRate == 2.0)

        service.playbackRate = 0.1
        #expect(service.playbackRate == 0.5)
    }

    @Test("Queue drag reorder preserves currentTrack index and clearQueue resets playback")
    @MainActor
    func queueReorderAndClear() {
        let backend = M5MockBackend()
        let service = AudioPlayerService(
            backend: backend,
            originProviderLookup: { _ in nil },
            resolversProvider: { [] },
            localMediaLookup: { t, q in ResolvedMediaSource(url: URL(fileURLWithPath: "/tmp/\(t.id).mp3"), quality: q, resolverId: "local") }
        )
        service.play(tracks: sampleTracks(), startIndex: 1) // Playing t2
        #expect(service.currentTrack?.id == "t2")

        // Drag t2 (index 1) to top (index 0)
        service.moveQueueItem(fromOffsets: IndexSet(integer: 1), toOffset: 0)
        #expect(service.queue.map(\.id) == ["t2", "t1", "t3"])
        #expect(service.currentIndex == 0)
        #expect(service.currentTrack?.id == "t2")

        // Drag t3 (index 2) to index 0 -> active t2 shifts to index 1
        service.moveQueueItem(fromOffsets: IndexSet(integer: 2), toOffset: 0)
        #expect(service.queue.map(\.id) == ["t3", "t2", "t1"])
        #expect(service.currentIndex == 1)
        #expect(service.currentTrack?.id == "t2")

        service.clearQueue()
        #expect(service.queue.isEmpty)
        #expect(service.currentIndex == nil)
        #expect(service.status == .idle)
    }

    @Test("Crossfade attenuates volume near track end and restores full volume on pause")
    @MainActor
    func crossfadeAttenuatesAndRestoresVolume() {
        let backend = M5MockBackend()
        let service = AudioPlayerService(
            backend: backend,
            originProviderLookup: { _ in nil },
            resolversProvider: { [] },
            localMediaLookup: { t, q in ResolvedMediaSource(url: URL(fileURLWithPath: "/tmp/\(t.id).mp3"), quality: q, resolverId: "local") }
        )
        service.crossfadeDuration = 3.0
        service.play(tracks: sampleTracks(), startIndex: 0)
        backend.onDurationUpdate?(100)
        backend.onTimeUpdate?(98.5) // 1.5s remaining out of 3.0s crossfade -> ~0.5 volume

        let lastVol = backend.volumes.last ?? 1.0
        #expect(lastVol > 0.4 && lastVol < 0.6)

        service.pause()
        #expect(backend.volumes.last == 1.0)
    }

    @Test("Listening stats aggregate plays, duration, top tracks, artists, and sources")
    @MainActor
    func listeningStatsAggregation() throws {
        let schema = Schema([
            FavoriteTrackRecord.self,
            PlayHistoryRecord.self,
            UserPlaylistRecord.self,
            PlaybackStateRecord.self
        ])
        let container = try ModelContainer(for: schema, configurations: [ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)])
        let store = LibraryStore(modelContext: container.mainContext)

        let t1 = Track(id: "1", sourceId: "mf", sourceKind: .plugin, title: "Hit One", artist: "Jay")
        let t2 = Track(id: "2", sourceId: "local", sourceKind: .local, title: "Acoustic", artist: "Jay")
        let t3 = Track(id: "3", sourceId: "wd", sourceKind: .webdav, title: "Solo", artist: "Eason")

        store.recordPlay(t1)
        store.recordPlay(t1)
        store.recordListenDuration(240, for: t1)
        store.recordPlay(t2)
        store.recordListenDuration(120, for: t2)
        store.recordPlay(t3)
        store.recordListenDuration(60, for: t3)

        let stats = store.computeListeningStats()
        #expect(stats.totalPlays == 4)
        #expect(stats.uniqueTrackCount == 3)
        #expect(abs(stats.totalListenSeconds - 420) < 0.1)
        #expect(stats.topTracks.first?.track.id == "1")
        #expect(stats.topTracks.first?.playCount == 2)
        #expect(stats.topArtists.first?.artist == "Jay")
        #expect(stats.topArtists.first?.playCount == 3)
        #expect(stats.sourceCounts[.plugin] == 2)
        #expect(stats.sourceCounts[.local] == 1)
        #expect(stats.sourceCounts[.webdav] == 1)
    }
}
