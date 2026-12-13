import Foundation
import Testing
@testable import MusicCore

@Suite("M9.1 Sleep Timer Fade-Out & Finish-Track")
struct M9SleepTimerEnhancementTests {
    @MainActor
    private final class MockBackend: AudioPlayerBackend {
        var onTimeUpdate: (@MainActor (TimeInterval) -> Void)?
        var onDurationUpdate: (@MainActor (TimeInterval) -> Void)?
        var onDidPlayToEnd: (@MainActor () -> Void)?
        var onPlaybackFailed: (@MainActor (String) -> Void)?
        var onRemoteCommand: (@MainActor (RemotePlaybackCommand) -> Void)?

        var volumeHistory: [Float] = []
        var pauseCount = 0

        func load(source: ResolvedMediaSource) {}
        func play() {}
        func pause() { pauseCount += 1 }
        func seek(to time: TimeInterval) {}
        func updateNowPlaying(track: Track, elapsed: TimeInterval, duration: TimeInterval, rate: Float) {}
        func setVolume(_ volume: Float) { volumeHistory.append(volume) }
    }

    @MainActor
    private func makeService(backend: MockBackend) -> AudioPlayerService {
        AudioPlayerService(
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
    }

    private func waitUntil(_ condition: @MainActor () -> Bool, timeout: TimeInterval = 2.0) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if await condition() { return true }
            try? await Task.sleep(nanoseconds: 25_000_000)
        }
        return await condition()
    }

    @Test("Countdown sleep timer fades volume smoothly before pausing and restores volume to 1.0 afterwards")
    @MainActor
    func countdownFadeOutAndRestore() async {
        let backend = MockBackend()
        let service = makeService(backend: backend)
        let track = Track(id: "s1", sourceId: "local.single", sourceKind: .local, title: "Lullaby", artist: "Artist", duration: 180)
        service.play(tracks: [track], startIndex: 0)
        await service.waitUntilLoadSettles()

        service.sleepTimerFadeOutSeconds = 30
        service.sleepTimerFinishCurrentTrack = false
        backend.volumeHistory.removeAll()
        var now = Date(timeIntervalSinceReferenceDate: 0)
        service.setSleepTimer(.countdown(30), now: { now })
        now.addTimeInterval(15)
        let faded = await waitUntil({ backend.volumeHistory.last == 0.25 })
        #expect(faded)
        #expect(service.status == .playing)

        now.addTimeInterval(15)
        let paused = await waitUntil({ service.status == .paused && service.sleepTimerMode == .off }, timeout: 2.0)
        #expect(paused)
        #expect(backend.volumeHistory.last == 1.0)
    }

    @Test("Finish-current-track converts expired countdown into endOfTrack and pauses at track end")
    @MainActor
    func countdownFinishCurrentTrackTransitionsToEndOfTrack() async {
        let backend = MockBackend()
        let service = makeService(backend: backend)
        let track1 = Track(id: "s1", sourceId: "local.single", sourceKind: .local, title: "Song 1", artist: "A", duration: 100)
        let track2 = Track(id: "s2", sourceId: "local.single", sourceKind: .local, title: "Song 2", artist: "A", duration: 100)
        service.play(tracks: [track1, track2], startIndex: 0)
        await service.waitUntilLoadSettles()
        backend.onDurationUpdate?(100)

        service.sleepTimerFadeOutSeconds = 10
        service.sleepTimerFinishCurrentTrack = true
        service.setSleepTimer(.countdown(0.15))

        let transitioned = await waitUntil({ service.sleepTimerMode == .endOfTrack }, timeout: 1.5)
        #expect(transitioned)
        #expect(service.status == .playing)

        // Approaching track end triggers end-of-track fade-out
        backend.volumeHistory.removeAll()
        backend.onTimeUpdate?(95.0)
        #expect(backend.volumeHistory.last ?? 1.0 < 0.5)

        // Track ends -> pauses on track 1 without advancing to track 2, and restores volume
        backend.onDidPlayToEnd?()
        #expect(service.status == .paused)
        #expect(service.currentTrack?.id == "s1")
        #expect(service.sleepTimerMode == .off)
        #expect(backend.volumeHistory.last == 1.0)
    }

    @Test("extendSleepTimer extends active countdown cleanly")
    @MainActor
    func extendCountdown() {
        let backend = MockBackend()
        let service = makeService(backend: backend)
        service.setSleepTimer(.countdown(60))
        service.extendSleepTimer(by: 600)
        #expect((service.sleepTimerRemaining ?? 0) > 650)
        service.cancelSleepTimer()
        #expect(service.sleepTimerMode == .off)
    }
}
