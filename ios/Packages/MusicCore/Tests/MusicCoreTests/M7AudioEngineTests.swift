import Foundation
import Testing
@testable import MusicCore

@MainActor
private final class M7RouteMockBackend: AudioPlayerBackend {
    var onTimeUpdate: (@MainActor @Sendable (TimeInterval) -> Void)?
    var onDurationUpdate: (@MainActor @Sendable (TimeInterval) -> Void)?
    var onDidPlayToEnd: (@MainActor @Sendable () -> Void)?
    var onPlaybackFailed: (@MainActor @Sendable (String) -> Void)?
    var onRemoteCommand: (@MainActor @Sendable (RemotePlaybackCommand) -> Void)?

    var appliedPolicies: [AudioRoutePolicy] = []
    var playCount = 0
    var pauseCount = 0

    func load(source: ResolvedMediaSource) {}
    func load(source: ResolvedMediaSource, cacheKey: String?) {}
    func play() { playCount += 1 }
    func pause() { pauseCount += 1 }
    func seek(to time: TimeInterval) {}
    func updateNowPlaying(track: Track, elapsed: TimeInterval, duration: TimeInterval, rate: Float) {}
    func setRoutePolicy(_ policy: AudioRoutePolicy) { appliedPolicies.append(policy) }
}

@Suite("M7.2 Loudness Normalization, Balance & Route Policy Tests")
struct M7AudioEngineTests {
    @Test("Stereo balance attenuates opposite channel cleanly without clipping")
    func stereoBalanceAttenuation() {
        let leftHeavy = EqualizerSettings(isEnabled: true, preset: .flat, balance: -0.5)
        let dsp = EqualizerDSP(sampleRate: 44100, settings: leftHeavy, channelCount: 2)

        var left: [Float] = [0.6, -0.6, 0.4, -0.4]
        var right: [Float] = [0.6, -0.6, 0.4, -0.4]
        left.withUnsafeMutableBufferPointer { dsp.process(channel: 0, samples: $0.baseAddress!, count: $0.count) }
        right.withUnsafeMutableBufferPointer { dsp.process(channel: 1, samples: $0.baseAddress!, count: $0.count) }

        #expect(abs(left[0] - 0.6) < 0.001)
        #expect(abs(right[0] - 0.3) < 0.001)

        // Legacy JSON without balance / loudnessNormalizationEnabled decodes safely
        let legacyJSON = #"{"isEnabled":true,"preset":"flat","bandGainsDB":[0,0,0,0,0]}"#.data(using: .utf8)!
        let decoded = try? JSONDecoder().decode(EqualizerSettings.self, from: legacyJSON)
        #expect(decoded?.balance == 0)
        #expect(decoded?.loudnessNormalizationEnabled == false)
    }

    @Test("Loudness normalizer boosts quiet audio, attenuates hot audio, and ignores near-silence")
    func loudnessNormalizationBehavior() {
        let settings = EqualizerSettings(isEnabled: true, preset: .flat, loudnessNormalizationEnabled: true)

        // 1. Quiet signal (RMS ~ 0.04) should be boosted toward target RMS ~ 0.1585 (clamped to +6dB = 2x)
        let quietDSP = EqualizerDSP(sampleRate: 44100, settings: settings, channelCount: 2)
        var quietOut: Float = 0
        for _ in 0..<40 {
            var block = (0..<2048).map { i -> Float in
                0.056 * sin(Float(i) * 2 * .pi * 440 / 44100)
            }
            block.withUnsafeMutableBufferPointer { quietDSP.process(channel: 0, samples: $0.baseAddress!, count: $0.count) }
            quietOut = block.map(abs).max() ?? 0
        }
        #expect(quietOut > 0.09)
        #expect(quietOut <= 0.99)

        // 2. Loud signal (peak 0.95, RMS ~ 0.67) should be attenuated down significantly
        let loudDSP = EqualizerDSP(sampleRate: 44100, settings: settings, channelCount: 2)
        var loudOut: Float = 1.0
        for _ in 0..<40 {
            var block = (0..<2048).map { i -> Float in
                0.95 * sin(Float(i) * 2 * .pi * 440 / 44100)
            }
            block.withUnsafeMutableBufferPointer { loudDSP.process(channel: 0, samples: $0.baseAddress!, count: $0.count) }
            loudOut = block.map(abs).max() ?? 1.0
        }
        #expect(loudOut < 0.45)

        // 3. Silence below noise gate (-45 dBFS) must NOT be boosted
        let silentDSP = EqualizerDSP(sampleRate: 44100, settings: settings, channelCount: 2)
        var silentBlock = Array(repeating: Float(0.001), count: 2048)
        silentBlock.withUnsafeMutableBufferPointer { silentDSP.process(channel: 0, samples: $0.baseAddress!, count: $0.count) }
        #expect(abs(silentBlock[0] - 0.001) < 0.0002)
    }

    @Test("AudioRoutePolicy syncs to backend and resumeIfPaused only resumes paused active tracks")
    @MainActor
    func routePolicyAndResumeIfPaused() {
        let backend = M7RouteMockBackend()
        let track = Track(id: "t1", sourceId: "local.single", sourceKind: .local, title: "Song", artist: "Artist", duration: 180)

        let player = AudioPlayerService(
            backend: backend,
            originProviderLookup: { _ in nil },
            resolversProvider: { [] },
            localMediaLookup: { t, _ in
                ResolvedMediaSource(url: URL(fileURLWithPath: "/tmp/\(t.id).flac"), quality: .flac, resolverId: "local")
            }
        )

        let customPolicy = AudioRoutePolicy(pauseOnHeadphonesDisconnect: false, resumeOnHeadphonesConnect: true)
        player.routePolicy = customPolicy
        #expect(backend.appliedPolicies.last == customPolicy)

        // Idle queue: resumeIfPaused must NOT start playback
        backend.onRemoteCommand?(.resumeIfPaused)
        #expect(player.status == .idle)
        #expect(backend.playCount == 0)

        // Manual pause: resumeIfPaused MUST NOT auto-resume
        player.play(tracks: [track], startIndex: 0)
        #expect(player.status == .playing)
        player.pause()
        #expect(player.status == .paused)

        let playsAfterManualPause = backend.playCount
        backend.onRemoteCommand?(.resumeIfPaused)
        #expect(player.status == .paused)
        #expect(backend.playCount == playsAfterManualPause)

        // Playing -> headphone disconnect pause -> reconnect resumeIfPaused resumes cleanly
        player.togglePlayPause()
        #expect(player.status == .playing)
        backend.onRemoteCommand?(.headphoneDisconnected)
        #expect(player.status == .paused)

        let playsBefore = backend.playCount
        backend.onRemoteCommand?(.resumeIfPaused)
        #expect(player.status == .playing)
        #expect(backend.playCount == playsBefore + 1)
    }
}
