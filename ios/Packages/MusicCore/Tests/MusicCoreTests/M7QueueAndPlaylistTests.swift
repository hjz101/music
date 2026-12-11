import Foundation
import SwiftData
import Testing
@testable import MusicCore

@MainActor
private final class M7QueueMockBackend: AudioPlayerBackend {
    var onTimeUpdate: (@MainActor @Sendable (TimeInterval) -> Void)?
    var onDurationUpdate: (@MainActor @Sendable (TimeInterval) -> Void)?
    var onDidPlayToEnd: (@MainActor @Sendable () -> Void)?
    var onPlaybackFailed: (@MainActor @Sendable (String) -> Void)?
    var onRemoteCommand: (@MainActor @Sendable (RemotePlaybackCommand) -> Void)?

    func load(source: ResolvedMediaSource) {}
    func load(source: ResolvedMediaSource, cacheKey: String?) {}
    func play() {}
    func pause() {}
    func seek(to time: TimeInterval) {}
    func updateNowPlaying(track: Track, elapsed: TimeInterval, duration: TimeInterval, rate: Float) {}
}

@Suite("M7.3 Queue Dedup, Batch EnqueueNext & Playlist Reorder Tests")
struct M7QueueAndPlaylistTests {
    @Test("enqueueNext batch inserts in order after currentIndex and starts playback if queue was empty")
    @MainActor
    func batchEnqueueNextOrder() {
        let backend = M7QueueMockBackend()
        let t1 = Track(id: "1", sourceId: "local.single", sourceKind: .local, title: "A", artist: "X")
        let t2 = Track(id: "2", sourceId: "local.single", sourceKind: .local, title: "B", artist: "X")
        let t3 = Track(id: "3", sourceId: "local.single", sourceKind: .local, title: "C", artist: "X")
        let t4 = Track(id: "4", sourceId: "local.single", sourceKind: .local, title: "D", artist: "X")

        let player = AudioPlayerService(
            backend: backend,
            originProviderLookup: { _ in nil },
            resolversProvider: { [] },
            localMediaLookup: { t, _ in
                ResolvedMediaSource(url: URL(fileURLWithPath: "/tmp/\(t.id).flac"), quality: .flac, resolverId: "local")
            }
        )

        // Empty queue starts playing batch
        player.enqueueNext([t1, t4])
        #expect(player.queue.map(\.id) == ["1", "4"])
        #expect(player.currentIndex == 0)

        // Non-empty queue inserts right after currentIndex (0) preserving order
        player.enqueueNext([t2, t3])
        #expect(player.queue.map(\.id) == ["1", "2", "3", "4"])
        #expect(player.queueEntryIds.count == 4)
        #expect(player.currentIndex == 0)
    }

    @Test("deduplicateQueue removes duplicates while keeping active playing track slot")
    @MainActor
    func deduplicateQueuePreservesActiveTrack() {
        let backend = M7QueueMockBackend()
        let t1 = Track(id: "1", sourceId: "p1", sourceKind: .plugin, title: "A", artist: "X")
        let t2 = Track(id: "2", sourceId: "p1", sourceKind: .plugin, title: "B", artist: "X")
        let t3 = Track(id: "3", sourceId: "p1", sourceKind: .plugin, title: "C", artist: "X")

        let player = AudioPlayerService(
            backend: backend,
            originProviderLookup: { _ in nil },
            resolversProvider: { [] },
            localMediaLookup: { t, _ in
                ResolvedMediaSource(url: URL(fileURLWithPath: "/tmp/\(t.id).flac"), quality: .flac, resolverId: "local")
            }
        )

        // Queue: [t1, t2, t1(active), t3, t2]
        player.play(tracks: [t1, t2, t1, t3, t2], startIndex: 2)
        #expect(player.currentIndex == 2)
        let activeEntryId = player.queueEntryIds[2]

        let removed = player.deduplicateQueue()
        #expect(removed == 2)
        #expect(player.queue.map(\.id) == ["2", "1", "3"])
        #expect(player.currentIndex == 1)
        #expect(player.currentTrack?.id == "1")
        #expect(player.queueEntryIds[1] == activeEntryId)
        #expect(player.deduplicateQueue() == 0)
    }

    @Test("LibraryStore.moveTracks persists drag-reordered playlist order")
    @MainActor
    func playlistMoveTracksPersistsOrder() throws {
        let schema = Schema([
            FavoriteTrackRecord.self,
            PlayHistoryRecord.self,
            UserPlaylistRecord.self,
            PlaybackStateRecord.self
        ])
        let container = try ModelContainer(for: schema, configurations: [ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)])
        let store = LibraryStore(modelContext: container.mainContext)

        let tracks = (1...4).map {
            Track(id: "t\($0)", sourceId: "p1", sourceKind: .plugin, title: "Song \($0)", artist: "Artist")
        }
        store.importPlaylist(name: "OrderTest", tracks: tracks)
        let pid = try #require(store.playlists.first?.playlistId)

        // Move first item (index 0) after index 2 (destination 3) -> [t2, t3, t1, t4]
        store.moveTracks(fromOffsets: IndexSet(integer: 0), toOffset: 3, inPlaylist: pid)
        let afterDown = store.playlists.first?.decodedTracks().map(\.id)
        #expect(afterDown == ["t2", "t3", "t1", "t4"])

        // Move last item (index 3) to top (destination 0) -> [t4, t2, t3, t1]
        store.moveTracks(fromOffsets: IndexSet(integer: 3), toOffset: 0, inPlaylist: pid)
        let afterUp = store.playlists.first?.decodedTracks().map(\.id)
        #expect(afterUp == ["t4", "t2", "t3", "t1"])
    }
}
