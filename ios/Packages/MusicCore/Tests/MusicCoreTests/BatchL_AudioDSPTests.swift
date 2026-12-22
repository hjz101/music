@preconcurrency import AVFoundation
import Foundation
import Testing
@testable import MusicCore

@Suite("Batch L: Audio DSP & Listening Enhancement Tests")
struct BatchL_AudioDSPTests {

    // MARK: - Helpers

    private func makeSine(
        frequency: Double,
        sampleRate: Double,
        durationSeconds: Double,
        amplitude: Float
    ) -> [Float] {
        let count = Int((durationSeconds * sampleRate).rounded())
        var out = [Float](repeating: 0, count: count)
        let omega = 2.0 * Double.pi * frequency / sampleRate
        for i in 0..<count {
            out[i] = amplitude * Float(sin(omega * Double(i)))
        }
        return out
    }

    private func writeTempWAV(
        channels: [[Float]],
        sampleRate: Double = 48_000.0
    ) throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("batchl-\(UUID().uuidString).wav")
        let channelCount = AVAudioChannelCount(max(1, channels.count))
        let frameCount = AVAudioFrameCount(channels.first?.count ?? 0)
        guard let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: channelCount),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frameCount) else {
            throw NSError(domain: "BatchLTests", code: 1)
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

    // MARK: - 1. ReplayGain & LUFS Loudness Normalization

    @Test("ITU-R BS.1770 LUFS scanner measures relative loudness, target -14 LUFS gain, and peak clipping guard")
    func lufsMeasurementAndTargetGain() {
        let sr = 48_000.0
        // Per ITU-R BS.1770-4, the -0.691 offset cancels K-weighting gain at 1 kHz so stereo 1 kHz sine of amp A reads ~20*log10(A) LUFS.
        // Quiet 1 kHz stereo sine (amplitude 0.1 -> ~ -20.00 LUFS)
        let quiet = makeSine(frequency: 1000, sampleRate: sr, durationSeconds: 1.2, amplitude: 0.1)
        let quietRes = LoudnessAnalyzer.measure(channels: [quiet, quiet], sampleRate: sr)
        #expect(abs(quietRes.integratedLUFS - (-20.0)) < 0.25)
        #expect(abs(quietRes.truePeakLinear - 0.1) < 0.01)
        // To reach -14 LUFS, quiet track needs ~ +6.0 dB boost (well below peak ceiling of +20 dB)
        let quietGain = quietRes.gainDB(forTargetLUFS: -14.0, preventClipping: true)
        #expect(quietGain > 5.5 && quietGain < 6.5)

        // Loud 1 kHz stereo sine (amplitude 0.8 -> ~ -1.94 LUFS)
        let loud = makeSine(frequency: 1000, sampleRate: sr, durationSeconds: 1.2, amplitude: 0.8)
        let loudRes = LoudnessAnalyzer.measure(channels: [loud, loud], sampleRate: sr)
        #expect(abs(loudRes.integratedLUFS - (-1.94)) < 0.25)
        // ~18.06 dB separation between amplitude 0.1 and 0.8
        let diff = loudRes.integratedLUFS - quietRes.integratedLUFS
        #expect(abs(diff - 18.06) < 0.25)
        // To reach -14 LUFS, loud track needs attenuation (clamped at -12.0 dB)
        let loudGain = loudRes.gainDB(forTargetLUFS: -14.0, preventClipping: true)
        #expect(loudGain <= -11.5 && loudGain >= -12.0)

        // Peak clipping guard: quiet average with high transient peak (0.95) caps boost to <= ~0.45 dB
        var transient = quiet
        transient[5000] = 0.95
        let peakLimited = LoudnessAnalyzer.measure(channels: [transient, transient], sampleRate: sr)
        let safeGain = peakLimited.gainDB(forTargetLUFS: -14.0, preventClipping: true)
        #expect(safeGain <= 0.5)
    }

    @Test("Reusing a source-local id with a different file must not reuse LUFS or silence boundaries")
    func audioCacheFileIdentity() async throws {
        let tone = makeSine(frequency: 1000, sampleRate: 48_000, durationSeconds: 3, amplitude: 0.4)
        let quiet = [Float](repeating: 0, count: 48_000) + tone.dropFirst(48_000).map { $0 / 10 }
        let first = try writeTempWAV(channels: [quiet])
        let next = try writeTempWAV(channels: [tone])
        defer { for url in [first, next] { try? FileManager.default.removeItem(at: url) } }
        let domain = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        let loudness = LoudnessAnalyzer(cache: LoudnessGainCache(defaults: defaults))
        let trim = SilenceTrimAnalyzer(cache: SilenceTrimCache(defaults: defaults))
        let a = try await loudness.analyzeAndCache(fileURL: first, cacheKey: "same")
        let lead = try await trim.analyzeAndCache(fileURL: first, cacheKey: "same")
        #expect(lead.leadInSeconds > 0.8)
        let b = try await loudness.analyzeAndCache(fileURL: next, cacheKey: "same")
        let fresh = try await trim.analyzeAndCache(fileURL: next, cacheKey: "same")
        #expect(b.integratedLUFS - a.integratedLUFS > 15)
        #expect(fresh.leadInSeconds == 0)
        #expect(try await loudness.analyzeAndCache(fileURL: next, cacheKey: "same") == b)
        try FileManager.default.removeItem(at: next)
        try FileManager.default.copyItem(at: first, to: next)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 12)], ofItemAtPath: next.path)
        let replaced = try await trim.analyzeAndCache(fileURL: next, cacheKey: "same")
        #expect(replaced.leadInSeconds > 0.8)
        let padded = try await trim.analyzeAndCache(fileURL: next, cacheKey: "same", config: .init(leadInPaddingSeconds: 0.4))
        #expect(padded.leadInSeconds < 0.7)
    }

    @Test("LoudnessAnalyzer scans AVAudioFile, persists cache, and supports album vs track ReplayGain modes")
    func avAudioFileLUFSAndCacheAndAlbumMode() async throws {
        let sr = 48_000.0
        let sine = makeSine(frequency: 1000, sampleRate: sr, durationSeconds: 1.0, amplitude: 0.25)
        let wavURL = try writeTempWAV(channels: [sine, sine], sampleRate: sr)
        defer { try? FileManager.default.removeItem(at: wavURL) }

        let suiteName = "test.batchl.lufs.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let cache = LoudnessGainCache(defaults: defaults)
        let analyzer = LoudnessAnalyzer(cache: cache)
        let measured = try await analyzer.analyzeAndCache(fileURL: wavURL, cacheKey: "track-lufs-1")
        // Amplitude 0.25 stereo 1 kHz -> 20*log10(0.25) ≈ -12.04 LUFS (BS.1770-4 calibrated at 1 kHz)
        #expect(abs(measured.integratedLUFS - (-12.04)) < 0.25)

        // Verify persistence across a fresh cache instance on the same UserDefaults
        let reloadedCache = LoudnessGainCache(defaults: defaults)
        let cached = reloadedCache.measurement(forKey: "track-lufs-1")
        #expect(cached != nil)
        #expect(abs((cached?.integratedLUFS ?? 0) - measured.integratedLUFS) < 0.01)

        // Album aggregation across a quiet track and a loud track
        let quietM = LoudnessMeasurement(integratedLUFS: -20.0, rmsDBFS: -22.0, truePeakLinear: 0.3, durationSeconds: 180)
        let loudM = LoudnessMeasurement(integratedLUFS: -10.0, rmsDBFS: -12.0, truePeakLinear: 0.9, durationSeconds: 180)
        let albumM = LoudnessAnalyzer.computeAlbumMeasurement(trackMeasurements: [quietM, loudM])
        #expect(albumM != nil)
        #expect((albumM?.integratedLUFS ?? -99) > -14.0 && (albumM?.integratedLUFS ?? 0) < -12.0)
        #expect(abs((albumM?.truePeakLinear ?? 0) - 0.9) < 0.001)

        // ReplayGainReader track vs album mode + target LUFS offset (-14 vs -18)
        let rg = ReplayGainReader.parse(tags: [
            "REPLAYGAIN_TRACK_GAIN": "-6.0 dB",
            "REPLAYGAIN_TRACK_PEAK": "0.80",
            "REPLAYGAIN_ALBUM_GAIN": "-2.0 dB",
            "REPLAYGAIN_ALBUM_PEAK": "0.95"
        ])
        #expect(rg != nil)
        #expect(rg?.effectiveSafeGainDB(mode: .off, targetLUFS: -14.0) == 0)
        // At -18 LUFS reference, track gain is -6.0 dB; at -14 LUFS (+4 dB target), track gain becomes -2.0 dB
        #expect(abs((rg?.effectiveSafeGainDB(mode: .track, targetLUFS: -18.0) ?? 0) - (-6.0)) < 0.05)
        #expect(abs((rg?.effectiveSafeGainDB(mode: .track, targetLUFS: -14.0) ?? 0) - (-2.0)) < 0.05)
        // Album mode at -14 LUFS wants -2 + 4 = +2 dB, clipped by album peak 0.95 (~+0.445 dB)
        let albumSafe = rg?.effectiveSafeGainDB(mode: .album, targetLUFS: -14.0, preventClipping: true) ?? 99
        #expect(albumSafe > 0.3 && albumSafe < 0.55)
    }

    // MARK: - 2. Independent Pitch Shift (±12 Semitones)

    @Test("PitchShiftSettings clamps ±12 semitones, decouples from playback rate on AVAudioUnitTimePitch, and renders PCM")
    @MainActor
    func pitchShiftConfigurationAndDecoupling() throws {
        // Clamping & frequency ratio
        let overHigh = PitchShiftSettings(semitones: 19, cents: 200)
        #expect(overHigh.semitones == 12.0)
        #expect(overHigh.cents == 100.0)
        #expect(overHigh.totalCents == 1200.0)
        #expect(abs(overHigh.frequencyRatio - 2.0) < 0.001)

        let overLow = PitchShiftSettings(semitones: -18, cents: -150)
        #expect(overLow.totalCents == -1200.0)
        #expect(abs(overLow.frequencyRatio - 0.5) < 0.001)

        // Independent AVAudioUnitTimePitch application decoupled from rate
        let backend = AVAudioPlayerBackend()
        let upFive = PitchShiftSettings(semitones: 5, cents: 25)
        backend.setPitchShift(upFive)
        backend.setPlaybackRate(1.5)
        #expect(backend.currentPitchShift() == upFive)
        #expect(abs(backend.timePitchUnit.pitch - 525.0) < 0.01)
        #expect(abs(backend.timePitchUnit.rate - 1.5) < 0.01)
        #expect(backend.timePitchUnit.bypass == false)

        // Changing rate back to 1.0 must NOT alter pitch
        backend.setPlaybackRate(1.0)
        #expect(abs(backend.timePitchUnit.pitch - 525.0) < 0.01)
        #expect(abs(backend.timePitchUnit.rate - 1.0) < 0.01)

        // Legacy EqualizerSettings JSON without pitchShift/replayGainMode/targetLUFS decodes cleanly
        let legacyJSON = #"{"isEnabled":true,"preset":"pop","bandGainsDB":[0,0,0,0,0]}"#.data(using: .utf8)!
        let decoded = try JSONDecoder().decode(EqualizerSettings.self, from: legacyJSON)
        #expect(decoded.pitchShift == .neutral)
        #expect(decoded.replayGainMode == .track)
        #expect(decoded.targetLUFS == LoudnessSettings.defaultTargetLUFS)

        // Offline AVAudioEngine + AVAudioUnitTimePitch real PCM rendering test
        let sr = 44_100.0
        let sine = makeSine(frequency: 440, sampleRate: sr, durationSeconds: 0.4, amplitude: 0.5)
        let format = AVAudioFormat(standardFormatWithSampleRate: sr, channels: 2)!
        let inputBuf = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(sine.count))!
        inputBuf.frameLength = AVAudioFrameCount(sine.count)
        for c in 0..<2 {
            sine.withUnsafeBufferPointer { src in
                _ = memcpy(inputBuf.floatChannelData![c], src.baseAddress!, sine.count * MemoryLayout<Float>.size)
            }
        }
        let shifted = try TimePitchProcessor.renderOffline(
            buffer: inputBuf,
            settings: PitchShiftSettings(semitones: 12),
            playbackRate: 1.0
        )
        #expect(shifted.frameLength > 0)
        let outSamples = Array(UnsafeBufferPointer(start: shifted.floatChannelData![0], count: Int(shifted.frameLength)))
        let maxAbs = outSamples.map(abs).max() ?? 0
        #expect(maxAbs > 0.05)
    }

    // MARK: - 3. AB Repeat & Chorus Peak Detection

    @Test("ABRepeatStateMachine handles A/B marks, loopback hysteresis, maxLoops completion, and nudging")
    func abRepeatStateMachineLifecycle() {
        var machine = ABRepeatStateMachine(minLoopDuration: 0.5)
        #expect(machine.state.isActive == false)

        // Mark A at 10s, reject B too close (10.2s), accept B at 20s with maxLoops = 2
        machine.markA(at: 10.0)
        #expect(machine.state.startTime == 10.0)
        #expect(machine.markB(at: 10.2) == false)
        #expect(machine.markB(at: 20.0, maxLoops: 2) == true)
        #expect(machine.state.isLooping == true)
        #expect(machine.state.asABLoopRange == ABLoopRange(start: 10.0, end: 20.0))

        // Mid-loop tick -> none
        #expect(machine.evaluatePlaybackTime(15.0) == .none)

        // Reaching B -> seekTo(10.0), completedLoops = 1
        #expect(machine.evaluatePlaybackTime(20.05) == .seekTo(10.0))
        #expect(machine.state.completedLoops == 1)

        // Duplicate tick before seek settles must be suppressed by hysteresis
        #expect(machine.evaluatePlaybackTime(20.08) == .none)

        // After seek arrives back at A, second loop reaches B -> completedAllLoops & resets to idle
        #expect(machine.evaluatePlaybackTime(10.1) == .none)
        #expect(machine.evaluatePlaybackTime(20.02) == .completedAllLoops)
        #expect(machine.state.isActive == false)

        // Micro-nudge A & B
        #expect(machine.setRange(start: 30.0, end: 40.0) == true)
        machine.nudgeA(by: -1.5, trackDuration: 180.0)
        machine.nudgeB(by: 2.0, trackDuration: 180.0)
        #expect(machine.state.startTime == 28.5)
        #expect(machine.state.endTime == 42.0)
    }

    @Test("ChorusPeakDetector locates loud chorus section on synthetic PCM buffer and AVAudioFile")
    func chorusPeakDetectionOnBufferAndFile() throws {
        let sr = 16_000.0
        // Build 32-second synthetic song:
        // 0–10s: quiet verse (amp 0.08)
        // 10–22s: loud chorus climax (amp 0.72, extra peak at 16s with amp 0.90)
        // 22–32s: quiet outro (amp 0.09)
        var samples = makeSine(frequency: 330, sampleRate: sr, durationSeconds: 10.0, amplitude: 0.08)
        let chorusPart1 = makeSine(frequency: 440, sampleRate: sr, durationSeconds: 5.5, amplitude: 0.72)
        let chorusPeak = makeSine(frequency: 523.25, sampleRate: sr, durationSeconds: 1.0, amplitude: 0.90)
        let chorusPart2 = makeSine(frequency: 440, sampleRate: sr, durationSeconds: 5.5, amplitude: 0.72)
        let outro = makeSine(frequency: 330, sampleRate: sr, durationSeconds: 10.0, amplitude: 0.09)
        samples.append(contentsOf: chorusPart1)
        samples.append(contentsOf: chorusPeak)
        samples.append(contentsOf: chorusPart2)
        samples.append(contentsOf: outro)

        let config = ChorusDetectorConfig(chorusWindowSeconds: 10.0, envelopePointCount: 64)
        let section = ChorusPeakDetector.detect(samples: samples, sampleRate: sr, config: config)
        #expect(section != nil)
        if let section {
            #expect(section.startTime >= 8.5 && section.startTime <= 13.0)
            #expect(section.endTime >= 18.5 && section.endTime <= 23.5)
            #expect(section.peakTime >= 14.5 && section.peakTime <= 17.5)
            #expect(section.confidence > 0.6)
            #expect(section.envelopeNormalized.count == 64)
        }

        // Verify AVAudioFile streaming path yields matching chorus boundaries
        let wavURL = try writeTempWAV(channels: [samples, samples], sampleRate: sr)
        defer { try? FileManager.default.removeItem(at: wavURL) }
        let fileSection = try ChorusPeakDetector.detect(fileURL: wavURL, config: config)
        #expect(fileSection != nil)
        if let fileSection {
            #expect(fileSection.startTime >= 8.5 && fileSection.startTime <= 13.5)
            #expect(fileSection.peakTime >= 14.0 && fileSection.peakTime <= 18.0)
            #expect(fileSection.confidence > 0.6)
        }
    }

    // MARK: - 4. Per-Device Audio Profile

    @Test("DeviceEQProfileStore binds AutoEQ, preamp, ReplayGain, pitch, and silence trim by UID and portName")
    func perDeviceAudioProfileMatchingAndPersistence() {
        let suiteName = "test.batchl.deviceprofile.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = DeviceEQProfileStore(defaults: defaults)
        let airpodsRouteA = AudioRouteDescriptor(uid: "AA:BB:CC:11:22:33-tacl", portName: "AirPods Pro", portType: "BluetoothA2DPOutput")
        let airpodsRouteB = AudioRouteDescriptor(uid: "DD:EE:FF:44:55:66-tacl", portName: "AirPods Pro", portType: "BluetoothA2DPOutput")
        let autoEQ = AutoEQCatalog.builtInProfiles.first!

        let profileA = store.captureCurrentProfile(
            for: airpodsRouteA,
            equalizerSettings: EqualizerSettings.preset(.vocal),
            autoEQ: autoEQ,
            preampDB: -3.5,
            replayGainMode: .album,
            targetLUFS: -16.0,
            pitchShift: PitchShiftSettings(semitones: 2),
            silenceTrimEnabled: true
        )
        let profileB = store.captureCurrentProfile(
            for: airpodsRouteB,
            equalizerSettings: EqualizerSettings.preset(.bassBoost),
            autoEQ: nil,
            preampDB: -1.0,
            replayGainMode: .track,
            targetLUFS: -14.0,
            pitchShift: PitchShiftSettings(semitones: -3),
            silenceTrimEnabled: false
        )

        #expect(profileA.id != profileB.id)

        // Reload from UserDefaults to confirm persistence
        let reloaded = DeviceEQProfileStore(defaults: defaults)

        // Exact UID distinguishes two devices sharing the same portName ("AirPods Pro")
        let matchA = reloaded.audioProfile(for: airpodsRouteA)
        #expect(matchA?.autoEQProfileId == autoEQ.id)
        #expect(matchA?.preampDB == -3.5)
        #expect(matchA?.replayGainMode == .album)
        #expect(matchA?.targetLUFS == -16.0)
        #expect(matchA?.pitchShift == PitchShiftSettings(semitones: 2))
        #expect(matchA?.silenceTrimEnabled == true)

        let matchB = reloaded.audioProfile(for: airpodsRouteB)
        #expect(matchB?.preampDB == -1.0)
        #expect(matchB?.replayGainMode == .track)
        #expect(matchB?.pitchShift == PitchShiftSettings(semitones: -3))
        #expect(matchB?.silenceTrimEnabled == false)

        // Resolved EqualizerSettings propagates all DSP bindings cleanly
        let resolvedA = matchA?.resolvedEqualizerSettings()
        #expect(resolvedA?.preampGainDB == -3.5)
        #expect(resolvedA?.replayGainEnabled == true)
        #expect(resolvedA?.replayGainMode == .album)
        #expect(resolvedA?.targetLUFS == -16.0)
        #expect(resolvedA?.pitchShift.semitones == 2.0)
        #expect(resolvedA?.silenceSkipEnabled == true)

        // Unknown UID falls back to case-insensitive portName match
        let fallbackByName = reloaded.audioProfile(forUID: "unknown-uid", portName: "airpods pro")
        #expect(fallbackByName != nil)
    }

    // MARK: - 5. Silence Trimming

    @Test("SilenceTrimAnalyzer detects leading/trailing silence on PCM buffer & AVAudioFile, caches result, and guards all-silence")
    func silenceTrimDetectionAndCaching() async throws {
        let sr = 16_000.0
        // 2.0s silence + 3.0s audible 440 Hz tone + 2.5s silence = 7.5s total
        let leadSilence = [Float](repeating: 0.0001, count: Int(2.0 * sr))
        let tone = makeSine(frequency: 440, sampleRate: sr, durationSeconds: 3.0, amplitude: 0.4)
        let tailSilence = [Float](repeating: 0.0001, count: Int(2.5 * sr))
        let full = leadSilence + tone + tailSilence

        let config = SilenceTrimConfig(thresholdDB: -45.0, leadInPaddingSeconds: 0.05, tailPaddingSeconds: 0.15)
        let memRes = SilenceTrimAnalyzer.analyze(samples: full, sampleRate: sr, config: config)
        #expect(abs(memRes.leadInSeconds - 1.95) < 0.08)
        #expect(abs(memRes.trimEndSeconds - 5.15) < 0.08)
        #expect(memRes.hasSignificantLeadingTrim())
        #expect(memRes.hasSignificantTrailingTrim())

        // All-silent track must NOT be trimmed down to 0s
        let allSilent = [Float](repeating: 0.0, count: Int(4.0 * sr))
        let silentRes = SilenceTrimAnalyzer.analyze(samples: allSilent, sampleRate: sr, config: config)
        #expect(silentRes.leadInSeconds == 0)
        #expect(abs(silentRes.trimEndSeconds - 4.0) < 0.01)

        // End-to-end AVAudioFile scan + persisted SilenceTrimCache + threshold invalidation
        let wavURL = try writeTempWAV(channels: [full, full], sampleRate: sr)
        defer { try? FileManager.default.removeItem(at: wavURL) }

        let suiteName = "test.batchl.silencetrim.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let cache = SilenceTrimCache(defaults: defaults)
        let analyzer = SilenceTrimAnalyzer(cache: cache)
        let fileRes = try await analyzer.analyzeAndCache(fileURL: wavURL, cacheKey: "track-trim-1", config: config)
        #expect(abs(fileRes.leadInSeconds - 1.95) < 0.08)
        #expect(abs(fileRes.trimEndSeconds - 5.15) < 0.08)

        let reloadedCache = SilenceTrimCache(defaults: defaults)
        #expect(reloadedCache.result(forKey: "track-trim-1", thresholdDB: -45.0) == fileRes)
        // Different dB threshold invalidates cached entry
        #expect(reloadedCache.result(forKey: "track-trim-1", thresholdDB: -30.0) == nil)
    }
}
