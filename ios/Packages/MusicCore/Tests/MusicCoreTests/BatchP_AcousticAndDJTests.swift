@preconcurrency import AVFoundation
import Foundation
import Testing
@testable import MusicCore

@Suite("Batch P: Acoustic Crossfeed/Mono, Parametric EQ, Batch Album LUFS & Smart DJ BPM Tests")
struct BatchP_AcousticAndDJTests {

    // MARK: - Helpers

    private func makeSine(
        frequency: Double,
        sampleRate: Double,
        count: Int,
        amplitude: Float = 0.5
    ) -> [Float] {
        let omega = 2.0 * Double.pi * frequency / sampleRate
        return (0..<count).map { i in
            amplitude * Float(sin(omega * Double(i)))
        }
    }

    private func rms(_ samples: [Float]) -> Float {
        guard !samples.isEmpty else { return 0 }
        let sumSq = samples.reduce(Float(0)) { $0 + $1 * $1 }
        return sqrtf(sumSq / Float(samples.count))
    }

    private func writeTempWAV(
        channels: [[Float]],
        sampleRate: Double = 44_100.0
    ) throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("batchp-\(UUID().uuidString).wav")
        let channelCount = AVAudioChannelCount(max(1, channels.count))
        let frameCount = AVAudioFrameCount(channels.first?.count ?? 0)
        guard let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: channelCount),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frameCount) else {
            throw NSError(domain: "BatchPTests", code: 1)
        }
        buffer.frameLength = frameCount
        if let floatData = buffer.floatChannelData {
            for c in 0..<Int(channelCount) {
                channels[c].withUnsafeBufferPointer { src in
                    guard let base = src.baseAddress else { return }
                    memcpy(floatData[c], base, Int(frameCount) * MemoryLayout<Float>.size)
                }
            }
        }
        let file = try AVAudioFile(
            forWriting: url,
            settings: format.settings,
            commonFormat: .pcmFormatFloat32,
            interleaved: false
        )
        try file.write(from: buffer)
        return url
    }

    // MARK: - 1. Crossfeed + L/R Stereo Balance + Mono Downmix

    @Test("Crossfeed bleeds delayed low-passed L-only impulse into R, attenuates highs, balance scales channel, mono downmix makes L == R")
    func crossfeedBalanceAndMonoDownmix() {
        let sr = 48_000.0

        // 1a. L-only impulse -> delayed low-pass bleed into R channel
        var cfSettings = EqualizerSettings(isEnabled: true, crossfeedPreset: .meier)
        #expect(cfSettings.crossfeedEnabled == true)
        #expect(cfSettings.effectiveCrossfeedPreset == .meier)

        let cfDSP = AudioEqualizerTapProcessor(sampleRate: sr, settings: cfSettings, channelCount: 2)
        var impulseL = [Float](repeating: 0, count: 512)
        var impulseR = [Float](repeating: 0, count: 512)
        impulseL[0] = 1.0
        cfDSP.processStereoBuffers(left: &impulseL, right: &impulseR)

        // Expected ITD delay for Meier (300 us at 48 kHz = ~14 samples): R should be silent before delay, non-zero after.
        #expect(impulseR[0] == 0)
        #expect(impulseR[5] == 0)
        let bleedPeak = impulseR.dropFirst(10).map(abs).max() ?? 0
        #expect(bleedPeak > 0.01)

        // Verify low-pass character: 200 Hz L-only sine bleeds significantly more into R than 8 kHz L-only sine
        let lowDSP = EqualizerDSP(sampleRate: sr, settings: cfSettings, channelCount: 2)
        var lowL = makeSine(frequency: 200, sampleRate: sr, count: 4096, amplitude: 0.6)
        var lowR = [Float](repeating: 0, count: 4096)
        lowDSP.processStereoBuffers(left: &lowL, right: &lowR)
        let lowBleedRMS = rms(Array(lowR.dropFirst(512)))

        let highDSP = EqualizerDSP(sampleRate: sr, settings: cfSettings, channelCount: 2)
        var highL = makeSine(frequency: 8000, sampleRate: sr, count: 4096, amplitude: 0.6)
        var highR = [Float](repeating: 0, count: 4096)
        highDSP.processStereoBuffers(left: &highL, right: &highR)
        let highBleedRMS = rms(Array(highR.dropFirst(512)))
        #expect(lowBleedRMS > highBleedRMS * 4.0)

        // 1b. L/R Stereo Balance attenuation (clamped -1...1)
        cfSettings = EqualizerSettings(isEnabled: true, stereoBalance: 2.5)
        #expect(cfSettings.stereoBalance == 1.0)
        let rightPanSettings = EqualizerSettings(isEnabled: true, stereoBalance: 0.6)
        let balDSP = EqualizerDSP(sampleRate: sr, settings: rightPanSettings, channelCount: 2)
        var balL = [Float](repeating: 0.5, count: 128)
        var balR = [Float](repeating: 0.5, count: 128)
        balDSP.processStereoBuffers(left: &balL, right: &balR)
        #expect(abs(balL[64] - 0.2) < 0.01)
        #expect(abs(balR[64] - 0.5) < 0.01)

        // 1c. Mono Downmix produces exact L == R equality
        let monoSettings = EqualizerSettings(isEnabled: true, monoDownmixEnabled: true)
        let monoDSP = EqualizerDSP(sampleRate: sr, settings: monoSettings, channelCount: 2)
        var mL = makeSine(frequency: 440, sampleRate: sr, count: 512, amplitude: 0.8)
        var mR = makeSine(frequency: 1100, sampleRate: sr, count: 512, amplitude: 0.2)
        monoDSP.processStereoBuffers(left: &mL, right: &mR)
        let maxLRDiff = zip(mL, mR).map { abs($0 - $1) }.max() ?? 1.0
        #expect(maxLRDiff < 1e-6)
        #expect(rms(mL) > 0.1)
    }

    // MARK: - 2. Parametric EQ (RBJ Biquads) + Backward-Compatible Decoding

    @Test("PEQ peaking/lowShelf/highShelf biquads match analytical magnitude response and legacy EqualizerSettings JSON decodes safely")
    func parametricEQResponseAndLegacyDecoding() throws {
        let sr = 48_000.0

        // Peaking +6 dB @ 1 kHz
        let peakBand = ParametricEQBand(enabled: true, filterType: .peaking, frequency: 1000, gainDB: 6.0, q: 1.41)
        #expect(abs(peakBand.magnitudeDB(atFrequency: 1000, sampleRate: sr) - 6.0) < 0.15)
        #expect(abs(peakBand.magnitudeDB(atFrequency: 50, sampleRate: sr)) < 0.3)

        // LowShelf +8 dB @ 150 Hz -> full +8 dB well below corner (40 Hz), ~0 dB well above (4 kHz)
        let lowShelfBand = ParametricEQBand(enabled: true, filterType: .lowShelf, frequency: 150, gainDB: 8.0, q: 0.7071)
        #expect(abs(lowShelfBand.magnitudeDB(atFrequency: 35, sampleRate: sr) - 8.0) < 0.6)
        #expect(abs(lowShelfBand.magnitudeDB(atFrequency: 4000, sampleRate: sr)) < 0.3)

        // HighShelf -6 dB @ 6 kHz -> near 0 dB at 200 Hz, ~ -6 dB near 16 kHz
        let highShelfBand = ParametricEQBand(enabled: true, filterType: .highShelf, frequency: 6000, gainDB: -6.0, q: 0.7071)
        #expect(abs(highShelfBand.magnitudeDB(atFrequency: 200, sampleRate: sr)) < 0.3)
        #expect(highShelfBand.magnitudeDB(atFrequency: 16000, sampleRate: sr) < -5.0)

        // Verify actual real-time DSP cascade matches analytical peaking +6 dB gain at 1 kHz
        let peqSettings = EqualizerSettings(
            isEnabled: true,
            parametricEQEnabled: true,
            parametricBands: [peakBand]
        )
        let dsp = EqualizerDSP(sampleRate: sr, settings: peqSettings, channelCount: 2)
        let inputSine = makeSine(frequency: 1000, sampleRate: sr, count: 4096, amplitude: 0.2)
        var procL = inputSine
        var procR = inputSine
        dsp.processStereoBuffers(left: &procL, right: &procR)
        let inRMS = rms(Array(inputSine.dropFirst(1024)))
        let outRMS = rms(Array(procL.dropFirst(1024)))
        let measuredGainDB = 20.0 * log10(Double(outRMS / inRMS))
        #expect(abs(measuredGainDB - 6.0) < 0.4)

        // Verify backward-compatible decoding of minimal legacy JSON without new Feature #3/#4/#6 fields
        let legacyJSON = Data(#"{"isEnabled":true,"preset":"vocal","bandGainsDB":[0,1,4,2,0],"crossfeedEnabled":true,"balance":-0.25}"#.utf8)
        let decoded = try JSONDecoder().decode(EqualizerSettings.self, from: legacyJSON)
        #expect(decoded.isEnabled == true)
        #expect(decoded.crossfeedEnabled == true)
        #expect(decoded.crossfeedPreset == .cmoy)
        #expect(abs(decoded.stereoBalance - (-0.25)) < 0.001)
        #expect(decoded.monoDownmixEnabled == false)
        #expect(decoded.parametricEQEnabled == false)
        #expect(decoded.parametricBands.isEmpty)
        #expect(decoded.smartDJCrossfadeEnabled == false)
    }

    // MARK: - 3. Batch Album LUFS Scanner, Aggregation, Persistence & Cancellation

    @Test("BatchLoudnessScanner aggregates power-domain Album LUFS, persists album cache for ReplayGainReader, and supports cancellation")
    func batchAlbumLUFSScanCacheAndCancellation() async throws {
        let sr = 48_000.0
        let quietSine = makeSine(frequency: 1000, sampleRate: sr, count: Int(sr * 1.2), amplitude: 0.1)  // ~ -20 LUFS
        let loudSine = makeSine(frequency: 1000, sampleRate: sr, count: Int(sr * 1.2), amplitude: 0.5)   // ~ -6.02 LUFS

        let quietURL = try writeTempWAV(channels: [quietSine, quietSine], sampleRate: sr)
        let loudURL = try writeTempWAV(channels: [loudSine, loudSine], sampleRate: sr)
        defer {
            try? FileManager.default.removeItem(at: quietURL)
            try? FileManager.default.removeItem(at: loudURL)
        }

        let suite = "test.batchp.lufs.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let cache = LoudnessGainCache(defaults: defaults)
        let analyzer = LoudnessAnalyzer(cache: cache)
        let scanner = BatchLoudnessScanner(analyzer: analyzer)

        let items = [
            BatchLoudnessInputItem(id: "t1", title: "Quiet Intro", artist: "Artist A", albumName: "Album One", fileURL: quietURL),
            BatchLoudnessInputItem(id: "t2", title: "Loud Chorus", artist: "Artist A", albumName: "Album One", fileURL: loudURL)
        ]

        let result = await scanner.scan(items: items, forceRescan: true)
        #expect(result.isRunning == false)
        #expect(result.isCancelled == false)
        #expect(result.completedCount == 2)
        #expect(result.albumResults.count == 1)

        let album = try #require(result.albumResults.first)
        #expect(album.scannedTrackCount == 2)
        // Energy mean of 0.1^2 (0.01) and 0.5^2 (0.25) = 0.13 -> 10*log10(0.13) ≈ -8.86 LUFS
        #expect(album.albumMeasurement.integratedLUFS > -10.0 && album.albumMeasurement.integratedLUFS < -8.0)
        #expect(abs(album.albumMeasurement.truePeakLinear - 0.5) < 0.02)

        // Verify persistence across a fresh cache instance & ReplayGainReader album lookup
        let reloadedCache = LoudnessGainCache(defaults: defaults)
        let cachedAlbum = reloadedCache.albumMeasurement(forTrackKey: "t1")
        #expect(cachedAlbum != nil)
        #expect(abs((cachedAlbum?.integratedLUFS ?? 0) - album.albumMeasurement.integratedLUFS) < 0.05)

        let reloadedAnalyzer = LoudnessAnalyzer(cache: reloadedCache)
        let resolvedRG = await ReplayGainReader.resolveGainInfo(
            for: quietURL,
            cacheKey: "t1",
            targetLUFS: -14.0,
            analyzer: reloadedAnalyzer
        )
        #expect(resolvedRG?.albumGainDB != nil)
        #expect(resolvedRG?.albumPeak != nil)

        // Verify cancellation stops scanning early
        let cancelScanner = BatchLoudnessScanner(analyzer: analyzer)
        let manyItems = (0..<6).map { idx in
            BatchLoudnessInputItem(id: "c-\(idx)", title: "Track \(idx)", artist: "A", albumName: "Cancel Album", fileURL: quietURL)
        }
        let cancelledProgress = await cancelScanner.scan(
            items: manyItems,
            forceRescan: true,
            measureItem: { item, _ in
                if item.id == "c-1" {
                    cancelScanner.cancel()
                }
                return try analyzer.analyze(fileURL: quietURL)
            }
        )
        #expect(cancelledProgress.isCancelled == true)
        #expect(cancelledProgress.completedCount < manyItems.count)
    }

    // MARK: - 4. BPM Detection (120 BPM Click Track) & Smart DJ Crossfade Planner

    @Test("BPMAndBeatMixAnalyzer detects synthetic 120 BPM click track within ±3 BPM and plans bar-aligned crossfade")
    func bpmClickTrackAndSmartDJPlan() async throws {
        let sr = 44_100.0
        let durationSeconds = 12.0
        let totalFrames = Int(sr * durationSeconds)
        var clickTrack = [Float](repeating: 0, count: totalFrames)

        // Synthesize crisp 120 BPM percussive clicks (beat every 0.500s starting at 0.250s)
        let beatPeriod = 0.5
        let firstBeat = 0.25
        var beatTime = firstBeat
        while beatTime < durationSeconds - 0.1 {
            let startIdx = Int((beatTime * sr).rounded())
            let clickLen = Int(sr * 0.03) // 30 ms exponentially decaying burst
            for i in 0..<clickLen where startIdx + i < totalFrames {
                let env = Float(exp(-Double(i) / (sr * 0.006)))
                let osc = Float(sin(2.0 * Double.pi * 800.0 * Double(i) / sr))
                clickTrack[startIdx + i] = 0.9 * env * osc
            }
            beatTime += beatPeriod
        }

        let wavURL = try writeTempWAV(channels: [clickTrack, clickTrack], sampleRate: sr)
        defer { try? FileManager.default.removeItem(at: wavURL) }

        let suite = "test.batchp.bpm.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let analyzer = BPMAndBeatMixAnalyzer(cache: BPMAnalysisCache(defaults: defaults))
        let detected = try await analyzer.analyzeAndCache(fileURL: wavURL, cacheKey: "click-120")

        #expect(abs(detected.bpm - 120.0) <= 3.0)
        #expect(detected.confidence >= 0.45)
        #expect(detected.isReliable == true)
        #expect(detected.firstBeatSeconds < 1.0)
        #expect(detected.lastBeatSeconds > 10.0)

        // Verify persisted BPM cache round-trip
        let reloadedCache = BPMAnalysisCache(defaults: defaults)
        let cached = reloadedCache.analysis(forKey: "click-120")
        #expect(cached != nil)
        #expect(abs((cached?.bpm ?? 0) - detected.bpm) < 0.1)

        // Verify SmartDJCrossfadePlanner aligns overlap to 8 beats (4.0s at 120 BPM) for compatible tempos
        let outgoing = TrackBPMAnalysis(
            bpm: 120.0,
            confidence: 0.9,
            firstBeatSeconds: 0.25,
            lastBeatSeconds: 178.25,
            durationSeconds: 180.0
        )
        let incoming = TrackBPMAnalysis(
            bpm: 122.0,
            confidence: 0.88,
            firstBeatSeconds: 0.40,
            lastBeatSeconds: 190.40,
            durationSeconds: 192.0
        )

        let plan = SmartDJCrossfadePlanner.plan(
            outgoing: outgoing,
            incoming: incoming,
            defaultCrossfadeSeconds: 4.0,
            enabled: true
        )
        #expect(plan.enabled == true)
        #expect(plan.alignedBeats == 8)
        #expect(abs(plan.overlapSeconds - 4.0) < 0.05)
        #expect(abs(plan.cueInSeconds - 0.40) < 0.01)
        #expect(abs(plan.cueOutSeconds - 174.25) < 0.05)
        #expect(abs(plan.tempoRatio - (122.0 / 120.0)) < 0.01)

        // Disabled mode returns disabled plan cleanly
        let disabledPlan = SmartDJCrossfadePlanner.plan(
            outgoing: outgoing,
            incoming: incoming,
            defaultCrossfadeSeconds: 3.0,
            enabled: false
        )
        #expect(disabledPlan.enabled == false)
        #expect(disabledPlan.alignedBeats == 0)
        #expect(abs(disabledPlan.overlapSeconds - 3.0) < 0.01)
    }
}
