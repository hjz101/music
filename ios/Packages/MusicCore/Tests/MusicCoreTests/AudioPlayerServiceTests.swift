import Foundation
import Testing
@testable import MusicCore

@MainActor
private final class MockAudioPlayerBackend: AudioPlayerBackend {
    var onTimeUpdate: (@MainActor (TimeInterval) -> Void)?
    var onDurationUpdate: (@MainActor (TimeInterval) -> Void)?
    var onDidPlayToEnd: (@MainActor () -> Void)?
    var onPlaybackFailed: (@MainActor (String) -> Void)?
    var onRemoteCommand: (@MainActor (RemotePlaybackCommand) -> Void)?

    var loadedSources: [ResolvedMediaSource] = []
    var rates: [Float] = []
    var eqHistory: [EqualizerSettings] = []
    func setPlaybackRate(_ rate: Float) { rates.append(rate) }
    func applyEqualizer(_ settings: EqualizerSettings) { eqHistory.append(settings) }
    var isPlaying = false
    var preloaded: [ResolvedMediaSource] = []
    var released = 0
    func preload(source: ResolvedMediaSource, cacheKey: String?) { preloaded.append(source) }
    func unload() { isPlaying = false; released += 1 }
    var seekedTimes: [TimeInterval] = []
    var lastNowPlayingTrack: Track?

    func load(source: ResolvedMediaSource) {
        loadedSources.append(source)
    }

    func play() { isPlaying = true }
    func pause() { isPlaying = false }
    func seek(to time: TimeInterval) { seekedTimes.append(time) }

    func updateNowPlaying(track: Track, elapsed: TimeInterval, duration: TimeInterval, rate: Float) {
        lastNowPlayingTrack = track
    }
}

private struct DelayedResolver: MediaURLResolver {
    let resolverId: String
    let displayName: String = "Delayed"
    let supportedQualitiesByPlatform: [PlatformCode: [AudioQuality]] = [.tx: [.q128k, .q320k, .flac]]
    let handler: @Sendable (Track, AudioQuality) async throws -> ResolvedMediaSource

    func resolveURL(platform: PlatformCode, track: Track, quality: AudioQuality) async throws -> ResolvedMediaSource {
        try await handler(track, quality)
    }
}

private func makeTrack(_ id: String) -> Track {
    Track(id: id, sourceId: "mf", sourceKind: .plugin, platformCode: .tx, title: "Song \(id)", artist: "Artist")
}

@Suite("AudioPlayerService")
struct AudioPlayerServiceTests {
    @Test @MainActor func localPreparationSurvivesOfflineAndCannotOverrideNewPlayback() async throws {
        let backend = MockAudioPlayerBackend()
        func local(_ id: String) -> Track {
            Track(id: id, sourceId: "local.single", sourceKind: .local, title: id, artist: "", duration: 180)
        }
        var pending: CheckedContinuation<Void, Never>?
        var cancelled = false
        let service = AudioPlayerService(
            backend: backend, originProviderLookup: { _ in nil }, resolversProvider: { [] },
            localTrackLookup: { track in
                if track.id == "old" {
                    await withCheckedContinuation { pending = $0 }
                    cancelled = Task.isCancelled
                }
                return ResolvedMediaSource(url: URL(fileURLWithPath: "/tmp/\(track.id).caf"),
                                           quality: .hires, isLocalFile: true, resolverId: "local")
            }
        )
        service.play(tracks: [local("old"), local("new")])
        let deadline = ContinuousClock.now + .seconds(5)
        while pending == nil && .now < deadline { await Task.yield() }
        let result = try #require(pending)
        service.offlineModeEnabled = true
        #expect(service.status == .loading)
        service.next()
        service.seek(to: 55)
        result.resume()
        await service.waitUntilLoadSettles()
        #expect(cancelled)
        #expect(service.status == .playing)
        #expect(backend.loadedSources.map { $0.url.lastPathComponent } == ["new.caf"])
        #expect(backend.seekedTimes == [55])
        #expect(service.activeQuality == .hires)
    }

    @Test @MainActor func localFileFormatDoesNotChangeOnlineQualityOrRestartPlayback() {
        let backend = MockAudioPlayerBackend()
        let service = AudioPlayerService(
            backend: backend, originProviderLookup: { _ in nil }, resolversProvider: { [] },
            localMediaLookup: { _, _ in
                ResolvedMediaSource(url: URL(fileURLWithPath: "/tmp/test.WAV"), quality: .flac,
                                    isLocalFile: true, resolverId: "local")
            }
        )
        let local = Track(id: "1", sourceId: "local.single", sourceKind: .local, title: "Test", artist: "",
                          rawPayload: ["fileExtension": .string("flac")])
        service.preferredQuality = .q320k
        service.play(tracks: [local])
        service.reloadCurrentWithQuality(.hires)
        #expect(backend.loadedSources.count == 1)
        #expect(service.preferredQuality == .q320k)
        #expect(service.activeQuality == .flac)
        #expect(service.localFileFormat(for: local) == "WAV")
        let folder = Track(id: "1", sourceId: "local.folder.a", sourceKind: .local, title: "Test", artist: "",
                           rawPayload: ["relativePath": .string("live/01.AiF")])
        #expect(service.localFileFormat(for: folder) == "AIFF")
        #expect(service.localFileFormat(for: makeTrack("1")) == nil)
        service.clearQueue()
        #expect(service.localFileFormat(for: local) == "FLAC")
    }

    @Test(arguments: [false, true]) @MainActor
    func changingQueueSavesProgressForOutgoingTrack(removeCurrent: Bool) {
        let backend = MockAudioPlayerBackend()
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = LongAudioBookmarkStore(directory: directory, defaults: UserDefaults(suiteName: UUID().uuidString)!)
        var listened: [String: TimeInterval] = [:]
        let service = AudioPlayerService(
            backend: backend, originProviderLookup: { _ in nil }, resolversProvider: { [] },
            localMediaLookup: { track, quality in
                ResolvedMediaSource(url: URL(fileURLWithPath: "/tmp/\(track.id).mp3"), quality: quality,
                                    isLocalFile: true, resolverId: "local")
            },
            onListenSecondsAccumulated: { track, seconds in listened[track.id, default: 0] += seconds }
        )
        service.longAudioBookmarkStore = store
        let a = Track(id: "A", sourceId: "local", sourceKind: .local, title: "A", artist: "", duration: 3600)
        let b = Track(id: "B", sourceId: "local", sourceKind: .local, title: "B", artist: "", duration: 3600)
        store.recordProgress(500, duration: 3600, for: b, forceFlush: true)
        service.play(tracks: removeCurrent ? [a, b] : [a])
        backend.onTimeUpdate?(120)
        backend.onTimeUpdate?(123)
        if removeCurrent {
            service.removeFromQueue(at: 0)
        } else {
            service.play(tracks: [b])
        }

        #expect(listened == ["A": 3])
        #expect(store.savedResumePosition(for: a) == 123)
        #expect(service.currentTrack?.id == "B")
        #expect(service.currentTime == 500)
    }

    @Test @MainActor func playTracksResolvesForwardsHeadersAndStartsPlayback() async throws {
        let backend = MockAudioPlayerBackend()
        let resolver = DelayedResolver(resolverId: "lx-1") { track, q in
            ResolvedMediaSource(
                url: URL(string: "https://cdn.test/\(track.id).flac")!,
                headers: ["Referer": "https://ref.test", "User-Agent": "MusicApp"],
                quality: q,
                resolverId: "lx-1"
            )
        }
        let service = AudioPlayerService(
            backend: backend,
            playbackResolver: PlaybackResolver(),
            originProviderLookup: { _ in nil },
            resolversProvider: { [resolver] }
        )

        service.play(tracks: [makeTrack("A")], startIndex: 0)
        await service.waitUntilLoadSettles(timeoutSeconds: 12)
        try #require(service.status == .playing)
        #expect(backend.isPlaying == true)
        try #require(backend.loadedSources.count == 1)
        let source = try #require(backend.loadedSources.first)
        #expect(source.url.absoluteString == "https://cdn.test/A.flac")
        #expect(source.headers["User-Agent"] == "MusicApp")
        #expect(source.headers["Referer"] == "https://ref.test")
        #expect(backend.lastNowPlayingTrack?.id == "A")
    }

    @Test @MainActor func playModesControlNextPreviousAndAutoAdvance() async throws {
        let backend = MockAudioPlayerBackend()
        let resolver = DelayedResolver(resolverId: "lx-1") { track, q in
            ResolvedMediaSource(url: URL(string: "https://cdn.test/\(track.id).mp3")!, quality: q, resolverId: "lx-1")
        }
        let service = AudioPlayerService(
            backend: backend,
            playbackResolver: PlaybackResolver(),
            originProviderLookup: { _ in nil },
            resolversProvider: { [resolver] }
        )

        let tracks = [makeTrack("1"), makeTrack("2"), makeTrack("3")]
        service.play(tracks: tracks, startIndex: 2)
        let waitPlaying: @MainActor () async throws -> Void = {
            await service.waitUntilLoadSettles(timeoutSeconds: 12)
            try #require(service.status == .playing)
        }
        try await waitPlaying()

        // Sequential stops at end
        service.playMode = .sequential
        backend.onDidPlayToEnd?()
        #expect(service.currentIndex == 2)
        #expect(service.status == .paused)

        // LoopAll wraps to 0 (resume playback before simulating EOF)
        service.playMode = .loopAll
        service.togglePlayPause()
        try await waitPlaying()
        backend.onDidPlayToEnd?()
        try await waitPlaying()
        #expect(service.currentIndex == 0)

        // LoopOne replays index 0
        service.playMode = .loopOne
        let countBefore = backend.loadedSources.count
        backend.onDidPlayToEnd?()
        try await waitPlaying()
        #expect(service.currentIndex == 0)
        #expect(backend.loadedSources.count == countBefore + 1)

        // Shuffle moves to valid index
        service.playMode = .shuffle
        service.next()
        try await waitPlaying()
        let current = try #require(service.currentIndex)
        #expect(tracks.indices.contains(current))
    }

    @Test @MainActor func rapidSkipCancelsStaleInFlightResolution() async throws {
        @MainActor final class ResolutionProbe {
            var started = false
            var cancelled = false
        }
        let probe = ResolutionProbe()
        let backend = MockAudioPlayerBackend()
        let resolver = DelayedResolver(resolverId: "lx-1") { track, q in
            if track.id == "slowA" {
                await MainActor.run { probe.started = true }
                do {
                    try await Task.sleep(for: .seconds(5))
                } catch is CancellationError {
                    await MainActor.run { probe.cancelled = true }
                    throw CancellationError()
                }
            }
            return ResolvedMediaSource(url: URL(string: "https://cdn.test/\(track.id).mp3")!, quality: q, resolverId: "lx-1")
        }
        let service = AudioPlayerService(
            backend: backend,
            playbackResolver: PlaybackResolver(),
            originProviderLookup: { _ in nil },
            resolversProvider: { [resolver] }
        )

        service.play(tracks: [makeTrack("slowA"), makeTrack("fastB")], startIndex: 0)
        let deadline = ContinuousClock.now + .seconds(4)
        while !probe.started && .now < deadline { try await Task.sleep(for: .milliseconds(10)) }
        try #require(probe.started)
        service.next()
        while (!probe.cancelled || backend.loadedSources.isEmpty) && .now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }

        #expect(probe.cancelled)
        #expect(service.currentTrack?.id == "fastB")
        #expect(backend.loadedSources.last?.url.absoluteString == "https://cdn.test/fastB.mp3")
        #expect(backend.loadedSources.allSatisfy { $0.url.absoluteString != "https://cdn.test/slowA.mp3" })
    }

    @Test @MainActor func snapshotRoundTripRestoresQueueAndPosition() async throws {
        let backend = MockAudioPlayerBackend()
        let service = AudioPlayerService(
            backend: backend,
            playbackResolver: PlaybackResolver(),
            originProviderLookup: { _ in nil },
            resolversProvider: { [] }
        )
        service.playMode = .loopAll
        service.preferredQuality = .hires
        service.restore(snapshot: PlaybackSnapshot(
            queue: [makeTrack("X"), makeTrack("Y")],
            currentIndex: 1,
            playMode: .loopOne,
            positionSeconds: 42.5,
            preferredQuality: .flac
        ))
        let snap = service.makeSnapshot()
        #expect(snap.queue.map(\.id) == ["X", "Y"])
        #expect(snap.currentIndex == 1)
        #expect(snap.playMode == .loopOne)
        #expect(abs(snap.positionSeconds - 42.5) < 0.01)
        #expect(snap.preferredQuality == .flac)
    }

    @Test @MainActor func restoringSnapshotPersistsOnlyCompleteState() throws {
        var persisted: [PlaybackSnapshot] = []
        let service = AudioPlayerService(
            backend: MockAudioPlayerBackend(),
            originProviderLookup: { _ in nil },
            resolversProvider: { [] },
            onSnapshotChanged: { persisted.append($0) }
        )
        let snapshot = PlaybackSnapshot(
            queue: [makeTrack("restore")], currentIndex: 0, playMode: .loopOne,
            positionSeconds: 88, preferredQuality: .q320k
        )

        service.restore(snapshot: snapshot)

        #expect(persisted.count == 1)
        #expect(persisted.first == snapshot)
    }

    @Test @MainActor func disconnectWhileLoadingPausesBeforeResolutionFinishes() async throws {
        let backend = MockAudioPlayerBackend()
        let resolver = DelayedResolver(resolverId: "disconnect") { _, quality in
            ResolvedMediaSource(url: URL(string: "https://cdn.test/loading.mp3")!, quality: quality, resolverId: "disconnect")
        }
        let service = AudioPlayerService(
            backend: backend,
            originProviderLookup: { _ in nil },
            resolversProvider: { [resolver] }
        )

        service.play(tracks: [makeTrack("loading")])
        #expect(service.status == .loading)
        backend.onRemoteCommand?(.headphoneDisconnected)
        try await Task.sleep(nanoseconds: 50_000_000)
        await service.waitUntilLoadSettles()

        #expect(service.status == .paused)
        #expect(backend.isPlaying == false)
        #expect(backend.loadedSources.isEmpty)
    }

    @Test @MainActor func resolutionFailureSetsFailedStatusWithoutCrashing() async throws {
        let backend = MockAudioPlayerBackend()
        let resolver = DelayedResolver(resolverId: "lx-1") { track, q in
            if track.id == "bad" {
                throw PluginError.executionFailed("boom")
            }
            return ResolvedMediaSource(url: URL(string: "https://cdn.test/ok.mp3")!, quality: q, resolverId: "lx-1")
        }
        let service = AudioPlayerService(
            backend: backend,
            playbackResolver: PlaybackResolver(),
            originProviderLookup: { _ in nil },
            resolversProvider: { [resolver] }
        )

        service.play(tracks: [makeTrack("bad"), makeTrack("good")], startIndex: 0)
        await service.waitUntilLoadSettles(timeoutSeconds: 12)
        if case .failed = service.status {
            // expected
        } else {
            Issue.record("Expected failed status, got \(service.status)")
        }

        service.next()
        await service.waitUntilLoadSettles(timeoutSeconds: 12)
        #expect(service.status == .playing)
        #expect(service.currentTrack?.id == "good")
    }

    @Test @MainActor func offlinePlaybackRejectsRemoteResolutionAndPreloadButKeepsLocalAudio() async throws {
        let backend = MockAudioPlayerBackend()
        var resolverLookups = 0
        let service = AudioPlayerService(backend: backend, originProviderLookup: { _ in
            Issue.record("Offline playback must not look up a provider")
            return nil
        }, resolversProvider: {
            resolverLookups += 1
            return []
        }, localMediaLookup: { track, q in
            switch track.id {
            case "cached": return .init(url: URL(fileURLWithPath: "/tmp/cache.wav"), quality: q, isLocalFile: true, resolverId: "cache")
            case "system": return .init(url: URL(string: "ipod-library://item/item.m4a?id=1")!, quality: q, isLocalFile: true, resolverId: SystemMusicLibraryBridge.sourceId)
            case "mislabeled": return .init(url: URL(string: "https://example.invalid/file")!, quality: q, isLocalFile: true, resolverId: "local")
            default: return nil
            }
        })
        service.crossSourceLyricLookup = { _, _ in Issue.record("Offline mode resolved remote lyrics"); return nil }
        service.crossSourceTrackLookup = { _ in Issue.record("Offline mode attempted failover"); return nil }
        service.offlineModeEnabled = true
        service.play(tracks: [makeTrack("cached"), makeTrack("remote")])
        try #require(service.status == .playing)
        backend.onDurationUpdate?(100)
        backend.onTimeUpdate?(90)
        service.reloadCurrentLyrics()
        await Task.yield()
        #expect(backend.preloaded.isEmpty)
        service.next()
        await service.waitUntilLoadSettles()
        guard case .failed(let text) = service.status else { Issue.record("Expected offline error"); return }
        #expect(text.contains("离线"))
        service.play(tracks: [makeTrack("mislabeled")])
        #expect(!backend.isPlaying)
        service.play(tracks: [makeTrack("system")])
        #expect(service.status == .playing)
        #expect(backend.loadedSources.map(\.resolverId) == ["cache", SystemMusicLibraryBridge.sourceId])
        #expect(resolverLookups == 0)
    }

    @Test @MainActor func switchingOfflineCancelsExistingStreamAndPreventsStaleCompletion() async throws {
        let backend = MockAudioPlayerBackend()
        let resolver = DelayedResolver(resolverId: "fixture") { track, q in
            .init(url: URL(string: "https://example.invalid/\(track.id)")!, quality: q, resolverId: "fixture")
        }
        let service = AudioPlayerService(backend: backend, originProviderLookup: { _ in nil }, resolversProvider: { [resolver] })
        service.play(tracks: [makeTrack("a")])
        service.offlineModeEnabled = true
        await service.waitUntilLoadSettles()
        #expect(backend.loadedSources.isEmpty)
        #expect(!backend.isPlaying)
        service.offlineModeEnabled = false
        service.togglePlayPause()
        await service.waitUntilLoadSettles()
        try #require(backend.isPlaying)
        backend.onTimeUpdate?(42)
        let before = backend.released
        service.offlineModeEnabled = true
        #expect(backend.released > before)
        #expect(!backend.isPlaying)
        #expect(service.currentTime == 42)
        service.togglePlayPause()
        #expect(!backend.isPlaying)
        #expect(backend.loadedSources.count == 1)
    }

    @Test @MainActor func chapterSeekWaitsForLoadAndLastTapWins() async throws {
        let backend = MockAudioPlayerBackend()
        let resolver = DelayedResolver(resolverId: "chapter") { _, q in
            .init(url: URL(fileURLWithPath: "/tmp/episode.wav"), quality: q, isLocalFile: true, resolverId: "chapter")
        }
        let service = AudioPlayerService(backend: backend, originProviderLookup: { _ in nil }, resolversProvider: { [resolver] })
        service.play(tracks: [makeTrack("chapter")])
        service.seek(to: 10)
        service.seek(to: 30)
        #expect(backend.seekedTimes.isEmpty)
        await service.waitUntilLoadSettles(timeoutSeconds: 12)
        try #require(backend.loadedSources.count == 1)
        #expect(backend.seekedTimes == [30])
        backend.onTimeUpdate?(0)
        #expect(service.currentTime == 30)
        service.play(tracks: [makeTrack("old")])
        service.seek(to: 90)
        service.play(tracks: [makeTrack("new")])
        await service.waitUntilLoadSettles(timeoutSeconds: 12)
        #expect(backend.seekedTimes == [30])
        #expect(service.currentTime == 0)
    }

    @Test @MainActor func threeTimesShowSpeedSurvivesBookmarkAndBackend() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let profiles = ShowPlaybackProfileStore(directory: dir)
        let bookmarks = LongAudioBookmarkStore(directory: dir)
        let track = makeTrack("episode")
        profiles.update(showKey: ShowPlaybackProfile.showKey(for: track)) { $0.playbackRate = 3 }
        profiles.syncToBookmarkStore(bookmarks, for: track)
        #expect(bookmarks.customPlaybackRate(for: track) == 3)
        let av = AVAudioPlayerBackend()
        av.setPlaybackRate(3)
        #expect(av.timePitchUnit.rate == 3)
    }

    @Test @MainActor func showSettingsApplyLiveWithoutLeakingToOtherShows() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let profiles = ShowPlaybackProfileStore(directory: dir)
        let audio = dir.appendingPathComponent("test.wav")
        try writeSyntheticSpeechAndSilenceWAV(to: audio)
        let backend = MockAudioPlayerBackend()
        let service = AudioPlayerService(backend: backend, showProfiles: profiles,
            originProviderLookup: { _ in nil }, resolversProvider: { [] }, localMediaLookup: { _, q in
                .init(url: audio, quality: q, isLocalFile: true, resolverId: "local")
            })
        let first = makeTrack("episode")
        let other = Track(id: "other", sourceId: "local", sourceKind: .local, title: "Other", artist: "Other")
        let key = ShowPlaybackProfile.showKey(for: first)
        profiles.update(showKey: key) { $0.playbackRate = 1.5 }
        service.playbackRate = 1.25
        service.play(tracks: [first, other])
        #expect(service.effectivePlaybackRate == 1.5)
        let original = service.equalizerSettings
        profiles.update(showKey: key) { $0.playbackRate = 3; $0.vocalBoostEnabled = true }
        service.refreshCurrentTrackPlaybackRate()
        #expect(backend.rates.last == 3)
        #expect(backend.eqHistory.last?.vocalBoostEnabled == true)
        #expect(service.equalizerSettings == original)
        #expect(service.playbackRate == 1.25)
        profiles.update(showKey: key) { $0.playbackRate = 1; $0.smartSpeedEnabled = true }
        service.refreshCurrentTrackPlaybackRate()
        let deadline = ContinuousClock.now + .seconds(12)
        while service.isAnalyzingSmartSpeed && .now < deadline { try await Task.sleep(for: .milliseconds(10)) }
        try #require(service.activeSmartSpeedAnalysis != nil)
        backend.onTimeUpdate?(1.5)
        #expect(service.effectivePlaybackRate > 1.6)
        profiles.update(showKey: key) { $0.smartSpeedEnabled = false }
        service.refreshCurrentTrackPlaybackRate()
        #expect(backend.rates.last == 1)
        #expect(service.activeSmartSpeedAnalysis == nil)
        service.next()
        #expect(backend.rates.last == 1.25)
        #expect(backend.eqHistory.last == original)
        #expect(ShowPlaybackProfileStore(directory: dir).profile(for: first).playbackRate == 1)
        let snapshot = PlaybackSnapshot(queue: [first], currentIndex: 0, playMode: .sequential,
                                        positionSeconds: 2, preferredQuality: .flac)
        service.restore(snapshot: snapshot)
        #expect(!backend.isPlaying)
        #expect(service.effectivePlaybackRate == 1)
        service.togglePlayPause()
        #expect(backend.rates.last == 1)
        #expect(backend.seekedTimes.last == 2)
    }
}
