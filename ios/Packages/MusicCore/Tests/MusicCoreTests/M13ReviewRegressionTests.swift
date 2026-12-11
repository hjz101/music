import Foundation
import Testing
@testable import MusicCore

@Suite("M13 Pro Review Regression Tests")
struct M13ReviewRegressionTests {
    @MainActor
    private final class MockBackend: AudioPlayerBackend {
        var onTimeUpdate: (@MainActor (TimeInterval) -> Void)?
        var onDurationUpdate: (@MainActor (TimeInterval) -> Void)?
        var onDidPlayToEnd: (@MainActor () -> Void)?
        var onPlaybackFailed: (@MainActor (String) -> Void)?
        var onRemoteCommand: (@MainActor (RemotePlaybackCommand) -> Void)?
        var seekHistory: [TimeInterval] = []

        func load(source: ResolvedMediaSource) {}
        func play() {}
        func pause() {}
        func seek(to time: TimeInterval) { seekHistory.append(time) }
        func updateNowPlaying(track: Track, elapsed: TimeInterval, duration: TimeInterval, rate: Float) {}
    }

    @Test("YRC preserves parenthesized text, Enhanced LRC respects closing word tag, and JSON metadata is skipped")
    func yrcAndEnhancedLRCEdgeCases() {
        let yrc = "[12000,3500](12000,1000,0)Hello (Ooh)(13000,1500,0) World"
        let doc = LRCParser.parse(lyric: yrc, translation: "[00:12.10]你好世界")
        #expect(doc.lines.count == 1)
        #expect(doc.lines[0].text == "Hello (Ooh) World")
        #expect(doc.lines[0].translation == "你好世界")

        let enhanced = "[00:10.00]<00:10.00>Hello <00:10.50>world<00:11.80>"
        let eDoc = LRCParser.parse(lyric: enhanced)
        #expect(eDoc.lines[0].segments.count == 2)
        #expect(abs(eDoc.lines[0].segments[1].endTime - 11.80) < 0.01)

        // NetEase YRC JSON metadata line should not leak in plain-text fallback
        let jsonOnly = """
        {"t":0,"c":[{"tx":"作词: 方文山"}]}
        普通纯文本歌词
        """
        let plain = LRCParser.parse(lyric: jsonOnly)
        #expect(plain.lines.map(\.text) == ["普通纯文本歌词"])
    }

    @Test("Translation [offset:] aligns properly with main lyrics")
    func translationOffsetAlignment() {
        let main = "[00:10.00]Line One"
        let trans = "[offset:1000]\n[00:11.00]第一行"
        let doc = LRCParser.parse(lyric: main, translation: trans)
        #expect(doc.lines.first?.translation == "第一行")
    }

    @Test("Japanese pronunciation preserves punctuation and mixed English cleanly")
    func japanesePronunciationPreservesPunctuation() {
        let out = LyricPronunciationEngine.pronunciation(for: "ありがとう！世界", mode: .foreignOnly)
        #expect(out != nil)
        #expect(out?.contains("！") == true)
    }

    @MainActor
    @Test("Long-audio bookmark survives pre-seek 0.0 callback and respects explicit seek-to-0 & snapshot resume")
    func longAudioBookmarkPreSeekAndExplicitSeek() {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("MusicCore-M13Reg-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let suiteName = "MusicCore.M13Reg.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = LongAudioBookmarkStore(directory: dir, defaults: defaults)
        let podcast = Track(id: "ep9", sourceId: "pod", sourceKind: .plugin, title: "Deep Dive", artist: "Host", duration: 2400)
        store.recordProgress(615, duration: 2400, for: podcast, forceFlush: true)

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
        service.longAudioBookmarkStore = store

        service.play(tracks: [podcast], startIndex: 0)
        #expect(backend.seekHistory.last == 615)

        // Simulate AVPlayer firing 0.0 during initial buffering before pending seek lands
        backend.onTimeUpdate?(0.0)
        #expect(service.currentTime == 615)
        #expect(store.savedResumePosition(for: podcast) == 615)

        // Seek lands near target, then user explicitly seeks to 0 -> bookmark must clear and stay at 0
        backend.onTimeUpdate?(615.2)
        service.seek(to: 0)
        #expect(store.savedResumePosition(for: podcast) == nil)

        // Late onDurationUpdate after user sought to 0 must NOT jump back to old bookmark
        store.recordProgress(500, duration: 2400, for: podcast, forceFlush: true)
        backend.onDurationUpdate?(2400)
        #expect(service.currentTime == 0)

        // Restoring snapshot at 0 and tapping play must NOT jump back to stale bookmark
        service.restore(snapshot: PlaybackSnapshot(queue: [podcast], currentIndex: 0, playMode: .sequential, positionSeconds: 0, preferredQuality: .q320k))
        backend.seekHistory.removeAll()
        service.togglePlayPause()
        #expect(backend.seekHistory.isEmpty)
    }

    @MainActor
    @Test("Pomodoro multi-phase catch-up preserves overshoot and pauses safely after multi-hour suspension")
    func pomodoroMultiPhaseCatchUpAndStaleWake() {
        let suiteName = "MusicCore.M13PomoReg.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let manager = PomodoroFocusManager(defaults: defaults)
        manager.updateConfig(PomodoroConfig(focusMinutes: 10, shortBreakMinutes: 2, longBreakMinutes: 5, cyclesPerLongBreak: 4))
        var resumeCount = 0
        manager.onShouldResumeMusic = { resumeCount += 1 }

        let t0 = Date(timeIntervalSince1970: 1_700_000_000)
        manager.start(now: t0)
        #expect(resumeCount == 1)

        // 13 minutes elapsed = 10m focus + 2m shortBreak + 1m into next focus
        manager.tick(now: t0.addingTimeInterval(13 * 60))
        #expect(manager.phase == .focus)
        #expect(manager.completedFocusCyclesToday == 1)
        #expect(abs(manager.remainingSeconds - 9 * 60) < 1.0)
        // Overshoot was 3m (>= 120s), so unexpected music auto-resume is suppressed
        #expect(resumeCount == 1)

        // Multi-hour suspension (>2h) pauses cleanly instead of spinning endlessly or starting music
        manager.tick(now: t0.addingTimeInterval(5 * 3600))
        #expect(!manager.isRunning)
        #expect(resumeCount == 1)
    }
}
