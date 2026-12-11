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

    public var isEnabled: Bool
    public var preset: EqualizerPreset
    public var bandGainsDB: [Double]

    public init(
        isEnabled: Bool = false,
        preset: EqualizerPreset = .flat,
        bandGainsDB: [Double] = [0, 0, 0, 0, 0]
    ) {
        self.isEnabled = isEnabled
        self.preset = preset
        self.bandGainsDB = Self.normalizedGains(bandGainsDB)
    }

    public var isEffectivelyActive: Bool {
        isEnabled && bandGainsDB.contains { abs($0) >= 0.05 }
    }

    public static func preset(_ preset: EqualizerPreset, enabled: Bool = true) -> EqualizerSettings {
        EqualizerSettings(
            isEnabled: enabled && preset != .flat,
            preset: preset,
            bandGainsDB: preset.defaultGainsDB
        )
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

/// Pure Swift + Accelerate (`vDSP_biquad`) 5-band parametric peaking EQ processor.
public final class EqualizerDSP: @unchecked Sendable {
    public let sampleRate: Double
    private let sectionCount: Int
    private var setup: vDSP_biquad_Setup?
    private var channelDelays: [[Float]] = []
    private var isBypass: Bool = true

    public init(sampleRate: Double, settings: EqualizerSettings) {
        self.sampleRate = max(8000, sampleRate)
        self.sectionCount = EqualizerSettings.bandFrequenciesHz.count
        configure(settings: settings)
    }

    deinit {
        if let setup {
            vDSP_biquad_DestroySetup(setup)
        }
    }

    public func configure(settings: EqualizerSettings) {
        if let setup {
            vDSP_biquad_DestroySetup(setup)
            self.setup = nil
        }
        guard settings.isEffectivelyActive else {
            isBypass = true
            return
        }

        var coefficients: [Double] = []
        coefficients.reserveCapacity(sectionCount * 5)
        let gains = EqualizerSettings.normalizedGains(settings.bandGainsDB)
        for (idx, freq) in EqualizerSettings.bandFrequenciesHz.enumerated() {
            let section = Self.peakingCoefficients(
                frequency: freq,
                sampleRate: sampleRate,
                gainDB: gains[idx],
                q: 1.15
            )
            coefficients.append(contentsOf: section)
        }
        self.setup = vDSP_biquad_CreateSetup(coefficients, vDSP_Length(sectionCount))
        self.isBypass = (self.setup == nil)
        // Reset filter states cleanly when coefficients change
        for i in channelDelays.indices {
            for j in channelDelays[i].indices {
                channelDelays[i][j] = 0
            }
        }
    }

    /// Processes a single non-interleaved Float32 channel buffer in place.
    public func process(channel: Int, samples: UnsafeMutablePointer<Float>, count: Int) {
        guard !isBypass, let setup, count > 0 else { return }
        ensureChannelDelay(for: channel)
        vDSP_biquad(
            setup,
            &channelDelays[channel],
            samples,
            1,
            samples,
            1,
            vDSP_Length(count)
        )
        // Soft guard against digital clipping when multiple bands are boosted strongly
        var low: Float = -1.0
        var high: Float = 1.0
        vDSP_vclip(samples, 1, &low, &high, samples, 1, vDSP_Length(count))
    }

    private func ensureChannelDelay(for channel: Int) {
        let requiredDelayLen = 2 * sectionCount + 2
        while channelDelays.count <= channel {
            channelDelays.append(Array(repeating: 0, count: requiredDelayLen))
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

/// Thread-safe shared EQ state attached to `AVPlayerItem.audioMix` via `MTAudioProcessingTap`.
final class EqualizerTapController: @unchecked Sendable {
    private var lock = os_unfair_lock_s()
    private var settings: EqualizerSettings = EqualizerSettings()
    private var dsp: EqualizerDSP?
    private var currentSampleRate: Double = 44100
    private var currentFormat: AudioStreamBasicDescription?

    func update(settings: EqualizerSettings) {
        os_unfair_lock_lock(&lock)
        defer { os_unfair_lock_unlock(&lock) }
        self.settings = settings
        if let dsp {
            dsp.configure(settings: settings)
        }
    }

    func currentSettings() -> EqualizerSettings {
        os_unfair_lock_lock(&lock)
        defer { os_unfair_lock_unlock(&lock) }
        return settings
    }

    fileprivate func prepare(format: AudioStreamBasicDescription) {
        os_unfair_lock_lock(&lock)
        defer { os_unfair_lock_unlock(&lock) }
        currentFormat = format
        currentSampleRate = format.mSampleRate > 0 ? format.mSampleRate : 44100
        dsp = EqualizerDSP(sampleRate: currentSampleRate, settings: settings)
    }

    fileprivate func unprepare() {
        os_unfair_lock_lock(&lock)
        defer { os_unfair_lock_unlock(&lock) }
        dsp = nil
        currentFormat = nil
    }

    fileprivate func process(bufferList: UnsafeMutableAudioBufferListPointer, frameCount: CMItemCount) {
        os_unfair_lock_lock(&lock)
        defer { os_unfair_lock_unlock(&lock) }
        guard let dsp, settings.isEffectivelyActive, let format = currentFormat else { return }
        let isFloat32 = (format.mFormatFlags & kAudioFormatFlagIsFloat) != 0 && format.mBitsPerChannel == 32
        guard isFloat32 else { return }

        let isNonInterleaved = (format.mFormatFlags & kAudioFormatFlagIsNonInterleaved) != 0
        if isNonInterleaved {
            for (channelIndex, buffer) in bufferList.enumerated() {
                guard let mData = buffer.mData else { continue }
                let count = min(Int(frameCount), Int(buffer.mDataByteSize) / MemoryLayout<Float>.size)
                let ptr = mData.assumingMemoryBound(to: Float.self)
                dsp.process(channel: channelIndex, samples: ptr, count: count)
            }
        } else if let first = bufferList.first, let mData = first.mData {
            let channels = max(1, Int(first.mNumberChannels))
            let totalSamples = Int(first.mDataByteSize) / MemoryLayout<Float>.size
            let frames = min(Int(frameCount), totalSamples / channels)
            guard frames > 0 else { return }
            let interleaved = mData.assumingMemoryBound(to: Float.self)
            var scratch = Array<Float>(repeating: 0, count: frames)
            for ch in 0..<channels {
                for f in 0..<frames {
                    scratch[f] = interleaved[f * channels + ch]
                }
                scratch.withUnsafeMutableBufferPointer { buf in
                    if let base = buf.baseAddress {
                        dsp.process(channel: ch, samples: base, count: frames)
                    }
                }
                for f in 0..<frames {
                    interleaved[f * channels + ch] = scratch[f]
                }
            }
        }
    }

    @MainActor
    func makeAudioMix(for asset: AVAsset) async -> AVAudioMix? {
        guard let audioTracks = try? await asset.loadTracks(withMediaType: .audio),
              let track = audioTracks.first else {
            return nil
        }

        let retainedSelf = Unmanaged.passRetained(self).toOpaque()
        var callbacks = MTAudioProcessingTapCallbacks(
            version: kMTAudioProcessingTapCallbacksVersion_0,
            clientInfo: retainedSelf,
            init: { _, clientInfo, tapStorageOut in
                tapStorageOut.pointee = clientInfo
            },
            finalize: { tap in
                let storage = MTAudioProcessingTapGetStorage(tap)
                Unmanaged<EqualizerTapController>.fromOpaque(storage).release()
            },
            prepare: { tap, _, processingFormat in
                let storage = MTAudioProcessingTapGetStorage(tap)
                let controller = Unmanaged<EqualizerTapController>.fromOpaque(storage).takeUnretainedValue()
                controller.prepare(format: processingFormat.pointee)
            },
            unprepare: { tap in
                let storage = MTAudioProcessingTapGetStorage(tap)
                let controller = Unmanaged<EqualizerTapController>.fromOpaque(storage).takeUnretainedValue()
                controller.unprepare()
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
                let controller = Unmanaged<EqualizerTapController>.fromOpaque(storage).takeUnretainedValue()
                let buffers = UnsafeMutableAudioBufferListPointer(bufferListInOut)
                controller.process(bufferList: buffers, frameCount: numberFramesOut.pointee)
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
            Unmanaged<EqualizerTapController>.fromOpaque(retainedSelf).release()
            return nil
        }

        let params = AVMutableAudioMixInputParameters(track: track)
        params.audioTapProcessor = createdTap
        let mix = AVMutableAudioMix()
        mix.inputParameters = [params]
        return mix
    }
}
