import Foundation
import SwiftData
import Testing
@testable import MusicCore

@Suite("M10 Pro Review Regression Tests")
struct M10ReviewRegressionTests {
    @Test("DailyListenRecord keeps last7Days and last30Days counts strictly inside each window")
    @MainActor
    func periodStatsDoNotLeakOlderCumulativePlays() throws {
        let schema = Schema([
            FavoriteTrackRecord.self,
            PlayHistoryRecord.self,
            DailyListenRecord.self,
            UserPlaylistRecord.self,
            PlaybackStateRecord.self
        ])
        let container = try ModelContainer(
            for: schema,
            configurations: [ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)]
        )
        let store = LibraryStore(modelContext: ModelContext(container))

        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let track = Track(id: "t1", sourceId: "mf-qq", sourceKind: .plugin, title: "晴天", artist: "周杰伦", duration: 240)

        // 5 plays 60 days ago (outside 7d and 30d windows) + 600s listen time
        for _ in 0..<5 {
            store.recordPlay(track, at: now.addingTimeInterval(-60 * 24 * 3600))
        }
        store.recordListenDuration(600, for: track, at: now.addingTimeInterval(-60 * 24 * 3600))

        // 2 plays 15 days ago (inside 30d, outside 7d) + 300s listen time
        for _ in 0..<2 {
            store.recordPlay(track, at: now.addingTimeInterval(-15 * 24 * 3600))
        }
        store.recordListenDuration(300, for: track, at: now.addingTimeInterval(-15 * 24 * 3600))

        // 1 play today (inside 7d and 30d) + 120s listen time
        store.recordPlay(track, at: now)
        store.recordListenDuration(120, for: track, at: now)

        let stats7 = store.computeListeningStats(period: .last7Days, now: now)
        #expect(stats7.totalPlays == 1)
        #expect(abs(stats7.totalListenSeconds - 120) < 0.01)

        let stats30 = store.computeListeningStats(period: .last30Days, now: now)
        #expect(stats30.totalPlays == 3)
        #expect(abs(stats30.totalListenSeconds - 420) < 0.01)

        let statsAll = store.computeListeningStats(period: .allTime, now: now)
        #expect(statsAll.totalPlays == 8)
        #expect(abs(statsAll.totalListenSeconds - 1020) < 0.01)

        // updateTrackMetadata bumps historyRevision and updates DailyListenRecord track metadata
        let revBefore = store.historyRevision
        let renamed = Track(id: "t1", sourceId: "mf-qq", sourceKind: .plugin, title: "晴天 (Remastered)", artist: "周杰伦", duration: 240)
        store.updateTrackMetadata(renamed)
        #expect(store.historyRevision > revBefore)
        #expect(store.computeListeningStats(period: .last7Days, now: now).topTracks.first?.track.title == "晴天 (Remastered)")
    }

    @Test("LocalMetadataOverrideStore can explicitly clear embedded album, generates unique UUID cover names, and prunes by sourceId")
    func clearAlbumUUIDCoversAndSourcePruning() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("m10-rev-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = LocalMetadataOverrideStore(directory: dir)
        let embedded = Track(
            id: "f1::song.flac",
            sourceId: "local.folder.f1",
            sourceKind: .local,
            title: "Song",
            artist: "Artist",
            album: "Embedded Album"
        )

        // Explicitly clearing embedded album via "" yields nil album on applyOverride
        _ = try store.saveOverride(title: nil, artist: nil, album: "", for: embedded)
        let cleared = store.applyOverride(to: embedded)
        #expect(cleared.album == nil)
        #expect(cleared.title == "Song")

        // Two rapid cover saves produce distinct unique filenames and delete old file
        let jpeg1 = Data([0xFF, 0xD8, 0xFF, 0xE0, 0x01])
        let jpeg2 = Data([0xFF, 0xD8, 0xFF, 0xE0, 0x02])
        let first = try store.saveOverride(title: nil, artist: nil, album: nil, artworkJPEGData: jpeg1, for: embedded)
        let second = try store.saveOverride(title: nil, artist: nil, album: nil, artworkJPEGData: jpeg2, for: embedded)
        #expect(first.artworkFileName != second.artworkFileName)
        if let f1 = first.artworkFileName {
            #expect(!FileManager.default.fileExists(atPath: dir.appendingPathComponent(f1).path))
        }

        // Source-prefix pruning removes deleted folder tracks while preserving valid ones
        let kept = Track(id: "f1::kept.flac", sourceId: "local.folder.f1", sourceKind: .local, title: "Kept", artist: "A")
        _ = try store.saveOverride(title: "Kept Custom", artist: nil, album: nil, for: kept)
        store.pruneOverrides(forSourceId: "local.folder.f1", keepingTrackIds: ["f1::kept.flac"])
        #expect(!store.hasOverride(for: embedded))
        #expect(store.hasOverride(for: kept))

        // removeOverrides(forSourceId:) cleans entire folder
        store.removeOverrides(forSourceId: "local.folder.f1")
        #expect(!store.hasOverride(for: kept))
    }

    @Test("LibraryBackupService strips sandbox file:// artworkURLs while keeping https artworkURLs")
    @MainActor
    func backupStripsLocalFileArtworkURLs() throws {
        let schema = Schema([
            InstalledPluginRecord.self,
            PluginSubscriptionRecord.self,
            FavoriteTrackRecord.self,
            PlayHistoryRecord.self,
            UserPlaylistRecord.self,
            PlaybackStateRecord.self,
            RemoteSourceRecord.self
        ])
        let container = try ModelContainer(
            for: schema,
            configurations: [ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)]
        )
        let ctx = ModelContext(container)
        let lib = LibraryStore(modelContext: ctx)
        let secrets = InMemorySecretStore()
        let pm = PluginManager(
            modelContext: ctx,
            pluginsDirectory: FileManager.default.temporaryDirectory.appendingPathComponent("m10-pm-\(UUID().uuidString)"),
            secretStore: secrets
        )
        let rm = RemoteLibraryManager(modelContext: ctx, secretStore: secrets)

        let localFav = Track(
            id: "loc-1",
            sourceId: "local.single",
            sourceKind: .local,
            title: "Local",
            artist: "A",
            artworkURL: URL(fileURLWithPath: "/var/mobile/Containers/Data/Application/UUID/Library/Application Support/LocalMetadataOverrides/cover-abc.jpg")
        )
        let onlineFav = Track(
            id: "on-1",
            sourceId: "mf-qq",
            sourceKind: .plugin,
            title: "Online",
            artist: "B",
            artworkURL: URL(string: "https://cdn.example.com/cover.jpg")
        )
        lib.toggleFavorite(localFav)
        lib.toggleFavorite(onlineFav)

        let payload = LibraryBackupService.exportPayload(
            libraryStore: lib,
            pluginManager: pm,
            remoteLibraryManager: rm
        )
        let exportedLocal = try #require(payload.favorites.first(where: { $0.id == "loc-1" }))
        let exportedOnline = try #require(payload.favorites.first(where: { $0.id == "on-1" }))
        #expect(exportedLocal.artworkURL == nil)
        #expect(exportedOnline.artworkURL?.absoluteString == "https://cdn.example.com/cover.jpg")
    }

    @Test("EntityDetailAggregator filters homonymous albums by secondaryArtist and excludes unrelated artist albums")
    func homonymousAlbumAndRelatedAlbumFiltering() {
        let greatestByA = Track(id: "1", sourceId: "mf", sourceKind: .plugin, title: "Hit A", artist: "Artist A", album: "Greatest Hits")
        let greatestByB = Track(id: "2", sourceId: "mf", sourceKind: .plugin, title: "Hit B", artist: "Artist B", album: "Greatest Hits")
        let otherAlbumByB = Track(id: "3", sourceId: "mf", sourceKind: .plugin, title: "Song B", artist: "Artist B", album: "Other Album")

        let albumQuery = MusicEntityQuery(kind: .album, name: "Greatest Hits", secondaryArtist: "Artist A")
        let matched = EntityDetailAggregator.matchLocalLibrary(
            query: albumQuery,
            favorites: [greatestByA, greatestByB],
            localTracks: [],
            playlists: [],
            playHistory: []
        )
        #expect(matched.map(\.id) == ["1"])

        // extractAlbums for Artist A must not leak Artist B's albums
        let albums = EntityDetailAggregator.extractAlbums(
            from: [greatestByA, greatestByB, otherAlbumByB],
            artistName: "Artist A"
        )
        #expect(albums.map(\.name) == ["Greatest Hits"])
    }
}
