import Foundation
import Testing
@testable import MusicCore

@Suite("M14 Pro Review Regression Tests")
struct M14ReviewRegressionTests {
    @MainActor
    private final class VisualizerMockBackend: AudioPlayerBackend {
        var onTimeUpdate: (@MainActor (TimeInterval) -> Void)?
        var onDurationUpdate: (@MainActor (TimeInterval) -> Void)?
        var onDidPlayToEnd: (@MainActor () -> Void)?
        var onPlaybackFailed: (@MainActor (String) -> Void)?
        var onRemoteCommand: (@MainActor (RemotePlaybackCommand) -> Void)?
        var seekHistory: [TimeInterval] = []
        var nextSnapshot: AudioVisualizerSnapshot = .silent()

        func load(source: ResolvedMediaSource) {}
        func play() {}
        func pause() {}
        func seek(to time: TimeInterval) { seekHistory.append(time) }
        func updateNowPlaying(track: Track, elapsed: TimeInterval, duration: TimeInterval, rate: Float) {}
        func readVisualizerSnapshot() -> AudioVisualizerSnapshot { nextSnapshot }
    }

    @MainActor
    @Test("Silence skip ignores stale visualizer snapshots and stalled time, and skips only on fresh advancing silence")
    func silenceSkipRequiresFreshAdvancingSignal() async {
        let backend = VisualizerMockBackend()
        let service = AudioPlayerService(
            backend: backend,
            playbackResolver: PlaybackResolver(),
            originProviderLookup: { _ in nil },
            resolversProvider: { [] },
            localMediaLookup: { track, quality in
                ResolvedMediaSource(url: URL(string: "https://example.com/\(track.id).mp3")!, quality: quality, resolverId: "mock")
            }
        )
        service.equalizerSettings = EqualizerSettings(
            isEnabled: true,
            preset: .flat,
            silenceSkipEnabled: true
        )
        let track = Track(id: "sil-1", sourceId: "s", sourceKind: .plugin, title: "Track", artist: "Artist", duration: 120)
        service.play(tracks: [track], startIndex: 0)
        backend.seekHistory.removeAll()

        // 1. Stale snapshot (hasFreshSignal == false, e.g. AirPlay or detached tap) must NEVER skip
        backend.nextSnapshot = AudioVisualizerSnapshot.silent()
        #expect(backend.nextSnapshot.hasFreshSignal == false)
        backend.onTimeUpdate?(10.0)
        try? await Task.sleep(nanoseconds: 1_750_000_000)
        backend.onTimeUpdate?(11.8)
        #expect(backend.seekHistory.isEmpty)

        // 2. Fresh silent snapshot with stalled time (buffering) must NOT skip
        backend.nextSnapshot = AudioVisualizerSnapshot(
            bands: [Float](repeating: 0, count: 24),
            waveform: [Float](repeating: 0, count: 48),
            leftLevel: 0,
            rightLevel: 0,
            leftPeak: 0,
            rightPeak: 0,
            isSilent: true,
            hasFreshSignal: true
        )
        backend.onTimeUpdate?(12.0)
        try? await Task.sleep(nanoseconds: 1_750_000_000)
        backend.onTimeUpdate?(12.0) // stalled!
        #expect(backend.seekHistory.isEmpty)

        // 3. Fresh silent snapshot with advancing time across >= 1.6s DOES skip forward
        backend.onTimeUpdate?(13.0)
        try? await Task.sleep(nanoseconds: 1_700_000_000)
        backend.onTimeUpdate?(14.7)
        #expect(backend.seekHistory.count == 1)
        #expect((backend.seekHistory.first ?? 0) > 15.5)
    }

    @Test("Post-Mid/Side peak metering prevents clipping at stereoWidth=2.0 with loudness normalization")
    func postMidSideMeteringPreventsClipping() {
        let n = 2048
        var left = (0..<n).map { i in 0.85 * sinf(2.0 * Float.pi * 440.0 * Float(i) / 44100.0) }
        var right = (0..<n).map { i in -0.85 * sinf(2.0 * Float.pi * 440.0 * Float(i) / 44100.0) } // pure side signal

        var settings = EqualizerSettings(isEnabled: true, loudnessNormalizationEnabled: true, stereoWidth: 2.0)
        settings.preset = .flat
        let dsp = EqualizerDSP(sampleRate: 44100, settings: settings)

        // Warm up limiter / loudness envelope across multiple frames
        for _ in 0..<4 {
            left.withUnsafeMutableBufferPointer { lb in
                right.withUnsafeMutableBufferPointer { rb in
                    dsp.processStereoPair(left: lb.baseAddress!, right: rb.baseAddress!, count: n)
                }
            }
        }
        let maxAbs = max(left.map(abs).max() ?? 0, right.map(abs).max() ?? 0)
        #expect(maxAbs <= 1.001)
    }

    @Test("365-day heatmap counts listen-only days without breaking streaks and computes weekday alignment")
    func heatmapListenOnlyDayAndLevelBucket() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0) ?? .gmt
        let now = cal.date(from: DateComponents(year: 2026, month: 12, day: 11, hour: 12))!
        let dayMinus0 = cal.date(byAdding: .day, value: 0, to: now)!
        let dayMinus1 = cal.date(byAdding: .day, value: -1, to: now)!
        let dayMinus2 = cal.date(byAdding: .day, value: -2, to: now)!

        let summary = ListeningHeatmapBuilder.build365DayHeatmap(
            dailyEntries: [
                (dayMinus0, 4, 900),
                (dayMinus1, 0, 1800), // long podcast listen without starting a new track play count
                (dayMinus2, 1, 240)   // 1/4 = 0.25 -> must map to level 1 (not 2)
            ],
            relativeTo: now
        )

        #expect((0...6).contains(summary.leadingWeekdayOffset))
        #expect(summary.activeDays == 3)
        #expect(summary.currentStreakDays == 3)
        #expect(summary.cells[summary.cells.count - 2].level == 1)
        #expect(summary.cells[summary.cells.count - 3].level == 1)
    }

    @Test("AudioSpectrumSink tracks hasFreshSignal accurately and EqualizerSettings.preset preserves silenceSkipEnabled")
    func sinkFreshnessAndPresetPreservation() {
        let sink = AudioSpectrumSink(bandCount: 24, waveformCount: 48)
        #expect(sink.snapshotFull().hasFreshSignal == false)

        let analyzer = AudioSpectrumAnalyzer(sampleRate: 44100, bandCount: 24, waveformCount: 48, sink: sink)
        let zeros = [Float](repeating: 0, count: 512)
        zeros.withUnsafeBufferPointer { analyzer.processMonoSamples($0.baseAddress!, count: $0.count) }
        let snap = sink.snapshotFull()
        #expect(snap.hasFreshSignal == true)
        #expect(snap.isSilent == true)

        let preset = EqualizerSettings.preset(.bassBoost, silenceSkipEnabled: true)
        #expect(preset.silenceSkipEnabled == true)
        #expect(preset.bandGainsDB.count == 5)
    }
}
