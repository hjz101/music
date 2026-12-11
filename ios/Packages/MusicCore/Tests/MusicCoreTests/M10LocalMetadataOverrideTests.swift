import Foundation
import SwiftData
import Testing
@testable import MusicCore

@Suite("M10.1 Local Track Metadata & Cover Override")
struct M10LocalMetadataOverrideTests {
    @MainActor
    private final class StubBackend: AudioPlayerBackend {
        var onTimeUpdate: (@MainActor (TimeInterval) -> Void)?
        var onDurationUpdate: (@MainActor (TimeInterval) -> Void)?
        var onDidPlayToEnd: (@MainActor () -> Void)?
        var onPlaybackFailed: (@MainActor (String) -> Void)?
        var onRemoteCommand: (@MainActor (RemotePlaybackCommand) -> Void)?

        var nowPlayingTitles: [String] = []
        var pauseCount = 0

        func load(source: ResolvedMediaSource) {}
        func play() {}
        func pause() { pauseCount += 1 }
        func seek(to time: TimeInterval) {}
        func updateNowPlaying(track: Track, elapsed: TimeInterval, duration: TimeInterval, rate: Float) {
            nowPlayingTitles.append(track.title)
        }
    }

    @Test("Save, persist, apply, clear cover, and remove local metadata overrides cleanly")
    func persistenceAndLifecycle() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("m10-meta-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = LocalMetadataOverrideStore(directory: dir)
        let localTrack = Track(
            id: "loc-01",
            sourceId: "local.single",
            sourceKind: .local,
            title: "Track_01_garbled",
            artist: "未知歌手",
            album: nil,
            artworkURL: nil,
            duration: 215,
            rawPayload: ["localKind": .string("single")]
        )
        let pluginTrack = Track(
            id: "p-01",
            sourceId: "mf-qq",
            sourceKind: .plugin,
            title: "Online",
            artist: "Singer"
        )

        // Rejects non-local tracks
        #expect(throws: LocalMetadataOverrideError.nonLocalTrack) {
            _ = try store.saveOverride(title: "Hack", artist: nil, album: nil, for: pluginTrack)
        }
        #expect(throws: LocalMetadataOverrideError.invalidArtworkData) {
            _ = try store.saveOverride(title: "Ok", artist: nil, album: nil, artworkJPEGData: Data(), for: localTrack)
        }

        // Save title, artist, album, and JPEG cover
        let fakeJPEG = Data([0xFF, 0xD8, 0xFF, 0xE0, 0x00, 0x10])
        let saved = try store.saveOverride(
            title: "七里香 (无损)",
            artist: "周杰伦",
            album: "七里香",
            artworkJPEGData: fakeJPEG,
            for: localTrack
        )
        #expect(saved.title == "七里香 (无损)")
        #expect(saved.artworkFileName != nil)
        #expect(LocalMetadataOverrideStore.isSafeArtworkFileName(saved.artworkFileName!))
        #expect(!LocalMetadataOverrideStore.isSafeArtworkFileName("../escape.jpg"))

        // Reload from disk in fresh instance
        let reloaded = LocalMetadataOverrideStore(directory: dir)
        let applied = reloaded.applyOverride(to: localTrack)
        #expect(applied.title == "七里香 (无损)")
        #expect(applied.artist == "周杰伦")
        #expect(applied.album == "七里香")
        #expect(applied.duration == 215)
        #expect(applied.rawPayload?["localKind"] == .string("single"))
        let coverURL = try #require(applied.artworkURL)
        #expect(FileManager.default.fileExists(atPath: coverURL.path))

        // Clear custom cover deletes disk file while preserving text overrides
        _ = try reloaded.saveOverride(
            title: "七里香 (无损)",
            artist: "周杰伦",
            album: "七里香",
            clearCustomArtwork: true,
            for: localTrack
        )
        #expect(!FileManager.default.fileExists(atPath: coverURL.path))
        let withoutCover = reloaded.applyOverride(to: localTrack)
        #expect(withoutCover.title == "七里香 (无损)")
        #expect(withoutCover.artworkURL == nil)

        // Remove override restores base track
        reloaded.removeOverride(for: localTrack)
        #expect(!reloaded.hasOverride(for: localTrack))
        #expect(reloaded.applyOverride(to: localTrack) == localTrack)
    }

    @Test("updateTrackMetadata updates queue, favorites, and playlists without interrupting playback")
    @MainActor
    func metadataPropagatesAcrossPlayerAndLibrary() throws {
        let schema = Schema([
            FavoriteTrackRecord.self,
            PlayHistoryRecord.self,
            UserPlaylistRecord.self,
            PlaybackStateRecord.self
        ])
        let container = try ModelContainer(
            for: schema,
            configurations: [ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)]
        )
        let libraryStore = LibraryStore(modelContext: ModelContext(container))
        let backend = StubBackend()
        let player = AudioPlayerService(
            backend: backend,
            originProviderLookup: { _ in nil },
            resolversProvider: { [] },
            localMediaLookup: { track, _ in
                ResolvedMediaSource(
                    url: URL(fileURLWithPath: "/tmp/\(track.id).flac"),
                    quality: .flac,
                    isLocalFile: true,
                    resolverId: "local"
                )
            }
        )

        let original = Track(id: "loc-9", sourceId: "local.single", sourceKind: .local, title: "01.flac", artist: "未知歌手")
        libraryStore.toggleFavorite(original)
        libraryStore.importPlaylist(name: "无损精选", tracks: [original])
        player.play(tracks: [original], startIndex: 0)
        #expect(player.status == .playing)
        let pausesBefore = backend.pauseCount

        let updated = Track(id: "loc-9", sourceId: "local.single", sourceKind: .local, title: "晴天", artist: "周杰伦", album: "叶惠美")
        player.updateTrackMetadata(updated)
        libraryStore.updateTrackMetadata(updated)

        #expect(player.status == .playing)
        #expect(backend.pauseCount == pausesBefore)
        #expect(player.currentTrack?.title == "晴天")
        #expect(backend.nowPlayingTitles.last == "晴天")
        #expect(libraryStore.favorites.first?.title == "晴天")
        #expect(libraryStore.playlists.first?.decodedTracks().first?.artist == "周杰伦")
    }
}
