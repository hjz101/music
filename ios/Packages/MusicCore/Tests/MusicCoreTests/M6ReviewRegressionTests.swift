import Foundation
import SwiftData
import Testing
@testable import MusicCore

private final class M6RevMockHTTPClient: HTTPBridgeClient, @unchecked Sendable {
    func send(_ request: HTTPBridgeRequest) async throws -> HTTPBridgeResponse {
        HTTPBridgeResponse(statusCode: 200, headers: [:], body: "{}")
    }
}

@MainActor
private final class M6RevMockBackend: AudioPlayerBackend {
    var onTimeUpdate: (@MainActor @Sendable (TimeInterval) -> Void)?
    var onDurationUpdate: (@MainActor @Sendable (TimeInterval) -> Void)?
    var onDidPlayToEnd: (@MainActor @Sendable () -> Void)?
    var onPlaybackFailed: (@MainActor @Sendable (String) -> Void)?
    var onRemoteCommand: (@MainActor @Sendable (RemotePlaybackCommand) -> Void)?

    var seekCalls: [TimeInterval] = []
    var volumes: [Float] = []
    var playCalls: Int = 0

    func load(source: ResolvedMediaSource) {}
    func load(source: ResolvedMediaSource, cacheKey: String?) {}
    func play() { playCalls += 1 }
    func pause() {}
    func seek(to time: TimeInterval) { seekCalls.append(time) }
    func setPlaybackRate(_ rate: Float) {}
    func setVolume(_ volume: Float) { volumes.append(volume) }
    func applyEqualizer(_ settings: EqualizerSettings) {}
    func updateNowPlaying(track: Track, elapsed: TimeInterval, duration: TimeInterval, rate: Float) {}
}

@Suite("M6 Review Regression Tests")
struct M6ReviewRegressionTests {
    @Test("M3U codec strips UTF-8 BOM, rejects HLS, preserves WebDAV slash IDs, and matches Windows/file URLs")
    func m3uHardening() {
        // 1. UTF-8 BOM + WebDAV ID containing '/'
        let webdavTrack = Track(
            id: "/Music/Album/01 Track.flac",
            sourceId: "webdav.nas1",
            sourceKind: .webdav,
            title: "Track One",
            artist: "Artist\r\nInject",
            duration: 210
        )
        let folderTrackA = Track(
            id: "f1::Disc1/Intro.flac",
            sourceId: "local.folder.f1",
            sourceKind: .local,
            title: "Intro",
            artist: "Band",
            rawPayload: ["relativePath": .string("Disc1/Intro.flac")]
        )
        let folderTrackB = Track(
            id: "f1::Disc2/Intro.flac",
            sourceId: "local.folder.f1",
            sourceKind: .local,
            title: "Intro",
            artist: "Band",
            rawPayload: ["relativePath": .string("Disc2/Intro.flac")]
        )
        let singleTrack = Track(
            id: "s1",
            sourceId: "local.single",
            sourceKind: .local,
            title: "Single Song",
            artist: "Solo",
            rawPayload: ["localKind": .string("single"), "fileName": .string("Solo Song.flac"), "fileExtension": .string("flac")]
        )

        let exported = M3UPlaylistCodec.export(name: "My\r\nList", tracks: [webdavTrack])
        #expect(!exported.contains("Artist\r\nInject"))

        let bomText = "\u{FEFF}" + exported + """
        #EXTINF:120,Band - Intro
        Disc2\\Intro.flac
        #EXTINF:180,Solo - Single Song
        file:///Users/demo/Music/Solo%20Song.flac
        """
        let parsed = M3UPlaylistCodec.parse(bomText)
        #expect(parsed.name == "My List")
        #expect(parsed.entries.count == 3)
        #expect(!parsed.entries.contains { $0.location.contains("#EXTM3U") })

        let resolved = M3UPlaylistCodec.resolveEntries(
            parsed.entries,
            matching: [webdavTrack, folderTrackA, folderTrackB, singleTrack]
        )
        #expect(resolved.map(\.id) == ["/Music/Album/01 Track.flac", "f1::Disc2/Intro.flac", "s1"])

        // 2. Reject HLS manifest
        let hls = """
        #EXTM3U
        #EXT-X-VERSION:3
        #EXT-X-TARGETDURATION:10
        #EXTINF:10.0,
        seg0.ts
        """
        let hlsParsed = M3UPlaylistCodec.parse(hls)
        #expect(hlsParsed.entries.isEmpty)
    }

    @Test("A-B loop handles seek cooldown, EOF loopback, manual seek past B, crossfade suppression, and presentation callbacks")
    @MainActor
    func abLoopAndPresentationEdgeCases() {
        let backend = M6RevMockBackend()
        let track1 = Track(id: "t1", sourceId: "local.single", sourceKind: .local, title: "T1", artist: "A", duration: 60)
        let track2 = Track(id: "t2", sourceId: "local.single", sourceKind: .local, title: "T2", artist: "A", duration: 60)

        var presentationCallbacks = 0
        let player = AudioPlayerService(
            backend: backend,
            originProviderLookup: { _ in nil },
            resolversProvider: { [] },
            localMediaLookup: { t, _ in
                ResolvedMediaSource(url: URL(fileURLWithPath: "/tmp/\(t.id).flac"), quality: .flac, resolverId: "local")
            }
        )
        player.onNowPlayingPresentationChanged = { presentationCallbacks += 1 }
        player.crossfadeDuration = 5.0
        player.play(tracks: [track1, track2], startIndex: 0)

        // Set A=10, B=58 (within crossfade window of 60s track)
        backend.onTimeUpdate?(10)
        player.cycleABLoop()
        backend.onTimeUpdate?(58)
        player.cycleABLoop()
        #expect(player.abLoop == ABLoopRange(start: 10, end: 58))
        let seeksAfterB = backend.seekCalls.count

        // Repeated ticks at 58.2 while AVPlayer seek is settling must NOT spam extra seeks
        backend.onTimeUpdate?(58.2)
        backend.onTimeUpdate?(58.4)
        #expect(backend.seekCalls.count == seeksAfterB)

        // Once seek settles below end, cooldown clears and crossfade must NOT attenuate volume inside A-B loop
        backend.volumes.removeAll()
        backend.onTimeUpdate?(56.0)
        #expect(!backend.volumes.contains { $0 < 0.99 })

        // EOF during active A-B loop jumps back to A instead of advancing to track2
        let playsBeforeEOF = backend.playCalls
        backend.onDidPlayToEnd?()
        #expect(player.currentTrack?.id == "t1")
        #expect(backend.seekCalls.last == 10)
        #expect(backend.playCalls > playsBeforeEOF)

        // Manual seek past B clears A-B loop
        player.seek(to: 59)
        #expect(player.abLoop == nil)

        // >=15s progress update triggers presentation callback, and playback failure notifies presentation callback
        let cbBefore = presentationCallbacks
        backend.onTimeUpdate?(10)
        #expect(presentationCallbacks > cbBefore)
        let cbBeforeFail = presentationCallbacks
        backend.onPlaybackFailed?("network error")
        #expect(presentationCallbacks > cbBeforeFail)
    }

    @Test("MusicFreePluginAdapter rejects file:// artworkURLs and supports tracks key in getTopListDetail")
    func pluginRejectsFileSchemeArtwork() async throws {
        let code = """
        module.exports = {
          platform: "SecTest",
          version: "1.0.0",
          search: async function(q, page, type) {
            return { isEnd: true, data: [{ id: "1", title: "S", artist: "A", artwork: "file:///etc/passwd" }] };
          },
          getTopLists: async function() {
            return [{ title: "G", data: [{ id: "l1", title: "L1", coverImg: "file:///tmp/secret.png" }] }];
          },
          getTopListDetail: async function(item, page) {
            return { isEnd: true, tracks: [{ id: "2", title: "T2", artist: "A2", artwork: "https://cdn.example/ok.jpg" }] };
          }
        };
        """
        let adapter = try await MusicFreePluginAdapter(
            pluginId: "sec-test",
            code: code,
            httpClient: M6RevMockHTTPClient(),
            userVariablesProvider: { [:] }
        )
        #expect(adapter.capabilities.contains(.topList))
        let page = try await adapter.search(query: "x", page: 1, type: .music)
        #expect(page.tracks.first?.artworkURL == nil)

        let lists = try await adapter.fetchTopLists()
        #expect(lists.first?.lists.first?.artworkURL == nil)

        let detail = try await adapter.fetchTopListDetail(list: lists[0].lists[0], page: 1)
        #expect(detail.tracks.count == 1)
        #expect(detail.tracks[0].artworkURL?.absoluteString == "https://cdn.example/ok.jpg")
    }

    @Test("LocalLibraryManager single-imported FLAC appears in SmartPlaylist localLossless")
    @MainActor
    func singleImportedLocalFlacInSmartPlaylist() async throws {
        let schema = Schema([
            FavoriteTrackRecord.self,
            PlayHistoryRecord.self,
            UserPlaylistRecord.self,
            PlaybackStateRecord.self,
            LocalTrackRecord.self,
            LocalFolderRecord.self
        ])
        let container = try ModelContainer(for: schema, configurations: [ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)])
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("m6-rev-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let flacURL = tmpDir.appendingPathComponent("Nocturne.flac")
        try Data("fake-flac".utf8).write(to: flacURL)
        let bookmark = try flacURL.bookmarkData()

        let record = LocalTrackRecord(bookmarkData: bookmark, title: "夜曲", artist: "周杰伦")
        container.mainContext.insert(record)
        try container.mainContext.save()

        let localMgr = LocalLibraryManager(modelContext: container.mainContext, artworkDirectory: tmpDir)
        let libStore = LibraryStore(modelContext: container.mainContext)

        #expect(localMgr.singleTracks.count == 1)
        #expect(localMgr.singleTracks[0].rawPayload?["fileExtension"]?.stringValue == "flac")

        let smarts = libStore.computeSmartPlaylists(localTracks: localMgr.singleTracks, downloadedRecords: [])
        let lossless = smarts.first { $0.kind == .localLossless }
        #expect(lossless?.tracks.count == 1)
        #expect(lossless?.tracks.first?.title == "夜曲")
    }

    @Test("EqualizerDSP processInterleaved applies preamp-only gain cleanly")
    func equalizerInterleavedPreampGain() {
        let settings = EqualizerSettings(isEnabled: true, preset: .flat, bandGainsDB: [0, 0, 0, 0, 0], preampGainDB: -6.0)
        let dsp = EqualizerDSP(sampleRate: 44100, settings: settings, channelCount: 2)
        var interleaved: [Float] = [0.8, -0.8, 0.4, -0.4]
        interleaved.withUnsafeMutableBufferPointer { buf in
            dsp.processInterleaved(samples: buf.baseAddress!, frames: 2, channels: 2)
        }
        // -6 dB ~= 0.5012x
        #expect(abs(interleaved[0] - 0.4) < 0.02)
        #expect(abs(interleaved[1] + 0.4) < 0.02)
    }
}
