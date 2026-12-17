import Foundation
import Testing
@testable import MusicCore

@Suite("M9 Pro Review Regression Tests")
struct M9ReviewRegressionTests {
    @MainActor
    private final class OrderedEventBackend: AudioPlayerBackend {
        enum Event: Equatable {
            case pause
            case volume(Float)
            case preload(URL)
            case clearPreload
        }

        var onTimeUpdate: (@MainActor (TimeInterval) -> Void)?
        var onDurationUpdate: (@MainActor (TimeInterval) -> Void)?
        var onDidPlayToEnd: (@MainActor () -> Void)?
        var onPlaybackFailed: (@MainActor (String) -> Void)?
        var onRemoteCommand: (@MainActor (RemotePlaybackCommand) -> Void)?

        var events: [Event] = []

        func load(source: ResolvedMediaSource) {}
        func preload(source: ResolvedMediaSource, cacheKey: String?) { events.append(.preload(source.url)) }
        func clearPreload() { events.append(.clearPreload) }
        func play() {}
        func pause() { events.append(.pause) }
        func seek(to time: TimeInterval) {}
        func updateNowPlaying(track: Track, elapsed: TimeInterval, duration: TimeInterval, rate: Float) {}
        func setVolume(_ volume: Float) { events.append(.volume(volume)) }
    }

    private final class StubProvider: MusicSourceProvider, @unchecked Sendable {
        let sourceId = "mf-remote"
        let displayName = "Remote"
        let capabilities: SourceCapabilities = [.resolveMedia]
        func search(query: String, page: Int, type: SearchType) async throws -> SearchPage {
            SearchPage(tracks: [], isEnd: true)
        }
        func resolveMedia(track: Track, quality: AudioQuality) async throws -> ResolvedMediaSource {
            ResolvedMediaSource(
                url: URL(string: "https://cdn.example.com/\(track.id).mp3")!,
                quality: quality,
                isLocalFile: false,
                resolverId: sourceId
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

    @Test("Preloading a remote next track does NOT invoke localMediaLookup (protects active local security scope)")
    @MainActor
    func preloadDoesNotCallLocalMediaLookup() async {
        let backend = OrderedEventBackend()
        let provider = StubProvider()
        var localMediaLookupCalls: [String] = []
        var cachedLookupCalls: [String] = []

        let service = AudioPlayerService(
            backend: backend,
            originProviderLookup: { $0 == "mf-remote" ? provider : nil },
            resolversProvider: { [] },
            localMediaLookup: { track, _ in
                localMediaLookupCalls.append(track.id)
                if track.sourceKind == .local {
                    return ResolvedMediaSource(
                        url: URL(fileURLWithPath: "/tmp/\(track.id).flac"),
                        quality: .flac,
                        isLocalFile: true,
                        resolverId: "local"
                    )
                }
                return nil
            },
            cachedMediaLookup: { track, _ in
                cachedLookupCalls.append(track.id)
                return nil
            }
        )

        let localTrack = Track(id: "loc1", sourceId: "local.single", sourceKind: .local, title: "Local", artist: "A", duration: 100)
        let remoteTrack = Track(id: "rem2", sourceId: "mf-remote", sourceKind: .plugin, title: "Remote", artist: "B", duration: 100)
        service.play(tracks: [localTrack, remoteTrack], startIndex: 0)
        backend.onDurationUpdate?(100)
        backend.onTimeUpdate?(90)

        let preloaded = await waitUntil({
            backend.events.contains { if case .preload = $0 { return true }; return false }
        })
        #expect(preloaded)
        // localMediaLookup was called ONLY for loc1, never for rem2 during preload!
        #expect(localMediaLookupCalls == ["loc1"])
        #expect(cachedLookupCalls == ["rem2"])
    }

    @Test("Sleep timer pauses BEFORE restoring volume to 1.0 (no audible pop) and preserves fade on seek")
    @MainActor
    func sleepTimerPausesBeforeVolumeRestoreAndPreservesFadeOnSeek() async {
        let backend = OrderedEventBackend()
        let service = AudioPlayerService(
            backend: backend,
            originProviderLookup: { _ in nil },
            resolversProvider: { [] },
            localMediaLookup: { track, _ in
                ResolvedMediaSource(
                    url: URL(fileURLWithPath: "/tmp/\(track.id).mp3"),
                    quality: .q320k,
                    isLocalFile: true,
                    resolverId: "local"
                )
            }
        )

        let track = Track(id: "s1", sourceId: "local.single", sourceKind: .local, title: "Night", artist: "A", duration: 100)
        service.play(tracks: [track], startIndex: 0)
        backend.onDurationUpdate?(100)

        service.sleepTimerFadeOutSeconds = 30
        var now = Date(timeIntervalSinceReferenceDate: 0)
        service.setSleepTimer(.countdown(30), now: { now })
        now.addTimeInterval(15)

        // Wait until fade reduces volume below 0.9
        let faded = await waitUntil({
            backend.events.contains {
                if case .volume(let v) = $0 { return v < 0.9 }
                return false
            }
        })
        #expect(faded)

        // Seeking during countdown fade must NOT pop volume back to 1.0
        backend.events.removeAll()
        service.seek(to: 20)
        #expect(!backend.events.contains(.volume(1.0)))

        // Wait for countdown expiration -> pause MUST precede volume(1.0)
        now.addTimeInterval(15)
        let paused = await waitUntil({ service.status == .paused && service.sleepTimerMode == .off })
        #expect(paused)
        let pauseIdx = backend.events.firstIndex(of: .pause)
        let restoreIdx = backend.events.lastIndex(of: .volume(1.0))
        #expect(pauseIdx != nil)
        #expect(restoreIdx != nil)
        if let p = pauseIdx, let r = restoreIdx {
            #expect(p < r)
        }
    }

    @Test("Setting endOfTrack sleep timer clears any preloaded next track immediately")
    @MainActor
    func endOfTrackClearsPreload() async {
        let backend = OrderedEventBackend()
        let provider = StubProvider()
        let service = AudioPlayerService(
            backend: backend,
            originProviderLookup: { _ in provider },
            resolversProvider: { [] }
        )

        let t1 = Track(id: "t1", sourceId: "mf-remote", sourceKind: .plugin, title: "One", artist: "A", duration: 100)
        let t2 = Track(id: "t2", sourceId: "mf-remote", sourceKind: .plugin, title: "Two", artist: "B", duration: 100)
        service.play(tracks: [t1, t2], startIndex: 0)
        await service.waitUntilLoadSettles()
        backend.onDurationUpdate?(100)
        backend.onTimeUpdate?(85)

        #expect(await waitUntil({ backend.events.contains { if case .preload = $0 { return true }; return false } }))
        backend.events.removeAll()

        service.setSleepTimer(.endOfTrack)
        #expect(backend.events.contains(.clearPreload))
    }

    @Test("LRCParser does not misclassify 2-line monolingual [00:00] lines as bilingual translation and strips credit headers")
    func monolingualTwoLineCreditsNotMergedAsTranslation() throws {
        let monoLrc = """
        [00:00.00]作词：方文山
        [00:00.00]作曲：周杰伦
        [00:02.00]前奏第一句
        [00:02.00]前奏第二句
        [00:12.00]故事的小黄花
        [00:16.00]从出生那年就飘着
        """
        let doc = LRCParser.parse(lyric: monoLrc)
        #expect(doc.hasTranslation == false)
        try #require(doc.lines.count == 4)
        #expect(doc.lines[0].text == "前奏第一句")
        #expect(doc.lines[1].text == "前奏第二句")
        #expect(doc.lines[2].text == "故事的小黄花")
        #expect(doc.lines[3].text == "从出生那年就飘着")

        // Whitespace-only translation does not report hasTranslation == true
        let wsDoc = LyricDocument(lines: [LyricLine(id: 0, time: 1, text: "Hi", translation: "   ")])
        #expect(wsDoc.hasTranslation == false)
    }

    @Test("AudioSpectrumSink expires stale frames using monotonic uptime clock")
    func spectrumSinkStaleExpiration() async {
        let sink = AudioSpectrumSink(bandCount: 8)
        let sample: [Float] = [0.8, 0.6, 0.5, 0.4, 0.3, 0.2, 0.1, 0.9]
        sample.withUnsafeBufferPointer { ptr in
            sink.write(bands: ptr.baseAddress!, count: ptr.count)
        }
        #expect(sink.snapshot(staleThresholdSeconds: 1.0)[0] > 0.7)
        try? await Task.sleep(nanoseconds: 60_000_000)
        #expect(sink.snapshot(staleThresholdSeconds: 0.02).allSatisfy { $0 == 0 })
    }
}
