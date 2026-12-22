import Foundation
import Testing
@testable import MusicCore

private final class M6ToolBackend: AudioPlayerBackend {
    var onTimeUpdate: (@MainActor (TimeInterval) -> Void)?
    var onDurationUpdate: (@MainActor (TimeInterval) -> Void)?
    var onDidPlayToEnd: (@MainActor () -> Void)?
    var onPlaybackFailed: (@MainActor (String) -> Void)?
    var onRemoteCommand: (@MainActor (RemotePlaybackCommand) -> Void)?

    var seeks: [TimeInterval] = []

    func load(source: ResolvedMediaSource) {}
    func play() {}
    func pause() {}
    func seek(to time: TimeInterval) { seeks.append(time) }
    func updateNowPlaying(track: Track, elapsed: TimeInterval, duration: TimeInterval, rate: Float) {}
}

@Suite("M6 Listening Tools (A-B Loop & Preamp Gain) Tests")
struct M6ListeningToolsTests {
    @Test("A-B loop marks start, marks end, loops back at end, and clears on track switch")
    @MainActor
    func abLoopStateMachineAndLoopback() {
        let backend = M6ToolBackend()
        let service = AudioPlayerService(
            backend: backend,
            originProviderLookup: { _ in nil },
            resolversProvider: { [] },
            localMediaLookup: { t, q in ResolvedMediaSource(url: URL(fileURLWithPath: "/tmp/\(t.id).mp3"), quality: q, resolverId: "local") }
        )
        let t1 = Track(id: "1", sourceId: "local", sourceKind: .local, title: "A", artist: "X")
        let t2 = Track(id: "2", sourceId: "local", sourceKind: .local, title: "B", artist: "X")
        service.play(tracks: [t1, t2], startIndex: 0)
        backend.onDurationUpdate?(180)

        // Mark A at 30s
        backend.onTimeUpdate?(30)
        service.cycleABLoop()
        #expect(service.abLoop == ABLoopRange(start: 30, end: nil))

        // Mark B at 45s -> seeks back to 30s immediately
        backend.onTimeUpdate?(45)
        service.cycleABLoop()
        #expect(service.abLoop == ABLoopRange(start: 30, end: 45))
        #expect(backend.seeks.last == 30)

        // Reaching 45.2s automatically loops back to 30s
        backend.onTimeUpdate?(45.2)
        #expect(backend.seeks.last == 30)

        // Switching track clears A-B loop
        service.next()
        #expect(service.abLoop == nil)
    }

    @Test("A-B controls and shortcut share one range, including manual seek and finite EOF loops")
    @MainActor
    func abLoopSharedControls() throws {
        let backend = M6ToolBackend()
        let service = AudioPlayerService(
            backend: backend, originProviderLookup: { _ in nil }, resolversProvider: { [] },
            localMediaLookup: { _, q in ResolvedMediaSource(url: URL(fileURLWithPath: "/tmp/ab.wav"), quality: q, resolverId: "local") }
        )
        let tracks = ["a", "b"].map { Track(id: $0, sourceId: "local", sourceKind: .local, title: $0, artist: "X", duration: 10) }
        service.play(tracks: tracks)
        let engine = service.abChorusEngine
        #expect(service.setABLoopRange(start: 1, end: 3, maxLoops: 3))
        backend.onTimeUpdate?(3.1)
        #expect(engine.abState.completedLoops == 1)
        backend.onTimeUpdate?(1.1)
        engine.nudgeA(by: 0.5, trackDuration: 10)
        #expect(service.abLoop == ABLoopRange(start: 1.5, end: 3))
        #expect(engine.abState.completedLoops == 1)
        service.cycleABLoop()
        let seeks = backend.seeks
        backend.onTimeUpdate?(3.2)
        #expect(backend.seeks == seeks)
        #expect(!engine.abState.isActive)
        service.clearABLoop()
        backend.onTimeUpdate?(2)
        service.cycleABLoop()
        #expect(engine.abState.phase == .markASet(start: 2))
        backend.onTimeUpdate?(4)
        service.cycleABLoop()
        #expect(engine.abState.isLooping)
        service.seek(to: 5)
        #expect(!engine.abState.isActive)
        #expect(service.setABLoopRange(start: 1, end: 9, maxLoops: 3))
        service.markABStart()
        #expect(service.abLoop == ABLoopRange(start: 5, end: nil))
        backend.onTimeUpdate?(6)
        #expect(service.markABEnd(maxLoops: 3))
        #expect(backend.seeks.last == 5)
        #expect(engine.abState.maxLoops == 3)
        #expect(service.setABLoopRange(start: 2, end: 10, maxLoops: 2))
        backend.onDidPlayToEnd?()
        #expect(engine.abState.completedLoops == 1)
        backend.onTimeUpdate?(2.1)
        backend.onDidPlayToEnd?()
        #expect(service.currentTrack?.id == "b")
        #expect(service.abLoop == nil)
    }

    @Test("EqualizerDSP applies preamp gain (+6dB / -6dB) and decodes legacy JSON without preampGainDB")
    func preampGainAndLegacyDecode() throws {
        let legacyJSON = Data(#"{"isEnabled":true,"preset":"flat","bandGainsDB":[0,0,0,0,0]}"#.utf8)
        let decoded = try JSONDecoder().decode(EqualizerSettings.self, from: legacyJSON)
        #expect(decoded.preampGainDB == 0)

        let sr = 44100.0
        var boosted = (0..<2048).map { i in 0.2 * sin(Float(2.0 * Double.pi * 1000.0 * Double(i) / sr)) }
        let beforeRMS = sqrt(boosted.dropFirst(512).reduce(0.0) { $0 + Double($1) * Double($1) } / 1536.0)

        let boostSettings = EqualizerSettings(isEnabled: true, preset: .flat, bandGainsDB: [0, 0, 0, 0, 0], preampGainDB: 6.0)
        #expect(boostSettings.isEffectivelyActive == true)
        let dspBoost = EqualizerDSP(sampleRate: sr, settings: boostSettings)
        boosted.withUnsafeMutableBufferPointer { dspBoost.process(channel: 0, samples: $0.baseAddress!, count: $0.count) }
        let afterRMS = sqrt(boosted.dropFirst(512).reduce(0.0) { $0 + Double($1) * Double($1) } / 1536.0)
        let gainDB = 20.0 * log10(afterRMS / beforeRMS)
        #expect(gainDB > 5.5 && gainDB < 6.5)

        var cut = (0..<2048).map { i in 0.2 * sin(Float(2.0 * Double.pi * 1000.0 * Double(i) / sr)) }
        let cutSettings = EqualizerSettings(isEnabled: true, preset: .flat, bandGainsDB: [0, 0, 0, 0, 0], preampGainDB: -6.0)
        let dspCut = EqualizerDSP(sampleRate: sr, settings: cutSettings)
        cut.withUnsafeMutableBufferPointer { dspCut.process(channel: 0, samples: $0.baseAddress!, count: $0.count) }
        let cutRMS = sqrt(cut.dropFirst(512).reduce(0.0) { $0 + Double($1) * Double($1) } / 1536.0)
        let cutDB = 20.0 * log10(cutRMS / beforeRMS)
        #expect(cutDB < -5.5 && cutDB > -6.5)
    }
}
