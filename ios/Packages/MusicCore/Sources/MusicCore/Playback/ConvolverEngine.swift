import Accelerate
@preconcurrency import AVFoundation
import Foundation
import Observation
import os

// MARK: - Built-In IR Presets

public enum BuiltInIRPreset: String, Codable, CaseIterable, Identifiable, Sendable {
    case off
    case tubeWarmth
    case concertHall
    case vinylRoom
    case studioReference
    case customFile

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .off: return "关闭"
        case .tubeWarmth: return "复古胆机电子管"
        case .concertHall: return "维也纳金色大厅"
        case .vinylRoom: return "黑胶近场听音室"
        case .studioReference: return "发烧监听控制室"
        case .customFile: return "自定义 .wav IR"
        }
    }

    public var subtitle: String {
        switch self {
        case .off: return "直通无卷积"
        case .tubeWarmth: return "暖厚偶次质感 · 120ms"
        case .concertHall: return "恢弘金色堂音 · 1.8s"
        case .vinylRoom: return "木质近场暖调 · 450ms"
        case .studioReference: return "精准声学监听 · 180ms"
        case .customFile: return "外部脉冲响应文件"
        }
    }

    public var sfSymbol: String {
        switch self {
        case .off: return "waveform.slash"
        case .tubeWarmth: return "flame.fill"
        case .concertHall: return "building.columns.fill"
        case .vinylRoom: return "opticaldisc.fill"
        case .studioReference: return "hifispeaker.2.fill"
        case .customFile: return "doc.badge.plus"
        }
    }

    public static var builtInPresets: [BuiltInIRPreset] {
        [.tubeWarmth, .concertHall, .vinylRoom, .studioReference]
    }
}

// MARK: - Impulse Response Data

public enum ConvolverError: Error, LocalizedError, Sendable {
    case unreadableAudioFile(String)
    case emptyImpulseResponse
    case invalidImpulseResponse
    case customIRDirectoryUnavailable

    public var errorDescription: String? {
        switch self {
        case .unreadableAudioFile(let detail):
            return "无法读取脉冲响应文件：\(detail)"
        case .emptyImpulseResponse:
            return "脉冲响应文件不包含有效采样数据"
        case .invalidImpulseResponse:
            return "脉冲响应能量过低或包含无效数据"
        case .customIRDirectoryUnavailable:
            return "无法访问脉冲响应存储目录"
        }
    }
}

public struct ImpulseResponseData: Sendable, Equatable {
    public let left: [Float]
    public let right: [Float]
    public let sampleRate: Double
    public let name: String

    public var frameCount: Int {
        min(left.count, right.count)
    }

    public var durationSeconds: Double {
        guard sampleRate > 0 else { return 0 }
        return Double(frameCount) / sampleRate
    }

    public init(left: [Float], right: [Float], sampleRate: Double, name: String, normalize: Bool = true) {
        let count = min(left.count, right.count)
        let safeRate = max(8_000.0, sampleRate.isFinite ? sampleRate : 48_000.0)
        guard count > 0 else {
            self.left = [1.0]
            self.right = [1.0]
            self.sampleRate = safeRate
            self.name = name
            return
        }

        var l = Array(left.prefix(count))
        var r = Array(right.prefix(count))
        for i in 0..<count {
            if !l[i].isFinite { l[i] = 0 }
            if !r[i].isFinite { r[i] = 0 }
        }

        if normalize {
            Self.normalizeStereoEnergy(left: &l, right: &r)
        }

        self.left = l
        self.right = r
        self.sampleRate = safeRate
        self.name = name
    }

    public static func identity(sampleRate: Double = 48_000.0, name: String = "直通") -> ImpulseResponseData {
        ImpulseResponseData(left: [1.0], right: [1.0], sampleRate: sampleRate, name: name, normalize: false)
    }

    /// Normalizes stereo IR to unit L2 energy (`sqrt(0.5 * (||L||^2 + ||R||^2)) == 1.0`)
    /// so convolving broadband music preserves perceived loudness across all presets and WAV files.
    public static func normalizeStereoEnergy(left: inout [Float], right: inout [Float]) {
        let count = min(left.count, right.count)
        guard count > 0 else { return }

        var sumSqL: Float = 0
        var sumSqR: Float = 0
        vDSP_svesq(left, 1, &sumSqL, vDSP_Length(count))
        vDSP_svesq(right, 1, &sumSqR, vDSP_Length(count))

        let meanEnergy = 0.5 * (Double(sumSqL) + Double(sumSqR))
        guard meanEnergy.isFinite, meanEnergy > 1e-12 else {
            left[0] = 1.0
            right[0] = 1.0
            return
        }

        var scale = Float(1.0 / sqrt(meanEnergy))
        var peakL: Float = 0
        var peakR: Float = 0
        vDSP_maxmgv(left, 1, &peakL, vDSP_Length(count))
        vDSP_maxmgv(right, 1, &peakR, vDSP_Length(count))
        let scaledPeak = max(peakL, peakR) * scale
        if scaledPeak > 1.0 {
            scale = 1.0 / max(peakL, peakR)
        }

        vDSP_vsmul(left, 1, &scale, &left, 1, vDSP_Length(count))
        vDSP_vsmul(right, 1, &scale, &right, 1, vDSP_Length(count))
    }

    /// Downsampled peak envelope in `[0, 1]` for UI waveform visualization.
    public func envelopePreview(bins: Int = 64) -> [Float] {
        let count = frameCount
        let targetBins = max(8, bins)
        guard count > 0 else { return Array(repeating: 0, count: targetBins) }

        var result = [Float](repeating: 0, count: targetBins)
        var maxVal: Float = 0
        for b in 0..<targetBins {
            let start = (b * count) / targetBins
            let end = max(start + 1, ((b + 1) * count) / targetBins)
            let clampedEnd = min(count, end)
            var peak: Float = 0
            for i in start..<clampedEnd {
                let mag = 0.5 * (abs(left[i]) + abs(right[i]))
                if mag > peak { peak = mag }
            }
            // Mild perceptual compression so reverb decay tail stays clearly legible beside the direct spike.
            let shaped = powf(peak, 0.45)
            result[b] = shaped
            if shaped > maxVal { maxVal = shaped }
        }
        if maxVal > 1e-6 {
            for i in 0..<targetBins {
                result[i] /= maxVal
            }
        }
        return result
    }
}

// MARK: - Procedural Built-In IR Synthesizer & WAV Loader

public enum BuiltInIRSynthesizer {
    public static let maxIRDurationSeconds: Double = 4.0

    private struct SplitMix64 {
        private var state: UInt64
        init(seed: UInt64) { self.state = seed }
        mutating func nextUInt64() -> UInt64 {
            state &+= 0x9E3779B97F4A7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
            z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
            return z ^ (z >> 31)
        }
        mutating func nextSignedFloat() -> Float {
            let u = Double(nextUInt64() >> 11) * (1.0 / Double(1 << 53))
            return Float(u * 2.0 - 1.0)
        }
    }

    public static func synthesize(
        preset: BuiltInIRPreset,
        sampleRate: Double = 48_000.0
    ) -> ImpulseResponseData {
        let sr = max(8_000.0, sampleRate.isFinite ? sampleRate : 48_000.0)
        switch preset {
        case .off, .customFile:
            return .identity(sampleRate: sr, name: preset.displayName)
        case .tubeWarmth:
            return synthesizeTubeWarmth(sampleRate: sr)
        case .concertHall:
            return synthesizeConcertHall(sampleRate: sr)
        case .vinylRoom:
            return synthesizeVinylRoom(sampleRate: sr)
        case .studioReference:
            return synthesizeStudioReference(sampleRate: sr)
        }
    }

    /// Loads a `.wav` (or CoreAudio-supported PCM) IR file via `AVAudioFile`, linearly resamples to `targetSampleRate`,
    /// caps to 4.0 seconds, and applies stereo energy normalization.
    public static func loadWAV(
        from url: URL,
        targetSampleRate: Double = 48_000.0
    ) throws -> ImpulseResponseData {
        let file: AVAudioFile
        do {
            file = try AVAudioFile(forReading: url)
        } catch {
            throw ConvolverError.unreadableAudioFile(error.localizedDescription)
        }

        let sourceRate = max(8_000.0, file.processingFormat.sampleRate)
        let sourceChannels = Int(file.processingFormat.channelCount)
        let sourceTotalFrames = Int(file.length)
        guard sourceChannels > 0, sourceTotalFrames > 0 else {
            throw ConvolverError.emptyImpulseResponse
        }

        let maxSourceFrames = min(sourceTotalFrames, Int((maxIRDurationSeconds * sourceRate).rounded(.up)))
        guard maxSourceFrames > 0,
              let readFormat = AVAudioFormat(
                commonFormat: .pcmFormatFloat32,
                sampleRate: sourceRate,
                channels: AVAudioChannelCount(sourceChannels),
                interleaved: false
              ),
              let pcmBuffer = AVAudioPCMBuffer(
                pcmFormat: readFormat,
                frameCapacity: AVAudioFrameCount(maxSourceFrames)
              ) else {
            throw ConvolverError.unreadableAudioFile("无法分配 PCM 缓冲区")
        }

        do {
            try file.read(into: pcmBuffer, frameCount: AVAudioFrameCount(maxSourceFrames))
        } catch {
            throw ConvolverError.unreadableAudioFile(error.localizedDescription)
        }

        let readFrames = Int(pcmBuffer.frameLength)
        guard readFrames > 0, let channelData = pcmBuffer.floatChannelData else {
            throw ConvolverError.emptyImpulseResponse
        }

        var rawLeft = Array(UnsafeBufferPointer(start: channelData[0], count: readFrames))
        var rawRight: [Float] = sourceChannels >= 2
            ? Array(UnsafeBufferPointer(start: channelData[1], count: readFrames))
            : rawLeft

        // Sanitize before checking energy.
        var energy: Double = 0
        for i in 0..<readFrames {
            if !rawLeft[i].isFinite { rawLeft[i] = 0 }
            if !rawRight[i].isFinite { rawRight[i] = 0 }
            energy += Double(rawLeft[i] * rawLeft[i] + rawRight[i] * rawRight[i])
        }
        guard energy > 1e-12 else {
            throw ConvolverError.invalidImpulseResponse
        }

        let safeTargetRate = max(8_000.0, targetSampleRate.isFinite ? targetSampleRate : sourceRate)
        let finalLeft: [Float]
        let finalRight: [Float]
        if abs(sourceRate - safeTargetRate) > 1.0 {
            finalLeft = linearResample(rawLeft, from: sourceRate, to: safeTargetRate)
            finalRight = linearResample(rawRight, from: sourceRate, to: safeTargetRate)
        } else {
            finalLeft = rawLeft
            finalRight = rawRight
        }

        let maxTargetFrames = Int((maxIRDurationSeconds * safeTargetRate).rounded(.up))
        let trimmedL = Array(finalLeft.prefix(maxTargetFrames))
        let trimmedR = Array(finalRight.prefix(maxTargetFrames))

        return ImpulseResponseData(
            left: trimmedL,
            right: trimmedR,
            sampleRate: safeTargetRate,
            name: url.deletingPathExtension().lastPathComponent,
            normalize: true
        )
    }

    private static func linearResample(_ input: [Float], from sourceRate: Double, to targetRate: Double) -> [Float] {
        guard input.count > 1, sourceRate > 0, targetRate > 0 else { return input }
        let ratio = targetRate / sourceRate
        let outCount = max(1, Int((Double(input.count) * ratio).rounded()))
        let step = sourceRate / targetRate
        var output = [Float](repeating: 0, count: outCount)
        let maxIdx = input.count - 1
        for i in 0..<outCount {
            let pos = Double(i) * step
            let idx0 = min(maxIdx, Int(pos))
            let idx1 = min(maxIdx, idx0 + 1)
            let frac = Float(pos - Double(idx0))
            output[i] = input[idx0] + frac * (input[idx1] - input[idx0])
        }
        return output
    }

    // MARK: Preset Generators

    private static func synthesizeTubeWarmth(sampleRate: Double) -> ImpulseResponseData {
        // 120 ms warm vacuum-tube output transformer + intimate analog body coloration.
        let count = max(256, Int((0.12 * sampleRate).rounded()))
        var left = [Float](repeating: 0, count: count)
        var right = [Float](repeating: 0, count: count)
        var rngL = SplitMix64(seed: 0x70B3_A110_0001)
        var rngR = SplitMix64(seed: 0x70B3_A110_0002)

        left[0] = 1.0
        right[0] = 1.0

        // Warm output-transformer low-mid bloom (115 Hz & 240 Hz damped resonances).
        let w1 = 2.0 * Double.pi * 115.0 / sampleRate
        let w2 = 2.0 * Double.pi * 240.0 / sampleRate
        let lpAlpha = Float(1.0 - exp(-2.0 * Double.pi * 6_200.0 / sampleRate))
        var lpL: Float = 0
        var lpR: Float = 0

        for i in 1..<count {
            let t = Double(i) / sampleRate
            let body = Float(
                0.085 * exp(-t / 0.018) * sin(w1 * Double(i))
                + 0.042 * exp(-t / 0.011) * sin(w2 * Double(i) + 0.35)
            )
            let env = Float(exp(-t / 0.022))
            let microL = rngL.nextSignedFloat() * env * 0.028
            let microR = rngR.nextSignedFloat() * env * 0.028
            lpL += lpAlpha * (microL - lpL)
            lpR += lpAlpha * (microR - lpR)
            left[i] = body + lpL
            right[i] = body * 0.96 + lpR
        }

        // Subtle near-cabinet early reflections (2.5 ms - 14 ms).
        let reflections: [(ms: Double, gL: Float, gR: Float)] = [
            (2.8, 0.14, 0.11),
            (5.4, -0.09, -0.11),
            (9.1, 0.06, 0.05),
            (13.7, -0.04, 0.045)
        ]
        for ref in reflections {
            let idx = Int((ref.ms * 0.001 * sampleRate).rounded())
            if idx > 0 && idx < count {
                left[idx] += ref.gL
                right[idx] += ref.gR
            }
        }

        // Gentle high-frequency analog air smoothing (12 kHz 1-pole).
        applyGentleOnePoleLP(&left, cutoffHz: 12_500, sampleRate: sampleRate)
        applyGentleOnePoleLP(&right, cutoffHz: 12_500, sampleRate: sampleRate)

        return ImpulseResponseData(
            left: left,
            right: right,
            sampleRate: sampleRate,
            name: BuiltInIRPreset.tubeWarmth.displayName,
            normalize: true
        )
    }

    private static func synthesizeConcertHall(sampleRate: Double) -> ImpulseResponseData {
        // 1.8 s Vienna Musikverein shoebox hall: asymmetric side-wall early reflections + lush damped diffuse tail.
        let count = max(1024, Int((1.8 * sampleRate).rounded()))
        var left = [Float](repeating: 0, count: count)
        var right = [Float](repeating: 0, count: count)
        var rngL = SplitMix64(seed: 0xC0CE_874A_1101)
        var rngR = SplitMix64(seed: 0xC0CE_874A_1102)

        left[0] = 0.85
        right[0] = 0.85

        // Golden hall early reflections (14 ms - 68 ms).
        let early: [(ms: Double, gL: Float, gR: Float)] = [
            (14.5, 0.32, 0.18),
            (18.2, 0.19, 0.34),
            (24.8, -0.24, 0.21),
            (31.4, 0.22, -0.25),
            (39.0, 0.18, 0.17),
            (47.6, -0.15, 0.16),
            (56.3, 0.14, -0.13),
            (67.2, -0.11, -0.12)
        ]
        for tap in early {
            let idx = Int((tap.ms * 0.001 * sampleRate).rounded())
            if idx > 0 && idx < count {
                left[idx] += tap.gL
                right[idx] += tap.gR
            }
        }

        // Frequency-dependent late diffuse decay (RT60 ~ 1.8s low/mid, darker high tail).
        let preDelayIdx = Int((0.022 * sampleRate).rounded())
        let lowAlpha = Float(1.0 - exp(-2.0 * Double.pi * 1_600.0 / sampleRate))
        let midAlpha = Float(1.0 - exp(-2.0 * Double.pi * 5_200.0 / sampleRate))
        var lpLowL: Float = 0, lpLowR: Float = 0
        var lpMidL: Float = 0, lpMidR: Float = 0

        for i in preDelayIdx..<count {
            let t = Double(i - preDelayIdx) / sampleRate
            let attack = Float(min(1.0, t / 0.035))
            let envLow = Float(exp(-6.91 * t / 1.85)) * attack
            let envMid = Float(exp(-6.91 * t / 1.15)) * attack

            let nL = rngL.nextSignedFloat()
            let nR = rngR.nextSignedFloat()
            // Subtle inter-channel decorrelation with shared hall floor.
            let shared = 0.22 * (nL + nR)
            let sL = nL * 0.78 + shared
            let sR = nR * 0.78 + shared

            lpLowL += lowAlpha * (sL - lpLowL)
            lpLowR += lowAlpha * (sR - lpLowR)
            lpMidL += midAlpha * (sL - lpMidL)
            lpMidR += midAlpha * (sR - lpMidR)

            left[i] += (lpLowL * envLow * 0.11 + (lpMidL - lpLowL) * envMid * 0.08)
            right[i] += (lpLowR * envLow * 0.11 + (lpMidR - lpLowR) * envMid * 0.08)
        }

        return ImpulseResponseData(
            left: left,
            right: right,
            sampleRate: sampleRate,
            name: BuiltInIRPreset.concertHall.displayName,
            normalize: true
        )
    }

    private static func synthesizeVinylRoom(sampleRate: Double) -> ImpulseResponseData {
        // 450 ms cozy wooden near-field listening room with warm bass resonance & intimate room air.
        let count = max(512, Int((0.45 * sampleRate).rounded()))
        var left = [Float](repeating: 0, count: count)
        var right = [Float](repeating: 0, count: count)
        var rngL = SplitMix64(seed: 0xB1A1_800A_2201)
        var rngR = SplitMix64(seed: 0xB1A1_800A_2202)

        left[0] = 0.92
        right[0] = 0.92

        // Near-field wood-wall reflections (4 ms - 28 ms).
        let early: [(ms: Double, gL: Float, gR: Float)] = [
            (4.2, 0.24, 0.15),
            (6.9, 0.16, 0.25),
            (11.3, -0.17, 0.14),
            (16.8, 0.13, -0.15),
            (22.1, -0.10, -0.09),
            (27.5, 0.08, 0.09)
        ]
        for tap in early {
            let idx = Int((tap.ms * 0.001 * sampleRate).rounded())
            if idx > 0 && idx < count {
                left[idx] += tap.gL
                right[idx] += tap.gR
            }
        }

        let woodModeW = 2.0 * Double.pi * 145.0 / sampleRate
        let lpAlpha = Float(1.0 - exp(-2.0 * Double.pi * 3_400.0 / sampleRate))
        var lpL: Float = 0, lpR: Float = 0

        for i in 1..<count {
            let t = Double(i) / sampleRate
            let env = Float(exp(-6.91 * t / 0.42))
            let woodWarmth = Float(0.035 * exp(-t / 0.045) * sin(woodModeW * Double(i)))
            let nL = rngL.nextSignedFloat() * env
            let nR = rngR.nextSignedFloat() * env
            lpL += lpAlpha * (nL - lpL)
            lpR += lpAlpha * (nR - lpR)
            left[i] += lpL * 0.095 + woodWarmth
            right[i] += lpR * 0.095 + woodWarmth * 0.95
        }

        return ImpulseResponseData(
            left: left,
            right: right,
            sampleRate: sampleRate,
            name: BuiltInIRPreset.vinylRoom.displayName,
            normalize: true
        )
    }

    private static func synthesizeStudioReference(sampleRate: Double) -> ImpulseResponseData {
        // 180 ms tightly acoustically treated mastering control room: phase-clean direct sound + ultra-tight early cues.
        let count = max(512, Int((0.18 * sampleRate).rounded()))
        var left = [Float](repeating: 0, count: count)
        var right = [Float](repeating: 0, count: count)
        var rngL = SplitMix64(seed: 0x570D_1000_3301)
        var rngR = SplitMix64(seed: 0x570D_1000_3302)

        left[0] = 1.0
        right[0] = 1.0

        // Controlled diffuser reflections (-18 dB to -26 dB).
        let early: [(ms: Double, gL: Float, gR: Float)] = [
            (3.4, 0.11, 0.07),
            (5.1, 0.07, 0.11),
            (8.6, -0.06, 0.05),
            (12.4, 0.045, -0.05),
            (16.9, -0.035, -0.03)
        ]
        for tap in early {
            let idx = Int((tap.ms * 0.001 * sampleRate).rounded())
            if idx > 0 && idx < count {
                left[idx] += tap.gL
                right[idx] += tap.gR
            }
        }

        let lpAlpha = Float(1.0 - exp(-2.0 * Double.pi * 7_500.0 / sampleRate))
        var lpL: Float = 0, lpR: Float = 0
        let preDelay = Int((0.006 * sampleRate).rounded())
        for i in preDelay..<count {
            let t = Double(i - preDelay) / sampleRate
            let env = Float(exp(-6.91 * t / 0.16))
            lpL += lpAlpha * (rngL.nextSignedFloat() * env - lpL)
            lpR += lpAlpha * (rngR.nextSignedFloat() * env - lpR)
            left[i] += lpL * 0.045
            right[i] += lpR * 0.045
        }

        return ImpulseResponseData(
            left: left,
            right: right,
            sampleRate: sampleRate,
            name: BuiltInIRPreset.studioReference.displayName,
            normalize: true
        )
    }

    private static func applyGentleOnePoleLP(_ buffer: inout [Float], cutoffHz: Double, sampleRate: Double) {
        guard buffer.count > 1, cutoffHz < sampleRate * 0.45 else { return }
        let alpha = Float(1.0 - exp(-2.0 * Double.pi * cutoffHz / sampleRate))
        var y: Float = buffer[0]
        for i in 1..<buffer.count {
            y += alpha * (buffer[i] - y)
            buffer[i] = y
        }
    }
}

// MARK: - Immutable Precomputed Partitioned FFT IR Plan

/// Precomputed frequency-domain IR partitions + pre-allocated FDL state built off the audio render thread.
public final class PartitionedIRPlan: @unchecked Sendable {
    public let sampleRate: Double
    public let blockSize: Int
    public let fftSize: Int
    public let halfSize: Int
    public let log2n: vDSP_Length
    public let partitionCount: Int

    // Flattened [partition * halfSize + bin] spectra scaled by 1/(4 * fftSize).
    let irRealL: [Float]
    let irImagL: [Float]
    let irRealR: [Float]
    let irImagR: [Float]

    // Time-domain first partition h0[0..<blockSize] for zero-latency sub-block processing.
    let h0L: [Float]
    let h0R: [Float]

    public init(ir: ImpulseResponseData, blockSize: Int = 512) {
        let safeBlock = max(64, blockSize)
        // Ensure power-of-two block size.
        var pow2Block = 64
        while pow2Block < safeBlock { pow2Block <<= 1 }
        let fftSizeLocal = pow2Block * 2
        let log2nLocal = vDSP_Length(Int(log2(Double(fftSizeLocal)).rounded()))
        self.blockSize = pow2Block
        self.fftSize = fftSizeLocal
        self.halfSize = pow2Block
        self.log2n = log2nLocal
        self.sampleRate = ir.sampleRate

        let maxSamples = Int((BuiltInIRSynthesizer.maxIRDurationSeconds * ir.sampleRate).rounded(.up))
        let totalSamples = max(1, min(ir.frameCount, maxSamples))
        let pCount = max(1, (totalSamples + pow2Block - 1) / pow2Block)
        self.partitionCount = pCount

        var rL = [Float](repeating: 0, count: pCount * pow2Block)
        var iL = [Float](repeating: 0, count: pCount * pow2Block)
        var rR = [Float](repeating: 0, count: pCount * pow2Block)
        var iR = [Float](repeating: 0, count: pCount * pow2Block)

        var firstL = [Float](repeating: 0, count: pow2Block)
        var firstR = [Float](repeating: 0, count: pow2Block)
        let h0Copy = min(pow2Block, totalSamples)
        for idx in 0..<h0Copy {
            firstL[idx] = ir.left[idx]
            firstR[idx] = ir.right[idx]
        }
        self.h0L = firstL
        self.h0R = firstR

        if let setup = vDSP_create_fftsetup(log2nLocal, FFTRadix(kFFTRadix2)) {
            defer { vDSP_destroy_fftsetup(setup) }
            var timePad = [Float](repeating: 0, count: fftSizeLocal)
            var specReal = [Float](repeating: 0, count: pow2Block)
            var specImag = [Float](repeating: 0, count: pow2Block)
            // vDSP_fft_zrip forward scales by 2, inverse scales by N -> product of two forwards followed by inverse scales by 4*N.
            var normScale = Float(1.0 / Double(4 * fftSizeLocal))

            func transformChannel(_ source: [Float], destReal: inout [Float], destImag: inout [Float]) {
                for p in 0..<pCount {
                    let srcStart = p * pow2Block
                    let srcEnd = min(totalSamples, srcStart + pow2Block)
                    let copyCount = max(0, srcEnd - srcStart)
                    vDSP_vclr(&timePad, 1, vDSP_Length(fftSizeLocal))
                    for k in 0..<copyCount {
                        timePad[k] = source[srcStart + k]
                    }

                    specReal.withUnsafeMutableBufferPointer { rp in
                        specImag.withUnsafeMutableBufferPointer { ip in
                            var split = DSPSplitComplex(realp: rp.baseAddress!, imagp: ip.baseAddress!)
                            timePad.withUnsafeBufferPointer { tb in
                                tb.baseAddress!.withMemoryRebound(to: DSPComplex.self, capacity: pow2Block) { complexPtr in
                                    vDSP_ctoz(complexPtr, 2, &split, 1, vDSP_Length(pow2Block))
                                }
                            }
                            vDSP_fft_zrip(setup, &split, 1, log2nLocal, FFTDirection(kFFTDirection_Forward))
                            vDSP_vsmul(rp.baseAddress!, 1, &normScale, rp.baseAddress!, 1, vDSP_Length(pow2Block))
                            vDSP_vsmul(ip.baseAddress!, 1, &normScale, ip.baseAddress!, 1, vDSP_Length(pow2Block))
                        }
                    }

                    let dstOffset = p * pow2Block
                    for k in 0..<pow2Block {
                        destReal[dstOffset + k] = specReal[k]
                        destImag[dstOffset + k] = specImag[k]
                    }
                }
            }

            transformChannel(ir.left, destReal: &rL, destImag: &iL)
            transformChannel(ir.right, destReal: &rR, destImag: &iR)
        }

        self.irRealL = rL
        self.irImagL = iL
        self.irRealR = rR
        self.irImagR = iR
    }
}

// MARK: - Uniform Partitioned FFT Overlap-Add Stereo Convolver

/// Real-time Accelerate `vDSP` uniform partitioned FFT overlap-add stereo convolver.
/// - Block size: 512 samples (FFT size 1024), supports stereo IRs up to 4 seconds.
/// - Zero heap allocation on the audio render path once an IR plan is loaded.
/// - True zero-latency output for both block-aligned and arbitrary chunk sizes.
public final class PartitionedConvolverDSP: @unchecked Sendable {
    public static let defaultBlockSize: Int = 512

    public let sampleRate: Double
    public let blockSize: Int
    private let fftSize: Int
    private let halfSize: Int
    private let log2n: vDSP_Length
    private let fftSetup: FFTSetup?

    private var plan: PartitionedIRPlan?
    public var wetMix: Float {
        didSet {
            if !wetMix.isFinite { wetMix = 0 }
            wetMix = min(1.0, max(0.0, wetMix))
        }
    }

    // Frequency-domain delay line (FDL) ring buffers sized to plan.partitionCount * halfSize.
    private var fdlRealL: [Float] = []
    private var fdlImagL: [Float] = []
    private var fdlRealR: [Float] = []
    private var fdlImagR: [Float] = []
    private var fdlWriteIndex: Int = 0

    // Overlap-add tails and single-block scratch buffers (pre-allocated in init).
    private var overlapTailL: [Float]
    private var overlapTailR: [Float]
    private var partialInL: [Float]
    private var partialInR: [Float]
    private var partialBgHeadL: [Float]
    private var partialBgHeadR: [Float]
    private var partialBgTailL: [Float]
    private var partialBgTailR: [Float]
    private var partialPos: Int = 0

    private var fftTimeScratch: [Float]
    private var specRealScratch: [Float]
    private var specImagScratch: [Float]
    private var accumRealScratch: [Float]
    private var accumImagScratch: [Float]
    private var dryScratchL: [Float]
    private var dryScratchR: [Float]

    public init(
        sampleRate: Double = 48_000.0,
        blockSize: Int = PartitionedConvolverDSP.defaultBlockSize,
        wetMix: Float = 0.35
    ) {
        self.sampleRate = max(8_000.0, sampleRate.isFinite ? sampleRate : 48_000.0)
        var pow2 = 64
        while pow2 < max(64, blockSize) { pow2 <<= 1 }
        self.blockSize = pow2
        self.fftSize = pow2 * 2
        self.halfSize = pow2
        self.log2n = vDSP_Length(Int(log2(Double(self.fftSize)).rounded()))
        self.fftSetup = vDSP_create_fftsetup(self.log2n, FFTRadix(kFFTRadix2))
        self.wetMix = min(1.0, max(0.0, wetMix.isFinite ? wetMix : 0.35))

        self.overlapTailL = [Float](repeating: 0, count: pow2)
        self.overlapTailR = [Float](repeating: 0, count: pow2)
        self.partialInL = [Float](repeating: 0, count: pow2)
        self.partialInR = [Float](repeating: 0, count: pow2)
        self.partialBgHeadL = [Float](repeating: 0, count: pow2)
        self.partialBgHeadR = [Float](repeating: 0, count: pow2)
        self.partialBgTailL = [Float](repeating: 0, count: pow2)
        self.partialBgTailR = [Float](repeating: 0, count: pow2)

        self.fftTimeScratch = [Float](repeating: 0, count: pow2 * 2)
        self.specRealScratch = [Float](repeating: 0, count: pow2)
        self.specImagScratch = [Float](repeating: 0, count: pow2)
        self.accumRealScratch = [Float](repeating: 0, count: pow2)
        self.accumImagScratch = [Float](repeating: 0, count: pow2)
        self.dryScratchL = [Float](repeating: 0, count: pow2)
        self.dryScratchR = [Float](repeating: 0, count: pow2)
    }

    deinit {
        if let fftSetup {
            vDSP_destroy_fftsetup(fftSetup)
        }
    }

    public var isLoaded: Bool {
        plan != nil
    }

    /// Loads an impulse response (precomputes FFT partitions and allocates FDL buffers off the audio render path).
    public func loadImpulseResponse(_ ir: ImpulseResponseData) {
        let builtPlan = PartitionedIRPlan(ir: ir, blockSize: blockSize)
        installPlan(builtPlan)
    }

    /// Installs a prebuilt `PartitionedIRPlan` and resizes FDL buffers only when partition count grows.
    public func installPlan(_ nextPlan: PartitionedIRPlan) {
        let needed = nextPlan.partitionCount * halfSize
        if fdlRealL.count < needed {
            fdlRealL = [Float](repeating: 0, count: needed)
            fdlImagL = [Float](repeating: 0, count: needed)
            fdlRealR = [Float](repeating: 0, count: needed)
            fdlImagR = [Float](repeating: 0, count: needed)
        }
        self.plan = nextPlan
        resetState()
    }

    public func resetState() {
        fdlWriteIndex = 0
        partialPos = 0
        if !fdlRealL.isEmpty {
            vDSP_vclr(&fdlRealL, 1, vDSP_Length(fdlRealL.count))
            vDSP_vclr(&fdlImagL, 1, vDSP_Length(fdlImagL.count))
            vDSP_vclr(&fdlRealR, 1, vDSP_Length(fdlRealR.count))
            vDSP_vclr(&fdlImagR, 1, vDSP_Length(fdlImagR.count))
        }
        vDSP_vclr(&overlapTailL, 1, vDSP_Length(blockSize))
        vDSP_vclr(&overlapTailR, 1, vDSP_Length(blockSize))
        vDSP_vclr(&partialInL, 1, vDSP_Length(blockSize))
        vDSP_vclr(&partialInR, 1, vDSP_Length(blockSize))
        vDSP_vclr(&partialBgHeadL, 1, vDSP_Length(blockSize))
        vDSP_vclr(&partialBgHeadR, 1, vDSP_Length(blockSize))
        vDSP_vclr(&partialBgTailL, 1, vDSP_Length(blockSize))
        vDSP_vclr(&partialBgTailR, 1, vDSP_Length(blockSize))
    }

    /// Synchronous stereo `[Float]` processing entry point for deterministic tests and offline processing.
    public func processStereo(left: inout [Float], right: inout [Float]) {
        let count = min(left.count, right.count)
        guard count > 0 else { return }
        left.withUnsafeMutableBufferPointer { lBuf in
            right.withUnsafeMutableBufferPointer { rBuf in
                guard let lBase = lBuf.baseAddress, let rBase = rBuf.baseAddress else { return }
                processStereoPointers(left: lBase, right: rBase, count: count)
            }
        }
    }

    /// Zero-allocation real-time stereo pointer processing.
    public func processStereoPointers(
        left: UnsafeMutablePointer<Float>,
        right: UnsafeMutablePointer<Float>,
        count: Int
    ) {
        guard count > 0, let plan, let fftSetup, wetMix > 1e-6 else { return }

        let wet = wetMix
        let dry = 1.0 - wet
        var offset = 0

        while offset < count {
            let remaining = count - offset

            // Fast block-aligned UPOLA path: zero latency, 1 forward + 1 inverse FFT per 512 samples.
            if partialPos == 0 && remaining >= blockSize {
                let lPtr = left.advanced(by: offset)
                let rPtr = right.advanced(by: offset)
                if dry > 1e-6 {
                    memcpy(&dryScratchL, lPtr, blockSize * MemoryLayout<Float>.size)
                    memcpy(&dryScratchR, rPtr, blockSize * MemoryLayout<Float>.size)
                }

                convolveFullBlock(
                    inputOutput: lPtr,
                    fdlReal: &fdlRealL,
                    fdlImag: &fdlImagL,
                    irReal: plan.irRealL,
                    irImag: plan.irImagL,
                    overlapTail: &overlapTailL,
                    partitionCount: plan.partitionCount,
                    setup: fftSetup
                )
                convolveFullBlock(
                    inputOutput: rPtr,
                    fdlReal: &fdlRealR,
                    fdlImag: &fdlImagR,
                    irReal: plan.irRealR,
                    irImag: plan.irImagR,
                    overlapTail: &overlapTailR,
                    partitionCount: plan.partitionCount,
                    setup: fftSetup
                )

                fdlWriteIndex = (fdlWriteIndex + 1) % plan.partitionCount

                if dry > 1e-6 {
                    for i in 0..<blockSize {
                        lPtr[i] = dryScratchL[i] * dry + lPtr[i] * wet
                        rPtr[i] = dryScratchR[i] * dry + rPtr[i] * wet
                    }
                }
                offset += blockSize
                continue
            }

            // Arbitrary sub-block path: exact zero-latency output matching block-aligned UPOLA sample-for-sample.
            if partialPos == 0 {
                preparePartialBlockBackground(
                    fdlReal: fdlRealL,
                    fdlImag: fdlImagL,
                    irReal: plan.irRealL,
                    irImag: plan.irImagL,
                    overlapTail: overlapTailL,
                    bgHead: &partialBgHeadL,
                    bgTail: &partialBgTailL,
                    partitionCount: plan.partitionCount,
                    setup: fftSetup
                )
                preparePartialBlockBackground(
                    fdlReal: fdlRealR,
                    fdlImag: fdlImagR,
                    irReal: plan.irRealR,
                    irImag: plan.irImagR,
                    overlapTail: overlapTailR,
                    bgHead: &partialBgHeadR,
                    bgTail: &partialBgTailR,
                    partitionCount: plan.partitionCount,
                    setup: fftSetup
                )
            }

            let step = min(remaining, blockSize - partialPos)
            let lPtr = left.advanced(by: offset)
            let rPtr = right.advanced(by: offset)

            for i in 0..<step {
                let n = partialPos + i
                let inL = lPtr[i]
                let inR = rPtr[i]
                partialInL[n] = inL
                partialInR[n] = inR

                var convL: Float = 0
                var convR: Float = 0
                for k in 0...n {
                    convL += partialInL[k] * plan.h0L[n - k]
                    convR += partialInR[k] * plan.h0R[n - k]
                }
                let wetL = partialBgHeadL[n] + convL
                let wetR = partialBgHeadR[n] + convR
                lPtr[i] = dry > 1e-6 ? (inL * dry + wetL * wet) : wetL
                rPtr[i] = dry > 1e-6 ? (inR * dry + wetR * wet) : wetR
            }

            partialPos += step
            offset += step

            if partialPos == blockSize {
                finalizePartialBlock(
                    partialIn: partialInL,
                    fdlReal: &fdlRealL,
                    fdlImag: &fdlImagL,
                    irReal: plan.irRealL,
                    irImag: plan.irImagL,
                    bgTail: partialBgTailL,
                    overlapTail: &overlapTailL,
                    setup: fftSetup
                )
                finalizePartialBlock(
                    partialIn: partialInR,
                    fdlReal: &fdlRealR,
                    fdlImag: &fdlImagR,
                    irReal: plan.irRealR,
                    irImag: plan.irImagR,
                    bgTail: partialBgTailR,
                    overlapTail: &overlapTailR,
                    setup: fftSetup
                )
                fdlWriteIndex = (fdlWriteIndex + 1) % plan.partitionCount
                partialPos = 0
            }
        }
    }

    // MARK: Internal FFT Helpers (Zero Allocation)

    private func forwardFFTBlock(
        input: UnsafePointer<Float>,
        destReal: UnsafeMutablePointer<Float>,
        destImag: UnsafeMutablePointer<Float>,
        setup: FFTSetup
    ) {
        vDSP_vclr(&fftTimeScratch, 1, vDSP_Length(fftSize))
        memcpy(&fftTimeScratch, input, blockSize * MemoryLayout<Float>.size)

        var split = DSPSplitComplex(realp: destReal, imagp: destImag)
        fftTimeScratch.withUnsafeBufferPointer { tb in
            tb.baseAddress!.withMemoryRebound(to: DSPComplex.self, capacity: halfSize) { cPtr in
                vDSP_ctoz(cPtr, 2, &split, 1, vDSP_Length(halfSize))
            }
        }
        vDSP_fft_zrip(setup, &split, 1, log2n, FFTDirection(kFFTDirection_Forward))
    }

    private func inverseFFTToTimeScratch(
        real: UnsafeMutablePointer<Float>,
        imag: UnsafeMutablePointer<Float>,
        setup: FFTSetup
    ) {
        var split = DSPSplitComplex(realp: real, imagp: imag)
        vDSP_fft_zrip(setup, &split, 1, log2n, FFTDirection(kFFTDirection_Inverse))
        fftTimeScratch.withUnsafeMutableBufferPointer { tb in
            tb.baseAddress!.withMemoryRebound(to: DSPComplex.self, capacity: halfSize) { cPtr in
                vDSP_ztoc(&split, 1, cPtr, 2, vDSP_Length(halfSize))
            }
        }
    }

    /// Accumulates packed real-FFT complex product `accum += x * h`, handling real DC (`real[0]`) and Nyquist (`imag[0]`) separately.
    private func accumulatePackedSpectrumProduct(
        xReal: UnsafePointer<Float>,
        xImag: UnsafePointer<Float>,
        hReal: UnsafePointer<Float>,
        hImag: UnsafePointer<Float>,
        accumReal: UnsafeMutablePointer<Float>,
        accumImag: UnsafeMutablePointer<Float>
    ) {
        // Bin 0 packs DC (realp[0]) and Nyquist (imagp[0]), both purely real.
        accumReal[0] += xReal[0] * hReal[0]
        accumImag[0] += xImag[0] * hImag[0]

        let count = vDSP_Length(halfSize - 1)
        var xSplit = DSPSplitComplex(
            realp: UnsafeMutablePointer(mutating: xReal.advanced(by: 1)),
            imagp: UnsafeMutablePointer(mutating: xImag.advanced(by: 1))
        )
        var hSplit = DSPSplitComplex(
            realp: UnsafeMutablePointer(mutating: hReal.advanced(by: 1)),
            imagp: UnsafeMutablePointer(mutating: hImag.advanced(by: 1))
        )
        var tmpSplit = DSPSplitComplex(
            realp: specRealScratch.withUnsafeMutableBufferPointer { $0.baseAddress! },
            imagp: specImagScratch.withUnsafeMutableBufferPointer { $0.baseAddress! }
        )
        var accSplit = DSPSplitComplex(
            realp: accumReal.advanced(by: 1),
            imagp: accumImag.advanced(by: 1)
        )
        vDSP_zvmul(&xSplit, 1, &hSplit, 1, &tmpSplit, 1, count, 1)
        vDSP_zvadd(&accSplit, 1, &tmpSplit, 1, &accSplit, 1, count)
    }

    private func convolveFullBlock(
        inputOutput: UnsafeMutablePointer<Float>,
        fdlReal: inout [Float],
        fdlImag: inout [Float],
        irReal: [Float],
        irImag: [Float],
        overlapTail: inout [Float],
        partitionCount: Int,
        setup: FFTSetup
    ) {
        let writeOffset = fdlWriteIndex * halfSize
        fdlReal.withUnsafeMutableBufferPointer { frBuf in
            fdlImag.withUnsafeMutableBufferPointer { fiBuf in
                forwardFFTBlock(
                    input: inputOutput,
                    destReal: frBuf.baseAddress!.advanced(by: writeOffset),
                    destImag: fiBuf.baseAddress!.advanced(by: writeOffset),
                    setup: setup
                )
            }
        }

        vDSP_vclr(&accumRealScratch, 1, vDSP_Length(halfSize))
        vDSP_vclr(&accumImagScratch, 1, vDSP_Length(halfSize))

        fdlReal.withUnsafeBufferPointer { frBuf in
            fdlImag.withUnsafeBufferPointer { fiBuf in
                irReal.withUnsafeBufferPointer { hrBuf in
                    irImag.withUnsafeBufferPointer { hiBuf in
                        accumRealScratch.withUnsafeMutableBufferPointer { arBuf in
                            accumImagScratch.withUnsafeMutableBufferPointer { aiBuf in
                                for p in 0..<partitionCount {
                                    let fdlSlot = (fdlWriteIndex - p + partitionCount) % partitionCount
                                    let fdlOff = fdlSlot * halfSize
                                    let irOff = p * halfSize
                                    accumulatePackedSpectrumProduct(
                                        xReal: frBuf.baseAddress!.advanced(by: fdlOff),
                                        xImag: fiBuf.baseAddress!.advanced(by: fdlOff),
                                        hReal: hrBuf.baseAddress!.advanced(by: irOff),
                                        hImag: hiBuf.baseAddress!.advanced(by: irOff),
                                        accumReal: arBuf.baseAddress!,
                                        accumImag: aiBuf.baseAddress!
                                    )
                                }
                                inverseFFTToTimeScratch(
                                    real: arBuf.baseAddress!,
                                    imag: aiBuf.baseAddress!,
                                    setup: setup
                                )
                            }
                        }
                    }
                }
            }
        }

        // Overlap-add output[0..<B] = time[0..<B] + overlapTail[0..<B], then save time[B..<2B].
        vDSP_vadd(fftTimeScratch, 1, overlapTail, 1, inputOutput, 1, vDSP_Length(blockSize))
        fftTimeScratch.withUnsafeBufferPointer { tb in
            _ = memcpy(&overlapTail, tb.baseAddress!.advanced(by: blockSize), blockSize * MemoryLayout<Float>.size)
        }
    }

    private func preparePartialBlockBackground(
        fdlReal: [Float],
        fdlImag: [Float],
        irReal: [Float],
        irImag: [Float],
        overlapTail: [Float],
        bgHead: inout [Float],
        bgTail: inout [Float],
        partitionCount: Int,
        setup: FFTSetup
    ) {
        if partitionCount <= 1 {
            memcpy(&bgHead, overlapTail, blockSize * MemoryLayout<Float>.size)
            vDSP_vclr(&bgTail, 1, vDSP_Length(blockSize))
            return
        }

        vDSP_vclr(&accumRealScratch, 1, vDSP_Length(halfSize))
        vDSP_vclr(&accumImagScratch, 1, vDSP_Length(halfSize))

        fdlReal.withUnsafeBufferPointer { frBuf in
            fdlImag.withUnsafeBufferPointer { fiBuf in
                irReal.withUnsafeBufferPointer { hrBuf in
                    irImag.withUnsafeBufferPointer { hiBuf in
                        accumRealScratch.withUnsafeMutableBufferPointer { arBuf in
                            accumImagScratch.withUnsafeMutableBufferPointer { aiBuf in
                                for p in 1..<partitionCount {
                                    let fdlSlot = (fdlWriteIndex - p + partitionCount) % partitionCount
                                    let fdlOff = fdlSlot * halfSize
                                    let irOff = p * halfSize
                                    accumulatePackedSpectrumProduct(
                                        xReal: frBuf.baseAddress!.advanced(by: fdlOff),
                                        xImag: fiBuf.baseAddress!.advanced(by: fdlOff),
                                        hReal: hrBuf.baseAddress!.advanced(by: irOff),
                                        hImag: hiBuf.baseAddress!.advanced(by: irOff),
                                        accumReal: arBuf.baseAddress!,
                                        accumImag: aiBuf.baseAddress!
                                    )
                                }
                                inverseFFTToTimeScratch(
                                    real: arBuf.baseAddress!,
                                    imag: aiBuf.baseAddress!,
                                    setup: setup
                                )
                            }
                        }
                    }
                }
            }
        }

        vDSP_vadd(fftTimeScratch, 1, overlapTail, 1, &bgHead, 1, vDSP_Length(blockSize))
        fftTimeScratch.withUnsafeBufferPointer { tb in
            _ = memcpy(&bgTail, tb.baseAddress!.advanced(by: blockSize), blockSize * MemoryLayout<Float>.size)
        }
    }

    private func finalizePartialBlock(
        partialIn: [Float],
        fdlReal: inout [Float],
        fdlImag: inout [Float],
        irReal: [Float],
        irImag: [Float],
        bgTail: [Float],
        overlapTail: inout [Float],
        setup: FFTSetup
    ) {
        let writeOffset = fdlWriteIndex * halfSize
        partialIn.withUnsafeBufferPointer { inBuf in
            fdlReal.withUnsafeMutableBufferPointer { frBuf in
                fdlImag.withUnsafeMutableBufferPointer { fiBuf in
                    forwardFFTBlock(
                        input: inBuf.baseAddress!,
                        destReal: frBuf.baseAddress!.advanced(by: writeOffset),
                        destImag: fiBuf.baseAddress!.advanced(by: writeOffset),
                        setup: setup
                    )
                }
            }
        }

        vDSP_vclr(&accumRealScratch, 1, vDSP_Length(halfSize))
        vDSP_vclr(&accumImagScratch, 1, vDSP_Length(halfSize))

        fdlReal.withUnsafeBufferPointer { frBuf in
            fdlImag.withUnsafeBufferPointer { fiBuf in
                irReal.withUnsafeBufferPointer { hrBuf in
                    irImag.withUnsafeBufferPointer { hiBuf in
                        accumRealScratch.withUnsafeMutableBufferPointer { arBuf in
                            accumImagScratch.withUnsafeMutableBufferPointer { aiBuf in
                                accumulatePackedSpectrumProduct(
                                    xReal: frBuf.baseAddress!.advanced(by: writeOffset),
                                    xImag: fiBuf.baseAddress!.advanced(by: writeOffset),
                                    hReal: hrBuf.baseAddress!,
                                    hImag: hiBuf.baseAddress!,
                                    accumReal: arBuf.baseAddress!,
                                    accumImag: aiBuf.baseAddress!
                                )
                                inverseFFTToTimeScratch(
                                    real: arBuf.baseAddress!,
                                    imag: aiBuf.baseAddress!,
                                    setup: setup
                                )
                            }
                        }
                    }
                }
            }
        }

        fftTimeScratch.withUnsafeBufferPointer { tb in
            vDSP_vadd(tb.baseAddress!.advanced(by: blockSize), 1, bgTail, 1, &overlapTail, 1, vDSP_Length(blockSize))
        }
    }
}

// MARK: - Binaural Spatial Head-Tracking DSP (Woodworth ITD + ILD + Head-Shadow LPF)

/// Real-time binaural spatializer driven by relative head yaw (`-π...π`, CoreMotion convention: `+yaw` = head turned left)
/// and virtual source azimuth (`-π...π`, compass convention: `0` = front, `+π/2` = right, `-π/2` = left).
///
/// Relative source angle in listener's head frame: `theta = wrapPi(sourceAzimuth + headYaw)`.
/// - `theta > 0` -> sound source is to the listener's RIGHT (left ear delayed, attenuated, low-passed).
/// - `theta < 0` -> sound source is to the listener's LEFT (right ear delayed, attenuated, low-passed).
public final class SpatialHeadTrackDSP: @unchecked Sendable {
    /// Spherical head radius (m) / speed of sound (m/s) -> max Woodworth ITD = (a/c)*(1 + pi/2) ~= 0.656 ms.
    public static let woodworthHeadRadiusMeters: Double = 0.0875
    public static let speedOfSoundMetersPerSecond: Double = 343.0
    public static let maxITDSeconds: Double = (woodworthHeadRadiusMeters / speedOfSoundMetersPerSecond) * (1.0 + Double.pi * 0.5)

    public let sampleRate: Double
    private let delayCapacity: Int
    private var delayLineL: [Float]
    private var delayLineR: [Float]
    private var writeIndex: Int = 0

    // Target parameters
    private var targetDelayL: Float = 0
    private var targetDelayR: Float = 0
    private var targetGainL: Float = 1.0
    private var targetGainR: Float = 1.0
    private var targetAlphaL: Float = 1.0
    private var targetAlphaR: Float = 1.0

    // Smoothed per-sample parameters (eliminates zipper noise on live head turns)
    private var curDelayL: Float = 0
    private var curDelayR: Float = 0
    private var curGainL: Float = 1.0
    private var curGainR: Float = 1.0
    private var curAlphaL: Float = 1.0
    private var curAlphaR: Float = 1.0
    private var hasProcessedAnySample: Bool = false

    // 1-pole head-shadow low-pass filter states
    private var lpStateL: Float = 0
    private var lpStateR: Float = 0
    private let paramSmoothAlpha: Float

    public init(sampleRate: Double = 48_000.0) {
        let sr = max(8_000.0, sampleRate.isFinite ? sampleRate : 48_000.0)
        self.sampleRate = sr
        // Enough room for >4 ms of fractional delay at any supported sample rate.
        let cap = max(128, Int(ceil(0.005 * sr)))
        self.delayCapacity = cap
        self.delayLineL = [Float](repeating: 0, count: cap)
        self.delayLineR = [Float](repeating: 0, count: cap)
        // ~6 ms parameter smoothing time constant for click-free head tracking.
        self.paramSmoothAlpha = Float(1.0 - exp(-1.0 / max(1.0, 0.006 * sr)))
    }

    public func reset() {
        vDSP_vclr(&delayLineL, 1, vDSP_Length(delayCapacity))
        vDSP_vclr(&delayLineR, 1, vDSP_Length(delayCapacity))
        writeIndex = 0
        lpStateL = 0
        lpStateR = 0
        hasProcessedAnySample = false
        curDelayL = targetDelayL
        curDelayR = targetDelayR
        curGainL = targetGainL
        curGainR = targetGainR
        curAlphaL = targetAlphaL
        curAlphaR = targetAlphaR
    }

    /// Computes relative azimuth in `[-π, π]`, Woodworth ITD in seconds, and contralateral ILD in dB.
    public static func acousticMetrics(
        headYawRadians: Double,
        sourceAzimuthRadians: Double,
        strength: Double
    ) -> (relativeAzimuthRad: Double, itdSeconds: Double, ildDB: Double) {
        let s = min(1.0, max(0.0, strength.isFinite ? strength : 0.85))
        let theta = wrapRadians(sourceAzimuthRadians + headYawRadians)
        let lateral = sin(theta) // +1 right, -1 left
        let phi = asin(max(-1.0, min(1.0, lateral)))
        let itd = (woodworthHeadRadiusMeters / speedOfSoundMetersPerSecond) * (sin(phi) + phi) * s
        let ildDB = 6.5 * abs(lateral) * s
        return (theta, itd, ildDB)
    }

    public static func wrapRadians(_ angle: Double) -> Double {
        guard angle.isFinite else { return 0 }
        var a = angle.truncatingRemainder(dividingBy: 2.0 * Double.pi)
        if a > Double.pi { a -= 2.0 * Double.pi }
        if a < -Double.pi { a += 2.0 * Double.pi }
        return a
    }

    /// Updates binaural ITD/ILD/head-shadow targets from head yaw, virtual source azimuth, and spatial strength.
    public func updateParameters(
        headYawRadians: Float,
        sourceAzimuthRadians: Float = 0,
        strength: Float = 0.85,
        snapImmediately: Bool = false
    ) {
        let s = Double(min(1.0, max(0.0, strength.isFinite ? strength : 0.85)))
        let metrics = Self.acousticMetrics(
            headYawRadians: Double(headYawRadians.isFinite ? headYawRadians : 0),
            sourceAzimuthRadians: Double(sourceAzimuthRadians.isFinite ? sourceAzimuthRadians : 0),
            strength: s
        )
        let theta = metrics.relativeAzimuthRad
        let lateral = sin(theta)
        let absLat = abs(lateral)
        let rearFactor = max(0.0, -cos(theta)) * s // 0 in front hemisphere, 1 directly behind

        let delaySamples = min(
            Float(delayCapacity - 4),
            Float(abs(metrics.itdSeconds) * sampleRate)
        )

        // Contralateral ear receives Woodworth ITD delay, ILD attenuation (up to -6.5 dB), and head-shadow LPF (down to 1.8 kHz).
        let contraGain = Float(pow(10.0, -metrics.ildDB / 20.0))
        let ipsiGain = Float(pow(10.0, (1.2 * absLat * s) / 20.0))
        let rearAtten = Float(pow(10.0, (-1.8 * rearFactor) / 20.0))

        let openCutoff = min(sampleRate * 0.46, 18_500.0)
        let rearOpenCutoff = openCutoff * pow(7_500.0 / openCutoff, rearFactor)
        let contraCutoff = max(1_400.0, rearOpenCutoff * pow(1_800.0 / 18_500.0, absLat * s))

        let ipsiAlpha = onePoleAlpha(cutoffHz: rearOpenCutoff)
        let contraAlpha = onePoleAlpha(cutoffHz: contraCutoff)

        if lateral >= 0 {
            // Source is to listener's RIGHT -> right ear ipsilateral, left ear contralateral.
            targetDelayR = 0
            targetDelayL = delaySamples
            targetGainR = ipsiGain * rearAtten
            targetGainL = contraGain * rearAtten
            targetAlphaR = ipsiAlpha
            targetAlphaL = contraAlpha
        } else {
            // Source is to listener's LEFT -> left ear ipsilateral, right ear contralateral.
            targetDelayL = 0
            targetDelayR = delaySamples
            targetGainL = ipsiGain * rearAtten
            targetGainR = contraGain * rearAtten
            targetAlphaL = ipsiAlpha
            targetAlphaR = contraAlpha
        }

        if snapImmediately || !hasProcessedAnySample {
            curDelayL = targetDelayL
            curDelayR = targetDelayR
            curGainL = targetGainL
            curGainR = targetGainR
            curAlphaL = targetAlphaL
            curAlphaR = targetAlphaR
        }
    }

    private func onePoleAlpha(cutoffHz: Double) -> Float {
        if cutoffHz >= sampleRate * 0.45 { return 1.0 }
        let a = 1.0 - exp(-2.0 * Double.pi * max(80.0, cutoffHz) / sampleRate)
        return Float(min(1.0, max(0.001, a)))
    }

    /// Synchronous stereo `[Float]` processing helper for unit tests and offline processing.
    public func processStereo(left: inout [Float], right: inout [Float]) {
        let count = min(left.count, right.count)
        guard count > 0 else { return }
        left.withUnsafeMutableBufferPointer { lBuf in
            right.withUnsafeMutableBufferPointer { rBuf in
                guard let lBase = lBuf.baseAddress, let rBase = rBuf.baseAddress else { return }
                processStereoPointers(left: lBase, right: rBase, count: count)
            }
        }
    }

    /// Zero-allocation real-time stereo processing applying linearly-interpolated ITD, ILD, and contralateral head-shadow LPF.
    public func processStereoPointers(
        left: UnsafeMutablePointer<Float>,
        right: UnsafeMutablePointer<Float>,
        count: Int
    ) {
        guard count > 0 else { return }
        hasProcessedAnySample = true

        let cap = delayCapacity
        let smooth = paramSmoothAlpha
        var wIdx = writeIndex
        var dL = curDelayL
        var dR = curDelayR
        var gL = curGainL
        var gR = curGainR
        var aL = curAlphaL
        var aR = curAlphaR
        var lpL = lpStateL
        var lpR = lpStateR

        let tdL = targetDelayL
        let tdR = targetDelayR
        let tgL = targetGainL
        let tgR = targetGainR
        let taL = targetAlphaL
        let taR = targetAlphaR

        for i in 0..<count {
            dL += smooth * (tdL - dL)
            dR += smooth * (tdR - dR)
            gL += smooth * (tgL - gL)
            gR += smooth * (tgR - gR)
            aL += smooth * (taL - aL)
            aR += smooth * (taR - aR)

            delayLineL[wIdx] = left[i]
            delayLineR[wIdx] = right[i]

            let delayedL = readInterpolated(delayLineL, writeIndex: wIdx, delaySamples: dL, capacity: cap)
            let delayedR = readInterpolated(delayLineR, writeIndex: wIdx, delaySamples: dR, capacity: cap)

            wIdx += 1
            if wIdx >= cap { wIdx = 0 }

            // 1-pole head-shadow low-pass filter (alpha == 1.0 acts as exact bypass).
            lpL += aL * (delayedL - lpL)
            lpR += aR * (delayedR - lpR)

            left[i] = lpL * gL
            right[i] = lpR * gR
        }

        writeIndex = wIdx
        curDelayL = dL
        curDelayR = dR
        curGainL = gL
        curGainR = gR
        curAlphaL = aL
        curAlphaR = aR
        lpStateL = lpL.isFinite ? lpL : 0
        lpStateR = lpR.isFinite ? lpR : 0
    }

    @inline(__always)
    private func readInterpolated(
        _ buffer: [Float],
        writeIndex: Int,
        delaySamples: Float,
        capacity: Int
    ) -> Float {
        if delaySamples <= 1e-4 {
            return buffer[writeIndex]
        }
        let intDelay = Int(delaySamples)
        let frac = delaySamples - Float(intDelay)
        var idx0 = writeIndex - intDelay
        if idx0 < 0 { idx0 += capacity }
        var idx1 = idx0 - 1
        if idx1 < 0 { idx1 += capacity }
        let s0 = buffer[idx0]
        let s1 = buffer[idx1]
        return s0 + frac * (s1 - s0)
    }
}

// MARK: - Lock-Protected Real-Time Runtime Bridge

/// Snapshot consumed on the CoreAudio render thread with zero `@MainActor` synchronization.
public struct ConvolverSpatialAudioSnapshot: Sendable {
    public let convolverActive: Bool
    public let wetMix: Float
    public let irGeneration: UInt64
    public let irData: ImpulseResponseData?
    public let prebuiltPlan: PartitionedIRPlan?
    public let headTrackingActive: Bool
    public let headYawRadians: Float
    public let headPitchRadians: Float
    public let virtualSourceAzimuthRadians: Float
    public let spatialStrength: Float
}

/// Thread-safe bridge between `@MainActor` UI/motion state and the real-time `MTAudioProcessingTap` render thread.
public final class ConvolverSpatialRuntimeState: @unchecked Sendable {
    public static let shared = ConvolverSpatialRuntimeState()

    private let lockPtr: UnsafeMutablePointer<os_unfair_lock_s>
    private let convolverActiveFlag = RealtimeBoolFlag(false)
    private let headTrackingActiveFlag = RealtimeBoolFlag(false)
    private let planBuildQueue = DispatchQueue(label: "com.musiccore.convolver.planbuild", qos: .userInitiated)

    private var convolverEnabled: Bool = false
    private var selectedPreset: BuiltInIRPreset = .off
    private var wetMix: Float = 0.35
    private var irGeneration: UInt64 = 0
    private var currentIR: ImpulseResponseData?
    private var prebuiltPlansByRate: [Int: PartitionedIRPlan] = [:]
    private var pendingBuildRates: Set<Int> = []

    private var headTrackingEnabled: Bool = false
    private var headYawRadians: Float = 0
    private var headPitchRadians: Float = 0
    private var virtualSourceAzimuthRadians: Float = 0
    private var spatialStrength: Float = 0.85

    public init() {
        self.lockPtr = .allocate(capacity: 1)
        self.lockPtr.initialize(to: os_unfair_lock_s())
    }

    deinit {
        lockPtr.deinitialize(count: 1)
        lockPtr.deallocate()
    }

    public var isConvolverActive: Bool {
        convolverActiveFlag.tryGet()
    }

    public var isHeadTrackingActive: Bool {
        headTrackingActiveFlag.tryGet()
    }

    public var isAnyActive: Bool {
        convolverActiveFlag.tryGet() || headTrackingActiveFlag.tryGet()
    }

    /// Updates convolver state & prebuilds FFT partition plans off the audio render thread.
    public func updateConvolver(
        enabled: Bool,
        preset: BuiltInIRPreset,
        wetMix: Double,
        irData: ImpulseResponseData?
    ) {
        let clampedWet = Float(min(1.0, max(0.0, wetMix.isFinite ? wetMix : 0.35)))
        let active = enabled && preset != .off && clampedWet > 1e-4 && irData != nil

        // Build common sample-rate plans off-lock when an IR changes so audio tap swaps in O(1).
        var rebuiltPlan48: PartitionedIRPlan?
        var rebuiltPlan44: PartitionedIRPlan?
        var shouldRebuild = false

        os_unfair_lock_lock(lockPtr)
        let irChanged = (self.currentIR != irData) || (self.selectedPreset != preset)
        shouldRebuild = irChanged && irData != nil
        os_unfair_lock_unlock(lockPtr)

        if shouldRebuild, let irData {
            rebuiltPlan48 = PartitionedIRPlan(ir: irData, blockSize: PartitionedConvolverDSP.defaultBlockSize)
            if abs(irData.sampleRate - 44_100.0) > 1.0 && preset != .customFile {
                let ir44 = BuiltInIRSynthesizer.synthesize(preset: preset, sampleRate: 44_100.0)
                rebuiltPlan44 = PartitionedIRPlan(ir: ir44, blockSize: PartitionedConvolverDSP.defaultBlockSize)
            }
        }

        os_unfair_lock_lock(lockPtr)
        self.convolverEnabled = enabled
        self.selectedPreset = preset
        self.wetMix = clampedWet
        if irChanged {
            self.currentIR = irData
            self.irGeneration &+= 1
            self.prebuiltPlansByRate.removeAll(keepingCapacity: true)
            self.pendingBuildRates.removeAll(keepingCapacity: true)
            if let plan48 = rebuiltPlan48 {
                self.prebuiltPlansByRate[Int(plan48.sampleRate.rounded())] = plan48
            }
            if let plan44 = rebuiltPlan44 {
                self.prebuiltPlansByRate[Int(plan44.sampleRate.rounded())] = plan44
            }
        }
        os_unfair_lock_unlock(lockPtr)

        convolverActiveFlag.set(active)
    }

    public func updateSpatialConfig(
        enabled: Bool,
        virtualSourceAzimuthDeg: Double,
        strength: Double
    ) {
        let azRad = Float(SpatialHeadTrackDSP.wrapRadians(virtualSourceAzimuthDeg * Double.pi / 180.0))
        let clampedStrength = Float(min(1.0, max(0.0, strength.isFinite ? strength : 0.85)))
        os_unfair_lock_lock(lockPtr)
        self.headTrackingEnabled = enabled
        self.virtualSourceAzimuthRadians = azRad
        self.spatialStrength = clampedStrength
        os_unfair_lock_unlock(lockPtr)
        headTrackingActiveFlag.set(enabled && clampedStrength > 1e-4)
    }

    /// Ultra-low-latency live pose update callable directly from CoreMotion's background queue.
    public func updateHeadPose(yawRadians: Double, pitchRadians: Double) {
        let yaw = Float(SpatialHeadTrackDSP.wrapRadians(yawRadians))
        let pitch = Float(min(Double.pi * 0.5, max(-Double.pi * 0.5, pitchRadians.isFinite ? pitchRadians : 0)))
        os_unfair_lock_lock(lockPtr)
        self.headYawRadians = yaw
        self.headPitchRadians = pitch
        os_unfair_lock_unlock(lockPtr)
    }

    /// Non-blocking snapshot for the CoreAudio render thread (`os_unfair_lock_trylock`).
    public func trySnapshotForAudioThread(sampleRate: Double) -> ConvolverSpatialAudioSnapshot? {
        guard os_unfair_lock_trylock(lockPtr) else { return nil }
        let rateKey = Int(sampleRate.rounded())
        let plan = prebuiltPlansByRate[rateKey]
        let ir = currentIR
        let gen = irGeneration
        let preset = selectedPreset
        let needsAsyncBuild = (plan == nil && ir != nil && !pendingBuildRates.contains(rateKey))
        if needsAsyncBuild {
            pendingBuildRates.insert(rateKey)
        }
        let snapshot = ConvolverSpatialAudioSnapshot(
            convolverActive: convolverEnabled && selectedPreset != .off && wetMix > 1e-4 && ir != nil,
            wetMix: wetMix,
            irGeneration: gen,
            irData: ir,
            prebuiltPlan: plan,
            headTrackingActive: headTrackingEnabled && spatialStrength > 1e-4,
            headYawRadians: headYawRadians,
            headPitchRadians: headPitchRadians,
            virtualSourceAzimuthRadians: virtualSourceAzimuthRadians,
            spatialStrength: spatialStrength
        )
        os_unfair_lock_unlock(lockPtr)

        if needsAsyncBuild, let ir {
            let capturedRate = sampleRate
            planBuildQueue.async { [weak self] in
                guard let self else { return }
                let adaptedIR: ImpulseResponseData
                if abs(ir.sampleRate - capturedRate) <= 1.0 {
                    adaptedIR = ir
                } else if preset != .customFile && preset != .off {
                    adaptedIR = BuiltInIRSynthesizer.synthesize(preset: preset, sampleRate: capturedRate)
                } else {
                    adaptedIR = ir
                }
                let built = PartitionedIRPlan(ir: adaptedIR, blockSize: PartitionedConvolverDSP.defaultBlockSize)
                os_unfair_lock_lock(self.lockPtr)
                if self.irGeneration == gen {
                    self.prebuiltPlansByRate[rateKey] = built
                }
                self.pendingBuildRates.remove(rateKey)
                os_unfair_lock_unlock(self.lockPtr)
            }
        }
        return snapshot
    }

    /// Resets all runtime parameters to bypassed defaults (useful for clean unit test isolation).
    public func reset() {
        os_unfair_lock_lock(lockPtr)
        convolverEnabled = false
        selectedPreset = .off
        wetMix = 0.35
        irGeneration &+= 1
        currentIR = nil
        prebuiltPlansByRate.removeAll(keepingCapacity: true)
        pendingBuildRates.removeAll(keepingCapacity: true)
        headTrackingEnabled = false
        headYawRadians = 0
        headPitchRadians = 0
        virtualSourceAzimuthRadians = 0
        spatialStrength = 0.85
        os_unfair_lock_unlock(lockPtr)
        convolverActiveFlag.set(false)
        headTrackingActiveFlag.set(false)
    }
}

// MARK: - Persistent MainActor Store

@Observable
@MainActor
public final class ConvolverAndSpatialStore {
    public static let shared = ConvolverAndSpatialStore()

    private enum Keys {
        static let convolverEnabled = "com.musiccore.convolver.enabled"
        static let selectedIRPreset = "com.musiccore.convolver.selectedIRPreset"
        static let customIRFilename = "com.musiccore.convolver.customIRFilename"
        static let convolverWetMix = "com.musiccore.convolver.wetMix"
        static let headTrackingEnabled = "com.musiccore.spatial.headTrackingEnabled"
        static let virtualSourceAzimuthDeg = "com.musiccore.spatial.virtualSourceAzimuthDeg"
        static let spatialStrength = "com.musiccore.spatial.strength"
    }

    private let defaults: UserDefaults
    private let runtimeState: ConvolverSpatialRuntimeState

    /// Optional Phase-2 hook invoked whenever audio-tap activation state toggles (e.g. to refresh `AVPlayerItem.audioMix`).
    public var onAudioTapRequirementChanged: (() -> Void)?

    public var convolverEnabled: Bool {
        didSet {
            guard convolverEnabled != oldValue else { return }
            if convolverEnabled && selectedIRPreset == .off {
                selectedIRPreset = .concertHall
            }
            defaults.set(convolverEnabled, forKey: Keys.convolverEnabled)
            syncConvolverToRuntime()
            onAudioTapRequirementChanged?()
        }
    }

    public var selectedIRPreset: BuiltInIRPreset {
        didSet {
            guard selectedIRPreset != oldValue else { return }
            defaults.set(selectedIRPreset.rawValue, forKey: Keys.selectedIRPreset)
            if selectedIRPreset == .off && convolverEnabled {
                convolverEnabled = false
                return
            }
            syncConvolverToRuntime()
            onAudioTapRequirementChanged?()
        }
    }

    public var customIRFilename: String? {
        didSet {
            guard customIRFilename != oldValue else { return }
            defaults.set(customIRFilename, forKey: Keys.customIRFilename)
            if selectedIRPreset == .customFile {
                syncConvolverToRuntime()
            }
        }
    }

    public var convolverWetMix: Double {
        didSet {
            let clamped = min(1.0, max(0.0, convolverWetMix.isFinite ? convolverWetMix : 0.35))
            if clamped != convolverWetMix {
                convolverWetMix = clamped
                return
            }
            defaults.set(clamped, forKey: Keys.convolverWetMix)
            syncConvolverToRuntime()
        }
    }

    public var headTrackingEnabled: Bool {
        didSet {
            guard headTrackingEnabled != oldValue else { return }
            defaults.set(headTrackingEnabled, forKey: Keys.headTrackingEnabled)
            syncSpatialToRuntime()
            onAudioTapRequirementChanged?()
        }
    }

    public var virtualSourceAzimuthDeg: Double {
        didSet {
            let clamped = min(180.0, max(-180.0, virtualSourceAzimuthDeg.isFinite ? virtualSourceAzimuthDeg : 0.0))
            if clamped != virtualSourceAzimuthDeg {
                virtualSourceAzimuthDeg = clamped
                return
            }
            defaults.set(clamped, forKey: Keys.virtualSourceAzimuthDeg)
            syncSpatialToRuntime()
        }
    }

    public var spatialStrength: Double {
        didSet {
            let clamped = min(1.0, max(0.0, spatialStrength.isFinite ? spatialStrength : 0.85))
            if clamped != spatialStrength {
                spatialStrength = clamped
                return
            }
            defaults.set(clamped, forKey: Keys.spatialStrength)
            syncSpatialToRuntime()
        }
    }

    // Live telemetry (not persisted)
    public var headYawDeg: Double = 0
    public var headPitchDeg: Double = 0
    public var isAirPodsMotionConnected: Bool = false

    public private(set) var activeIREnvelope: [Float] = []
    public private(set) var activeIRDurationSeconds: Double = 0
    public private(set) var activeIRName: String = BuiltInIRPreset.off.displayName
    public private(set) var customIRFiles: [String] = []
    public private(set) var lastErrorMessage: String?

    private var cachedIRData: ImpulseResponseData?

    public init(
        defaults: UserDefaults = .standard,
        runtimeState: ConvolverSpatialRuntimeState = .shared
    ) {
        self.defaults = defaults
        self.runtimeState = runtimeState

        self.convolverEnabled = defaults.bool(forKey: Keys.convolverEnabled)
        if let rawPreset = defaults.string(forKey: Keys.selectedIRPreset),
           let decoded = BuiltInIRPreset(rawValue: rawPreset) {
            self.selectedIRPreset = decoded
        } else {
            self.selectedIRPreset = .off
        }
        self.customIRFilename = defaults.string(forKey: Keys.customIRFilename)
        if defaults.object(forKey: Keys.convolverWetMix) != nil {
            self.convolverWetMix = min(1.0, max(0.0, defaults.double(forKey: Keys.convolverWetMix)))
        } else {
            self.convolverWetMix = 0.35
        }

        self.headTrackingEnabled = defaults.bool(forKey: Keys.headTrackingEnabled)
        if defaults.object(forKey: Keys.virtualSourceAzimuthDeg) != nil {
            self.virtualSourceAzimuthDeg = min(180.0, max(-180.0, defaults.double(forKey: Keys.virtualSourceAzimuthDeg)))
        } else {
            self.virtualSourceAzimuthDeg = 0
        }
        if defaults.object(forKey: Keys.spatialStrength) != nil {
            self.spatialStrength = min(1.0, max(0.0, defaults.double(forKey: Keys.spatialStrength)))
        } else {
            self.spatialStrength = 0.85
        }

        self.customIRFiles = listCustomIRFiles()
        syncConvolverToRuntime()
        syncSpatialToRuntime()
    }

    public func updateLiveHeadPose(yawDeg: Double, pitchDeg: Double, isConnected: Bool) {
        self.headYawDeg = yawDeg.isFinite ? min(180.0, max(-180.0, yawDeg)) : 0
        self.headPitchDeg = pitchDeg.isFinite ? min(90.0, max(-90.0, pitchDeg)) : 0
        self.isAirPodsMotionConnected = isConnected
        runtimeState.updateHeadPose(
            yawRadians: self.headYawDeg * Double.pi / 180.0,
            pitchRadians: self.headPitchDeg * Double.pi / 180.0
        )
    }

    public func selectBuiltInPreset(_ preset: BuiltInIRPreset) {
        lastErrorMessage = nil
        if preset == .off {
            convolverEnabled = false
            selectedIRPreset = .off
        } else {
            selectedIRPreset = preset
            if !convolverEnabled {
                convolverEnabled = true
            }
        }
    }

    // MARK: Custom WAV IR File Management (`Application Support/ImpulseResponses/`)

    public func impulseResponsesDirectory() throws -> URL {
        guard let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else {
            throw ConvolverError.customIRDirectoryUnavailable
        }
        let dir = appSupport.appendingPathComponent("ImpulseResponses", isDirectory: true)
        if !FileManager.default.fileExists(atPath: dir.path) {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        return dir
    }

    @discardableResult
    public func importCustomIR(from sourceURL: URL) throws -> String {
        lastErrorMessage = nil
        let didAccess = sourceURL.startAccessingSecurityScopedResource()
        defer {
            if didAccess { sourceURL.stopAccessingSecurityScopedResource() }
        }

        // Validate audio file & decode IR before storing.
        let decoded = try BuiltInIRSynthesizer.loadWAV(from: sourceURL, targetSampleRate: 48_000.0)
        let dir = try impulseResponsesDirectory()
        let rawName = sourceURL.lastPathComponent
        let safeFilename = rawName.isEmpty ? "CustomIR-\(Int(Date().timeIntervalSince1970)).wav" : rawName
        let destURL = dir.appendingPathComponent(safeFilename)

        if FileManager.default.fileExists(atPath: destURL.path) {
            try FileManager.default.removeItem(at: destURL)
        }
        try FileManager.default.copyItem(at: sourceURL, to: destURL)

        customIRFiles = listCustomIRFiles()
        cachedIRData = decoded
        customIRFilename = safeFilename
        selectedIRPreset = .customFile
        if !convolverEnabled {
            convolverEnabled = true
        } else {
            syncConvolverToRuntime()
        }
        return safeFilename
    }

    public func listCustomIRFiles() -> [String] {
        guard let dir = try? impulseResponsesDirectory(),
              let items = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) else {
            return []
        }
        let allowedExts: Set<String> = ["wav", "aif", "aiff", "caf", "flac"]
        return items
            .filter { allowedExts.contains($0.pathExtension.lowercased()) }
            .map(\.lastPathComponent)
            .sorted()
    }

    public func selectCustomIR(named filename: String) {
        lastErrorMessage = nil
        customIRFilename = filename
        selectedIRPreset = .customFile
        if !convolverEnabled {
            convolverEnabled = true
        } else {
            syncConvolverToRuntime()
        }
    }

    public func deleteCustomIR(named filename: String) throws {
        let dir = try impulseResponsesDirectory()
        let target = dir.appendingPathComponent(filename)
        if FileManager.default.fileExists(atPath: target.path) {
            try FileManager.default.removeItem(at: target)
        }
        customIRFiles = listCustomIRFiles()
        if customIRFilename == filename {
            customIRFilename = customIRFiles.first
            if customIRFilename == nil && selectedIRPreset == .customFile {
                selectedIRPreset = .off
                convolverEnabled = false
            } else if selectedIRPreset == .customFile {
                syncConvolverToRuntime()
            }
        }
    }

    // MARK: Runtime Sync

    private func syncConvolverToRuntime() {
        let resolvedIR: ImpulseResponseData?
        switch selectedIRPreset {
        case .off:
            resolvedIR = nil
        case .tubeWarmth, .concertHall, .vinylRoom, .studioReference:
            resolvedIR = BuiltInIRSynthesizer.synthesize(preset: selectedIRPreset, sampleRate: 48_000.0)
        case .customFile:
            if let filename = customIRFilename,
               let dir = try? impulseResponsesDirectory() {
                let fileURL = dir.appendingPathComponent(filename)
                if FileManager.default.fileExists(atPath: fileURL.path) {
                    do {
                        resolvedIR = try BuiltInIRSynthesizer.loadWAV(from: fileURL, targetSampleRate: 48_000.0)
                        lastErrorMessage = nil
                    } catch {
                        lastErrorMessage = error.localizedDescription
                        resolvedIR = nil
                    }
                } else {
                    resolvedIR = nil
                }
            } else {
                resolvedIR = nil
            }
        }

        cachedIRData = resolvedIR
        if let resolvedIR {
            activeIREnvelope = resolvedIR.envelopePreview(bins: 64)
            activeIRDurationSeconds = resolvedIR.durationSeconds
            activeIRName = resolvedIR.name
        } else {
            activeIREnvelope = []
            activeIRDurationSeconds = 0
            activeIRName = BuiltInIRPreset.off.displayName
        }

        runtimeState.updateConvolver(
            enabled: convolverEnabled,
            preset: selectedIRPreset,
            wetMix: convolverWetMix,
            irData: resolvedIR
        )
    }

    private func syncSpatialToRuntime() {
        runtimeState.updateSpatialConfig(
            enabled: headTrackingEnabled,
            virtualSourceAzimuthDeg: virtualSourceAzimuthDeg,
            strength: spatialStrength
        )
    }
}
