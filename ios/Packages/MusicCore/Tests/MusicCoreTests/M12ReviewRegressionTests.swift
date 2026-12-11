import Foundation
import SwiftData
import Testing
@testable import MusicCore

@Suite("M12 Pro Review Regression Tests")
struct M12ReviewRegressionTests {
    @MainActor
    private final class MockBackend: AudioPlayerBackend {
        var onTimeUpdate: (@MainActor (TimeInterval) -> Void)?
        var onDurationUpdate: (@MainActor (TimeInterval) -> Void)?
        var onDidPlayToEnd: (@MainActor () -> Void)?
        var onPlaybackFailed: (@MainActor (String) -> Void)?
        var onRemoteCommand: (@MainActor (RemotePlaybackCommand) -> Void)?
        var loadedURLs: [URL] = []
        var pauseCount = 0

        func load(source: ResolvedMediaSource) { loadedURLs.append(source.url) }
        func play() {}
        func pause() { pauseCount += 1 }
        func seek(to time: TimeInterval) {}
        func updateNowPlaying(track: Track, elapsed: TimeInterval, duration: TimeInterval, rate: Float) {}
    }

    private func makeTempDir() -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("MusicCore-M12Reg-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private func makeTrack(id: String, sourceId: String, title: String, artist: String, duration: TimeInterval? = 210) -> Track {
        Track(
            id: id,
            sourceId: sourceId,
            sourceKind: .plugin,
            platformCode: .tx,
            title: title,
            artist: artist,
            duration: duration
        )
    }

    @Test("DNS rebinding Host/Origin checks, UTF-8 NAME_MAX, ellipsis filenames, and smuggling flags")
    func wifiTransferSecurityHardening() {
        #expect(WiFiTransferPolicy.isAllowedHostHeader("192.168.1.25:8088", expectedPort: 8088))
        #expect(WiFiTransferPolicy.isAllowedHostHeader("[fe80::1]:8088", expectedPort: 8088))
        #expect(!WiFiTransferPolicy.isAllowedHostHeader("rebind.attacker.com:8088", expectedPort: 8088))
        #expect(!WiFiTransferPolicy.isAllowedHostHeader("192.168.1.25:9999", expectedPort: 8088))
        #expect(!WiFiTransferPolicy.isAllowedHostHeader(nil, expectedPort: 8088))

        #expect(WiFiTransferPolicy.isAllowedOriginAndFetchSite(origin: "http://192.168.1.25:8088", secFetchSite: "same-origin"))
        #expect(!WiFiTransferPolicy.isAllowedOriginAndFetchSite(origin: "https://evil.example", secFetchSite: "same-origin"))
        #expect(!WiFiTransferPolicy.isAllowedOriginAndFetchSite(origin: nil, secFetchSite: "cross-site"))

        // Ellipsis filename allowed; >255 UTF-8 byte CJK filename rejected
        #expect(WiFiTransferPolicy.sanitizeFileName("Wait....mp3") == "Wait....mp3")
        let longCJK = String(repeating: "歌", count: 86) + ".mp3" // 86*3 + 4 = 262 UTF-8 bytes
        #expect(WiFiTransferPolicy.sanitizeFileName(longCJK) == nil)

        // Smuggling / duplicate Content-Length detection
        let smuggled = "POST /upload HTTP/1.1\r\nHost: 192.168.1.2:8088\r\nTransfer-Encoding: chunked\r\nContent-Length: 5\r\nContent-Length: 10\r\n\r\nhello"
        let head = WiFiHTTPRequestHead.parse(from: Data(smuggled.utf8))
        #expect(head?.hasTransferEncoding == true)
        #expect(head?.hasDuplicateContentLength == true)
    }

    @MainActor
    @Test("LibraryStore.replaceTrack migrates PlayHistoryRecord, DailyListenRecord, and LyricOverrideStore")
    func replaceTrackMigratesHistoryDailyStatsAndLyrics() throws {
        let dir = makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let schema = Schema([
            FavoriteTrackRecord.self,
            PlayHistoryRecord.self,
            DailyListenRecord.self,
            UserPlaylistRecord.self,
            PlaybackStateRecord.self
        ])
        let container = try ModelContainer(for: schema, configurations: [ModelConfiguration(isStoredInMemoryOnly: true)])
        let store = LibraryStore(modelContext: container.mainContext)
        let lyricStore = LyricOverrideStore(directory: dir.appendingPathComponent("lyrics"))

        let oldTrack = makeTrack(id: "old", sourceId: "src.dead", title: "青花瓷", artist: "周杰伦")
        let newTrack = makeTrack(id: "new", sourceId: "src.live", title: "青花瓷", artist: "周杰伦")

        store.recordPlay(oldTrack)
        store.recordListenDuration(120, for: oldTrack)
        store.recordPlay(newTrack)
        store.recordListenDuration(80, for: newTrack)
        _ = try lyricStore.saveLyric("[00:01.00]素胚勾勒出青花", for: oldTrack)

        let changed = store.replaceTrack(oldTrack, with: newTrack)
        lyricStore.migrateLyric(from: oldTrack, to: newTrack)

        #expect(changed >= 1)
        #expect(store.playHistory.count == 1)
        #expect(store.playHistory.first?.id == "new")

        let stats7d = store.computeListeningStats(period: .last7Days)
        #expect(stats7d.totalPlays == 2)
        #expect(Int(stats7d.totalListenSeconds.rounded()) == 200)
        #expect(stats7d.topTracks.count == 1)
        #expect(stats7d.topTracks.first?.track.id == "new")

        #expect(!lyricStore.hasCustomLyric(for: oldTrack))
        #expect(lyricStore.hasCustomLyric(for: newTrack))
    }

    @MainActor
    @Test("AudioPlayerService.replaceTrack reloads active track and deduplicates queue collisions")
    func playerReplaceTrackReloadsAndDeduplicates() {
        let backend = MockBackend()
        let service = AudioPlayerService(
            backend: backend,
            playbackResolver: PlaybackResolver(),
            originProviderLookup: { _ in nil },
            resolversProvider: { [] },
            localMediaLookup: { track, quality in
                ResolvedMediaSource(
                    url: URL(string: "https://example.com/\(track.sourceId)/\(track.id).mp3")!,
                    quality: quality,
                    resolverId: "mock"
                )
            }
        )

        let oldTrack = makeTrack(id: "old", sourceId: "dead", title: "Song", artist: "Singer")
        let newTrack = makeTrack(id: "new", sourceId: "live", title: "Song", artist: "Singer")
        let other = makeTrack(id: "x", sourceId: "live", title: "Other", artist: "Singer")

        service.play(tracks: [oldTrack, newTrack, other], startIndex: 0)
        #expect(backend.loadedURLs.last?.absoluteString == "https://example.com/dead/old.mp3")

        service.replaceTrack(oldTrack, with: newTrack)
        #expect(service.queue.map(\.id) == ["new", "x"])
        #expect(service.currentIndex == 0)
        #expect(backend.loadedURLs.last?.absoluteString == "https://example.com/live/new.mp3")
    }

    @MainActor
    @Test("Filename parser preserves dotted titles, duplicate clustering is deterministic, and full-width artist delimiter matches")
    func edgeCasesRegression() {
        let parsed = FilenameMetadataParser.parse(filename: "The Killers - Mr. Brightside")
        #expect(parsed == ParsedFilenameMetadata(title: "Mr. Brightside", artist: "The Killers", album: nil))

        let a = makeTrack(id: "1", sourceId: "s1", title: "Track", artist: "Artist", duration: 240)
        let b = makeTrack(id: "2", sourceId: "s2", title: "Track", artist: "Artist", duration: 40)
        let c = makeTrack(id: "3", sourceId: "s3", title: "Track", artist: "Artist", duration: nil)
        let run1 = LibraryDuplicateScanner.scan(favorites: [a, b, c], playlists: [])
        let run2 = LibraryDuplicateScanner.scan(favorites: [c, b, a], playlists: [])
        #expect(run1.map(\.id) == run2.map(\.id))

        let dir = makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let curation = TrackCurationStore(directory: dir)
        curation.setArtistSkippedInShuffle(true, artist: "Jay")
        let fullWidthCollab = makeTrack(id: "9", sourceId: "s1", title: "Duet", artist: "Alice ＆ Jay")
        #expect(curation.isExcludedFromShuffle(fullWidthCollab))

        curation.addTag("Chill", to: a)
        #expect(curation.renameTag(from: "Chill", to: "Chill") == 0)
    }
}
