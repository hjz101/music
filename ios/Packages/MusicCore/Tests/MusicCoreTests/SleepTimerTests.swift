import Foundation
import Testing
@testable import MusicCore

private final class SleepTestBackend: AudioPlayerBackend {
    var onTimeUpdate: (@MainActor (TimeInterval) -> Void)?
    var onDurationUpdate: (@MainActor (TimeInterval) -> Void)?
    var onDidPlayToEnd: (@MainActor () -> Void)?
    var onPlaybackFailed: (@MainActor (String) -> Void)?
    var onRemoteCommand: (@MainActor (RemotePlaybackCommand) -> Void)?

    var playCount = 0
    var pauseCount = 0

    func load(source: ResolvedMediaSource) {}
    func play() { playCount += 1 }
    func pause() { pauseCount += 1 }
    func seek(to time: TimeInterval) {}
    func updateNowPlaying(track: Track, elapsed: TimeInterval, duration: TimeInterval, rate: Float) {}
}

@Suite("SleepTimerTests")
struct SleepTimerTests {
    @MainActor
    private func makeService() -> (AudioPlayerService, SleepTestBackend) {
        let backend = SleepTestBackend()
        let service = AudioPlayerService(
            backend: backend,
            originProviderLookup: { _ in nil },
            resolversProvider: { [] },
            localMediaLookup: { track, quality in
                ResolvedMediaSource(
                    url: URL(fileURLWithPath: "/tmp/\(track.id).mp3"),
                    quality: quality,
                    resolverId: "local"
                )
            }
        )
        return (service, backend)
    }

    private func sampleTracks() -> [Track] {
        [
            Track(id: "t1", sourceId: "local", sourceKind: .local, title: "Song 1", artist: "Artist"),
            Track(id: "t2", sourceId: "local", sourceKind: .local, title: "Song 2", artist: "Artist")
        ]
    }

    @Test("Countdown timer pauses playback and clears mode when expired")
    @MainActor
    func countdownPausesPlayback() async throws {
        let (service, _) = makeService()
        service.play(tracks: sampleTracks(), startIndex: 0)
        #expect(service.status == .playing)

        service.setSleepTimer(.countdown(0.2))
        #expect(service.sleepTimerMode == .countdown(0.2))
        #expect((service.sleepTimerRemaining ?? 0) > 0)

        let deadline = Date().addingTimeInterval(2.0)
        while service.status == .playing && Date() < deadline {
            try await Task.sleep(nanoseconds: 40_000_000)
        }

        #expect(service.status == .paused)
        #expect(service.sleepTimerMode == .off)
        #expect(service.sleepTimerRemaining == nil)
    }

    @Test("Cancelling countdown prevents pause")
    @MainActor
    func cancelPreventsPause() async throws {
        let (service, _) = makeService()
        service.play(tracks: sampleTracks(), startIndex: 0)
        service.setSleepTimer(.countdown(0.18))
        service.cancelSleepTimer()

        try await Task.sleep(nanoseconds: 280_000_000)
        #expect(service.status == .playing)
        #expect(service.sleepTimerMode == .off)
    }

    @Test("End of track timer pauses instead of advancing to next song")
    @MainActor
    func endOfTrackPausesWithoutAdvancing() async {
        let (service, backend) = makeService()
        service.playMode = .loopAll
        service.play(tracks: sampleTracks(), startIndex: 0)
        service.setSleepTimer(.endOfTrack)
        #expect(service.currentIndex == 0)

        backend.onDidPlayToEnd?()

        #expect(service.status == .paused)
        #expect(service.currentIndex == 0)
        #expect(service.sleepTimerMode == .off)
    }

    @Test("Zero or negative countdown resets timer to off")
    @MainActor
    func nonPositiveCountdownIgnored() {
        let (service, _) = makeService()
        service.setSleepTimer(.countdown(0))
        #expect(service.sleepTimerMode == .off)
        service.setSleepTimer(.countdown(-10))
        #expect(service.sleepTimerMode == .off)
    }
}
