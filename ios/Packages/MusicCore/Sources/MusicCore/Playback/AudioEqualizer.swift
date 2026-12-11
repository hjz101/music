import Accelerate
@preconcurrency import AVFoundation
import CoreAudio
import Foundation
import MediaToolbox
import os

public enum EqualizerPreset: String, Codable, CaseIterable, Sendable {
    case flat
    case pop
    case rock
    case classical
    case vocal
    case bassBoost
    case electronic
    case custom

    public var displayName: String {
        switch self {
        case .flat: return "平直"
        case .pop: return "流行"
        case .rock: return "摇滚"
        case .classical: return "古典"
        case .vocal: return "人声"
        case .bassBoost: return "低音增强"
        case .electronic: return "电子"
        case .custom: return "自定义"
        }
    }

    /// 5-band gain curve in dB for [60 Hz, 230 Hz, 910 Hz, 3.6 kHz, 14 kHz].
    public var defaultGainsDB: [Double] {
        switch self {
        case .flat, .custom: return [0, 0, 0, 0, 0]
        case .pop: return [-1.5, 2.5, 4.0, 2.5, -1.0]
        case .rock: return [4.5, 2.5, -1.5, 3.0, 4.5]
        case .classical: return [3.5, 1.5, -1.0, 2.0, 3.5]
        case .vocal: return [-2.0, 1.0, 4.5, 3.5, 0.5]
        case .bassBoost: return [6.5, 4.0, 0.5, 0.0, 0.0]
        case .electronic: return [5.0, 2.0, 0.0, 2.5, 5.0]
        }
    }
}

public struct EqualizerSettings: Codable, Equatable, Sendable {
    public static let bandFrequenciesHz: [Double] = [60, 230, 910, 3600, 14000]
    public static let bandLabels: [String] = ["60Hz", "230Hz", "910Hz", "3.6k", "14k"]
    public static let minGainDB: Double = -12.0
    public static let maxGainDB: Double = 12.0
    public static let minPreampDB: Double = -6.0
    public static let maxPreampDB: Double = 6.0
    public static let minBalance: Double = -1.0
    public static let maxBalance: Double = 1.0

    public var isEnabled: Bool
    public var preset: EqualizerPreset
    public var bandGainsDB: [Double]
    public var preampGainDB: Double
    public var balance: Double
    public var loudnessNormalizationEnabled: Bool

    public init(
        isEnabled: Bool = false,
        preset: EqualizerPreset = .flat,
        bandGainsDB: [Double] = [0, 0, 0, 0, 0],
        preampGainDB: Double = 0,
        balance: Double = 0,
        loudnessNormalizationEnabled: Bool = false
    ) {
        self.isEnabled = isEnabled
        self.preset = preset
        self.bandGainsDB = Self.normalizedGains(bandGainsDB)
        self.preampGainDB = Self.normalizedPreamp(preampGainDB)
        self.balance = Self.normalizedBalance(balance)
        self.loudnessNormalizationEnabled = loudnessNormalizationEnabled
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.isEnabled = try container.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? false
        self.preset = try container.decodeIfPresent(EqualizerPreset.self, forKey: .preset) ?? .flat
        let rawGains = try container.decodeIfPresent([Double].self, forKey: .bandGainsDB) ?? []
        self.bandGainsDB = Self.normalizedGains(rawGains)
        let rawPreamp = try container.decodeIfPresent(Double.self, forKey: .preampGainDB) ?? 0
        self.preampGainDB = Self.normalizedPreamp(rawPreamp)
        let rawBalance = try container.decodeIfPresent(Double.self, forKey: .balance) ?? 0
        self.balance = Self.normalizedBalance(rawBalance)
        self.loudnessNormalizationEnabled = try container.decodeIfPresent(Bool.self, forKey: .loudnessNormalizationEnabled) ?? false
    }

    public var hasNonFlatBands: Bool {
        bandGainsDB.contains { abs($0) >= 0.05 }
    }

    public var isEffectivelyActive: Bool {
        isEnabled && (
            abs(preampGainDB) >= 0.05
            || abs(balance) >= 0.01
            || loudnessNormalizationEnabled
            || hasNonFlatBands
        )
    }

    public static func preset(
        _ preset: EqualizerPreset,
        enabled: Bool = true,
        preampGainDB: Double = 0,
        balance: Double = 0,
        loudnessNormalizationEnabled: Bool = false
    ) -> EqualizerSettings {
        let shouldEnable = enabled && (
            preset != .flat
            || abs(preampGainDB) >= 0.05
            || abs(balance) >= 0.01
            || loudnessNormalizationEnabled
        )
        return EqualizerSettings(
            isEnabled: shouldEnable,
            preset: preset,
            bandGainsDB: preset.defaultGainsDB,
            preampGainDB: preampGainDB,
            balance: balance,
            loudnessNormalizationEnabled: loudnessNormalizationEnabled
        )
    }

    public static func normalizedPreamp(_ value: Double) -> Double {
        guard value.isFinite else { return 0 }
        return min(maxPreampDB, max(minPreampDB, value))
    }

    public static func normalizedBalance(_ value: Double) -> Double {
        guard value.isFinite else { return 0 }
        return min(maxBalance, max(minBalance, value))
    }

    public static func normalizedGains(_ gains: [Double]) -> [Double] {
        var result = Array(repeating: 0.0, count: bandFrequenciesHz.count)
        for i in 0..<min(gains.count, result.count) {
            let value = gains[i].isFinite ? gains[i] : 0.0
            result[i] = min(maxGainDB, max(minGainDB, value))
        }
        return result
    }
}

/// Immutable biquad filter setup built off the audio render thread and swapped atomically under a short lock.
final class EqualizerBiquadPlan: @unchecked Sendable {
    let sampleRate: Double
    let setup: vDSP_biquad_Setup?
    let linearPreamp: Float
    let leftGain: Float
    let rightGain: Float
    let loudnessNormalizationEnabled: Bool
    let isBypass: Bool

    init(sampleRate: Double, settings: EqualizerSettings) {
        self.sampleRate = max(8000, sampleRate)
        let clampedPreamp = EqualizerSettings.normalizedPreamp(settings.preampGainDB)
        self.linearPreamp = abs(clampedPreamp) >= 0.05 ? Float(pow(10.0, clampedPreamp / 20.0)) : 1.0
        let clampedBalance = EqualizerSettings.normalizedBalance(settings.balance)
        self.leftGain = clampedBalance > 0.01 ? Float(1.0 - clampedBalance) : 1.0
        self.rightGain = clampedBalance < -0.01 ? Float(1.0 + clampedBalance) : 1.0
        self.loudnessNormalizationEnabled = settings.isEnabled && settings.loudnessNormalizationEnabled

        guard settings.isEffectivelyActive else {
            self.setup = nil
            self.isBypass = true
            return
        }

        let gains = EqualizerSettings.normalizedGains(settings.bandGainsDB)
        let needsBiquad = gains.contains { abs($0) >= 0.05 }
        if needsBiquad {
            let sectionCount = EqualizerSettings.bandFrequenciesHz.count
            var coefficients: [Double] = []
            coefficients.reserveCapacity(sectionCount * 5)
            for (idx, freq) in EqualizerSettings.bandFrequenciesHz.enumerated() {
                coefficients.append(contentsOf: EqualizerDSP.peakingCoefficients(
                    frequency: freq,
                    sampleRate: self.sampleRate,
                    gainDB: gains[idx],
                    q: 1.15
                ))
            }
            self.setup = vDSP_biquad_CreateSetup(coefficients, vDSP_Length(sectionCount))
        } else {
            self.setup = nil
        }

        let hasGainStage = abs(self.linearPreamp - 1.0) >= 0.001
            || abs(self.leftGain - 1.0) >= 0.001
            || abs(self.rightGain - 1.0) >= 0.001
            || self.loudnessNormalizationEnabled
        self.isBypass = (self.setup == nil && !hasGainStage)
    }

    deinit {
        if let setup {
            vDSP_biquad_DestroySetup(setup)
        }
    }
}

/// Pure Swift + Accelerate (`vDSP_biquad`) 5-band parametric peaking EQ, stereo balance, and RMS loudness processor.
/// Pre-allocates all delay & scratch buffers in `init` so `process(...)` performs zero heap allocations.
public final class EqualizerDSP: @unchecked Sendable {
    public let sampleRate: Double
    private let sectionCount: Int
    private var plan: EqualizerBiquadPlan
    private var channelDelays: [[Float]]
    private var channelScratch: [[Float]]

    // Real-time slow-RMS loudness normalizer state (linked across all active channels).
    private static let targetRMS: Float = 0.1585      // ~ -16 dBFS
    private static let silenceFloorRMS: Float = 0.0056 // ~ -45 dBFS
    private static let maxAutoGain: Float = 2.0        // +6 dB
    private static let minAutoGain: Float = 0.25       // -12 dB
    private var smoothedRMS: Float = 0.1585
    private var currentAutoGain: Float = 1.0
    private var activeBlockAutoGain: Float = 1.0

    public init(
        sampleRate: Double,
        settings: EqualizerSettings,
        channelCount: Int = 2,
        maxFrames: Int = 4096
    ) {
        self.sampleRate = max(8000, sampleRate)
        self.sectionCount = EqualizerSettings.bandFrequenciesHz.count
        self.plan = EqualizerBiquadPlan(sampleRate: self.sampleRate, settings: settings)
        let safeChannels = max(1, channelCount)
        let delayLen = 2 * self.sectionCount + 2
        let safeFrames = max(256, maxFrames)
        self.channelDelays = (0..<safeChannels).map { _ in Array(repeating: 0, count: delayLen) }
        self.channelScratch = (0..<safeChannels).map { _ in Array(repeating: 0, count: safeFrames) }
    }

    public func configure(settings: EqualizerSettings) {
        let nextPlan = EqualizerBiquadPlan(sampleRate: sampleRate, settings: settings)
        _ = swapPlan(nextPlan)
    }

    /// Swaps in a prebuilt plan (built off-lock) and returns the old plan so the caller can release it off-lock.
    func swapPlan(_ nextPlan: EqualizerBiquadPlan) -> EqualizerBiquadPlan {
        let previous = self.plan
        self.plan = nextPlan
        // Only clear biquad delay state when entering active processing from bypass to avoid audible clicks during live slider drags.
        if previous.isBypass {
            for i in channelDelays.indices {
                for j in channelDelays[i].indices {
                    channelDelays[i][j] = 0
                }
            }
        }
        if !nextPlan.loudnessNormalizationEnabled || previous.isBypass {
            smoothedRMS = Self.targetRMS
            currentAutoGain = 1.0
            activeBlockAutoGain = 1.0
        }
        return previous
    }

    private func balanceGain(forChannel channel: Int, activeChannels: Int) -> Float {
        // Never attenuate mono tracks via stereo balance.
        guard activeChannels > 1 else { return 1.0 }
        if channel == 0 { return plan.leftGain }
        if channel == 1 { return plan.rightGain }
        return 1.0
    }

    private func sanitizeNonFinite(_ samples: UnsafeMutablePointer<Float>, count: Int) {
        for i in 0..<count where !samples[i].isFinite {
            samples[i] = 0
        }
    }

    private func applyBiquadAndMeasure(channel: Int, samples: UnsafeMutablePointer<Float>, count: Int) -> (rms: Float, peak: Float) {
        sanitizeNonFinite(samples, count: count)
        if let setup = plan.setup {
            vDSP_biquad(
                setup,
                &channelDelays[channel],
                samples,
                1,
                samples,
                1,
                vDSP_Length(count)
            )
            sanitizeNonFinite(samples, count: count)
        }
        guard plan.loudnessNormalizationEnabled else {
            return (0, 0)
        }
        var blockRMS: Float = 0
        vDSP_rmsqv(samples, 1, &blockRMS, vDSP_Length(count))
        var blockPeak: Float = 0
        vDSP_maxmgv(samples, 1, &blockPeak, vDSP_Length(count))
        return (blockRMS.isFinite ? blockRMS : 0, blockPeak.isFinite ? blockPeak : 0)
    }

    private func updateLinkedLoudnessGain(maxRMS: Float, maxPeak: Float, frameCount: Int, activeChannels: Int) {
        guard plan.loudnessNormalizationEnabled else {
            activeBlockAutoGain = 1.0
            return
        }
        if maxRMS.isFinite && maxRMS > Self.silenceFloorRMS {
            let dt = Double(frameCount) / sampleRate
            let rmsAlpha = Float(1.0 - exp(-dt / 1.5))
            let nextRMS = smoothedRMS + rmsAlpha * (maxRMS - smoothedRMS)
            if nextRMS.isFinite && nextRMS > 0 {
                smoothedRMS = nextRMS
            }
            let desiredGain = min(Self.maxAutoGain, max(Self.minAutoGain, Self.targetRMS / max(Self.silenceFloorRMS, smoothedRMS)))
            let gainAlpha = Float(1.0 - exp(-dt / 0.4))
            let nextGain = currentAutoGain + gainAlpha * (desiredGain - currentAutoGain)
            if nextGain.isFinite {
                currentAutoGain = min(Self.maxAutoGain, max(Self.minAutoGain, nextGain))
            }
        }
        let maxBalance: Float = activeChannels > 1 ? max(plan.leftGain, plan.rightGain) : 1.0
        let downstreamHeadroomFactor = max(0.001, plan.linearPreamp * maxBalance)
        if maxPeak.isFinite && maxPeak > 0.001 {
            let peakLimit = 0.98 / (maxPeak * downstreamHeadroomFactor)
            activeBlockAutoGain = min(currentAutoGain, peakLimit)
        } else {
            activeBlockAutoGain = currentAutoGain
        }
    }

    private func applyGainAndClip(channel: Int, samples: UnsafeMutablePointer<Float>, count: Int, activeChannels: Int) {
        let bal = balanceGain(forChannel: channel, activeChannels: activeChannels)
        let autoGain = plan.loudnessNormalizationEnabled ? activeBlockAutoGain : 1.0
        var totalGain = plan.linearPreamp * bal * autoGain
        if totalGain.isFinite && abs(totalGain - 1.0) >= 0.001 {
            vDSP_vsmul(samples, 1, &totalGain, samples, 1, vDSP_Length(count))
        }
        var low: Float = -1.0
        var high: Float = 1.0
        vDSP_vclip(samples, 1, &low, &high, samples, 1, vDSP_Length(count))
    }

    /// Processes a single non-interleaved Float32 channel buffer in place with zero heap allocations.
    public func process(channel: Int, samples: UnsafeMutablePointer<Float>, count: Int) {
        guard !plan.isBypass, count > 0, channel >= 0, channel < channelDelays.count else {
            return
        }
        let activeChannels = channelDelays.count
        let metrics = applyBiquadAndMeasure(channel: channel, samples: samples, count: count)
        if plan.loudnessNormalizationEnabled && channel == 0 {
            updateLinkedLoudnessGain(maxRMS: metrics.rms, maxPeak: metrics.peak, frameCount: count, activeChannels: activeChannels)
        }
        applyGainAndClip(channel: channel, samples: samples, count: count, activeChannels: activeChannels)
    }

    /// Processes a stereo pair jointly so RMS/peak loudness metering sees both Left and Right channels before gain is applied.
    public func processStereoPair(left: UnsafeMutablePointer<Float>, right: UnsafeMutablePointer<Float>, count: Int) {
        guard !plan.isBypass, count > 0, channelDelays.count >= 2 else { return }
        let m0 = applyBiquadAndMeasure(channel: 0, samples: left, count: count)
        let m1 = applyBiquadAndMeasure(channel: 1, samples: right, count: count)
        if plan.loudnessNormalizationEnabled {
            updateLinkedLoudnessGain(
                maxRMS: max(m0.rms, m1.rms),
                maxPeak: max(m0.peak, m1.peak),
                frameCount: count,
                activeChannels: 2
            )
        }
        applyGainAndClip(channel: 0, samples: left, count: count, activeChannels: 2)
        applyGainAndClip(channel: 1, samples: right, count: count, activeChannels: 2)
    }

    /// Processes all non-interleaved buffers in an `AudioBufferList` in two passes (zero heap allocations).
    func processNonInterleaved(bufferList: UnsafeMutableAudioBufferListPointer, frameCount: Int) {
        guard !plan.isBypass, frameCount > 0 else { return }
        let activeChannels = min(bufferList.count, channelDelays.count)
        guard activeChannels > 0 else { return }

        var maxRMS: Float = 0
        var maxPeak: Float = 0
        for ch in 0..<activeChannels {
            let buffer = bufferList[ch]
            guard let mData = buffer.mData else { continue }
            let count = min(frameCount, Int(buffer.mDataByteSize) / MemoryLayout<Float>.size)
            guard count > 0 else { continue }
            let ptr = mData.assumingMemoryBound(to: Float.self)
            let metrics = applyBiquadAndMeasure(channel: ch, samples: ptr, count: count)
            maxRMS = max(maxRMS, metrics.rms)
            maxPeak = max(maxPeak, metrics.peak)
        }

        if plan.loudnessNormalizationEnabled {
            updateLinkedLoudnessGain(maxRMS: maxRMS, maxPeak: maxPeak, frameCount: frameCount, activeChannels: activeChannels)
        }

        for ch in 0..<activeChannels {
            let buffer = bufferList[ch]
            guard let mData = buffer.mData else { continue }
            let count = min(frameCount, Int(buffer.mDataByteSize) / MemoryLayout<Float>.size)
            guard count > 0 else { continue }
            let ptr = mData.assumingMemoryBound(to: Float.self)
            applyGainAndClip(channel: ch, samples: ptr, count: count, activeChannels: activeChannels)
        }
    }

    /// Processes interleaved Float32 samples in place using pre-allocated per-channel scratch buffers (two-pass linked metering).
    public func processInterleaved(samples: UnsafeMutablePointer<Float>, frames: Int, channels: Int) {
        guard !plan.isBypass, frames > 0, channels > 0 else { return }
        let processChannels = min(channels, min(channelDelays.count, channelScratch.count))
        guard processChannels > 0 else { return }
        let chunkCap = channelScratch[0].count
        guard chunkCap > 0 else { return }

        var offset = 0
        while offset < frames {
            let chunkFrames = min(chunkCap, frames - offset)
            var maxRMS: Float = 0
            var maxPeak: Float = 0

            for ch in 0..<processChannels {
                for f in 0..<chunkFrames {
                    channelScratch[ch][f] = samples[(offset + f) * channels + ch]
                }
                let metrics = channelScratch[ch].withUnsafeMutableBufferPointer { buf -> (Float, Float) in
                    guard let base = buf.baseAddress else { return (0, 0) }
                    return applyBiquadAndMeasure(channel: ch, samples: base, count: chunkFrames)
                }
                maxRMS = max(maxRMS, metrics.0)
                maxPeak = max(maxPeak, metrics.1)
            }

            if plan.loudnessNormalizationEnabled {
                updateLinkedLoudnessGain(maxRMS: maxRMS, maxPeak: maxPeak, frameCount: chunkFrames, activeChannels: processChannels)
            }

            for ch in 0..<processChannels {
                channelScratch[ch].withUnsafeMutableBufferPointer { buf in
                    guard let base = buf.baseAddress else { return }
                    applyGainAndClip(channel: ch, samples: base, count: chunkFrames, activeChannels: processChannels)
                }
                for f in 0..<chunkFrames {
                    samples[(offset + f) * channels + ch] = channelScratch[ch][f]
                }
            }
            offset += chunkFrames
        }
    }

    /// RBJ Audio EQ Cookbook peaking EQ biquad coefficients ordered `[b0/a0, b1/a0, b2/a0, a1/a0, a2/a0]`.
    public static func peakingCoefficients(
        frequency: Double,
        sampleRate: Double,
        gainDB: Double,
        q: Double = 1.15
    ) -> [Double] {
        guard abs(gainDB) >= 0.05, frequency < sampleRate * 0.48 else {
            return [1.0, 0.0, 0.0, 0.0, 0.0]
        }
        let a = pow(10.0, gainDB / 40.0)
        let w0 = 2.0 * Double.pi * frequency / sampleRate
        let cosW0 = cos(w0)
        let sinW0 = sin(w0)
        let alpha = sinW0 / (2.0 * max(0.1, q))

        let b0 = 1.0 + alpha * a
        let b1 = -2.0 * cosW0
        let b2 = 1.0 - alpha * a
        let a0 = 1.0 + alpha / a
        let a1 = -2.0 * cosW0
        let a2 = 1.0 - alpha / a

        return [b0 / a0, b1 / a0, b2 / a0, a1 / a0, a2 / a0]
    }
}

/// Per-`MTAudioProcessingTap` isolated context so overlapping `AVPlayerItem` prepare/unprepare calls never clobber each other.
final class EqualizerTapInstance: @unchecked Sendable {
    private let id = ObjectIdentifier(NSObject())
    private weak var controller: EqualizerTapController?
    private let spectrumSink: AudioSpectrumSink
    private let spectrumEnabledFlag: RealtimeBoolFlag
    private let lockPtr: UnsafeMutablePointer<os_unfair_lock_s>
    private var dsp: EqualizerDSP?
    private var spectrumAnalyzer: AudioSpectrumAnalyzer?
    private var format: AudioStreamBasicDescription?
    private var sampleRate: Double = 0

    init(controller: EqualizerTapController) {
        self.controller = controller
        self.spectrumSink = controller.spectrumSink
        self.spectrumEnabledFlag = controller.spectrumEnabledFlag
        self.lockPtr = .allocate(capacity: 1)
        self.lockPtr.initialize(to: os_unfair_lock_s())
    }

    deinit {
        lockPtr.deinitialize(count: 1)
        lockPtr.deallocate()
    }

    func activeSampleRate() -> Double {
        os_unfair_lock_lock(lockPtr)
        defer { os_unfair_lock_unlock(lockPtr) }
        return sampleRate
    }

    /// Swaps in a prebuilt plan with minimal lock hold time and destroys the previous plan outside the lock.
    func applyPlan(_ plan: EqualizerBiquadPlan) {
        var oldPlan: EqualizerBiquadPlan?
        os_unfair_lock_lock(lockPtr)
        if let dsp, abs(dsp.sampleRate - plan.sampleRate) < 1.0 {
            oldPlan = dsp.swapPlan(plan)
        }
        os_unfair_lock_unlock(lockPtr)
        _ = oldPlan // Destroyed off-lock
    }

    func prepare(maxFrames: CMItemCount, format: AudioStreamBasicDescription) {
        let sr = format.mSampleRate > 0 ? format.mSampleRate : 44100
        let channels = max(1, Int(format.mChannelsPerFrame))
        let settings = controller?.currentSettings() ?? EqualizerSettings()
        // Construct DSP & pre-allocate all buffers outside the render lock
        let builtDSP = EqualizerDSP(
            sampleRate: sr,
            settings: settings,
            channelCount: channels,
            maxFrames: max(256, Int(maxFrames))
        )
        let builtSpectrum = AudioSpectrumAnalyzer(
            sampleRate: sr,
            bandCount: spectrumSink.bandCount,
            sink: spectrumSink
        )
        var oldDSP: EqualizerDSP?
        var oldSpectrum: AudioSpectrumAnalyzer?
        os_unfair_lock_lock(lockPtr)
        oldDSP = self.dsp
        oldSpectrum = self.spectrumAnalyzer
        self.format = format
        self.sampleRate = sr
        self.dsp = builtDSP
        self.spectrumAnalyzer = builtSpectrum
        os_unfair_lock_unlock(lockPtr)
        _ = oldDSP
        _ = oldSpectrum
        if let latest = controller?.registerAndFetchSettings(instance: self), latest != settings {
            let refreshedPlan = EqualizerBiquadPlan(sampleRate: sr, settings: latest)
            applyPlan(refreshedPlan)
        }
    }

    func unprepare() {
        controller?.unregister(instance: self)
        var oldDSP: EqualizerDSP?
        var oldSpectrum: AudioSpectrumAnalyzer?
        os_unfair_lock_lock(lockPtr)
        oldDSP = self.dsp
        oldSpectrum = self.spectrumAnalyzer
        self.dsp = nil
        self.spectrumAnalyzer = nil
        self.format = nil
        self.sampleRate = 0
        os_unfair_lock_unlock(lockPtr)
        _ = oldDSP // Destroyed off-lock
        _ = oldSpectrum
    }

    func process(bufferList: UnsafeMutableAudioBufferListPointer, frameCount: CMItemCount) {
        guard os_unfair_lock_trylock(lockPtr) else { return }
        defer { os_unfair_lock_unlock(lockPtr) }
        guard let dsp, let format else { return }
        let isFloat32 = (format.mFormatFlags & kAudioFormatFlagIsFloat) != 0 && format.mBitsPerChannel == 32
        guard isFloat32 else { return }

        // Read strong RealtimeBoolFlag directly — zero weak ARC retain/release on the real-time audio thread.
        let captureSpectrum = spectrumEnabledFlag.tryGet()
        let isNonInterleaved = (format.mFormatFlags & kAudioFormatFlagIsNonInterleaved) != 0
        if isNonInterleaved {
            dsp.processNonInterleaved(bufferList: bufferList, frameCount: Int(frameCount))
            if captureSpectrum {
                spectrumAnalyzer?.processNonInterleaved(bufferList: bufferList, frameCount: Int(frameCount))
            }
        } else if let first = bufferList.first, let mData = first.mData {
            let channels = max(1, Int(first.mNumberChannels))
            let totalSamples = Int(first.mDataByteSize) / MemoryLayout<Float>.size
            let frames = min(Int(frameCount), totalSamples / channels)
            guard frames > 0 else { return }
            let interleaved = mData.assumingMemoryBound(to: Float.self)
            dsp.processInterleaved(samples: interleaved, frames: frames, channels: channels)
            if captureSpectrum {
                spectrumAnalyzer?.processInterleaved(samples: interleaved, frames: frames, channels: channels)
            }
        }
    }
}

/// Manages shared EQ settings and fans out prebuilt `EqualizerBiquadPlan`s to all active per-item tap instances.
final class EqualizerTapController: @unchecked Sendable {
    private struct WeakTap {
        weak var value: EqualizerTapInstance?
    }

    let spectrumSink = AudioSpectrumSink(bandCount: 24)
    let spectrumEnabledFlag = RealtimeBoolFlag(false)
    private let lockPtr: UnsafeMutablePointer<os_unfair_lock_s>
    private var settings: EqualizerSettings = EqualizerSettings()
    private var activeInstances: [WeakTap] = []

    init() {
        self.lockPtr = .allocate(capacity: 1)
        self.lockPtr.initialize(to: os_unfair_lock_s())
    }

    deinit {
        lockPtr.deinitialize(count: 1)
        lockPtr.deallocate()
    }

    func setSpectrumEnabled(_ enabled: Bool) {
        spectrumEnabledFlag.set(enabled)
        if !enabled {
            spectrumSink.reset()
        }
    }

    var needsAudioTap: Bool {
        os_unfair_lock_lock(lockPtr)
        let eqActive = settings.isEffectivelyActive
        os_unfair_lock_unlock(lockPtr)
        return eqActive || spectrumEnabledFlag.get()
    }

    func update(settings: EqualizerSettings) {
        let liveInstances: [EqualizerTapInstance]
        os_unfair_lock_lock(lockPtr)
        self.settings = settings
        activeInstances.removeAll { $0.value == nil }
        liveInstances = activeInstances.compactMap(\.value)
        os_unfair_lock_unlock(lockPtr)

        // Build vDSP setups off-lock per distinct sample rate, then swap briefly into each tap.
        var plansByRate: [Int: EqualizerBiquadPlan] = [:]
        for instance in liveInstances {
            let sr = instance.activeSampleRate()
            guard sr > 0 else { continue }
            let rateKey = Int(sr.rounded())
            let plan = plansByRate[rateKey] ?? {
                let p = EqualizerBiquadPlan(sampleRate: sr, settings: settings)
                plansByRate[rateKey] = p
                return p
            }()
            instance.applyPlan(plan)
        }
    }

    func currentSettings() -> EqualizerSettings {
        os_unfair_lock_lock(lockPtr)
        defer { os_unfair_lock_unlock(lockPtr) }
        return settings
    }

    fileprivate func registerAndFetchSettings(instance: EqualizerTapInstance) -> EqualizerSettings {
        os_unfair_lock_lock(lockPtr)
        defer { os_unfair_lock_unlock(lockPtr) }
        activeInstances.removeAll { $0.value == nil || $0.value === instance }
        activeInstances.append(WeakTap(value: instance))
        return settings
    }

    fileprivate func register(instance: EqualizerTapInstance) {
        os_unfair_lock_lock(lockPtr)
        activeInstances.removeAll { $0.value == nil || $0.value === instance }
        activeInstances.append(WeakTap(value: instance))
        os_unfair_lock_unlock(lockPtr)
    }

    fileprivate func unregister(instance: EqualizerTapInstance) {
        os_unfair_lock_lock(lockPtr)
        activeInstances.removeAll { $0.value == nil || $0.value === instance }
        os_unfair_lock_unlock(lockPtr)
    }

    @MainActor
    func makeAudioMix(for asset: AVAsset) async -> AVAudioMix? {
        guard let audioTracks = try? await asset.loadTracks(withMediaType: .audio),
              let track = audioTracks.first else {
            return nil
        }

        let instance = EqualizerTapInstance(controller: self)
        let retainedInstance = Unmanaged.passRetained(instance).toOpaque()
        var callbacks = MTAudioProcessingTapCallbacks(
            version: kMTAudioProcessingTapCallbacksVersion_0,
            clientInfo: retainedInstance,
            init: { _, clientInfo, tapStorageOut in
                tapStorageOut.pointee = clientInfo
            },
            finalize: { tap in
                let storage = MTAudioProcessingTapGetStorage(tap)
                Unmanaged<EqualizerTapInstance>.fromOpaque(storage).release()
            },
            prepare: { tap, maxFrames, processingFormat in
                let storage = MTAudioProcessingTapGetStorage(tap)
                let inst = Unmanaged<EqualizerTapInstance>.fromOpaque(storage).takeUnretainedValue()
                inst.prepare(maxFrames: maxFrames, format: processingFormat.pointee)
            },
            unprepare: { tap in
                let storage = MTAudioProcessingTapGetStorage(tap)
                let inst = Unmanaged<EqualizerTapInstance>.fromOpaque(storage).takeUnretainedValue()
                inst.unprepare()
            },
            process: { tap, numberFrames, _, bufferListInOut, numberFramesOut, flagsOut in
                let status = MTAudioProcessingTapGetSourceAudio(
                    tap,
                    numberFrames,
                    bufferListInOut,
                    flagsOut,
                    nil,
                    numberFramesOut
                )
                guard status == noErr else { return }
                let storage = MTAudioProcessingTapGetStorage(tap)
                let inst = Unmanaged<EqualizerTapInstance>.fromOpaque(storage).takeUnretainedValue()
                let buffers = UnsafeMutableAudioBufferListPointer(bufferListInOut)
                inst.process(bufferList: buffers, frameCount: numberFramesOut.pointee)
            }
        )

        var tap: MTAudioProcessingTap?
        let err = MTAudioProcessingTapCreate(
            kCFAllocatorDefault,
            &callbacks,
            kMTAudioProcessingTapCreationFlag_PostEffects,
            &tap
        )
        guard err == noErr, let createdTap = tap else {
            Unmanaged<EqualizerTapInstance>.fromOpaque(retainedInstance).release()
            return nil
        }

        let params = AVMutableAudioMixInputParameters(track: track)
        params.audioTapProcessor = createdTap
        let mix = AVMutableAudioMix()
        mix.inputParameters = [params]
        return mix
    }
}
