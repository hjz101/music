import Foundation
import SwiftData
import Testing
@testable import MusicCore

@Suite("M12.1–M12.2 Track Curation, Shuffle Blacklist & Backup")
struct M12CurationTests {
    @MainActor
    private final class MockBackend: AudioPlayerBackend {
        var onTimeUpdate: (@MainActor (TimeInterval) -> Void)?
        var onDurationUpdate: (@MainActor (TimeInterval) -> Void)?
        var onDidPlayToEnd: (@MainActor () -> Void)?
        var onPlaybackFailed: (@MainActor (String) -> Void)?
        var onRemoteCommand: (@MainActor (RemotePlaybackCommand) -> Void)?
        func load(source: ResolvedMediaSource) {}
        func play() {}
        func pause() {}
        func seek(to time: TimeInterval) {}
        func updateNowPlaying(track: Track, elapsed: TimeInterval, duration: TimeInterval, rate: Float) {}
    }

    private func makeTempDir() -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("MusicCore-M12Curation-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private func makeTrack(id: String, sourceId: String = "src.a", title: String, artist: String) -> Track {
        Track(
            id: id,
            sourceId: sourceId,
            sourceKind: .plugin,
            platformCode: .tx,
            title: title,
            artist: artist,
            duration: 210
        )
    }

    @MainActor
    @Test("Custom tags normalize, deduplicate, rename, delete, and intersect")
    func tagsAndIntersection() {
        let dir = makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = TrackCurationStore(directory: dir)
        let t1 = makeTrack(id: "1", title: "Run", artist: "Artist A")
        let t2 = makeTrack(id: "2", title: "Night Run", artist: "Artist B")
        let t3 = makeTrack(id: "3", title: "Sleep", artist: "Artist C")

        #expect(store.addTag("  跑步  ", to: t1))
        #expect(!store.addTag("跑步", to: t1))
        #expect(store.addTag("Night", to: t1))
        #expect(store.addTag("NIGHT", to: t2))
        #expect(store.addTag("跑步", to: t2))
        #expect(store.addTag("Night", to: t3))

        let intersection = store.tracksMatchingAllTags(["跑步", "night"], in: [t1, t2, t3, t1])
        #expect(intersection.map(\.id) == ["1", "2"])

        let renamed = store.renameTag(from: "night", to: "深夜")
        #expect(renamed == 3)
        #expect(store.tags(for: t3) == ["深夜"])

        // Reload from disk verifies persistence
        let reloaded = TrackCurationStore(directory: dir)
        #expect(reloaded.tags(for: t1) == ["跑步", "深夜"])

        let deleted = reloaded.deleteTag("跑步")
        #expect(deleted == 2)
        #expect(reloaded.tracksMatchingAllTags(["跑步"], in: [t1, t2, t3]).isEmpty)
    }

    @MainActor
    @Test("Ratings clamp 1..5, clear on 0, and filter by minimum star")
    func ratingsBehavior() {
        let dir = makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = TrackCurationStore(directory: dir)
        let t1 = makeTrack(id: "1", title: "A", artist: "X")
        let t2 = makeTrack(id: "2", title: "B", artist: "Y")

        store.setRating(7, for: t1)
        #expect(store.rating(for: t1) == 5)
        store.setRating(3, for: t2)
        #expect(store.tracks(withMinRating: 4, in: [t1, t2]).map(\.id) == ["1"])

        store.setRating(0, for: t1)
        #expect(store.rating(for: t1) == 0)
        #expect(store.tracks(withMinRating: 4, in: [t1, t2]).isEmpty)
    }

    @MainActor
    @Test("Shuffle blacklist matches single tracks and multi-artist tokens, with safe fallback")
    func shuffleBlacklistAndPlayerIntegration() async {
        let dir = makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = TrackCurationStore(directory: dir)
        let current = makeTrack(id: "1", title: "Current", artist: "Good Artist")
        let skippedByTrack = makeTrack(id: "2", title: "Skip Me", artist: "Other Artist")
        let skippedByArtist = makeTrack(id: "3", title: "Collab", artist: "Good Artist feat. Blocked Singer")
        let allowed = makeTrack(id: "4", title: "Allowed", artist: "Nice Artist")

        store.setTrackSkippedInShuffle(true, for: skippedByTrack)
        store.setArtistSkippedInShuffle(true, artist: "blocked singer")

        #expect(store.isExcludedFromShuffle(skippedByTrack))
        #expect(store.isExcludedFromShuffle(skippedByArtist))
        #expect(!store.isExcludedFromShuffle(allowed))

        let backend = MockBackend()
        let service = AudioPlayerService(
            backend: backend,
            playbackResolver: PlaybackResolver(),
            originProviderLookup: { _ in nil },
            resolversProvider: { [] },
            localMediaLookup: { track, quality in
                ResolvedMediaSource(
                    url: URL(string: "https://example.com/\(track.id).mp3")!,
                    quality: quality,
                    resolverId: "mock"
                )
            }
        )
        service.shuffleExcludePredicate = { store.isExcludedFromShuffle($0) }
        service.playMode = .shuffle
        service.play(tracks: [current, skippedByTrack, skippedByArtist, allowed], startIndex: 0)

        for _ in 0..<12 {
            service.playTrackAt(index: 0)
            service.next()
            #expect(service.currentTrack?.id == "4")
        }

        // If all other tracks are blacklisted, shuffle still advances without deadlock.
        store.setTrackSkippedInShuffle(true, for: allowed)
        service.playTrackAt(index: 0)
        service.next()
        #expect(service.currentTrack?.id != "1")
    }

    @MainActor
    @Test("Backup service roundtrips curation metadata and LibraryStore.replaceTrack migrates without duplicates")
    func backupRoundtripAndReplaceTrack() throws {
        let dir = makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let schema = Schema([
            InstalledPluginRecord.self,
            PluginSubscriptionRecord.self,
            FavoriteTrackRecord.self,
            PlayHistoryRecord.self,
            DailyListenRecord.self,
            UserPlaylistRecord.self,
            PlaybackStateRecord.self,
            RemoteSourceRecord.self
        ])
        let container1 = try ModelContainer(for: schema, configurations: [ModelConfiguration(isStoredInMemoryOnly: true)])
        let lib1 = LibraryStore(modelContext: container1.mainContext)
        let plug1 = PluginManager(modelContext: container1.mainContext, pluginsDirectory: dir.appendingPathComponent("p1"), secretStore: InMemorySecretStore())
        let remote1 = RemoteLibraryManager(modelContext: container1.mainContext, secretStore: InMemorySecretStore())
        let curation1 = TrackCurationStore(directory: dir.appendingPathComponent("c1"))

        let oldTrack = makeTrack(id: "old", sourceId: "src.dead", title: "Song", artist: "Singer")
        let newTrack = makeTrack(id: "new", sourceId: "src.live", title: "Song", artist: "Singer")
        lib1.toggleFavorite(oldTrack)
        let pl = try #require(lib1.importPlaylist(name: "Mix", tracks: [oldTrack, newTrack]))
        curation1.addTag("精选", to: oldTrack)
        curation1.setRating(5, for: oldTrack)
        curation1.setArtistSkippedInShuffle(true, artist: "Noise")

        let json = try LibraryBackupService.exportJSON(
            libraryStore: lib1,
            pluginManager: plug1,
            remoteLibraryManager: remote1,
            curationStore: curation1
        )

        let container2 = try ModelContainer(for: schema, configurations: [ModelConfiguration(isStoredInMemoryOnly: true)])
        let lib2 = LibraryStore(modelContext: container2.mainContext)
        let plug2 = PluginManager(modelContext: container2.mainContext, pluginsDirectory: dir.appendingPathComponent("p2"), secretStore: InMemorySecretStore())
        let remote2 = RemoteLibraryManager(modelContext: container2.mainContext, secretStore: InMemorySecretStore())
        let curation2 = TrackCurationStore(directory: dir.appendingPathComponent("c2"))

        let summary = try LibraryBackupService.importJSON(
            json,
            libraryStore: lib2,
            pluginManager: plug2,
            remoteLibraryManager: remote2,
            curationStore: curation2
        )
        #expect(summary.curationMerge?.taggedTracksAdded == 1)
        #expect(summary.curationMerge?.ratingsAdded == 1)
        #expect(curation2.tags(for: oldTrack) == ["精选"])
        #expect(curation2.rating(for: oldTrack) == 5)
        #expect(curation2.isArtistSkippedInShuffle("noise"))

        // Replace oldTrack with newTrack across favorites & playlists (deduplicating playlist)
        let collectionsChanged = lib1.replaceTrack(oldTrack, with: newTrack)
        curation1.migrateTrack(from: oldTrack, to: newTrack)
        #expect(collectionsChanged == 2)
        #expect(!lib1.isFavorite(oldTrack))
        #expect(lib1.isFavorite(newTrack))
        let updatedTracks = lib1.playlists.first(where: { $0.playlistId == pl.playlistId })?.decodedTracks() ?? []
        #expect(updatedTracks.count == 1)
        #expect(updatedTracks.first?.id == "new")
        #expect(curation1.tags(for: newTrack) == ["精选"])
        #expect(curation1.rating(for: newTrack) == 5)
    }
}
