import Foundation
import Testing
@testable import MusicCore

@Suite("M13.3–M13.4 Pomodoro Focus Mode & Long-Audio Resume / Speed")
struct M13FocusAndLongAudioTests {
    @MainActor
    private final class MockBackend: AudioPlayerBackend {
        var onTimeUpdate: (@MainActor (TimeInterval) -> Void)?
        var onDurationUpdate: (@MainActor (TimeInterval) -> Void)?
        var onDidPlayToEnd: (@MainActor () -> Void)?
        var onPlaybackFailed: (@MainActor (String) -> Void)?
        var onRemoteCommand: (@MainActor (RemotePlaybackCommand) -> Void)?
        var seekHistory: [TimeInterval] = []
        var rateHistory: [Float] = []

        func load(source: ResolvedMediaSource) {}
        func play() {}
        func pause() {}
        func seek(to time: TimeInterval) { seekHistory.append(time) }
        func setPlaybackRate(_ rate: Float) { rateHistory.append(rate) }
        func updateNowPlaying(track: Track, elapsed: TimeInterval, duration: TimeInterval, rate: Float) {}
    }

    @MainActor
    @Test("Pomodoro manager transitions focus -> shortBreak -> longBreak and triggers music pause/resume")
    func pomodoroPhaseLifecycle() {
        let suiteName = "MusicCore.M13Pomo.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let manager = PomodoroFocusManager(defaults: defaults)
        manager.updateConfig(PomodoroConfig(
            focusMinutes: 10,
            shortBreakMinutes: 2,
            longBreakMinutes: 5,
            cyclesPerLongBreak: 2,
            autoPauseMusicOnBreak: true,
            autoResumeMusicOnFocus: true
        ))

        var pauseCount = 0
        var resumeCount = 0
        manager.onShouldPauseMusic = { pauseCount += 1 }
        manager.onShouldResumeMusic = { resumeCount += 1 }

        let t0 = Date(timeIntervalSince1970: 1_700_000_000)
        manager.start(now: t0)
        #expect(manager.phase == .focus)
        #expect(resumeCount == 1)

        // Complete focus cycle 1 -> shortBreak + auto pause
        manager.tick(now: t0.addingTimeInterval(601))
        #expect(manager.phase == .shortBreak)
        #expect(manager.completedFocusCyclesToday == 1)
        #expect(manager.completedFocusMinutesToday == 10)
        #expect(pauseCount == 1)

        // Complete shortBreak -> focus + auto resume
        manager.tick(now: t0.addingTimeInterval(601 + 121))
        #expect(manager.phase == .focus)
        #expect(resumeCount == 2)

        // Complete focus cycle 2 -> longBreak
        manager.tick(now: t0.addingTimeInterval(601 + 121 + 601))
        #expect(manager.phase == .longBreak)
        #expect(manager.completedFocusCyclesToday == 2)
        #expect(pauseCount == 2)

        manager.pause(now: t0.addingTimeInterval(1500))
        #expect(!manager.isRunning)
    }

    @MainActor
    @Test("LongAudioBookmarkStore persists resume positions, clears near completion, and applies per-track speed")
    func longAudioResumeAndPerTrackSpeed() {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("MusicCore-M13LongAudio-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let suiteName = "MusicCore.M13LongAudio.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = LongAudioBookmarkStore(directory: dir, defaults: defaults)
        let podcast = Track(id: "ep1", sourceId: "src.pod", sourceKind: .plugin, title: "Podcast Ep1", artist: "Host", duration: 2400)
        let song = Track(id: "s1", sourceId: "src.music", sourceKind: .plugin, title: "Normal Song", artist: "Singer", duration: 210)

        #expect(store.isLongAudio(podcast))
        #expect(!store.isLongAudio(song))

        store.recordProgress(615, duration: 2400, for: podcast)
        store.setCustomPlaybackRate(1.5, for: podcast)

        // Reload from disk verifies persistence
        let reloaded = LongAudioBookmarkStore(directory: dir, defaults: defaults)
        #expect(reloaded.savedResumePosition(for: podcast) == 615)
        #expect(reloaded.customPlaybackRate(for: podcast) == 1.5)

        // AudioPlayerService auto-seeks to saved bookmark and applies per-track rate vs global rate
        let backend = MockBackend()
        let service = AudioPlayerService(
            backend: backend,
            playbackResolver: PlaybackResolver(),
            originProviderLookup: { _ in nil },
            resolversProvider: { [] },
            localMediaLookup: { track, quality in
                ResolvedMediaSource(url: URL(string: "https://example.com/\(track.id).mp3")!, quality: quality, resolverId: "mock")
            }
        )
        service.longAudioBookmarkStore = reloaded
        service.playbackRate = 1.0

        service.play(tracks: [podcast, song], startIndex: 0)
        #expect(backend.seekHistory.last == 615)
        #expect(service.effectivePlaybackRate == 1.5)
        #expect(backend.rateHistory.last == 1.5)

        // Temporary 2.0x boost overrides without mutating global or per-track rate
        service.temporaryPlaybackRateOverride = 2.0
        #expect(service.effectivePlaybackRate == 2.0)
        service.temporaryPlaybackRateOverride = nil
        #expect(service.effectivePlaybackRate == 1.5)

        // Switching to normal song restores global 1.0x rate
        service.playTrackAt(index: 1)
        #expect(service.effectivePlaybackRate == 1.0)
        #expect(backend.rateHistory.last == 1.0)

        // Completing podcast clears resume position while keeping custom rate
        reloaded.recordProgress(2390, duration: 2400, for: podcast)
        #expect(reloaded.savedResumePosition(for: podcast) == nil)
        #expect(reloaded.customPlaybackRate(for: podcast) == 1.5)
    }
}
