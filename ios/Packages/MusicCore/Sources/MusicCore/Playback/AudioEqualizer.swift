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
    /// 10-band ISO octave gain curve in dB for [31, 62, 125, 250, 500, 1k, 2k, 4k, 8k, 16k] Hz.
    public var defaultTenBandGainsDB: [Double] {
        switch self {
        case .flat, .custom: return [0, 0, 0, 0, 0, 0, 0, 0, 0, 0]
        case .pop: return [-1.5, -0.5, 1.5, 3.0, 4.0, 3.5, 2.0, 1.0, -0.5, -1.0]
        case .rock: return [4.5, 3.5, 2.5, 0.5, -1.5, -1.0, 1.5, 3.0, 4.0, 4.5]
        case .classical: return [3.5, 2.5, 1.5, 0.5, -1.0, -0.5, 1.0, 2.0, 3.0, 3.5]
        case .vocal: return [-2.5, -1.5, 0.0, 1.5, 3.5, 4.5, 3.5, 2.0, 0.5, 0.0]
        case .bassBoost: return [6.5, 5.5, 4.0, 2.0, 0.5, 0.0, 0.0, 0.0, 0.0, 0.0]
        case .electronic: return [5.5, 4.0, 2.0, 0.5, 0.0, 0.5, 2.0, 3.0, 4.5, 5.0]
        }
    }
}

/// Curated Harman-target 10-band AutoEQ compensation profiles for popular headphones/earbuds.
public enum HeadphoneEQProfile: String, Codable, CaseIterable, Identifiable, Sendable {
    case none
    case airPodsPro2
    case airPodsMax
    case sonyWH1000XM5
    case sonyWF1000XM5
    case sennheiserHD650
    case sennheiserIE600
    case boseQCUltra
    case moondropBlessing3

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .none: return "关闭"
        case .airPodsPro2: return "AirPods Pro 2"
        case .airPodsMax: return "AirPods Max"
        case .sonyWH1000XM5: return "Sony WH-1000XM5"
        case .sonyWF1000XM5: return "Sony WF-1000XM5"
        case .sennheiserHD650: return "Sennheiser HD 650"
        case .sennheiserIE600: return "Sennheiser IE 600"
        case .boseQCUltra: return "Bose QC Ultra"
        case .moondropBlessing3: return "Moondrop Blessing 3"
        }
    }

    /// 10-band compensation gains in dB at [31, 62, 125, 250, 500, 1k, 2k, 4k, 8k, 16k] Hz.
    public var tenBandCompensationDB: [Double] {
        switch self {
        case .none: return [0, 0, 0, 0, 0, 0, 0, 0, 0, 0]
        case .airPodsPro2: return [0.8, 0.4, -0.8, -1.2, 0.3, 0.8, -0.5, 1.4, 2.0, 1.5]
        case .airPodsMax: return [1.2, 0.5, -0.6, -0.5, 0.4, 1.0, 2.2, 1.8, -0.8, 1.0]
        case .sonyWH1000XM5: return [-2.5, -3.2, -3.5, -2.0, 0.8, 1.5, 2.5, 1.8, 1.0, 1.2]
        case .sonyWF1000XM5: return [-1.5, -1.2, -1.5, -0.8, 0.4, 0.8, 1.8, 2.5, 1.2, 0.8]
        case .sennheiserHD650: return [5.5, 3.2, 0.5, -1.4, -0.8, -0.3, 0.5, 1.0, 1.2, 1.8]
        case .sennheiserIE600: return [-0.5, -0.8, -0.4, 0.4, 0.6, 0.2, -0.8, -1.2, -2.0, 0.5]
        case .boseQCUltra: return [-1.8, -2.2, -1.8, -0.8, 0.6, 1.0, 1.6, 1.2, -1.0, 0.8]
        case .moondropBlessing3: return [2.4, 1.6, 0.6, 0.2, 0.0, -0.2, -0.6, -0.8, 0.6, 1.2]
        }
    }
}

/// Spatial room reverb presets for real-time Schroeder comb-filter ambience.
public enum ReverbPreset: String, Codable, CaseIterable, Identifiable, Sendable {
    case off
    case studio
    case concertHall
    case cathedral
    case stadium

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .off: return "关闭"
        case .studio: return "录音棚"
        case .concertHall: return "音乐厅"
        case .cathedral: return "教堂"
        case .stadium: return "体育场"
        }
    }

    var params: (wet: Float, feedback: Float, damp: Float) {
        switch self {
        case .off: return (0, 0, 0)
        case .studio: return (0.14, 0.42, 0.35)
        case .concertHall: return (0.24, 0.62, 0.28)
        case .cathedral: return (0.34, 0.76, 0.20)
        case .stadium: return (0.30, 0.70, 0.42)
        }
    }
}

/// Independent pitch-shift configuration (±12 semitones + fine cents) decoupled from playback rate.
public enum CrossfeedPreset: String, Codable, CaseIterable, Identifiable, Sendable {
    case off
    case cmoy
    case meier
    case jan
    case natural

    public var id: String { rawValue }

    /// Bauer / bs2b-inspired 1-pole low-pass cutoff frequency in Hz.
    public var cutoffHz: Double {
        switch self {
        case .off: return 0
        case .cmoy: return 700
        case .meier: return 650
        case .jan: return 700
        case .natural: return 750
        }
    }

    /// Contralateral crossfeed attenuation relative to direct channel (dB).
    public var feedDB: Double {
        switch self {
        case .off: return 0
        case .cmoy: return 6.0
        case .meier: return 9.5
        case .jan: return 4.5
        case .natural: return 7.5
        }
    }

    /// Interaural time delay (ITD) micro-delay in microseconds.
    public var delayMicroseconds: Double {
        switch self {
        case .off: return 0
        case .cmoy: return 260
        case .meier: return 300
        case .jan: return 220
        case .natural: return 280
        }
    }

    public var isActive: Bool { self != .off }

    public var displayName: String {
        switch self {
        case .off: return "关闭"
        case .cmoy: return "Chu Moy"
        case .meier: return "Meier"
        case .jan: return "Jan Bauer"
        case .natural: return "自然声场"
        }
    }

    public var detailSubtitle: String {
        switch self {
        case .off: return "直通立体声"
        case .cmoy: return "700Hz · 6.0dB · 260µs"
        case .meier: return "650Hz · 9.5dB · 300µs"
        case .jan: return "700Hz · 4.5dB · 220µs"
        case .natural: return "750Hz · 7.5dB · 280µs"
        }
    }
}

public enum ParametricFilterType: String, Codable, CaseIterable, Identifiable, Sendable {
    case peaking
    case lowShelf
    case highShelf

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .peaking: return "峰值 (PK)"
        case .lowShelf: return "低架 (LS)"
        case .highShelf: return "高架 (HS)"
        }
    }

    public var shortLabel: String {
        switch self {
        case .peaking: return "PK"
        case .lowShelf: return "LS"
        case .highShelf: return "HS"
        }
    }
}

public struct ParametricEQBand: Codable, Equatable, Identifiable, Sendable {
    public static let minFrequency: Double = 20.0
    public static let maxFrequency: Double = 20_000.0
    public static let minGainDB: Double = -18.0
    public static let maxGainDB: Double = 18.0
    public static let minQ: Double = 0.3
    public static let maxQ: Double = 12.0

    public let id: UUID
    public var enabled: Bool
    public var filterType: ParametricFilterType
    public var frequency: Double
    public var gainDB: Double
    public var q: Double

    public init(
        id: UUID = UUID(),
        enabled: Bool = true,
        filterType: ParametricFilterType = .peaking,
        frequency: Double = 1000.0,
        gainDB: Double = 0.0,
        q: Double = 1.41
    ) {
        self.id = id
        self.enabled = enabled
        self.filterType = filterType
        self.frequency = Self.normalizedFrequency(frequency)
        self.gainDB = Self.normalizedGainDB(gainDB)
        self.q = Self.normalizedQ(q)
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try container.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        self.enabled = try container.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
        self.filterType = try container.decodeIfPresent(ParametricFilterType.self, forKey: .filterType) ?? .peaking
        let rawFreq = try container.decodeIfPresent(Double.self, forKey: .frequency) ?? 1000.0
        self.frequency = Self.normalizedFrequency(rawFreq)
        let rawGain = try container.decodeIfPresent(Double.self, forKey: .gainDB) ?? 0.0
        self.gainDB = Self.normalizedGainDB(rawGain)
        let rawQ = try container.decodeIfPresent(Double.self, forKey: .q) ?? 1.41
        self.q = Self.normalizedQ(rawQ)
    }

    public var isActive: Bool {
        enabled && abs(gainDB) >= 0.05
    }

    public static func normalizedFrequency(_ value: Double) -> Double {
        guard value.isFinite else { return 1000.0 }
        return min(maxFrequency, max(minFrequency, value))
    }

    public static func normalizedGainDB(_ value: Double) -> Double {
        guard value.isFinite else { return 0.0 }
        return min(maxGainDB, max(minGainDB, value))
    }

    public static func normalizedQ(_ value: Double) -> Double {
        guard value.isFinite else { return 1.41 }
        return min(maxQ, max(minQ, value))
    }

    /// Computes RBJ Audio EQ Cookbook biquad coefficients `[b0/a0, b1/a0, b2/a0, a1/a0, a2/a0]`.
    public func biquadCoefficients(sampleRate: Double) -> [Double] {
        guard isActive else { return [1.0, 0.0, 0.0, 0.0, 0.0] }
        switch filterType {
        case .peaking:
            return EqualizerDSP.peakingCoefficients(
                frequency: frequency,
                sampleRate: sampleRate,
                gainDB: gainDB,
                q: q
            )
        case .lowShelf:
            return EqualizerDSP.lowShelfCoefficients(
                frequency: frequency,
                sampleRate: sampleRate,
                gainDB: gainDB,
                q: q
            )
        case .highShelf:
            return EqualizerDSP.highShelfCoefficients(
                frequency: frequency,
                sampleRate: sampleRate,
                gainDB: gainDB,
                q: q
            )
        }
    }

    /// Exact analytical biquad frequency response in dB at `hz`.
    public func magnitudeDB(atFrequency hz: Double, sampleRate: Double = 48_000.0) -> Double {
        guard isActive else { return 0.0 }
        let coeffs = biquadCoefficients(sampleRate: sampleRate)
        return EqualizerDSP.biquadMagnitudeDB(coefficients: coeffs, atFrequency: hz, sampleRate: sampleRate)
    }
}

public enum ParametricEQPreset: String, CaseIterable, Identifiable, Sendable {
    case harmanWarm
    case studioVocal
    case subBassLift
    case acousticAir
    case flat

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .harmanWarm: return "哈曼暖声"
        case .studioVocal: return "录音室人声"
        case .subBassLift: return "超低频增强"
        case .acousticAir: return "空气感器乐"
        case .flat: return "平直归零"
        }
    }

    public var bands: [ParametricEQBand] {
        switch self {
        case .harmanWarm:
            return [
                ParametricEQBand(filterType: .lowShelf, frequency: 95, gainDB: 3.5, q: 0.71),
                ParametricEQBand(filterType: .peaking, frequency: 260, gainDB: -1.5, q: 1.2),
                ParametricEQBand(filterType: .peaking, frequency: 3200, gainDB: 2.0, q: 1.4),
                ParametricEQBand(filterType: .highShelf, frequency: 10000, gainDB: 1.5, q: 0.71)
            ]
        case .studioVocal:
            return [
                ParametricEQBand(filterType: .lowShelf, frequency: 110, gainDB: -2.0, q: 0.8),
                ParametricEQBand(filterType: .peaking, frequency: 2800, gainDB: 3.5, q: 1.3),
                ParametricEQBand(filterType: .peaking, frequency: 6800, gainDB: -1.5, q: 3.5),
                ParametricEQBand(filterType: .highShelf, frequency: 12000, gainDB: 2.0, q: 0.71)
            ]
        case .subBassLift:
            return [
                ParametricEQBand(filterType: .lowShelf, frequency: 70, gainDB: 5.5, q: 0.75),
                ParametricEQBand(filterType: .peaking, frequency: 110, gainDB: 2.5, q: 1.8),
                ParametricEQBand(filterType: .peaking, frequency: 300, gainDB: -1.8, q: 1.5),
                ParametricEQBand(filterType: .highShelf, frequency: 9500, gainDB: 1.5, q: 0.71)
            ]
        case .acousticAir:
            return [
                ParametricEQBand(filterType: .lowShelf, frequency: 120, gainDB: 1.8, q: 0.71),
                ParametricEQBand(filterType: .peaking, frequency: 1600, gainDB: 1.5, q: 1.1),
                ParametricEQBand(filterType: .highShelf, frequency: 8500, gainDB: 3.0, q: 0.71)
            ]
        case .flat:
            return [
                ParametricEQBand(filterType: .lowShelf, frequency: 80, gainDB: 0, q: 0.71),
                ParametricEQBand(filterType: .peaking, frequency: 500, gainDB: 0, q: 1.41),
                ParametricEQBand(filterType: .peaking, frequency: 2500, gainDB: 0, q: 1.41),
                ParametricEQBand(filterType: .highShelf, frequency: 10000, gainDB: 0, q: 0.71)
            ]
        }
    }
}

public struct PitchShiftSettings: Codable, Equatable, Sendable {
    public static let minSemitones: Double = -12.0
    public static let maxSemitones: Double = 12.0
    public static let minCents: Double = -100.0
    public static let maxCents: Double = 100.0
    public static let minTotalCents: Float = -1200.0
    public static let maxTotalCents: Float = 1200.0
    public static let minOverlap: Float = 3.0
    public static let maxOverlap: Float = 32.0
    public static let neutral = PitchShiftSettings()

    public var semitones: Double
    public var cents: Double
    public var overlap: Float

    public init(semitones: Double = 0.0, cents: Double = 0.0, overlap: Float = 8.0) {
        self.semitones = Self.normalizedSemitones(semitones)
        self.cents = Self.normalizedCents(cents)
        self.overlap = Self.normalizedOverlap(overlap)
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let rawSemi = try container.decodeIfPresent(Double.self, forKey: .semitones) ?? 0.0
        let rawCents = try container.decodeIfPresent(Double.self, forKey: .cents) ?? 0.0
        let rawOverlap = try container.decodeIfPresent(Float.self, forKey: .overlap) ?? 8.0
        self.semitones = Self.normalizedSemitones(rawSemi)
        self.cents = Self.normalizedCents(rawCents)
        self.overlap = Self.normalizedOverlap(rawOverlap)
    }

    /// Total shift in cents clamped to `[-1200, +1200]` (±12 semitones) for `AVAudioUnitTimePitch.pitch`.
    public var totalCents: Float {
        let raw = Float(semitones * 100.0 + cents)
        guard raw.isFinite else { return 0 }
        return min(Self.maxTotalCents, max(Self.minTotalCents, raw))
    }

    public var totalSemitones: Double {
        Double(totalCents) / 100.0
    }

    /// Frequency multiplier (`2^(semitones / 12)`), e.g. `+12` semitones -> `2.0x`, `-12` -> `0.5x`.
    public var frequencyRatio: Double {
        pow(2.0, totalSemitones / 12.0)
    }

    public var isActive: Bool {
        abs(totalCents) >= 1.0
    }

    public var formattedLabel: String {
        guard isActive else { return "原调" }
        let roundedCents = Int(cents.rounded())
        let semiStr = abs(semitones.rounded() - semitones) < 0.05
            ? String(format: "%+d", Int(semitones.rounded()))
            : String(format: "%+.1f", semitones)
        if roundedCents == 0 {
            return "\(semiStr) 半音"
        }
        return "\(semiStr) 半音 \(String(format: "%+d¢", roundedCents))"
    }

    /// Configures an `AVAudioUnitTimePitch` with independent pitch (cents) and decoupled playback rate.
    public func apply(to timePitch: AVAudioUnitTimePitch, playbackRate: Float = 1.0) {
        let clampedRate = min(2.0, max(0.5, playbackRate.isFinite ? playbackRate : 1.0))
        timePitch.pitch = totalCents
        timePitch.rate = clampedRate
        timePitch.overlap = overlap
        timePitch.bypass = !isActive && abs(clampedRate - 1.0) < 0.005
    }

    public static func normalizedSemitones(_ value: Double) -> Double {
        guard value.isFinite else { return 0 }
        return min(maxSemitones, max(minSemitones, value))
    }

    public static func normalizedCents(_ value: Double) -> Double {
        guard value.isFinite else { return 0 }
        return min(maxCents, max(minCents, value))
    }

    public static func normalizedOverlap(_ value: Float) -> Float {
        guard value.isFinite else { return 8.0 }
        return min(maxOverlap, max(minOverlap, value))
    }
}

/// Real-time & offline `AVAudioUnitTimePitch` processor providing ±12 semitone pitch shift decoupled from playback rate.
public final class TimePitchProcessor: @unchecked Sendable {
    private let timePitch = AVAudioUnitTimePitch()
    private let lockPtr: UnsafeMutablePointer<os_unfair_lock_s>
    private var settings: PitchShiftSettings = .neutral
    private var playbackRate: Float = 1.0
    private var isPrepared = false
    private var sampleTime: Double = 0
    private var preparedFormat: AVAudioFormat?

    public init(settings: PitchShiftSettings = .neutral, playbackRate: Float = 1.0) {
        self.lockPtr = .allocate(capacity: 1)
        self.lockPtr.initialize(to: os_unfair_lock_s())
        self.settings = settings
        self.playbackRate = min(2.0, max(0.5, playbackRate.isFinite ? playbackRate : 1.0))
        settings.apply(to: timePitch, playbackRate: self.playbackRate)
    }

    deinit {
        unprepare()
        lockPtr.deinitialize(count: 1)
        lockPtr.deallocate()
    }

    public var audioUnit: AVAudioUnitTimePitch { timePitch }

    public var isPitchActive: Bool {
        os_unfair_lock_lock(lockPtr)
        defer { os_unfair_lock_unlock(lockPtr) }
        return settings.isActive
    }

    public func update(settings: PitchShiftSettings, playbackRate: Float = 1.0) {
        let clampedRate = min(2.0, max(0.5, playbackRate.isFinite ? playbackRate : 1.0))
        os_unfair_lock_lock(lockPtr)
        self.settings = settings
        self.playbackRate = clampedRate
        settings.apply(to: timePitch, playbackRate: clampedRate)
        os_unfair_lock_unlock(lockPtr)
    }

    public func prepare(sampleRate: Double, channelCount: Int, maxFrames: Int) {
        let sr = max(8000.0, sampleRate)
        let ch = AVAudioChannelCount(max(1, channelCount))
        guard let format = AVAudioFormat(standardFormatWithSampleRate: sr, channels: ch) else { return }
        os_unfair_lock_lock(lockPtr)
        defer { os_unfair_lock_unlock(lockPtr) }
        let au = timePitch.auAudioUnit
        if isPrepared {
            au.deallocateRenderResources()
            isPrepared = false
        }
        au.maximumFramesToRender = AUAudioFrameCount(max(512, maxFrames))
        do {
            try au.inputBusses[0].setFormat(format)
            try au.outputBusses[0].setFormat(format)
            try au.allocateRenderResources()
            settings.apply(to: timePitch, playbackRate: playbackRate)
            preparedFormat = format
            sampleTime = 0
            isPrepared = true
        } catch {
            preparedFormat = nil
            isPrepared = false
        }
    }

    public func unprepare() {
        os_unfair_lock_lock(lockPtr)
        defer { os_unfair_lock_unlock(lockPtr) }
        if isPrepared {
            timePitch.auAudioUnit.deallocateRenderResources()
            isPrepared = false
            preparedFormat = nil
        }
    }

    /// Renders `frameCount` frames via `AVAudioUnitTimePitch.auAudioUnit.renderBlock`, pulling source PCM from `tap`.
    /// Returns `true` if pitch-shifted rendering succeeded; caller falls back to direct tap audio on `false`.
    func renderFromTap(
        tap: MTAudioProcessingTap,
        numberFrames: CMItemCount,
        bufferListInOut: UnsafeMutablePointer<AudioBufferList>,
        numberFramesOut: UnsafeMutablePointer<CMItemCount>,
        flagsOut: UnsafeMutablePointer<MTAudioProcessingTapFlags>
    ) -> Bool {
        guard os_unfair_lock_trylock(lockPtr) else { return false }
        defer { os_unfair_lock_unlock(lockPtr) }
        guard isPrepared, settings.isActive else { return false }

        let au = timePitch.auAudioUnit
        let renderBlock = au.renderBlock
        var actionFlags = AudioUnitRenderActionFlags()
        var ts = AudioTimeStamp()
        ts.mSampleTime = sampleTime
        ts.mFlags = .sampleTimeValid

        let pullBlock: AURenderPullInputBlock = { _, _, inNumberFrames, _, ioData in
            var pulledFrames: CMItemCount = 0
            var pullFlags: MTAudioProcessingTapFlags = 0
            let status = MTAudioProcessingTapGetSourceAudio(
                tap,
                CMItemCount(inNumberFrames),
                ioData,
                &pullFlags,
                nil,
                &pulledFrames
            )
            return status
        }

        let err = renderBlock(
            &actionFlags,
            &ts,
            AUAudioFrameCount(numberFrames),
            0,
            bufferListInOut,
            pullBlock
        )
        guard err == noErr else { return false }
        sampleTime += Double(numberFrames)
        numberFramesOut.pointee = numberFrames
        flagsOut.pointee = 0
        return true
    }

    /// Offline `AVAudioEngine` manual-rendering helper for verifying or exporting pitch-shifted PCM buffers
    /// using `AVAudioUnitTimePitch` with independent pitch and playback rate.
    public static func renderOffline(
        buffer: AVAudioPCMBuffer,
        settings: PitchShiftSettings,
        playbackRate: Float = 1.0
    ) throws -> AVAudioPCMBuffer {
        let format = buffer.format
        let engine = AVAudioEngine()
        let playerNode = AVAudioPlayerNode()
        let timePitch = AVAudioUnitTimePitch()
        settings.apply(to: timePitch, playbackRate: playbackRate)

        engine.attach(playerNode)
        engine.attach(timePitch)
        engine.connect(playerNode, to: timePitch, format: format)
        engine.connect(timePitch, to: engine.mainMixerNode, format: format)

        let maxBlockFrames: AVAudioFrameCount = 4096
        try engine.enableManualRenderingMode(.offline, format: format, maximumFrameCount: maxBlockFrames)
        try engine.start()
        defer { engine.stop() }

        let safeRate = max(0.5, min(2.0, playbackRate.isFinite ? playbackRate : 1.0))
        let expectedFrames = max(1, AVAudioFrameCount((Double(buffer.frameLength) / Double(safeRate)).rounded()))
        guard let output = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: expectedFrames),
              let renderChunk = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: maxBlockFrames) else {
            return buffer
        }

        playerNode.scheduleBuffer(buffer, at: nil, options: [], completionHandler: nil)
        playerNode.play()

        let channelCount = Int(format.channelCount)
        var written: AVAudioFrameCount = 0
        while written < expectedFrames {
            let framesToRender = min(maxBlockFrames, expectedFrames - written)
            let status = try engine.renderOffline(framesToRender, to: renderChunk)
            switch status {
            case .success:
                let count = Int(renderChunk.frameLength)
                if let src = renderChunk.floatChannelData, let dst = output.floatChannelData {
                    for c in 0..<channelCount {
                        memcpy(
                            dst[c].advanced(by: Int(written)),
                            src[c],
                            count * MemoryLayout<Float>.size
                        )
                    }
                }
                written += renderChunk.frameLength
            case .insufficientDataFromInputNode:
                break
            case .cannotDoInCurrentContext:
                continue
            case .error:
                break
            @unknown default:
                break
            }
            if status != .success && status != .cannotDoInCurrentContext {
                break
            }
        }
        output.frameLength = written
        return output
    }
}

public struct EqualizerSettings: Codable, Equatable, Sendable {
    public static let bandFrequenciesHz: [Double] = [60, 230, 910, 3600, 14000]
    public static let bandLabels: [String] = ["60Hz", "230Hz", "910Hz", "3.6k", "14k"]
    public static let tenBandFrequenciesHz: [Double] = [31, 62, 125, 250, 500, 1000, 2000, 4000, 8000, 16000]
    public static let tenBandLabels: [String] = ["31", "62", "125", "250", "500", "1k", "2k", "4k", "8k", "16k"]
    public static let minGainDB: Double = -12.0
    public static let maxGainDB: Double = 12.0
    public static let minPreampDB: Double = -6.0
    public static let maxPreampDB: Double = 6.0
    public static let minBalance: Double = -1.0
    public static let maxBalance: Double = 1.0
    public static let minStereoWidth: Double = 0.0
    public static let maxStereoWidth: Double = 2.0
    public static let maxParametricBandCount: Int = 16

    public var isEnabled: Bool
    public var preset: EqualizerPreset
    public var bandGainsDB: [Double]
    public var use10BandMode: Bool
    public var tenBandGainsDB: [Double]
    public var headphoneProfile: HeadphoneEQProfile
    public var preampGainDB: Double
    public var balance: Double {
        didSet {
            let normalized = Self.normalizedBalance(balance)
            if balance != normalized { balance = normalized }
        }
    }
    public var stereoWidth: Double
    public var vocalRemovalEnabled: Bool
    public var vocalBoostEnabled: Bool
    public var bassBoostLevel: Double
    public var reverbPreset: ReverbPreset
    public var crossfeedEnabled: Bool {
        didSet {
            if crossfeedEnabled && crossfeedPreset == .off {
                crossfeedPreset = .cmoy
            } else if !crossfeedEnabled && crossfeedPreset != .off {
                crossfeedPreset = .off
            }
        }
    }
    public var crossfeedPreset: CrossfeedPreset {
        didSet {
            let shouldEnable = crossfeedPreset != .off
            if crossfeedEnabled != shouldEnable {
                crossfeedEnabled = shouldEnable
            }
        }
    }
    public var monoDownmixEnabled: Bool
    public var parametricEQEnabled: Bool
    public var parametricBands: [ParametricEQBand]
    public var smartDJCrossfadeEnabled: Bool
    public var loudnessNormalizationEnabled: Bool
    public var replayGainEnabled: Bool
    public var replayGainMode: ReplayGainMode
    public var targetLUFS: Double
    public var pitchShift: PitchShiftSettings
    public var silenceSkipEnabled: Bool

    /// Alias for `balance` clamped to `-1.0 ... +1.0`.
    public var stereoBalance: Double {
        get { balance }
        set { balance = Self.normalizedBalance(newValue) }
    }

    public var effectiveCrossfeedPreset: CrossfeedPreset {
        if crossfeedPreset != .off { return crossfeedPreset }
        return crossfeedEnabled ? .cmoy : .off
    }

    private enum CodingKeys: String, CodingKey {
        case isEnabled
        case preset
        case bandGainsDB
        case use10BandMode
        case tenBandGainsDB
        case headphoneProfile
        case preampGainDB
        case balance
        case stereoBalance
        case stereoWidth
        case vocalRemovalEnabled
        case vocalBoostEnabled
        case bassBoostLevel
        case reverbPreset
        case crossfeedEnabled
        case crossfeedPreset
        case monoDownmixEnabled
        case parametricEQEnabled
        case parametricBands
        case smartDJCrossfadeEnabled
        case loudnessNormalizationEnabled
        case replayGainEnabled
        case replayGainMode
        case targetLUFS
        case pitchShift
        case silenceSkipEnabled
    }

    public init(
        isEnabled: Bool = false,
        preset: EqualizerPreset = .flat,
        bandGainsDB: [Double] = [0, 0, 0, 0, 0],
        preampGainDB: Double = 0,
        balance: Double = 0,
        loudnessNormalizationEnabled: Bool = false,
        use10BandMode: Bool = false,
        tenBandGainsDB: [Double] = [0, 0, 0, 0, 0, 0, 0, 0, 0, 0],
        headphoneProfile: HeadphoneEQProfile = .none,
        stereoWidth: Double = 1.0,
        vocalRemovalEnabled: Bool = false,
        vocalBoostEnabled: Bool = false,
        bassBoostLevel: Double = 0,
        reverbPreset: ReverbPreset = .off,
        crossfeedEnabled: Bool = false,
        replayGainEnabled: Bool = false,
        replayGainMode: ReplayGainMode = .track,
        targetLUFS: Double = LoudnessSettings.defaultTargetLUFS,
        pitchShift: PitchShiftSettings = .neutral,
        silenceSkipEnabled: Bool = false,
        crossfeedPreset: CrossfeedPreset = .off,
        stereoBalance: Double? = nil,
        monoDownmixEnabled: Bool = false,
        parametricEQEnabled: Bool = false,
        parametricBands: [ParametricEQBand] = [],
        smartDJCrossfadeEnabled: Bool = false
    ) {
        self.isEnabled = isEnabled
        self.preset = preset
        self.bandGainsDB = Self.normalizedGains(bandGainsDB)
        self.use10BandMode = use10BandMode
        self.tenBandGainsDB = Self.normalizedTenBandGains(tenBandGainsDB)
        self.headphoneProfile = headphoneProfile
        self.preampGainDB = Self.normalizedPreamp(preampGainDB)
        self.balance = Self.normalizedBalance(stereoBalance ?? balance)
        self.stereoWidth = Self.normalizedStereoWidth(stereoWidth)
        self.vocalRemovalEnabled = vocalRemovalEnabled
        self.vocalBoostEnabled = vocalBoostEnabled && !vocalRemovalEnabled
        self.bassBoostLevel = Self.normalizedUnit(bassBoostLevel)
        self.reverbPreset = reverbPreset
        let resolvedCrossfeed: CrossfeedPreset = crossfeedPreset != .off
            ? crossfeedPreset
            : (crossfeedEnabled ? .cmoy : .off)
        self.crossfeedPreset = resolvedCrossfeed
        self.crossfeedEnabled = resolvedCrossfeed.isActive
        self.monoDownmixEnabled = monoDownmixEnabled
        self.parametricEQEnabled = parametricEQEnabled
        self.parametricBands = Array(parametricBands.prefix(Self.maxParametricBandCount))
        self.smartDJCrossfadeEnabled = smartDJCrossfadeEnabled
        self.loudnessNormalizationEnabled = loudnessNormalizationEnabled
        self.replayGainEnabled = replayGainEnabled
        self.replayGainMode = replayGainMode
        self.targetLUFS = LoudnessSettings.normalizedTargetLUFS(targetLUFS)
        self.pitchShift = pitchShift
        self.silenceSkipEnabled = silenceSkipEnabled
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.isEnabled = try container.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? false
        self.preset = try container.decodeIfPresent(EqualizerPreset.self, forKey: .preset) ?? .flat
        let rawGains = try container.decodeIfPresent([Double].self, forKey: .bandGainsDB) ?? []
        self.bandGainsDB = Self.normalizedGains(rawGains)
        self.use10BandMode = try container.decodeIfPresent(Bool.self, forKey: .use10BandMode) ?? false
        let rawTen = try container.decodeIfPresent([Double].self, forKey: .tenBandGainsDB) ?? []
        self.tenBandGainsDB = Self.normalizedTenBandGains(rawTen)
        self.headphoneProfile = try container.decodeIfPresent(HeadphoneEQProfile.self, forKey: .headphoneProfile) ?? .none
        let rawPreamp = try container.decodeIfPresent(Double.self, forKey: .preampGainDB) ?? 0
        self.preampGainDB = Self.normalizedPreamp(rawPreamp)
        let rawBalance = try container.decodeIfPresent(Double.self, forKey: .stereoBalance)
            ?? container.decodeIfPresent(Double.self, forKey: .balance)
            ?? 0
        self.balance = Self.normalizedBalance(rawBalance)
        let rawWidth = try container.decodeIfPresent(Double.self, forKey: .stereoWidth) ?? 1.0
        self.stereoWidth = Self.normalizedStereoWidth(rawWidth)
        let vocalRem = try container.decodeIfPresent(Bool.self, forKey: .vocalRemovalEnabled) ?? false
        self.vocalRemovalEnabled = vocalRem
        let vocalBoost = try container.decodeIfPresent(Bool.self, forKey: .vocalBoostEnabled) ?? false
        self.vocalBoostEnabled = vocalBoost && !vocalRem
        let rawBass = try container.decodeIfPresent(Double.self, forKey: .bassBoostLevel) ?? 0
        self.bassBoostLevel = Self.normalizedUnit(rawBass)
        self.reverbPreset = try container.decodeIfPresent(ReverbPreset.self, forKey: .reverbPreset) ?? .off
        let decodedCrossfeedEnabled = try container.decodeIfPresent(Bool.self, forKey: .crossfeedEnabled) ?? false
        if let decodedPreset = try container.decodeIfPresent(CrossfeedPreset.self, forKey: .crossfeedPreset) {
            self.crossfeedPreset = decodedPreset
            self.crossfeedEnabled = decodedPreset.isActive
        } else {
            self.crossfeedPreset = decodedCrossfeedEnabled ? .cmoy : .off
            self.crossfeedEnabled = decodedCrossfeedEnabled
        }
        self.monoDownmixEnabled = try container.decodeIfPresent(Bool.self, forKey: .monoDownmixEnabled) ?? false
        self.parametricEQEnabled = try container.decodeIfPresent(Bool.self, forKey: .parametricEQEnabled) ?? false
        let rawParametric = try container.decodeIfPresent([ParametricEQBand].self, forKey: .parametricBands) ?? []
        self.parametricBands = Array(rawParametric.prefix(Self.maxParametricBandCount))
        self.smartDJCrossfadeEnabled = try container.decodeIfPresent(Bool.self, forKey: .smartDJCrossfadeEnabled) ?? false
        self.loudnessNormalizationEnabled = try container.decodeIfPresent(Bool.self, forKey: .loudnessNormalizationEnabled) ?? false
        self.replayGainEnabled = try container.decodeIfPresent(Bool.self, forKey: .replayGainEnabled) ?? false
        self.replayGainMode = try container.decodeIfPresent(ReplayGainMode.self, forKey: .replayGainMode) ?? .track
        let rawLUFS = try container.decodeIfPresent(Double.self, forKey: .targetLUFS) ?? LoudnessSettings.defaultTargetLUFS
        self.targetLUFS = LoudnessSettings.normalizedTargetLUFS(rawLUFS)
        self.pitchShift = try container.decodeIfPresent(PitchShiftSettings.self, forKey: .pitchShift) ?? .neutral
        self.silenceSkipEnabled = try container.decodeIfPresent(Bool.self, forKey: .silenceSkipEnabled) ?? false
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(isEnabled, forKey: .isEnabled)
        try container.encode(preset, forKey: .preset)
        try container.encode(bandGainsDB, forKey: .bandGainsDB)
        try container.encode(use10BandMode, forKey: .use10BandMode)
        try container.encode(tenBandGainsDB, forKey: .tenBandGainsDB)
        try container.encode(headphoneProfile, forKey: .headphoneProfile)
        try container.encode(preampGainDB, forKey: .preampGainDB)
        try container.encode(balance, forKey: .balance)
        try container.encode(stereoWidth, forKey: .stereoWidth)
        try container.encode(vocalRemovalEnabled, forKey: .vocalRemovalEnabled)
        try container.encode(vocalBoostEnabled, forKey: .vocalBoostEnabled)
        try container.encode(bassBoostLevel, forKey: .bassBoostLevel)
        try container.encode(reverbPreset, forKey: .reverbPreset)
        try container.encode(crossfeedEnabled, forKey: .crossfeedEnabled)
        try container.encode(crossfeedPreset, forKey: .crossfeedPreset)
        try container.encode(monoDownmixEnabled, forKey: .monoDownmixEnabled)
        try container.encode(parametricEQEnabled, forKey: .parametricEQEnabled)
        try container.encode(parametricBands, forKey: .parametricBands)
        try container.encode(smartDJCrossfadeEnabled, forKey: .smartDJCrossfadeEnabled)
        try container.encode(loudnessNormalizationEnabled, forKey: .loudnessNormalizationEnabled)
        try container.encode(replayGainEnabled, forKey: .replayGainEnabled)
        try container.encode(replayGainMode, forKey: .replayGainMode)
        try container.encode(targetLUFS, forKey: .targetLUFS)
        try container.encode(pitchShift, forKey: .pitchShift)
        try container.encode(silenceSkipEnabled, forKey: .silenceSkipEnabled)
    }

    public var hasActiveParametricBands: Bool {
        parametricEQEnabled && parametricBands.contains(where: \.isActive)
    }

    public var hasNonFlatBands: Bool {
        let extraCurve = bassBoostLevel >= 0.02 || vocalBoostEnabled || headphoneProfile != .none || hasActiveParametricBands
        if use10BandMode {
            return tenBandGainsDB.contains { abs($0) >= 0.05 } || extraCurve
        }
        return bandGainsDB.contains { abs($0) >= 0.05 } || extraCurve
    }

    public var isEffectivelyActive: Bool {
        (isEnabled && (
            abs(preampGainDB) >= 0.05
            || abs(balance) >= 0.01
            || abs(stereoWidth - 1.0) >= 0.01
            || vocalRemovalEnabled
            || vocalBoostEnabled
            || bassBoostLevel >= 0.02
            || reverbPreset != .off
            || effectiveCrossfeedPreset.isActive
            || monoDownmixEnabled
            || loudnessNormalizationEnabled
            || replayGainEnabled
            || hasNonFlatBands
        )) || pitchShift.isActive || ConvolverSpatialRuntimeState.shared.isAnyActive
    }

    /// Analytical combined magnitude response (dB) of all active parametric EQ bands at `hz`.
    public static func combinedParametricMagnitudeDB(
        bands: [ParametricEQBand],
        atFrequency hz: Double,
        sampleRate: Double = 48_000.0
    ) -> Double {
        var totalDB = 0.0
        for band in bands where band.isActive {
            totalDB += band.magnitudeDB(atFrequency: hz, sampleRate: sampleRate)
        }
        return totalDB.isFinite ? totalDB : 0.0
    }

    public func parametricMagnitudeDB(atFrequency hz: Double, sampleRate: Double = 48_000.0) -> Double {
        guard parametricEQEnabled else { return 0.0 }
        return Self.combinedParametricMagnitudeDB(bands: parametricBands, atFrequency: hz, sampleRate: sampleRate)
    }

    public static func preset(
        _ preset: EqualizerPreset,
        enabled: Bool = true,
        preampGainDB: Double = 0,
        balance: Double = 0,
        loudnessNormalizationEnabled: Bool = false,
        use10BandMode: Bool = false,
        headphoneProfile: HeadphoneEQProfile = .none,
        stereoWidth: Double = 1.0,
        vocalRemovalEnabled: Bool = false,
        crossfeedEnabled: Bool = false,
        replayGainEnabled: Bool = false,
        silenceSkipEnabled: Bool = false
    ) -> EqualizerSettings {
        let shouldEnable = enabled && (
            preset != .flat
            || abs(preampGainDB) >= 0.05
            || abs(balance) >= 0.01
            || abs(stereoWidth - 1.0) >= 0.01
            || vocalRemovalEnabled
            || crossfeedEnabled
            || headphoneProfile != .none
            || loudnessNormalizationEnabled
            || replayGainEnabled
            || silenceSkipEnabled
        )
        return EqualizerSettings(
            isEnabled: shouldEnable,
            preset: preset,
            bandGainsDB: preset.defaultGainsDB,
            preampGainDB: preampGainDB,
            balance: balance,
            loudnessNormalizationEnabled: loudnessNormalizationEnabled,
            use10BandMode: use10BandMode,
            tenBandGainsDB: preset.defaultTenBandGainsDB,
            headphoneProfile: headphoneProfile,
            stereoWidth: stereoWidth,
            vocalRemovalEnabled: vocalRemovalEnabled,
            crossfeedEnabled: crossfeedEnabled,
            replayGainEnabled: replayGainEnabled,
            silenceSkipEnabled: silenceSkipEnabled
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

    public static func normalizedUnit(_ value: Double) -> Double {
        guard value.isFinite else { return 0 }
        return min(1.0, max(0.0, value))
    }

    public static func normalizedStereoWidth(_ value: Double) -> Double {
        guard value.isFinite else { return 1.0 }
        return min(maxStereoWidth, max(minStereoWidth, value))
    }

    public static func normalizedGains(_ gains: [Double]) -> [Double] {
        var result = Array(repeating: 0.0, count: bandFrequenciesHz.count)
        for i in 0..<min(gains.count, result.count) {
            let value = gains[i].isFinite ? gains[i] : 0.0
            result[i] = min(maxGainDB, max(minGainDB, value))
        }
        return result
    }

    public static func normalizedTenBandGains(_ gains: [Double]) -> [Double] {
        var result = Array(repeating: 0.0, count: tenBandFrequenciesHz.count)
        for i in 0..<min(gains.count, result.count) {
            let value = gains[i].isFinite ? gains[i] : 0.0
            result[i] = min(maxGainDB, max(minGainDB, value))
        }
        return result
    }

    /// Maps a 5-band curve onto 10 octave bands via linear interpolation (used when combining 5-band EQ with 10-band AutoEQ).
    public static func interpolate5To10Bands(_ fiveBand: [Double]) -> [Double] {
        let g = normalizedGains(fiveBand)
        // [60, 230, 910, 3600, 14000] -> [31, 62, 125, 250, 500, 1k, 2k, 4k, 8k, 16k]
        return [
            g[0],
            g[0],
            0.5 * (g[0] + g[1]),
            g[1],
            0.5 * (g[1] + g[2]),
            g[2],
            0.5 * (g[2] + g[3]),
            g[3],
            0.5 * (g[3] + g[4]),
            g[4]
        ]
    }
}

/// Immutable biquad filter setup built off the audio render thread and swapped atomically under a short lock.
final class EqualizerBiquadPlan: @unchecked Sendable {
    let sampleRate: Double
    let setup: vDSP_biquad_Setup?
    let sectionCount: Int
    let linearPreamp: Float
    let leftGain: Float
    let rightGain: Float
    let stereoWidth: Float
    let vocalRemovalEnabled: Bool
    let reverbWet: Float
    let reverbFeedback: Float
    let reverbDamp: Float
    let crossfeedPreset: CrossfeedPreset
    let crossfeedEnabled: Bool
    let crossfeedAlpha: Float
    let crossfeedDirectGain: Float
    let crossfeedCrossGain: Float
    let crossfeedDelaySamples: Int
    let monoDownmixEnabled: Bool
    let loudnessNormalizationEnabled: Bool
    let isBypass: Bool

    init(sampleRate: Double, settings: EqualizerSettings, trackReplayGainDB: Double = 0) {
        self.sampleRate = max(8000, sampleRate)
        let clampedPreamp = EqualizerSettings.normalizedPreamp(settings.preampGainDB)
        let rgOffset = (settings.isEnabled && settings.replayGainEnabled && trackReplayGainDB.isFinite)
            ? max(-12.0, min(12.0, trackReplayGainDB))
            : 0.0
        let totalPreampDB = clampedPreamp + rgOffset
        self.linearPreamp = abs(totalPreampDB) >= 0.05 ? Float(pow(10.0, totalPreampDB / 20.0)) : 1.0
        let clampedBalance = EqualizerSettings.normalizedBalance(settings.balance)
        self.leftGain = clampedBalance > 0.01 ? Float(1.0 - clampedBalance) : 1.0
        self.rightGain = clampedBalance < -0.01 ? Float(1.0 + clampedBalance) : 1.0
        self.stereoWidth = Float(EqualizerSettings.normalizedStereoWidth(settings.stereoWidth))
        self.vocalRemovalEnabled = settings.isEnabled && settings.vocalRemovalEnabled
        let rp = settings.isEnabled ? settings.reverbPreset.params : (wet: Float(0), feedback: Float(0), damp: Float(0))
        self.reverbWet = rp.wet
        self.reverbFeedback = rp.feedback
        self.reverbDamp = rp.damp

        let activeCrossfeed: CrossfeedPreset = settings.isEnabled ? settings.effectiveCrossfeedPreset : .off
        self.crossfeedPreset = activeCrossfeed
        self.crossfeedEnabled = activeCrossfeed.isActive
        if activeCrossfeed.isActive {
            let cutoff = max(100.0, min(self.sampleRate * 0.45, activeCrossfeed.cutoffHz))
            self.crossfeedAlpha = Float(1.0 - exp(-2.0 * Double.pi * cutoff / self.sampleRate))
            let ratio = pow(10.0, -activeCrossfeed.feedDB / 20.0)
            self.crossfeedDirectGain = Float(1.0 / (1.0 + ratio))
            self.crossfeedCrossGain = Float(ratio / (1.0 + ratio))
            let rawDelay = Int((activeCrossfeed.delayMicroseconds * 1e-6 * self.sampleRate).rounded())
            self.crossfeedDelaySamples = max(1, rawDelay)
        } else {
            self.crossfeedAlpha = 0
            self.crossfeedDirectGain = 1.0
            self.crossfeedCrossGain = 0
            self.crossfeedDelaySamples = 0
        }
        self.monoDownmixEnabled = settings.isEnabled && settings.monoDownmixEnabled
        self.loudnessNormalizationEnabled = settings.isEnabled && settings.loudnessNormalizationEnabled

        let active = settings.isEffectivelyActive || (settings.isEnabled && abs(rgOffset) >= 0.05)
        guard active else {
            self.setup = nil
            self.sectionCount = 0
            self.isBypass = true
            return
        }

        var coefficients: [Double] = []
        var totalSections = 0

        let bassLevel = EqualizerSettings.normalizedUnit(settings.bassBoostLevel)
        let vocalBoost = settings.vocalBoostEnabled && !settings.vocalRemovalEnabled
        let useTenBand = settings.use10BandMode
            || settings.headphoneProfile != .none
            || bassLevel >= 0.02
            || vocalBoost
        if useTenBand {
            let baseTen = settings.use10BandMode
                ? EqualizerSettings.normalizedTenBandGains(settings.tenBandGainsDB)
                : EqualizerSettings.interpolate5To10Bands(settings.bandGainsDB)
            let comp = settings.headphoneProfile.tenBandCompensationDB
            let bassCurve: [Double] = [7.5, 6.0, 3.2, 1.0, 0, 0, 0, 0, 0, 0]
            let vocalCurve: [Double] = [-1.0, -0.5, 0, 0.5, 1.5, 3.5, 4.0, 2.5, 0.5, 0]
            let combined = (0..<10).map { idx in
                let raw = baseTen[idx]
                    + comp[idx]
                    + (bassLevel >= 0.02 ? bassCurve[idx] * bassLevel : 0)
                    + (vocalBoost ? vocalCurve[idx] : 0)
                return max(EqualizerSettings.minGainDB, min(EqualizerSettings.maxGainDB, raw))
            }
            if combined.contains(where: { abs($0) >= 0.05 }) {
                coefficients.reserveCapacity(10 * 5)
                for (idx, freq) in EqualizerSettings.tenBandFrequenciesHz.enumerated() {
                    coefficients.append(contentsOf: EqualizerDSP.peakingCoefficients(
                        frequency: freq,
                        sampleRate: self.sampleRate,
                        gainDB: combined[idx],
                        q: 1.41
                    ))
                }
                totalSections += 10
            }
        } else {
            let gains = EqualizerSettings.normalizedGains(settings.bandGainsDB)
            if gains.contains(where: { abs($0) >= 0.05 }) {
                let count = EqualizerSettings.bandFrequenciesHz.count
                coefficients.reserveCapacity(count * 5)
                for (idx, freq) in EqualizerSettings.bandFrequenciesHz.enumerated() {
                    coefficients.append(contentsOf: EqualizerDSP.peakingCoefficients(
                        frequency: freq,
                        sampleRate: self.sampleRate,
                        gainDB: gains[idx],
                        q: 1.15
                    ))
                }
                totalSections += count
            }
        }

        if settings.parametricEQEnabled {
            let activePEQ = settings.parametricBands
                .filter(\.isActive)
                .prefix(EqualizerSettings.maxParametricBandCount)
            for band in activePEQ {
                coefficients.append(contentsOf: band.biquadCoefficients(sampleRate: self.sampleRate))
                totalSections += 1
            }
        }

        if totalSections > 0 {
            self.setup = vDSP_biquad_CreateSetup(coefficients, vDSP_Length(totalSections))
            self.sectionCount = totalSections
        } else {
            self.setup = nil
            self.sectionCount = 0
        }

        let hasGainOrStereoStage = abs(self.linearPreamp - 1.0) >= 0.001
            || abs(self.leftGain - 1.0) >= 0.001
            || abs(self.rightGain - 1.0) >= 0.001
            || abs(self.stereoWidth - 1.0) >= 0.01
            || self.vocalRemovalEnabled
            || self.reverbWet >= 0.01
            || self.crossfeedEnabled
            || self.monoDownmixEnabled
            || self.loudnessNormalizationEnabled
        self.isBypass = (self.setup == nil && !hasGainOrStereoStage)
    }

    deinit {
        if let setup {
            vDSP_biquad_DestroySetup(setup)
        }
    }
}

public typealias AudioEqualizerTapProcessor = EqualizerDSP

/// Pure Swift + Accelerate (`vDSP_biquad`) 5/10-band + Parametric EQ, AutoEQ, Mid/Side stereo width,
/// Bauer/bs2b Crossfeed with ITD delay, bass-preserving vocal removal, mono downmix, ReplayGain, stereo balance, and RMS loudness processor.
/// Pre-allocates all delay & scratch buffers in `init` so `process(...)` performs zero heap allocations.
public final class EqualizerDSP: @unchecked Sendable {
    public let sampleRate: Double
    private let maxSectionCount: Int
    private var plan: EqualizerBiquadPlan
    private var channelDelays: [[Float]]
    private var channelScratch: [[Float]]
    private let vocalBassAlpha: Float
    private var vocalBassLPState: Float = 0
    private var crossfeedLPStateL: Float = 0
    private var crossfeedLPStateR: Float = 0
    private var crossfeedDelayBufL: [Float]
    private var crossfeedDelayBufR: [Float]
    private var crossfeedDelayWriteIdx: Int = 0

    // Pre-allocated Schroeder stereo comb-filter reverb ring buffers (zero heap allocation on render thread).
    private var reverbBufL0: [Float]
    private var reverbBufL1: [Float]
    private var reverbBufR0: [Float]
    private var reverbBufR1: [Float]
    private var reverbIdxL0: Int = 0
    private var reverbIdxL1: Int = 0
    private var reverbIdxR0: Int = 0
    private var reverbIdxR1: Int = 0
    private var reverbDampL0: Float = 0
    private var reverbDampL1: Float = 0
    private var reverbDampR0: Float = 0
    private var reverbDampR1: Float = 0

    // Real-time slow-RMS loudness normalizer state (linked across all active channels).
    private static let targetRMS: Float = 0.1585      // ~ -16 dBFS
    private static let silenceFloorRMS: Float = 0.0056 // ~ -45 dBFS
    private static let maxAutoGain: Float = 2.0        // +6 dB
    private static let minAutoGain: Float = 0.25       // -12 dB
    private var smoothedRMS: Float = 0.1585
    private var currentAutoGain: Float = 1.0
    private var activeBlockAutoGain: Float = 1.0

    // Optional real-time IR convolver + AirPods spatial head-tracking stages (lazily instantiated only when enabled).
    private let convolverSpatialState: ConvolverSpatialRuntimeState
    private var convolverDSP: PartitionedConvolverDSP?
    private var spatialDSP: SpatialHeadTrackDSP?
    private var appliedIRGeneration: UInt64 = 0

    public init(
        sampleRate: Double,
        settings: EqualizerSettings,
        channelCount: Int = 2,
        maxFrames: Int = 4096,
        trackReplayGainDB: Double = 0,
        convolverSpatialState: ConvolverSpatialRuntimeState = .shared
    ) {
        self.sampleRate = max(8000, sampleRate)
        self.convolverSpatialState = convolverSpatialState
        self.maxSectionCount = EqualizerSettings.tenBandFrequenciesHz.count + EqualizerSettings.maxParametricBandCount
        self.plan = EqualizerBiquadPlan(sampleRate: self.sampleRate, settings: settings, trackReplayGainDB: trackReplayGainDB)
        let safeChannels = max(1, channelCount)
        let delayLen = 2 * self.maxSectionCount + 2
        let safeFrames = max(256, maxFrames)
        self.channelDelays = (0..<safeChannels).map { _ in Array(repeating: 0, count: delayLen) }
        self.channelScratch = (0..<safeChannels).map { _ in Array(repeating: 0, count: safeFrames) }
        self.vocalBassAlpha = Float(1.0 - exp(-2.0 * Double.pi * 180.0 / self.sampleRate))
        let crossfeedCapacity = max(64, Int((0.001 * self.sampleRate).rounded()))
        self.crossfeedDelayBufL = Array(repeating: 0, count: crossfeedCapacity)
        self.crossfeedDelayBufR = Array(repeating: 0, count: crossfeedCapacity)
        let scale = self.sampleRate / 44100.0
        self.reverbBufL0 = Array(repeating: 0, count: max(64, Int((1307.0 * scale).rounded())))
        self.reverbBufL1 = Array(repeating: 0, count: max(64, Int((1619.0 * scale).rounded())))
        self.reverbBufR0 = Array(repeating: 0, count: max(64, Int((1361.0 * scale).rounded())))
        self.reverbBufR1 = Array(repeating: 0, count: max(64, Int((1693.0 * scale).rounded())))
    }

    public func configure(settings: EqualizerSettings, trackReplayGainDB: Double = 0) {
        let nextPlan = EqualizerBiquadPlan(sampleRate: sampleRate, settings: settings, trackReplayGainDB: trackReplayGainDB)
        _ = swapPlan(nextPlan)
    }

    /// Swaps in a prebuilt plan (built off-lock) and returns the old plan so the caller can release it off-lock.
    func swapPlan(_ nextPlan: EqualizerBiquadPlan) -> EqualizerBiquadPlan {
        let previous = self.plan
        self.plan = nextPlan
        // Clear biquad delay state when leaving bypass or changing section count to avoid transients.
        if previous.isBypass || previous.sectionCount != nextPlan.sectionCount {
            for i in channelDelays.indices {
                for j in channelDelays[i].indices {
                    channelDelays[i][j] = 0
                }
            }
        }
        if !nextPlan.vocalRemovalEnabled || !previous.vocalRemovalEnabled {
            vocalBassLPState = 0
        }
        if nextPlan.crossfeedPreset != previous.crossfeedPreset {
            crossfeedLPStateL = 0
            crossfeedLPStateR = 0
            crossfeedDelayWriteIdx = 0
            for i in crossfeedDelayBufL.indices { crossfeedDelayBufL[i] = 0 }
            for i in crossfeedDelayBufR.indices { crossfeedDelayBufR[i] = 0 }
        }
        if nextPlan.reverbWet < 0.01 || previous.reverbWet < 0.01 {
            for i in reverbBufL0.indices { reverbBufL0[i] = 0 }
            for i in reverbBufL1.indices { reverbBufL1[i] = 0 }
            for i in reverbBufR0.indices { reverbBufR0[i] = 0 }
            for i in reverbBufR1.indices { reverbBufR1[i] = 0 }
            reverbDampL0 = 0; reverbDampL1 = 0; reverbDampR0 = 0; reverbDampR1 = 0
        }
        if !nextPlan.loudnessNormalizationEnabled || previous.isBypass {
            smoothedRMS = Self.targetRMS
            currentAutoGain = 1.0
            activeBlockAutoGain = 1.0
        }
        return previous
    }

    /// Applies Mid/Side stereo width, bass-preserving vocal removal, Bauer/bs2b delayed low-pass crossfeed, reverb, and mono downmix.
    private func applyMidSideStereo(left: UnsafeMutablePointer<Float>, right: UnsafeMutablePointer<Float>, count: Int) {
        if plan.vocalRemovalEnabled {
            let alpha = vocalBassAlpha
            var lp = vocalBassLPState
            for i in 0..<count {
                let l = left[i]
                let r = right[i]
                let mid = 0.5 * (l + r)
                let side = 0.5 * (l - r)
                lp += alpha * (mid - lp)
                // Preserve low-end bass (<180Hz) in Mid while cutting center-panned vocals by ~18 dB.
                let attenuatedMid = lp + (mid - lp) * 0.12
                left[i] = attenuatedMid + side
                right[i] = attenuatedMid - side
            }
            vocalBassLPState = lp.isFinite ? lp : 0
        } else if abs(plan.stereoWidth - 1.0) >= 0.01 {
            let width = plan.stereoWidth
            for i in 0..<count {
                let l = left[i]
                let r = right[i]
                let mid = 0.5 * (l + r)
                let side = 0.5 * (l - r) * width
                left[i] = mid + side
                right[i] = mid - side
            }
        }
        if plan.crossfeedEnabled {
            let alpha = plan.crossfeedAlpha
            let directGain = plan.crossfeedDirectGain
            let crossGain = plan.crossfeedCrossGain
            let bufLen = crossfeedDelayBufL.count
            let delaySamples = min(bufLen - 1, max(1, plan.crossfeedDelaySamples))
            var writeIdx = crossfeedDelayWriteIdx
            var lpL = crossfeedLPStateL
            var lpR = crossfeedLPStateR
            for i in 0..<count {
                let l = left[i]
                let r = right[i]
                let readIdx = (writeIdx - delaySamples + bufLen) % bufLen
                let delayedL = crossfeedDelayBufL[readIdx]
                let delayedR = crossfeedDelayBufR[readIdx]
                crossfeedDelayBufL[writeIdx] = l
                crossfeedDelayBufR[writeIdx] = r
                writeIdx = (writeIdx + 1) % bufLen

                lpL += alpha * (delayedL - lpL)
                lpR += alpha * (delayedR - lpR)
                left[i] = l * directGain + lpR * crossGain
                right[i] = r * directGain + lpL * crossGain
            }
            crossfeedDelayWriteIdx = writeIdx
            crossfeedLPStateL = lpL.isFinite ? lpL : 0
            crossfeedLPStateR = lpR.isFinite ? lpR : 0
        }
        if plan.reverbWet >= 0.01 {
            let wet = plan.reverbWet
            let dry = max(0.65, 1.0 - wet * 0.45)
            let fb = plan.reverbFeedback
            let damp = plan.reverbDamp
            let oneMinusDamp = 1.0 - damp
            let nL0 = reverbBufL0.count
            let nL1 = reverbBufL1.count
            let nR0 = reverbBufR0.count
            let nR1 = reverbBufR1.count
            var iL0 = reverbIdxL0
            var iL1 = reverbIdxL1
            var iR0 = reverbIdxR0
            var iR1 = reverbIdxR1
            var dL0 = reverbDampL0
            var dL1 = reverbDampL1
            var dR0 = reverbDampR0
            var dR1 = reverbDampR1

            for i in 0..<count {
                let inL = left[i]
                let inR = right[i]
                let outL0 = reverbBufL0[iL0]
                let outL1 = reverbBufL1[iL1]
                let outR0 = reverbBufR0[iR0]
                let outR1 = reverbBufR1[iR1]

                dL0 = outL0 * oneMinusDamp + dL0 * damp
                dL1 = outL1 * oneMinusDamp + dL1 * damp
                dR0 = outR0 * oneMinusDamp + dR0 * damp
                dR1 = outR1 * oneMinusDamp + dR1 * damp

                reverbBufL0[iL0] = inL + dL0 * fb
                reverbBufL1[iL1] = inL + dL1 * fb
                reverbBufR0[iR0] = inR + dR0 * fb
                reverbBufR1[iR1] = inR + dR1 * fb

                iL0 = (iL0 + 1) % nL0
                iL1 = (iL1 + 1) % nL1
                iR0 = (iR0 + 1) % nR0
                iR1 = (iR1 + 1) % nR1

                let wetL = 0.5 * (outL0 + outL1)
                let wetR = 0.5 * (outR0 + outR1)
                left[i] = inL * dry + wetL * wet
                right[i] = inR * dry + wetR * wet
            }
            reverbIdxL0 = iL0; reverbIdxL1 = iL1; reverbIdxR0 = iR0; reverbIdxR1 = iR1
            reverbDampL0 = dL0.isFinite ? dL0 : 0
            reverbDampL1 = dL1.isFinite ? dL1 : 0
            reverbDampR0 = dR0.isFinite ? dR0 : 0
            reverbDampR1 = dR1.isFinite ? dR1 : 0
        }
        if plan.monoDownmixEnabled {
            for i in 0..<count {
                let mono = 0.5 * (left[i] + right[i])
                left[i] = mono
                right[i] = mono
            }
        }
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

    private func applyBiquad(channel: Int, samples: UnsafeMutablePointer<Float>, count: Int) {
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
    }

    private func measureChannel(samples: UnsafeMutablePointer<Float>, count: Int) -> (rms: Float, peak: Float) {
        guard plan.loudnessNormalizationEnabled else {
            return (0, 0)
        }
        var blockRMS: Float = 0
        vDSP_rmsqv(samples, 1, &blockRMS, vDSP_Length(count))
        var blockPeak: Float = 0
        vDSP_maxmgv(samples, 1, &blockPeak, vDSP_Length(count))
        return (blockRMS.isFinite ? blockRMS : 0, blockPeak.isFinite ? blockPeak : 0)
    }

    private func applyBiquadAndMeasure(channel: Int, samples: UnsafeMutablePointer<Float>, count: Int) -> (rms: Float, peak: Float) {
        applyBiquad(channel: channel, samples: samples, count: count)
        return measureChannel(samples: samples, count: count)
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

    /// Convenience helper for processing Swift `[Float]` stereo buffers in place (used by offline processing & unit tests).
    public func processStereoBuffers(left: inout [Float], right: inout [Float]) {
        let count = min(left.count, right.count)
        guard count > 0 else { return }
        left.withUnsafeMutableBufferPointer { lBuf in
            right.withUnsafeMutableBufferPointer { rBuf in
                guard let lBase = lBuf.baseAddress, let rBase = rBuf.baseAddress else { return }
                processStereoPair(left: lBase, right: rBase, count: count)
            }
        }
    }

    private func applyConvolverAndSpatial(
        left: UnsafeMutablePointer<Float>,
        right: UnsafeMutablePointer<Float>,
        count: Int
    ) -> Bool {
        guard count > 0, convolverSpatialState.isAnyActive else { return false }
        guard let snapshot = convolverSpatialState.trySnapshotForAudioThread(sampleRate: sampleRate) else {
            return false
        }
        var didProcess = false

        if snapshot.convolverActive {
            let conv: PartitionedConvolverDSP
            if let existing = convolverDSP {
                conv = existing
            } else {
                let created = PartitionedConvolverDSP(sampleRate: sampleRate, wetMix: snapshot.wetMix)
                convolverDSP = created
                conv = created
            }
            if appliedIRGeneration != snapshot.irGeneration, let readyPlan = snapshot.prebuiltPlan {
                conv.installPlan(readyPlan)
                appliedIRGeneration = snapshot.irGeneration
            }
            if conv.isLoaded {
                conv.wetMix = snapshot.wetMix
                conv.processStereoPointers(left: left, right: right, count: count)
                didProcess = true
            }
        }

        if snapshot.headTrackingActive {
            let spatial: SpatialHeadTrackDSP
            if let existing = spatialDSP {
                spatial = existing
            } else {
                let created = SpatialHeadTrackDSP(sampleRate: sampleRate)
                spatialDSP = created
                spatial = created
            }
            spatial.updateParameters(
                headYawRadians: snapshot.headYawRadians,
                sourceAzimuthRadians: snapshot.virtualSourceAzimuthRadians,
                strength: snapshot.spatialStrength
            )
            spatial.processStereoPointers(left: left, right: right, count: count)
            didProcess = true
        }

        if didProcess {
            sanitizeNonFinite(left, count: count)
            sanitizeNonFinite(right, count: count)
        }
        return didProcess
    }

    private func clipOnly(_ samples: UnsafeMutablePointer<Float>, count: Int) {
        var low: Float = -1.0
        var high: Float = 1.0
        vDSP_vclip(samples, 1, &low, &high, samples, 1, vDSP_Length(count))
    }

    /// Processes a stereo pair jointly so Mid/Side stereo runs BEFORE RMS/peak loudness metering & peak limiting.
    public func processStereoPair(left: UnsafeMutablePointer<Float>, right: UnsafeMutablePointer<Float>, count: Int) {
        let eqActive = !plan.isBypass
        let acousticActive = convolverSpatialState.isAnyActive
        guard (eqActive || acousticActive), count > 0, channelDelays.count >= 2 else { return }

        if eqActive {
            applyBiquad(channel: 0, samples: left, count: count)
            applyBiquad(channel: 1, samples: right, count: count)
            applyMidSideStereo(left: left, right: right, count: count)
            if acousticActive {
                _ = applyConvolverAndSpatial(left: left, right: right, count: count)
            }
            if plan.loudnessNormalizationEnabled {
                let m0 = measureChannel(samples: left, count: count)
                let m1 = measureChannel(samples: right, count: count)
                updateLinkedLoudnessGain(
                    maxRMS: max(m0.rms, m1.rms),
                    maxPeak: max(m0.peak, m1.peak),
                    frameCount: count,
                    activeChannels: 2
                )
            }
            applyGainAndClip(channel: 0, samples: left, count: count, activeChannels: 2)
            applyGainAndClip(channel: 1, samples: right, count: count, activeChannels: 2)
        } else {
            sanitizeNonFinite(left, count: count)
            sanitizeNonFinite(right, count: count)
            if applyConvolverAndSpatial(left: left, right: right, count: count) {
                clipOnly(left, count: count)
                clipOnly(right, count: count)
            }
        }
    }

    /// Processes all non-interleaved buffers in an `AudioBufferList` (biquad -> Mid/Side -> convolver/spatial -> loudness metering -> gain/clip).
    func processNonInterleaved(bufferList: UnsafeMutableAudioBufferListPointer, frameCount: Int) {
        let eqActive = !plan.isBypass
        let acousticActive = convolverSpatialState.isAnyActive
        guard (eqActive || acousticActive), frameCount > 0 else { return }
        let activeChannels = min(bufferList.count, channelDelays.count)
        guard activeChannels > 0 else { return }

        if !eqActive {
            guard activeChannels >= 2,
                  let lData = bufferList[0].mData,
                  let rData = bufferList[1].mData else { return }
            let lCount = min(frameCount, Int(bufferList[0].mDataByteSize) / MemoryLayout<Float>.size)
            let rCount = min(frameCount, Int(bufferList[1].mDataByteSize) / MemoryLayout<Float>.size)
            let stereoCount = min(lCount, rCount)
            guard stereoCount > 0 else { return }
            let lPtr = lData.assumingMemoryBound(to: Float.self)
            let rPtr = rData.assumingMemoryBound(to: Float.self)
            sanitizeNonFinite(lPtr, count: stereoCount)
            sanitizeNonFinite(rPtr, count: stereoCount)
            if applyConvolverAndSpatial(left: lPtr, right: rPtr, count: stereoCount) {
                clipOnly(lPtr, count: stereoCount)
                clipOnly(rPtr, count: stereoCount)
            }
            return
        }

        for ch in 0..<activeChannels {
            let buffer = bufferList[ch]
            guard let mData = buffer.mData else { continue }
            let count = min(frameCount, Int(buffer.mDataByteSize) / MemoryLayout<Float>.size)
            guard count > 0 else { continue }
            applyBiquad(channel: ch, samples: mData.assumingMemoryBound(to: Float.self), count: count)
        }

        if activeChannels >= 2,
           let lData = bufferList[0].mData,
           let rData = bufferList[1].mData {
            let lCount = min(frameCount, Int(bufferList[0].mDataByteSize) / MemoryLayout<Float>.size)
            let rCount = min(frameCount, Int(bufferList[1].mDataByteSize) / MemoryLayout<Float>.size)
            let stereoCount = min(lCount, rCount)
            if stereoCount > 0 {
                let lPtr = lData.assumingMemoryBound(to: Float.self)
                let rPtr = rData.assumingMemoryBound(to: Float.self)
                applyMidSideStereo(left: lPtr, right: rPtr, count: stereoCount)
                if acousticActive {
                    _ = applyConvolverAndSpatial(left: lPtr, right: rPtr, count: stereoCount)
                }
            }
        }

        if plan.loudnessNormalizationEnabled {
            var maxRMS: Float = 0
            var maxPeak: Float = 0
            for ch in 0..<activeChannels {
                let buffer = bufferList[ch]
                guard let mData = buffer.mData else { continue }
                let count = min(frameCount, Int(buffer.mDataByteSize) / MemoryLayout<Float>.size)
                guard count > 0 else { continue }
                let metrics = measureChannel(samples: mData.assumingMemoryBound(to: Float.self), count: count)
                maxRMS = max(maxRMS, metrics.rms)
                maxPeak = max(maxPeak, metrics.peak)
            }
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

    /// Processes interleaved Float32 samples in place using pre-allocated per-channel scratch buffers.
    public func processInterleaved(samples: UnsafeMutablePointer<Float>, frames: Int, channels: Int) {
        let eqActive = !plan.isBypass
        let acousticActive = convolverSpatialState.isAnyActive
        guard (eqActive || acousticActive), frames > 0, channels > 0 else { return }
        let processChannels = min(channels, min(channelDelays.count, channelScratch.count))
        guard processChannels > 0 else { return }
        let chunkCap = channelScratch[0].count
        guard chunkCap > 0 else { return }

        var offset = 0
        while offset < frames {
            let chunkFrames = min(chunkCap, frames - offset)

            for ch in 0..<processChannels {
                for f in 0..<chunkFrames {
                    channelScratch[ch][f] = samples[(offset + f) * channels + ch]
                }
                channelScratch[ch].withUnsafeMutableBufferPointer { buf in
                    guard let base = buf.baseAddress else { return }
                    if eqActive {
                        applyBiquad(channel: ch, samples: base, count: chunkFrames)
                    } else {
                        sanitizeNonFinite(base, count: chunkFrames)
                    }
                }
            }

            if processChannels >= 2 {
                channelScratch.withUnsafeMutableBufferPointer { outer in
                    outer[0].withUnsafeMutableBufferPointer { lBuf in
                        outer[1].withUnsafeMutableBufferPointer { rBuf in
                            guard let lBase = lBuf.baseAddress, let rBase = rBuf.baseAddress else { return }
                            if eqActive {
                                applyMidSideStereo(left: lBase, right: rBase, count: chunkFrames)
                            }
                            if acousticActive {
                                _ = applyConvolverAndSpatial(left: lBase, right: rBase, count: chunkFrames)
                            }
                        }
                    }
                }
            }

            if eqActive && plan.loudnessNormalizationEnabled {
                var maxRMS: Float = 0
                var maxPeak: Float = 0
                for ch in 0..<processChannels {
                    let metrics = channelScratch[ch].withUnsafeMutableBufferPointer { buf -> (Float, Float) in
                        guard let base = buf.baseAddress else { return (0, 0) }
                        return measureChannel(samples: base, count: chunkFrames)
                    }
                    maxRMS = max(maxRMS, metrics.0)
                    maxPeak = max(maxPeak, metrics.1)
                }
                updateLinkedLoudnessGain(maxRMS: maxRMS, maxPeak: maxPeak, frameCount: chunkFrames, activeChannels: processChannels)
            }

            for ch in 0..<processChannels {
                channelScratch[ch].withUnsafeMutableBufferPointer { buf in
                    guard let base = buf.baseAddress else { return }
                    if eqActive {
                        applyGainAndClip(channel: ch, samples: base, count: chunkFrames, activeChannels: processChannels)
                    } else {
                        clipOnly(base, count: chunkFrames)
                    }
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

    /// RBJ Audio EQ Cookbook low-shelf biquad coefficients ordered `[b0/a0, b1/a0, b2/a0, a1/a0, a2/a0]`.
    public static func lowShelfCoefficients(
        frequency: Double,
        sampleRate: Double,
        gainDB: Double,
        q: Double = 0.7071
    ) -> [Double] {
        guard abs(gainDB) >= 0.05, frequency < sampleRate * 0.48 else {
            return [1.0, 0.0, 0.0, 0.0, 0.0]
        }
        let a = pow(10.0, gainDB / 40.0)
        let w0 = 2.0 * Double.pi * frequency / sampleRate
        let cosW0 = cos(w0)
        let sinW0 = sin(w0)
        let alpha = sinW0 / (2.0 * max(0.1, q))
        let twoSqrtAAlpha = 2.0 * sqrt(a) * alpha

        let b0 = a * ((a + 1.0) - (a - 1.0) * cosW0 + twoSqrtAAlpha)
        let b1 = 2.0 * a * ((a - 1.0) - (a + 1.0) * cosW0)
        let b2 = a * ((a + 1.0) - (a - 1.0) * cosW0 - twoSqrtAAlpha)
        let a0 = (a + 1.0) + (a - 1.0) * cosW0 + twoSqrtAAlpha
        let a1 = -2.0 * ((a - 1.0) + (a + 1.0) * cosW0)
        let a2 = (a + 1.0) + (a - 1.0) * cosW0 - twoSqrtAAlpha

        return [b0 / a0, b1 / a0, b2 / a0, a1 / a0, a2 / a0]
    }

    /// RBJ Audio EQ Cookbook high-shelf biquad coefficients ordered `[b0/a0, b1/a0, b2/a0, a1/a0, a2/a0]`.
    public static func highShelfCoefficients(
        frequency: Double,
        sampleRate: Double,
        gainDB: Double,
        q: Double = 0.7071
    ) -> [Double] {
        guard abs(gainDB) >= 0.05, frequency < sampleRate * 0.48 else {
            return [1.0, 0.0, 0.0, 0.0, 0.0]
        }
        let a = pow(10.0, gainDB / 40.0)
        let w0 = 2.0 * Double.pi * frequency / sampleRate
        let cosW0 = cos(w0)
        let sinW0 = sin(w0)
        let alpha = sinW0 / (2.0 * max(0.1, q))
        let twoSqrtAAlpha = 2.0 * sqrt(a) * alpha

        let b0 = a * ((a + 1.0) + (a - 1.0) * cosW0 + twoSqrtAAlpha)
        let b1 = -2.0 * a * ((a - 1.0) + (a + 1.0) * cosW0)
        let b2 = a * ((a + 1.0) + (a - 1.0) * cosW0 - twoSqrtAAlpha)
        let a0 = (a + 1.0) - (a - 1.0) * cosW0 + twoSqrtAAlpha
        let a1 = 2.0 * ((a - 1.0) - (a + 1.0) * cosW0)
        let a2 = (a + 1.0) - (a - 1.0) * cosW0 - twoSqrtAAlpha

        return [b0 / a0, b1 / a0, b2 / a0, a1 / a0, a2 / a0]
    }

    /// Exact analytical magnitude response in dB for normalized biquad coefficients `[b0, b1, b2, a1, a2]`.
    public static func biquadMagnitudeDB(
        coefficients: [Double],
        atFrequency hz: Double,
        sampleRate: Double = 48_000.0
    ) -> Double {
        guard coefficients.count >= 5, hz > 0, sampleRate > 0 else { return 0.0 }
        let b0 = coefficients[0]
        let b1 = coefficients[1]
        let b2 = coefficients[2]
        let a1 = coefficients[3]
        let a2 = coefficients[4]

        let w = 2.0 * Double.pi * min(hz, sampleRate * 0.499) / sampleRate
        let cos1 = cos(w)
        let sin1 = sin(w)
        let cos2 = cos(2.0 * w)
        let sin2 = sin(2.0 * w)

        let numRe = b0 + b1 * cos1 + b2 * cos2
        let numIm = -b1 * sin1 - b2 * sin2
        let denRe = 1.0 + a1 * cos1 + a2 * cos2
        let denIm = -a1 * sin1 - a2 * sin2

        let numMag2 = numRe * numRe + numIm * numIm
        let denMag2 = max(1e-24, denRe * denRe + denIm * denIm)
        let db = 10.0 * log10(max(1e-12, numMag2 / denMag2))
        return db.isFinite ? db : 0.0
    }
}

/// Per-`MTAudioProcessingTap` isolated context so overlapping `AVPlayerItem` prepare/unprepare calls never clobber each other.
final class EqualizerTapInstance: @unchecked Sendable {
    private let id = ObjectIdentifier(NSObject())
    private weak var controller: EqualizerTapController?
    private let spectrumSink: AudioSpectrumSink
    private let spectrumEnabledFlag: RealtimeBoolFlag
    private let silenceMonitorFlag: RealtimeBoolFlag
    private let lockPtr: UnsafeMutablePointer<os_unfair_lock_s>
    private var dsp: EqualizerDSP?
    private var spectrumAnalyzer: AudioSpectrumAnalyzer?
    private let timePitchProcessor = TimePitchProcessor()
    private var format: AudioStreamBasicDescription?
    private var sampleRate: Double = 0

    init(controller: EqualizerTapController) {
        self.controller = controller
        self.spectrumSink = controller.spectrumSink
        self.spectrumEnabledFlag = controller.spectrumEnabledFlag
        self.silenceMonitorFlag = controller.silenceMonitorFlag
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

    func applyPitchShift(_ pitchShift: PitchShiftSettings) {
        // AVPlayer handles playback rate independently via .spectral; keep TimePitch rate = 1.0 for pure decoupled pitch shift.
        timePitchProcessor.update(settings: pitchShift, playbackRate: 1.0)
    }

    func prepare(maxFrames: CMItemCount, format: AudioStreamBasicDescription) {
        let sr = format.mSampleRate > 0 ? format.mSampleRate : 44100
        let channels = max(1, Int(format.mChannelsPerFrame))
        let (settings, rgDB, pitchShift) = controller?.currentSettingsReplayGainAndPitch() ?? (EqualizerSettings(), 0, .neutral)
        // Construct DSP & pre-allocate all buffers outside the render lock
        let builtDSP = EqualizerDSP(
            sampleRate: sr,
            settings: settings,
            channelCount: channels,
            maxFrames: max(256, Int(maxFrames)),
            trackReplayGainDB: rgDB
        )
        let builtSpectrum = AudioSpectrumAnalyzer(
            sampleRate: sr,
            bandCount: spectrumSink.bandCount,
            sink: spectrumSink
        )
        let isFloat32 = (format.mFormatFlags & kAudioFormatFlagIsFloat) != 0 && format.mBitsPerChannel == 32
        let isNonInterleaved = (format.mFormatFlags & kAudioFormatFlagIsNonInterleaved) != 0
        if isFloat32 && isNonInterleaved {
            timePitchProcessor.update(settings: pitchShift, playbackRate: 1.0)
            timePitchProcessor.prepare(sampleRate: sr, channelCount: channels, maxFrames: max(512, Int(maxFrames)))
        }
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
        if let (latestSettings, latestRgDB, latestPitch) = controller?.registerAndFetchState(instance: self) {
            if latestSettings != settings || abs(latestRgDB - rgDB) >= 0.05 {
                let refreshedPlan = EqualizerBiquadPlan(sampleRate: sr, settings: latestSettings, trackReplayGainDB: latestRgDB)
                applyPlan(refreshedPlan)
            }
            if latestPitch != pitchShift {
                timePitchProcessor.update(settings: latestPitch, playbackRate: 1.0)
            }
        }
    }

    func unprepare() {
        controller?.unregister(instance: self)
        timePitchProcessor.unprepare()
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

    func pullAndProcess(
        tap: MTAudioProcessingTap,
        numberFrames: CMItemCount,
        bufferListInOut: UnsafeMutablePointer<AudioBufferList>,
        numberFramesOut: UnsafeMutablePointer<CMItemCount>,
        flagsOut: UnsafeMutablePointer<MTAudioProcessingTapFlags>
    ) {
        let renderedPitch = timePitchProcessor.isPitchActive && timePitchProcessor.renderFromTap(
            tap: tap,
            numberFrames: numberFrames,
            bufferListInOut: bufferListInOut,
            numberFramesOut: numberFramesOut,
            flagsOut: flagsOut
        )
        if !renderedPitch {
            let status = MTAudioProcessingTapGetSourceAudio(
                tap,
                numberFrames,
                bufferListInOut,
                flagsOut,
                nil,
                numberFramesOut
            )
            guard status == noErr else { return }
        }
        let buffers = UnsafeMutableAudioBufferListPointer(bufferListInOut)
        process(bufferList: buffers, frameCount: numberFramesOut.pointee)
    }

    func process(bufferList: UnsafeMutableAudioBufferListPointer, frameCount: CMItemCount) {
        guard os_unfair_lock_trylock(lockPtr) else { return }
        defer { os_unfair_lock_unlock(lockPtr) }
        guard let dsp, let format else { return }
        let isFloat32 = (format.mFormatFlags & kAudioFormatFlagIsFloat) != 0 && format.mBitsPerChannel == 32
        guard isFloat32 else { return }

        // Read strong RealtimeBoolFlags directly — zero weak ARC retain/release on the real-time audio thread.
        let captureAnalysis = spectrumEnabledFlag.tryGet() || silenceMonitorFlag.tryGet()
        let isNonInterleaved = (format.mFormatFlags & kAudioFormatFlagIsNonInterleaved) != 0
        if isNonInterleaved {
            dsp.processNonInterleaved(bufferList: bufferList, frameCount: Int(frameCount))
            if captureAnalysis {
                spectrumAnalyzer?.processNonInterleaved(bufferList: bufferList, frameCount: Int(frameCount))
            }
        } else if let first = bufferList.first, let mData = first.mData {
            let channels = max(1, Int(first.mNumberChannels))
            let totalSamples = Int(first.mDataByteSize) / MemoryLayout<Float>.size
            let frames = min(Int(frameCount), totalSamples / channels)
            guard frames > 0 else { return }
            let interleaved = mData.assumingMemoryBound(to: Float.self)
            dsp.processInterleaved(samples: interleaved, frames: frames, channels: channels)
            if captureAnalysis {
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
    let silenceMonitorFlag = RealtimeBoolFlag(false)
    private let lockPtr: UnsafeMutablePointer<os_unfair_lock_s>
    private var settings: EqualizerSettings = EqualizerSettings()
    private var trackReplayGainDB: Double = 0
    private var pitchShift: PitchShiftSettings = .neutral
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
        if !enabled && !silenceMonitorFlag.get() {
            spectrumSink.reset()
        }
    }

    var needsAudioTap: Bool {
        os_unfair_lock_lock(lockPtr)
        let eqActive = settings.isEffectivelyActive
            || (settings.isEnabled && abs(trackReplayGainDB) >= 0.05)
            || pitchShift.isActive
        os_unfair_lock_unlock(lockPtr)
        return eqActive
            || ConvolverSpatialRuntimeState.shared.isAnyActive
            || spectrumEnabledFlag.get()
            || silenceMonitorFlag.get()
    }

    func update(settings: EqualizerSettings) {
        silenceMonitorFlag.set(settings.isEnabled && settings.silenceSkipEnabled)
        let liveInstances: [EqualizerTapInstance]
        let rgDB: Double
        os_unfair_lock_lock(lockPtr)
        self.settings = settings
        rgDB = self.trackReplayGainDB
        activeInstances.removeAll { $0.value == nil }
        liveInstances = activeInstances.compactMap(\.value)
        os_unfair_lock_unlock(lockPtr)
        broadcastPlan(settings: settings, rgDB: rgDB, to: liveInstances)
    }

    func updatePitchShift(_ nextPitch: PitchShiftSettings) {
        let liveInstances: [EqualizerTapInstance]
        os_unfair_lock_lock(lockPtr)
        self.pitchShift = nextPitch
        activeInstances.removeAll { $0.value == nil }
        liveInstances = activeInstances.compactMap(\.value)
        os_unfair_lock_unlock(lockPtr)
        for instance in liveInstances {
            instance.applyPitchShift(nextPitch)
        }
    }

    func updateTrackReplayGainDB(_ db: Double) {
        let clamped = db.isFinite ? max(-12.0, min(12.0, db)) : 0
        let liveInstances: [EqualizerTapInstance]
        let curSettings: EqualizerSettings
        os_unfair_lock_lock(lockPtr)
        self.trackReplayGainDB = clamped
        curSettings = self.settings
        activeInstances.removeAll { $0.value == nil }
        liveInstances = activeInstances.compactMap(\.value)
        os_unfair_lock_unlock(lockPtr)
        broadcastPlan(settings: curSettings, rgDB: clamped, to: liveInstances)
    }

    private func broadcastPlan(settings: EqualizerSettings, rgDB: Double, to liveInstances: [EqualizerTapInstance]) {
        var plansByRate: [Int: EqualizerBiquadPlan] = [:]
        for instance in liveInstances {
            let sr = instance.activeSampleRate()
            guard sr > 0 else { continue }
            let rateKey = Int(sr.rounded())
            let plan = plansByRate[rateKey] ?? {
                let p = EqualizerBiquadPlan(sampleRate: sr, settings: settings, trackReplayGainDB: rgDB)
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

    func currentSettingsAndReplayGain() -> (EqualizerSettings, Double) {
        os_unfair_lock_lock(lockPtr)
        defer { os_unfair_lock_unlock(lockPtr) }
        return (settings, trackReplayGainDB)
    }

    func currentSettingsReplayGainAndPitch() -> (EqualizerSettings, Double, PitchShiftSettings) {
        os_unfair_lock_lock(lockPtr)
        defer { os_unfair_lock_unlock(lockPtr) }
        return (settings, trackReplayGainDB, pitchShift)
    }

    fileprivate func registerAndFetchState(instance: EqualizerTapInstance) -> (EqualizerSettings, Double, PitchShiftSettings) {
        os_unfair_lock_lock(lockPtr)
        defer { os_unfair_lock_unlock(lockPtr) }
        activeInstances.removeAll { $0.value == nil || $0.value === instance }
        activeInstances.append(WeakTap(value: instance))
        return (settings, trackReplayGainDB, pitchShift)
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

    nonisolated func makeAudioMix(for asset: AVAsset) async -> AVAudioMix? {
        guard let audioTracks = try? await asset.loadTracks(withMediaType: .audio),
              let track = audioTracks.first else {
            return nil
        }

        let instance = EqualizerTapInstance(controller: self)
        let retainedInstance = Unmanaged.passRetained(instance).toOpaque()
        var callbacks = MTAudioProcessingTapCallbacks(
            version: kMTAudioProcessingTapCallbacksVersion_0,
            clientInfo: retainedInstance,
            init: eqTapInit,
            finalize: eqTapFinalize,
            prepare: eqTapPrepare,
            unprepare: eqTapUnprepare,
            process: eqTapProcess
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

// MARK: - Nonisolated CoreAudio Real-Time Tap C Callbacks

private func eqTapInit(
    tap: MTAudioProcessingTap,
    clientInfo: UnsafeMutableRawPointer?,
    tapStorageOut: UnsafeMutablePointer<UnsafeMutableRawPointer?>
) {
    tapStorageOut.pointee = clientInfo
}

private func eqTapFinalize(tap: MTAudioProcessingTap) {
    let storage = MTAudioProcessingTapGetStorage(tap)
    Unmanaged<EqualizerTapInstance>.fromOpaque(storage).release()
}

private func eqTapPrepare(
    tap: MTAudioProcessingTap,
    maxFrames: CMItemCount,
    processingFormat: UnsafePointer<AudioStreamBasicDescription>
) {
    let storage = MTAudioProcessingTapGetStorage(tap)
    let inst = Unmanaged<EqualizerTapInstance>.fromOpaque(storage).takeUnretainedValue()
    inst.prepare(maxFrames: maxFrames, format: processingFormat.pointee)
}

private func eqTapUnprepare(tap: MTAudioProcessingTap) {
    let storage = MTAudioProcessingTapGetStorage(tap)
    let inst = Unmanaged<EqualizerTapInstance>.fromOpaque(storage).takeUnretainedValue()
    inst.unprepare()
}

private func eqTapProcess(
    tap: MTAudioProcessingTap,
    numberFrames: CMItemCount,
    flags: MTAudioProcessingTapFlags,
    bufferListInOut: UnsafeMutablePointer<AudioBufferList>,
    numberFramesOut: UnsafeMutablePointer<CMItemCount>,
    flagsOut: UnsafeMutablePointer<MTAudioProcessingTapFlags>
) {
    let storage = MTAudioProcessingTapGetStorage(tap)
    let inst = Unmanaged<EqualizerTapInstance>.fromOpaque(storage).takeUnretainedValue()
    inst.pullAndProcess(
        tap: tap,
        numberFrames: numberFrames,
        bufferListInOut: bufferListInOut,
        numberFramesOut: numberFramesOut,
        flagsOut: flagsOut
    )
}
