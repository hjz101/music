@preconcurrency import AVFoundation
import Foundation
import Testing
@testable import MusicCore

@Suite("Batch AB: Partitioned FFT IR Convolver & Spatial Head-Tracking DSP Tests")
struct BatchAB_ConvolverSpatialTests {

    // MARK: - Helpers

    private func directConvolve(_ x: [Float], _ h: [Float]) -> [Float] {
        let n = x.count
        let m = h.count
        var y = [Float](repeating: 0, count: n)
        for i in 0..<n {
            var acc: Double = 0
            let kMax = min(i, m - 1)
            for k in 0...kMax {
                acc += Double(x[i - k]) * Double(h[k])
            }
            y[i] = Float(acc)
        }
        return y
    }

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
        left: [Float],
        right: [Float],
        sampleRate: Double
    ) throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("batchab-ir-\(UUID().uuidString).wav")
        let count = min(left.count, right.count)
        guard let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 2),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(count)) else {
            throw NSError(domain: "BatchABTests", code: 1)
        }
        buffer.frameLength = AVAudioFrameCount(count)
        if let ch = buffer.floatChannelData {
            left.withUnsafeBufferPointer { src in
                _ = memcpy(ch[0], src.baseAddress!, count * MemoryLayout<Float>.size)
            }
            right.withUnsafeBufferPointer { src in
                _ = memcpy(ch[1], src.baseAddress!, count * MemoryLayout<Float>.size)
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

    // MARK: - 1. PartitionedConvolverDSP Accuracy vs Direct Time-Domain Convolution

    @Test("PartitionedConvolverDSP matches direct time-domain convolution within 1e-4 across multiple blocks")
    func partitionedConvolverMatchesDirectConvolution() {
        let sampleRate = 48_000.0
        // 1350-sample asymmetric stereo IR -> spans 3 partitions (blockSize = 512).
        let irLen = 1350
        var irL = [Float](repeating: 0, count: irLen)
        var irR = [Float](repeating: 0, count: irLen)
        for k in 0..<irLen {
            let decay = exp(-Double(k) / 340.0)
            irL[k] = Float(decay * cos(Double(k) * 0.13) * 0.25)
            irR[k] = Float(decay * sin(Double(k) * 0.19 + 0.4) * 0.25)
        }
        irL[0] = 0.7
        irR[0] = 0.65

        let ir = ImpulseResponseData(left: irL, right: irR, sampleRate: sampleRate, name: "MultiPartitionTest", normalize: false)

        // 2560-sample stereo signal (5 full blocks of 512).
        let signalLen = 2560
        let inputL: [Float] = (0..<signalLen).map { i in
            Float(0.4 * sin(Double(i) * 0.07) + 0.25 * cos(Double(i) * 0.31) + (i % 97 == 0 ? 0.5 : 0.0))
        }
        let inputR: [Float] = (0..<signalLen).map { i in
            Float(0.35 * cos(Double(i) * 0.11) - 0.2 * sin(Double(i) * 0.23) + (i % 131 == 0 ? -0.45 : 0.0))
        }

        let expectedL = directConvolve(inputL, irL)
        let expectedR = directConvolve(inputR, irR)

        // 1a. Block-aligned multi-block streaming (512-sample blocks).
        let convolver = PartitionedConvolverDSP(sampleRate: sampleRate, blockSize: 512, wetMix: 1.0)
        convolver.loadImpulseResponse(ir)

        var outL: [Float] = []
        var outR: [Float] = []
        for start in stride(from: 0, to: signalLen, by: 512) {
            var blkL = Array(inputL[start..<(start + 512)])
            var blkR = Array(inputR[start..<(start + 512)])
            convolver.processStereo(left: &blkL, right: &blkR)
            outL.append(contentsOf: blkL)
            outR.append(contentsOf: blkR)
        }

        let maxErrL = zip(outL, expectedL).map { abs($0 - $1) }.max() ?? 1.0
        let maxErrR = zip(outR, expectedR).map { abs($0 - $1) }.max() ?? 1.0
        #expect(maxErrL < 1e-4)
        #expect(maxErrR < 1e-4)

        // 1b. Arbitrary non-aligned chunk sizes (137, 512, 375, 700, 836 -> sum 2560).
        let unalignedConvolver = PartitionedConvolverDSP(sampleRate: sampleRate, blockSize: 512, wetMix: 1.0)
        unalignedConvolver.loadImpulseResponse(ir)
        let chunkSizes = [137, 512, 375, 700, 836]
        var uOutL: [Float] = []
        var uOutR: [Float] = []
        var cursor = 0
        for sz in chunkSizes {
            var blkL = Array(inputL[cursor..<(cursor + sz)])
            var blkR = Array(inputR[cursor..<(cursor + sz)])
            unalignedConvolver.processStereo(left: &blkL, right: &blkR)
            uOutL.append(contentsOf: blkL)
            uOutR.append(contentsOf: blkR)
            cursor += sz
        }

        let uMaxErrL = zip(uOutL, expectedL).map { abs($0 - $1) }.max() ?? 1.0
        let uMaxErrR = zip(uOutR, expectedR).map { abs($0 - $1) }.max() ?? 1.0
        #expect(uMaxErrL < 1e-4)
        #expect(uMaxErrR < 1e-4)

        // 1c. Wet/Dry mix accuracy (wetMix = 0.0 -> dry, wetMix = 0.5 -> average).
        let mixConvolver = PartitionedConvolverDSP(sampleRate: sampleRate, blockSize: 512, wetMix: 0.5)
        mixConvolver.loadImpulseResponse(ir)
        var mixL = inputL
        var mixR = inputR
        mixConvolver.processStereo(left: &mixL, right: &mixR)
        let expectedMixL = zip(inputL, expectedL).map { 0.5 * $0 + 0.5 * $1 }
        let mixErrL = zip(mixL, expectedMixL).map { abs($0 - $1) }.max() ?? 1.0
        #expect(mixErrL < 1e-4)
    }

    // MARK: - 2. BuiltInIRSynthesizer & WAV Loader

    @Test("BuiltInIRSynthesizer produces finite energy-normalized stereo IRs and loadWAV parses resampled WAV files")
    func builtInIRSynthesizerAndWAVLoader() throws {
        let sampleRate = 48_000.0
        for preset in BuiltInIRPreset.builtInPresets {
            let ir = BuiltInIRSynthesizer.synthesize(preset: preset, sampleRate: sampleRate)
            #expect(ir.frameCount > 256)
            #expect(ir.left.count == ir.right.count)
            #expect(ir.durationSeconds > 0.05)
            let leftFinite = ir.left.allSatisfy(\.isFinite)
            let rightFinite = ir.right.allSatisfy(\.isFinite)
            #expect(leftFinite)
            #expect(rightFinite)

            let energyL = ir.left.reduce(0.0) { $0 + Double($1) * Double($1) }
            let energyR = ir.right.reduce(0.0) { $0 + Double($1) * Double($1) }
            let stereoNorm = sqrt(0.5 * (energyL + energyR))
            #expect(stereoNorm > 0.85 && stereoNorm <= 1.01)

            let envelope = ir.envelopePreview(bins: 48)
            #expect(envelope.count == 48)
            let envelopeValid = envelope.allSatisfy { $0.isFinite && $0 >= 0 && $0 <= 1.001 }
            #expect(envelopeValid)
        }

        // Synthetic stereo WAV at 44.1 kHz -> loaded and resampled to 48 kHz.
        let srcRate = 44_100.0
        let srcFrames = 4_410 // 0.1 s
        var wavL = [Float](repeating: 0, count: srcFrames)
        var wavR = [Float](repeating: 0, count: srcFrames)
        wavL[0] = 0.8
        wavR[0] = 0.8
        for i in 1..<srcFrames {
            let decay = Float(exp(-Double(i) / 700.0))
            wavL[i] = decay * Float(sin(Double(i) * 0.15)) * 0.15
            wavR[i] = decay * Float(cos(Double(i) * 0.18)) * 0.15
        }
        let tempURL = try writeTempWAV(left: wavL, right: wavR, sampleRate: srcRate)
        defer { try? FileManager.default.removeItem(at: tempURL) }

        let loaded = try BuiltInIRSynthesizer.loadWAV(from: tempURL, targetSampleRate: 48_000.0)
        #expect(loaded.sampleRate == 48_000.0)
        #expect(abs(loaded.frameCount - 4_800) <= 2)
        let loadedLeftFinite = loaded.left.allSatisfy(\.isFinite)
        let loadedRightFinite = loaded.right.allSatisfy(\.isFinite)
        #expect(loadedLeftFinite)
        #expect(loadedRightFinite)

        let loadedEnergyL = loaded.left.reduce(0.0) { $0 + Double($1) * Double($1) }
        let loadedEnergyR = loaded.right.reduce(0.0) { $0 + Double($1) * Double($1) }
        let loadedNorm = sqrt(0.5 * (loadedEnergyL + loadedEnergyR))
        #expect(loadedNorm > 0.85 && loadedNorm <= 1.01)
    }

    // MARK: - 3. SpatialHeadTrackDSP ITD / ILD / Head-Shadow Verification

    @Test("SpatialHeadTrackDSP applies symmetric Woodworth ITD, ILD, and contralateral head-shadow LPF on left/right head turns")
    func spatialHeadTrackingITDILDAndHeadShadow() {
        let sr = 48_000.0

        // 3a. Centered head (0 deg) -> zero ITD, equal L/R amplitude.
        let centerDSP = SpatialHeadTrackDSP(sampleRate: sr)
        centerDSP.updateParameters(headYawRadians: 0, sourceAzimuthRadians: 0, strength: 1.0, snapImmediately: true)
        var cL = [Float](repeating: 0, count: 256)
        var cR = [Float](repeating: 0, count: 256)
        cL[10] = 1.0
        cR[10] = 1.0
        centerDSP.processStereo(left: &cL, right: &cR)
        let peakIdxCL = cL.enumerated().max(by: { abs($0.element) < abs($1.element) })?.offset ?? -1
        let peakIdxCR = cR.enumerated().max(by: { abs($0.element) < abs($1.element) })?.offset ?? -1
        #expect(peakIdxCL == peakIdxCR)
        #expect(abs(cL[peakIdxCL] - cR[peakIdxCR]) < 1e-4)

        // 3b. Head turns LEFT (+90 deg) -> front source is now to listener's RIGHT.
        // Right ear arrives EARLIER (smaller sample index) & LOUDER; Left ear is delayed by ~0.65ms (~31 samples @ 48kHz).
        let leftTurnDSP = SpatialHeadTrackDSP(sampleRate: sr)
        leftTurnDSP.updateParameters(
            headYawRadians: Float(Double.pi * 0.5),
            sourceAzimuthRadians: 0,
            strength: 1.0,
            snapImmediately: true
        )
        var ltL = [Float](repeating: 0, count: 512)
        var ltR = [Float](repeating: 0, count: 512)
        ltL[20] = 1.0
        ltR[20] = 1.0
        leftTurnDSP.processStereo(left: &ltL, right: &ltR)
        let ltPeakIdxL = ltL.enumerated().max(by: { abs($0.element) < abs($1.element) })?.offset ?? -1
        let ltPeakIdxR = ltR.enumerated().max(by: { abs($0.element) < abs($1.element) })?.offset ?? -1
        let ltDelaySamples = ltPeakIdxL - ltPeakIdxR
        #expect(ltDelaySamples >= 25 && ltDelaySamples <= 36)
        #expect(rms(ltR) > rms(ltL) * 1.6)

        // 3c. Head turns RIGHT (-90 deg) -> front source is now to listener's LEFT (exact mirror).
        let rightTurnDSP = SpatialHeadTrackDSP(sampleRate: sr)
        rightTurnDSP.updateParameters(
            headYawRadians: Float(-Double.pi * 0.5),
            sourceAzimuthRadians: 0,
            strength: 1.0,
            snapImmediately: true
        )
        var rtL = [Float](repeating: 0, count: 512)
        var rtR = [Float](repeating: 0, count: 512)
        rtL[20] = 1.0
        rtR[20] = 1.0
        rightTurnDSP.processStereo(left: &rtL, right: &rtR)
        let rtPeakIdxL = rtL.enumerated().max(by: { abs($0.element) < abs($1.element) })?.offset ?? -1
        let rtPeakIdxR = rtR.enumerated().max(by: { abs($0.element) < abs($1.element) })?.offset ?? -1
        let rtDelaySamples = rtPeakIdxR - rtPeakIdxL
        #expect(rtDelaySamples >= 25 && rtDelaySamples <= 36)
        #expect(rms(rtL) > rms(rtR) * 1.6)

        // 3d. Contralateral Head-Shadow Low-Pass: 6 kHz tone attenuated significantly more than 200 Hz tone in shadow ear.
        let lowShadowDSP = SpatialHeadTrackDSP(sampleRate: sr)
        lowShadowDSP.updateParameters(headYawRadians: Float(Double.pi * 0.5), sourceAzimuthRadians: 0, strength: 1.0, snapImmediately: true)
        var lowL = makeSine(frequency: 200, sampleRate: sr, count: 4096, amplitude: 0.5)
        var lowR = lowL
        lowShadowDSP.processStereo(left: &lowL, right: &lowR)
        let lowContraRatio = rms(Array(lowL.dropFirst(512))) / max(1e-6, rms(Array(lowR.dropFirst(512))))

        let highShadowDSP = SpatialHeadTrackDSP(sampleRate: sr)
        highShadowDSP.updateParameters(headYawRadians: Float(Double.pi * 0.5), sourceAzimuthRadians: 0, strength: 1.0, snapImmediately: true)
        var highL = makeSine(frequency: 6_000, sampleRate: sr, count: 4096, amplitude: 0.5)
        var highR = highL
        highShadowDSP.processStereo(left: &highL, right: &highR)
        let highContraRatio = rms(Array(highL.dropFirst(512))) / max(1e-6, rms(Array(highR.dropFirst(512))))

        #expect(highContraRatio < lowContraRatio * 0.55)
    }

    // MARK: - 4. EqualizerDSP Real-Time Tap Integration & Bypass

    @Test("EqualizerDSP bypasses with zero change when off and invokes convolver & spatial head-tracking when active")
    func equalizerDSPConvolverAndSpatialWiring() {
        let sr = 48_000.0
        let isolatedState = ConvolverSpatialRuntimeState()
        let bypassedEQ = EqualizerSettings(isEnabled: false)
        let dsp = EqualizerDSP(
            sampleRate: sr,
            settings: bypassedEQ,
            channelCount: 2,
            convolverSpatialState: isolatedState
        )

        // When EQ, convolver, and head-tracking are all off -> bit-exact passthrough.
        let origL = makeSine(frequency: 440, sampleRate: sr, count: 1024, amplitude: 0.4)
        let origR = makeSine(frequency: 880, sampleRate: sr, count: 1024, amplitude: 0.4)
        var passL = origL
        var passR = origR
        dsp.processStereoBuffers(left: &passL, right: &passR)
        #expect(passL == origL)
        #expect(passR == origR)

        // Enable convolver + head tracking in isolated runtime state while EQ remains disabled.
        let hallIR = BuiltInIRSynthesizer.synthesize(preset: .concertHall, sampleRate: sr)
        isolatedState.updateConvolver(enabled: true, preset: .concertHall, wetMix: 0.5, irData: hallIR)
        isolatedState.updateSpatialConfig(enabled: true, virtualSourceAzimuthDeg: 0, strength: 1.0)
        isolatedState.updateHeadPose(yawRadians: Double.pi * 0.4, pitchRadians: 0)

        var activeL = makeSine(frequency: 1000, sampleRate: sr, count: 2048, amplitude: 0.4)
        var activeR = activeL
        dsp.processStereoBuffers(left: &activeL, right: &activeR)

        let activeLeftBounded = activeL.allSatisfy { $0.isFinite && abs($0) <= 1.0 }
        let activeRightBounded = activeR.allSatisfy { $0.isFinite && abs($0) <= 1.0 }
        #expect(activeLeftBounded)
        #expect(activeRightBounded)
        // Head turned left (+0.4 pi) -> right ear should be measurably louder than left ear after spatialization.
        #expect(rms(Array(activeR.dropFirst(512))) > rms(Array(activeL.dropFirst(512))) * 1.2)
    }
}
