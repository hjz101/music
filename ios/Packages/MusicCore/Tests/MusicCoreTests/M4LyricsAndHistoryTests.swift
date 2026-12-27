import Foundation
import SwiftData
import Testing
@testable import MusicCore

private final class M4MockBackend: AudioPlayerBackend {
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

@Suite("M4 Lyrics & Play History Tests")
struct M4LyricsAndHistoryTests {
    @Test("LRCParser falls back to unsynced plain-text lines and strips metadata tags")
    func parsesUnsyncedPlainTextLyrics() {
        let raw = """
        [ti:Demo Song]
        [ar:Demo Artist]
        First line of plain text
        
        Second line of plain text
        """
        let doc = LRCParser.parse(lyric: raw)
        #expect(doc.isSynced == false)
        #expect(doc.lines.map(\.text) == ["First line of plain text", "Second line of plain text"])
        #expect(doc.activeLineIndex(at: 10) == nil)
    }

    @Test("Synced lyric activeLineIndex honors extraOffsetSeconds")
    func syncedLyricsHonorExtraOffset() {
        let raw = """
        [00:10.00]Line A
        [00:20.00]Line B
        """
        let doc = LRCParser.parse(lyric: raw)
        #expect(doc.isSynced == true)
        #expect(doc.activeLineIndex(at: 19.0, extraOffsetSeconds: 0) == 0)
        #expect(doc.activeLineIndex(at: 19.0, extraOffsetSeconds: 1.5) == 1)
        #expect(doc.activeLineIndex(at: 11.0, extraOffsetSeconds: -2.0) == nil)
    }

    @Test("LocalLibraryManager reads sibling .lrc lyrics file")
    func readsSiblingLrcFile() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("m4-lrc-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let audioURL = dir.appendingPathComponent("track.mp3")
        let lrcURL = dir.appendingPathComponent("track.lrc")
        try Data([0x49, 0x44, 0x33]).write(to: audioURL)
        try "[00:05.00]Hello Sibling LRC".write(to: lrcURL, atomically: true, encoding: .utf8)

        let doc = await LocalLibraryManager.readEmbeddedOrSiblingLyrics(from: audioURL)
        #expect(doc?.isSynced == true)
        #expect(doc?.lines.first?.text == "Hello Sibling LRC")
    }

    @Test("Play history deduplicates, orders most-recent first, strips tokens, and clears")
    @MainActor
    func playHistoryCRUDAndSanitization() throws {
        let schema = Schema([
            FavoriteTrackRecord.self,
            UserPlaylistRecord.self,
            PlaybackStateRecord.self,
            PlayHistoryRecord.self
        ])
        let container = try ModelContainer(for: schema, configurations: [ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)])
        let store = LibraryStore(modelContext: container.mainContext)

        let t1 = Track(
            id: "1",
            sourceId: "sub1",
            sourceKind: .opensubsonic,
            title: "First",
            artist: "A",
            artworkURL: URL(string: "https://nas.example/rest/getCoverArt?id=1&t=secretToken&s=salt123")
        )
        let t2 = Track(id: "2", sourceId: "local", sourceKind: .local, title: "Second", artist: "B")

        var favoriteUpdates = 0
        store.onFavoritesChanged = { favoriteUpdates += 1 }
        let now = Date()
        store.recordPlay(t1, at: now.addingTimeInterval(-60))
        store.recordPlay(t2, at: now.addingTimeInterval(-30))
        store.recordPlay(t1, at: now)

        #expect(store.playHistory.count == 2)
        #expect(store.playHistory[0].id == "1")
        #expect(store.playHistory[1].id == "2")
        #expect(store.playHistory[0].artworkURL?.absoluteString.contains("secretToken") != true)

        store.removeFromPlayHistory(t2)
        #expect(store.playHistory.count == 1)

        store.clearPlayHistory()
        #expect(store.playHistory.isEmpty)
        #expect(favoriteUpdates == 0)
        store.toggleFavorite(t2)
        #expect(favoriteUpdates == 1)
    }

    @Test("AudioPlayerService invokes onTrackStarted and localLyricsLookup for local tracks")
    @MainActor
    func playerServiceHooksHistoryAndLocalLyrics() async throws {
        let backend = M4MockBackend()
        var startedIds: [String] = []
        let expectedDoc = LyricDocument(lines: [LyricLine(id: 0, time: 1, text: "Embedded")], isSynced: true)

        let service = AudioPlayerService(
            backend: backend,
            originProviderLookup: { _ in nil },
            resolversProvider: { [] },
            localMediaLookup: { track, quality in
                ResolvedMediaSource(
                    url: URL(fileURLWithPath: "/tmp/\(track.id).mp3"),
                    quality: quality,
                    isLocalFile: true,
                    resolverId: "local"
                )
            },
            localLyricsLookup: { _, _ in expectedDoc },
            onTrackStarted: { track in startedIds.append(track.id) }
        )

        let track = Track(id: "loc-1", sourceId: "local", sourceKind: .local, title: "Local", artist: "Artist")
        service.play(tracks: [track], startIndex: 0)

        let deadline = ContinuousClock.now + .seconds(12)
        while service.lyrics == nil && ContinuousClock.now < deadline {
            try await Task.sleep(nanoseconds: 20_000_000)
        }

        #expect(startedIds == ["loc-1"])
        #expect(service.lyrics == expectedDoc)
    }
}
