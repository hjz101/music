import Foundation
import Observation

/// Native Apple Metal 120Hz audio-reactive shader presets.
public enum MetalVisualizerPreset: String, Codable, CaseIterable, Identifiable, Sendable {
    case off
    case fluidAurora
    case blackHoleNebula
    case spectrumTerrain
    case bokehRain

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .off: return "关闭"
        case .fluidAurora: return "流体液态极光"
        case .blackHoleNebula: return "音频黑洞星云"
        case .spectrumTerrain: return "3D 地形频谱"
        case .bokehRain: return "胶片光斑雨"
        }
    }

    public var subtitle: String {
        switch self {
        case .off: return "使用标准主题背景"
        case .fluidAurora: return "多倍频域扭曲液态丝绸极光"
        case .blackHoleNebula: return "引力透镜吸积盘与低频冲击波"
        case .spectrumTerrain: return "透视 3D 山脊网格实时频谱形变"
        case .bokehRain: return "电影级变形散景光斑与夜雨流光"
        }
    }

    public var systemImage: String {
        switch self {
        case .off: return "slash.circle"
        case .fluidAurora: return "wind"
        case .blackHoleNebula: return "hurricane"
        case .spectrumTerrain: return "mountain.2.fill"
        case .bokehRain: return "cloud.rain.fill"
        }
    }

    public var isActive: Bool { self != .off }

    /// All rendering shader presets excluding `.off`.
    public static var visualPresets: [MetalVisualizerPreset] {
        [.fluidAurora, .blackHoleNebula, .spectrumTerrain, .bokehRain]
    }
}

/// GPU-ready smoothed audio uniform bundle packed from real-time FFT spectrum bands.
public struct MetalAudioShaderUniforms: Equatable, Sendable {
    public var bassEnergy: Float
    public var midEnergy: Float
    public var trebleEnergy: Float
    public var peakPulse: Float
    public var band0: Float
    public var band1: Float
    public var band2: Float
    public var band3: Float
    public var band4: Float
    public var band5: Float
    public var band6: Float
    public var band7: Float

    public static let zero = MetalAudioShaderUniforms()

    public init(
        bassEnergy: Float = 0,
        midEnergy: Float = 0,
        trebleEnergy: Float = 0,
        peakPulse: Float = 0,
        band0: Float = 0,
        band1: Float = 0,
        band2: Float = 0,
        band3: Float = 0,
        band4: Float = 0,
        band5: Float = 0,
        band6: Float = 0,
        band7: Float = 0
    ) {
        self.bassEnergy = Self.clampUnit(bassEnergy)
        self.midEnergy = Self.clampUnit(midEnergy)
        self.trebleEnergy = Self.clampUnit(trebleEnergy)
        self.peakPulse = Self.clampUnit(peakPulse)
        self.band0 = Self.clampUnit(band0)
        self.band1 = Self.clampUnit(band1)
        self.band2 = Self.clampUnit(band2)
        self.band3 = Self.clampUnit(band3)
        self.band4 = Self.clampUnit(band4)
        self.band5 = Self.clampUnit(band5)
        self.band6 = Self.clampUnit(band6)
        self.band7 = Self.clampUnit(band7)
    }

    /// The 8 compressed frequency bands ordered from sub-bass (`band0`) to brilliance (`band7`).
    public var compressedBands: [Float] {
        [band0, band1, band2, band3, band4, band5, band6, band7]
    }

    /// Computes smoothed, unit-clamped shader uniforms from raw spectrum bands.
    ///
    /// Uses asymmetric attack/decay smoothing when `previous` is provided so beat transients
    /// rise briskly while energy trails decay fluidly without visual jitter.
    public static func compute(
        from bands: [Float],
        previous: MetalAudioShaderUniforms?,
        smoothing: Float = 0.28
    ) -> MetalAudioShaderUniforms {
        let alpha = smoothing.isFinite ? min(1.0, max(0.0, smoothing)) : 0.28
        let rawBands = compressToEightBands(bands)

        let rawBass = clampUnit((rawBands[0] + rawBands[1]) * 0.5)
        let rawMid = clampUnit((rawBands[2] + rawBands[3] + rawBands[4]) / 3.0)
        let rawTreble = clampUnit((rawBands[5] + rawBands[6] + rawBands[7]) / 3.0)
        let rawMaxBand = rawBands.max() ?? 0
        let rawPeak = clampUnit(max(rawBass * 0.85 + rawMid * 0.15, rawMaxBand))

        guard let prev = previous else {
            return MetalAudioShaderUniforms(
                bassEnergy: rawBass,
                midEnergy: rawMid,
                trebleEnergy: rawTreble,
                peakPulse: rawPeak,
                band0: rawBands[0],
                band1: rawBands[1],
                band2: rawBands[2],
                band3: rawBands[3],
                band4: rawBands[4],
                band5: rawBands[5],
                band6: rawBands[6],
                band7: rawBands[7]
            )
        }

        let attackAlpha = min(1.0, alpha * 2.0)
        let decayAlpha = alpha
        let peakAttack = min(1.0, alpha * 2.4)
        let peakDecay = alpha * 0.72

        let prevBands = prev.compressedBands
        var smoothedBands = [Float](repeating: 0, count: 8)
        for i in 0..<8 {
            smoothedBands[i] = smoothStep(
                current: prevBands[i],
                target: rawBands[i],
                attack: attackAlpha,
                decay: decayAlpha
            )
        }

        return MetalAudioShaderUniforms(
            bassEnergy: smoothStep(current: prev.bassEnergy, target: rawBass, attack: attackAlpha, decay: decayAlpha),
            midEnergy: smoothStep(current: prev.midEnergy, target: rawMid, attack: attackAlpha, decay: decayAlpha),
            trebleEnergy: smoothStep(current: prev.trebleEnergy, target: rawTreble, attack: attackAlpha, decay: decayAlpha),
            peakPulse: smoothStep(current: prev.peakPulse, target: rawPeak, attack: peakAttack, decay: peakDecay),
            band0: smoothedBands[0],
            band1: smoothedBands[1],
            band2: smoothedBands[2],
            band3: smoothedBands[3],
            band4: smoothedBands[4],
            band5: smoothedBands[5],
            band6: smoothedBands[6],
            band7: smoothedBands[7]
        )
    }

    private static func compressToEightBands(_ input: [Float]) -> [Float] {
        guard !input.isEmpty else {
            return Array(repeating: 0, count: 8)
        }

        let count = input.count
        var result = [Float](repeating: 0, count: 8)

        if count < 8 {
            for i in 0..<8 {
                let idx = min(count - 1, Int(floor(Float(i) * Float(count) / 8.0)))
                result[i] = clampUnit(input[idx])
            }
            return result
        }

        for i in 0..<8 {
            let start = (i * count) / 8
            let end = max(start + 1, ((i + 1) * count) / 8)
            var sum: Float = 0
            for idx in start..<min(end, count) {
                sum += clampUnit(input[idx])
            }
            let binCount = Float(max(1, min(end, count) - start))
            result[i] = clampUnit(sum / binCount)
        }
        return result
    }

    private static func smoothStep(current: Float, target: Float, attack: Float, decay: Float) -> Float {
        let factor = target > current ? attack : decay
        return clampUnit(current + (target - current) * factor)
    }

    private static func clampUnit(_ value: Float) -> Float {
        guard value.isFinite else { return 0 }
        return min(1.0, max(0.0, value))
    }
}

/// Persistent configuration store for the native Apple Metal 120Hz audio visualizer engine.
@Observable
@MainActor
public final class MetalVisualizerStore {
    public static let shared = MetalVisualizerStore()

    public static let minIntensity: Double = 0.25
    public static let maxIntensity: Double = 1.5
    public static let defaultIntensity: Double = 1.0

    private enum Keys {
        static let preset = "com.hjz101.music.metalVisualizer.preset"
        static let intensity = "com.hjz101.music.metalVisualizer.intensity"
        static let prefer120HzProMotion = "com.hjz101.music.metalVisualizer.prefer120HzProMotion"
        static let throttleInLowPowerMode = "com.hjz101.music.metalVisualizer.throttleInLowPowerMode"
        static let enableInNowPlayingBackdrop = "com.hjz101.music.metalVisualizer.enableInNowPlayingBackdrop"
        static let enableInBedsideMode = "com.hjz101.music.metalVisualizer.enableInBedsideMode"
    }

    private let defaults: UserDefaults

    public var preset: MetalVisualizerPreset {
        didSet {
            defaults.set(preset.rawValue, forKey: Keys.preset)
        }
    }

    public var intensity: Double {
        didSet {
            let clamped = Self.clampIntensity(intensity)
            if intensity != clamped {
                intensity = clamped
                return
            }
            defaults.set(clamped, forKey: Keys.intensity)
        }
    }

    public var prefer120HzProMotion: Bool {
        didSet {
            defaults.set(prefer120HzProMotion, forKey: Keys.prefer120HzProMotion)
        }
    }

    public var throttleInLowPowerMode: Bool {
        didSet {
            defaults.set(throttleInLowPowerMode, forKey: Keys.throttleInLowPowerMode)
        }
    }

    public var enableInNowPlayingBackdrop: Bool {
        didSet {
            defaults.set(enableInNowPlayingBackdrop, forKey: Keys.enableInNowPlayingBackdrop)
        }
    }

    public var enableInBedsideMode: Bool {
        didSet {
            defaults.set(enableInBedsideMode, forKey: Keys.enableInBedsideMode)
        }
    }

    public init(userDefaults: UserDefaults = .standard) {
        self.defaults = userDefaults

        if let raw = userDefaults.string(forKey: Keys.preset),
           let parsed = MetalVisualizerPreset(rawValue: raw) {
            self.preset = parsed
        } else {
            self.preset = .off
        }

        if userDefaults.object(forKey: Keys.intensity) != nil {
            self.intensity = Self.clampIntensity(userDefaults.double(forKey: Keys.intensity))
        } else {
            self.intensity = Self.defaultIntensity
        }

        if userDefaults.object(forKey: Keys.prefer120HzProMotion) != nil {
            self.prefer120HzProMotion = userDefaults.bool(forKey: Keys.prefer120HzProMotion)
        } else {
            self.prefer120HzProMotion = true
        }

        if userDefaults.object(forKey: Keys.throttleInLowPowerMode) != nil {
            self.throttleInLowPowerMode = userDefaults.bool(forKey: Keys.throttleInLowPowerMode)
        } else {
            self.throttleInLowPowerMode = true
        }

        if userDefaults.object(forKey: Keys.enableInNowPlayingBackdrop) != nil {
            self.enableInNowPlayingBackdrop = userDefaults.bool(forKey: Keys.enableInNowPlayingBackdrop)
        } else {
            self.enableInNowPlayingBackdrop = true
        }

        if userDefaults.object(forKey: Keys.enableInBedsideMode) != nil {
            self.enableInBedsideMode = userDefaults.bool(forKey: Keys.enableInBedsideMode)
        } else {
            self.enableInBedsideMode = true
        }
    }

    public var isEnabled: Bool {
        preset != .off
    }

    /// Returns the target render interval: 1/30s in throttled Low Power Mode,
    /// 1/120s when ProMotion 120Hz is enabled, otherwise 1/60s.
    public func effectiveFrameInterval(isLowPowerMode: Bool) -> TimeInterval {
        if isLowPowerMode && throttleInLowPowerMode {
            return 1.0 / 30.0
        }
        if prefer120HzProMotion {
            return 1.0 / 120.0
        }
        return 1.0 / 60.0
    }

    /// Returns the human-readable target FPS corresponding to `effectiveFrameInterval`.
    public func effectiveTargetFPS(isLowPowerMode: Bool) -> Int {
        if isLowPowerMode && throttleInLowPowerMode {
            return 30
        }
        return prefer120HzProMotion ? 120 : 60
    }

    private static func clampIntensity(_ value: Double) -> Double {
        guard value.isFinite else { return defaultIntensity }
        return min(maxIntensity, max(minIntensity, value))
    }
}
