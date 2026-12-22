import AVFoundation
import Darwin
import Foundation
import Observation
import os

/// The 5 procedural DSP ambient layers (zero bundled audio files).
enum AmbientSoundLayer: String, CaseIterable, Identifiable, Codable, Sendable {
    case rain
    case vinylCrackle
    case fireplace
    case oceanWaves
    case cafeBrown

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .rain: return "细雨窗棂"
        case .vinylCrackle: return "黑胶底噪"
        case .fireplace: return "壁炉柴火"
        case .oceanWaves: return "海岸潮汐"
        case .cafeBrown: return "咖啡馆褐噪"
        }
    }

    var subtitle: String {
        switch self {
        case .rain: return "滤波粉噪与微雨滴瞬态"
        case .vinylCrackle: return "温暖唱针底噪与随机爆豆"
        case .fireplace: return "低频火炉轰鸣与木柴噼啪"
        case .oceanWaves: return "慢速潮汐包络与浪花白沫"
        case .cafeBrown: return "深沉 1/f² 褐噪与暖调环境音"
        }
    }

    var systemImage: String {
        switch self {
        case .rain: return "cloud.rain.fill"
        case .vinylCrackle: return "opticaldisc.fill"
        case .fireplace: return "flame.fill"
        case .oceanWaves: return "water.waves"
        case .cafeBrown: return "cup.and.saucer.fill"
        }
    }
}

struct AmbientSoundPreset: Identifiable, Sendable {
    let id: String
    let name: String
    let icon: String
    let volumes: [AmbientSoundLayer: Double]

    static let builtIn: [AmbientSoundPreset] = [
        AmbientSoundPreset(
            id: "rainy-vinyl",
            name: "雨夜黑胶",
            icon: "cloud.rain.fill",
            volumes: [.rain: 0.55, .vinylCrackle: 0.42, .fireplace: 0.0, .oceanWaves: 0.0, .cafeBrown: 0.18]
        ),
        AmbientSoundPreset(
            id: "hearth-reading",
            name: "壁炉夜读",
            icon: "flame.fill",
            volumes: [.rain: 0.18, .vinylCrackle: 0.20, .fireplace: 0.65, .oceanWaves: 0.0, .cafeBrown: 0.15]
        ),
        AmbientSoundPreset(
            id: "ocean-drift",
            name: "海风冥想",
            icon: "water.waves",
            volumes: [.rain: 0.0, .vinylCrackle: 0.0, .fireplace: 0.0, .oceanWaves: 0.68, .cafeBrown: 0.22]
        ),
        AmbientSoundPreset(
            id: "cafe-focus",
            name: "咖啡专注",
            icon: "cup.and.saucer.fill",
            volumes: [.rain: 0.22, .vinylCrackle: 0.15, .fireplace: 0.0, .oceanWaves: 0.0, .cafeBrown: 0.62]
        )
    ]
}

/// Real-time lock-guarded DSP state consumed exclusively by the `AVAudioSourceNode` audio render callback.
/// Performs zero heap allocations and zero ObjC calls during audio rendering.
private final class AmbientSoundscapeDSPState: @unchecked Sendable {
    private let lockPtr: UnsafeMutablePointer<os_unfair_lock_s>

    // Target gains written from MainActor
    private var targetMaster: Float = 0.65
    private var targetRain: Float = 0.0
    private var targetVinyl: Float = 0.0
    private var targetFireplace: Float = 0.0
    private var targetOcean: Float = 0.0
    private var targetCafe: Float = 0.0

    // Smoothed gains used only on audio render thread
    private var curMaster: Float = 0.0
    private var curRain: Float = 0.0
    private var curVinyl: Float = 0.0
    private var curFireplace: Float = 0.0
    private var curOcean: Float = 0.0
    private var curCafe: Float = 0.0

    // PRNG states (xorshift64*) for stereo decorrelation
    private var rngL: UInt64 = 0x9E3779B97F4A7C15
    private var rngR: UInt64 = 0xD1B54A32D192ED03

    // Pink noise Paul Kellet filter taps (L/R)
    private var pL0: Float = 0, pL1: Float = 0, pL2: Float = 0, pL3: Float = 0, pL4: Float = 0, pL5: Float = 0, pL6: Float = 0
    private var pR0: Float = 0, pR1: Float = 0, pR2: Float = 0, pR3: Float = 0, pR4: Float = 0, pR5: Float = 0, pR6: Float = 0

    // Brown noise integrators
    private var brownL: Float = 0
    private var brownR: Float = 0

    // Layer-specific filter & transient memories
    private var rainLP_L: Float = 0
    private var rainLP_R: Float = 0
    private var rainDropEnvL: Float = 0
    private var rainDropEnvR: Float = 0
    private var rainGustPhase: Float = 0

    private var vinylHPPrevL: Float = 0
    private var vinylHPPrevR: Float = 0
    private var vinylPopEnvL: Float = 0
    private var vinylPopEnvR: Float = 0
    private var vinylHumPhase: Float = 0

    private var fireRumbleL: Float = 0
    private var fireRumbleR: Float = 0
    private var fireCrackleEnvL: Float = 0
    private var fireCrackleEnvR: Float = 0
    private var fireFlickerPhase: Float = 0

    private var oceanWavePhase: Float = 0
    private var oceanSubPhase: Float = 1.4
    private var oceanLPL: Float = 0
    private var oceanLPR: Float = 0

    private var cafeWarmL: Float = 0
    private var cafeWarmR: Float = 0
    private var cafeMurmurPhase: Float = 0

    init() {
        self.lockPtr = UnsafeMutablePointer<os_unfair_lock_s>.allocate(capacity: 1)
        self.lockPtr.initialize(to: os_unfair_lock_s())
    }

    deinit {
        lockPtr.deinitialize(count: 1)
        lockPtr.deallocate()
    }

    func updateGains(
        master: Float,
        rain: Float,
        vinyl: Float,
        fireplace: Float,
        ocean: Float,
        cafe: Float
    ) {
        os_unfair_lock_lock(lockPtr)
        targetMaster = master
        targetRain = rain
        targetVinyl = vinyl
        targetFireplace = fireplace
        targetOcean = ocean
        targetCafe = cafe
        os_unfair_lock_unlock(lockPtr)
    }

    @inline(__always)
    private func nextWhiteL() -> Float {
        var x = rngL
        x ^= x >> 12
        x ^= x << 25
        x ^= x >> 27
        rngL = x
        let mixed = x &* 2685821657736338717
        let normalized = Float(mixed >> 40) * (1.0 / 16777216.0)
        return normalized * 2.0 - 1.0
    }

    @inline(__always)
    private func nextWhiteR() -> Float {
        var x = rngR
        x ^= x >> 12
        x ^= x << 25
        x ^= x >> 27
        rngR = x
        let mixed = x &* 2685821657736338717
        let normalized = Float(mixed >> 40) * (1.0 / 16777216.0)
        return normalized * 2.0 - 1.0
    }

    @inline(__always)
    private func pinkL(_ white: Float) -> Float {
        pL0 = 0.99886 * pL0 + white * 0.0555179
        pL1 = 0.99332 * pL1 + white * 0.0750759
        pL2 = 0.96900 * pL2 + white * 0.1538520
        pL3 = 0.86650 * pL3 + white * 0.3104856
        pL4 = 0.55000 * pL4 + white * 0.5329522
        pL5 = -0.7616 * pL5 - white * 0.0168980
        let out = (pL0 + pL1 + pL2 + pL3 + pL4 + pL5 + pL6 + white * 0.5362) * 0.11
        pL6 = white * 0.115926
        return out
    }

    @inline(__always)
    private func pinkR(_ white: Float) -> Float {
        pR0 = 0.99886 * pR0 + white * 0.0555179
        pR1 = 0.99332 * pR1 + white * 0.0750759
        pR2 = 0.96900 * pR2 + white * 0.1538520
        pR3 = 0.86650 * pR3 + white * 0.3104856
        pR4 = 0.55000 * pR4 + white * 0.5329522
        pR5 = -0.7616 * pR5 - white * 0.0168980
        let out = (pR0 + pR1 + pR2 + pR3 + pR4 + pR5 + pR6 + white * 0.5362) * 0.11
        pR6 = white * 0.115926
        return out
    }

    func render(
        frameCount: Int,
        sampleRate: Float,
        leftBuffer: UnsafeMutablePointer<Float>,
        rightBuffer: UnsafeMutablePointer<Float>?
    ) {
        var tMaster = curMaster
        var tRain = curRain
        var tVinyl = curVinyl
        var tFire = curFireplace
        var tOcean = curOcean
        var tCafe = curCafe

        if os_unfair_lock_trylock(lockPtr) {
            tMaster = targetMaster
            tRain = targetRain
            tVinyl = targetVinyl
            tFire = targetFireplace
            tOcean = targetOcean
            tCafe = targetCafe
            os_unfair_lock_unlock(lockPtr)
        }

        let sr = max(8000.0, sampleRate)
        let twoPiOverSR = (2.0 * Float.pi) / sr
        let smooth: Float = 0.0018

        for i in 0..<frameCount {
            curMaster += (tMaster - curMaster) * smooth
            curRain += (tRain - curRain) * smooth
            curVinyl += (tVinyl - curVinyl) * smooth
            curFireplace += (tFire - curFireplace) * smooth
            curOcean += (tOcean - curOcean) * smooth
            curCafe += (tCafe - curCafe) * smooth

            if curMaster < 0.0001 {
                leftBuffer[i] = 0
                rightBuffer?[i] = 0
                continue
            }

            let wL = nextWhiteL()
            let wR = nextWhiteR()
            let pkL = pinkL(wL)
            let pkR = pinkR(wR)

            brownL = (brownL + 0.024 * wL) * 0.985
            brownR = (brownR + 0.024 * wR) * 0.985

            var mixL: Float = 0
            var mixR: Float = 0

            // 1. Rain: soft band-shaped pink noise + slow rain gust + occasional droplet ticks
            if curRain > 0.0005 {
                rainGustPhase += 0.14 * twoPiOverSR
                if rainGustPhase > 2.0 * Float.pi { rainGustPhase -= 2.0 * Float.pi }
                let gust: Float = 0.84 + 0.16 * sinf(rainGustPhase)

                rainLP_L += 0.34 * (pkL - rainLP_L)
                rainLP_R += 0.34 * (pkR - rainLP_R)

                if wL > 0.9965 { rainDropEnvL = 0.42 }
                if wR > 0.9965 { rainDropEnvR = 0.42 }
                rainDropEnvL *= 0.94
                rainDropEnvR *= 0.94

                let dropL = rainDropEnvL * wL
                let dropR = rainDropEnvR * wR
                mixL += (rainLP_L * 1.15 * gust + dropL * 0.35) * curRain
                mixR += (rainLP_R * 1.15 * gust + dropR * 0.35) * curRain
            }

            // 2. Vinyl Crackle: warm turntable surface hiss + high-passed sparse needle pops
            if curVinyl > 0.0005 {
                vinylHumPhase += 58.0 * twoPiOverSR
                if vinylHumPhase > 2.0 * Float.pi { vinylHumPhase -= 2.0 * Float.pi }
                let hum = sinf(vinylHumPhase) * 0.012

                let hpL = wL - vinylHPPrevL
                let hpR = wR - vinylHPPrevR
                vinylHPPrevL = wL * 0.92
                vinylHPPrevR = wR * 0.92

                if abs(wL) > 0.9986 { vinylPopEnvL = 0.72 }
                if abs(wR) > 0.9988 { vinylPopEnvR = 0.65 }
                vinylPopEnvL *= 0.86
                vinylPopEnvR *= 0.86

                let hissL = pkL * 0.26 + hpL * 0.055 + hum + vinylPopEnvL * hpL * 0.55
                let hissR = pkR * 0.26 + hpR * 0.055 + hum + vinylPopEnvR * hpR * 0.55
                mixL += hissL * curVinyl
                mixR += hissR * curVinyl
            }

            // 3. Fireplace: deep low-pass brown flame rumble + flickering warmth + sharp wood pops
            if curFireplace > 0.0005 {
                fireFlickerPhase += 0.55 * twoPiOverSR
                if fireFlickerPhase > 2.0 * Float.pi { fireFlickerPhase -= 2.0 * Float.pi }
                let flicker: Float = 0.76 + 0.24 * sinf(fireFlickerPhase)

                fireRumbleL += 0.045 * (brownL - fireRumbleL)
                fireRumbleR += 0.045 * (brownR - fireRumbleR)

                if wL > 0.9982 { fireCrackleEnvL = 0.88 }
                if wR > 0.9983 { fireCrackleEnvR = 0.84 }
                fireCrackleEnvL *= 0.91
                fireCrackleEnvR *= 0.91

                let fireL = fireRumbleL * 2.2 * flicker + fireCrackleEnvL * wL * 0.42
                let fireR = fireRumbleR * 2.2 * flicker + fireCrackleEnvR * wR * 0.42
                mixL += fireL * curFireplace
                mixR += fireR * curFireplace
            }

            // 4. Ocean Waves: slow 0.11 Hz swell envelope sweeping LP cutoff + surf shimmer
            if curOcean > 0.0005 {
                oceanWavePhase += 0.11 * twoPiOverSR
                if oceanWavePhase > 2.0 * Float.pi { oceanWavePhase -= 2.0 * Float.pi }
                oceanSubPhase += 0.043 * twoPiOverSR
                if oceanSubPhase > 2.0 * Float.pi { oceanSubPhase -= 2.0 * Float.pi }

                let swell = 0.5 + 0.5 * sinf(oceanWavePhase)
                let tideMod = 0.78 + 0.22 * sinf(oceanSubPhase)
                let waveEnv = (0.20 + 0.80 * swell * swell) * tideMod
                let cutoff = 0.06 + 0.34 * swell

                let srcL = pkL * 0.65 + brownL * 0.75
                let srcR = pkR * 0.65 + brownR * 0.75
                oceanLPL += cutoff * (srcL - oceanLPL)
                oceanLPR += cutoff * (srcR - oceanLPR)

                mixL += oceanLPL * waveEnv * 1.18 * curOcean
                mixR += oceanLPR * waveEnv * 1.18 * curOcean
            }

            // 5. Cafe / Brown Noise: velvety integrated brown noise with subtle warm room murmur
            if curCafe > 0.0005 {
                cafeMurmurPhase += 0.27 * twoPiOverSR
                if cafeMurmurPhase > 2.0 * Float.pi { cafeMurmurPhase -= 2.0 * Float.pi }
                let murmurMod: Float = 0.92 + 0.08 * sinf(cafeMurmurPhase)

                let warmSrcL = brownL * 1.25 + pkL * 0.20
                let warmSrcR = brownR * 1.25 + pkR * 0.20
                cafeWarmL += 0.12 * (warmSrcL - cafeWarmL)
                cafeWarmR += 0.12 * (warmSrcR - cafeWarmR)

                mixL += cafeWarmL * murmurMod * 1.15 * curCafe
                mixR += cafeWarmR * murmurMod * 1.15 * curCafe
            }

            // Soft tanh limiter so stacking all 5 layers never hard-clips.
            let outL = tanhf(mixL * curMaster * 0.72)
            let outR = tanhf(mixR * curMaster * 0.72)
            leftBuffer[i] = outL
            rightBuffer?[i] = outR
        }
    }
}

/// Real-time procedural `AVAudioEngine` ambient soundscape synthesizer with 5 independent layers
/// and mix-with-music support (zero bundled audio assets).
@Observable
@MainActor
final class AmbientSoundscapeEngine {
    static let shared = AmbientSoundscapeEngine()

    private static let masterVolumeKey = "com.hjz101.music.ambientMasterVolume"
    private static let layerVolumesKey = "com.hjz101.music.ambientLayerVolumes"

    var isEnabled: Bool = false {
        didSet {
            if isEnabled {
                ensureAtLeastOneActiveLayer()
                startEngine()
            } else {
                stopEngine()
            }
        }
    }

    var masterVolume: Double {
        didSet {
            let clamped = min(1.0, max(0.0, masterVolume.isFinite ? masterVolume : 0.65))
            if masterVolume != clamped {
                masterVolume = clamped
                return
            }
            UserDefaults.standard.set(clamped, forKey: Self.masterVolumeKey)
            pushGainsToDSP()
        }
    }

    private(set) var layerVolumes: [AmbientSoundLayer: Double]
    private(set) var lastErrorMessage: String?

    var activeLayerCount: Int {
        layerVolumes.values.filter { $0 > 0.01 }.count
    }

    private let dspState = AmbientSoundscapeDSPState()
    private var audioEngine: AVAudioEngine?
    private var sourceNode: AVAudioSourceNode?
    private var routeObserver: NSObjectProtocol?
    private var interruptionObserver: NSObjectProtocol?
    private var configChangeObserver: NSObjectProtocol?

    private init() {
        let defaults = UserDefaults.standard
        let savedMaster = defaults.object(forKey: Self.masterVolumeKey) as? Double ?? 0.65
        self.masterVolume = min(1.0, max(0.0, savedMaster))

        var initial: [AmbientSoundLayer: Double] = [
            .rain: 0.45,
            .vinylCrackle: 0.30,
            .fireplace: 0.0,
            .oceanWaves: 0.0,
            .cafeBrown: 0.0
        ]
        if let data = defaults.data(forKey: Self.layerVolumesKey),
           let decoded = try? JSONDecoder().decode([String: Double].self, from: data) {
            for layer in AmbientSoundLayer.allCases {
                if let val = decoded[layer.rawValue] {
                    initial[layer] = min(1.0, max(0.0, val))
                }
            }
        }
        self.layerVolumes = initial
        pushGainsToDSP()
        installObservers()
    }

    func volume(for layer: AmbientSoundLayer) -> Double {
        layerVolumes[layer] ?? 0
    }

    func setVolume(_ value: Double, for layer: AmbientSoundLayer) {
        let clamped = min(1.0, max(0.0, value.isFinite ? value : 0))
        layerVolumes[layer] = clamped
        persistLayerVolumes()
        pushGainsToDSP()
        if clamped > 0.01 && !isEnabled {
            isEnabled = true
        }
    }

    func toggleLayer(_ layer: AmbientSoundLayer) {
        if volume(for: layer) > 0.01 {
            setVolume(0, for: layer)
        } else {
            setVolume(0.50, for: layer)
        }
    }

    func applyPreset(_ preset: AmbientSoundPreset) {
        for layer in AmbientSoundLayer.allCases {
            layerVolumes[layer] = min(1.0, max(0.0, preset.volumes[layer] ?? 0))
        }
        persistLayerVolumes()
        pushGainsToDSP()
        if !isEnabled {
            isEnabled = true
        }
    }

    func resetAllLayers() {
        for layer in AmbientSoundLayer.allCases {
            layerVolumes[layer] = 0
        }
        persistLayerVolumes()
        pushGainsToDSP()
        isEnabled = false
    }

    // MARK: - AVAudioEngine Management

    private func ensureAtLeastOneActiveLayer() {
        if activeLayerCount == 0 {
            layerVolumes[.rain] = 0.45
            persistLayerVolumes()
            pushGainsToDSP()
        }
    }

    private func configureMixWithMusicSession() {
        let session = AVAudioSession.sharedInstance()
        do {
            // Always preserve `.mixWithOthers` + `.allowBluetoothA2DP` so music playback is never interrupted.
            try session.setCategory(
                .playback,
                mode: .default,
                options: [.mixWithOthers, .allowBluetoothA2DP, .allowAirPlay]
            )
            try session.setActive(true)
        } catch {
            // Non-fatal on Simulator or when main player already owns an active `.playback` session.
        }
    }

    private func buildEngineIfNeeded() {
        guard audioEngine == nil else { return }
        let engine = AVAudioEngine()
        let outputFormat = engine.outputNode.inputFormat(forBus: 0)
        let sampleRate = outputFormat.sampleRate > 0 ? outputFormat.sampleRate : 44_100
        let channels = max(1, min(2, Int(outputFormat.channelCount)))
        guard let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: AVAudioChannelCount(channels)) else {
            return
        }

        let node = Self.makeSourceNode(format: format, state: dspState, sampleRate: Float(sampleRate))

        engine.attach(node)
        engine.connect(node, to: engine.mainMixerNode, format: format)
        engine.mainMixerNode.outputVolume = 1.0

        self.sourceNode = node
        self.audioEngine = engine
    }

    private nonisolated static func makeSourceNode(
        format: AVAudioFormat,
        state: AmbientSoundscapeDSPState,
        sampleRate: Float
    ) -> AVAudioSourceNode {
        AVAudioSourceNode(format: format) { _, _, frameCount, audioBufferList -> OSStatus in
            let abl = UnsafeMutableAudioBufferListPointer(audioBufferList)
            guard let first = abl.first?.mData?.assumingMemoryBound(to: Float.self) else {
                return noErr
            }
            let second = abl.count > 1 ? abl[1].mData?.assumingMemoryBound(to: Float.self) : nil
            state.render(frameCount: Int(frameCount), sampleRate: sampleRate, leftBuffer: first, rightBuffer: second)
            return noErr
        }
    }

    private func startEngine() {
        configureMixWithMusicSession()
        buildEngineIfNeeded()
        pushGainsToDSP()
        guard let engine = audioEngine else { return }
        if engine.isRunning {
            lastErrorMessage = nil
            return
        }
        do {
            engine.prepare()
            try engine.start()
            lastErrorMessage = nil
        } catch {
            lastErrorMessage = "环境音引擎启动失败：\(error.localizedDescription)"
        }
    }

    private func stopEngine() {
        dspState.updateGains(master: 0, rain: 0, vinyl: 0, fireplace: 0, ocean: 0, cafe: 0)
        audioEngine?.stop()
    }

    private func rebuildAndRestartIfEnabled() {
        audioEngine?.stop()
        if let engine = audioEngine, let node = sourceNode {
            engine.detach(node)
        }
        sourceNode = nil
        audioEngine = nil
        if isEnabled {
            startEngine()
        }
    }

    private func pushGainsToDSP() {
        let master = isEnabled ? Float(masterVolume) : 0
        dspState.updateGains(
            master: master,
            rain: Float(layerVolumes[.rain] ?? 0),
            vinyl: Float(layerVolumes[.vinylCrackle] ?? 0),
            fireplace: Float(layerVolumes[.fireplace] ?? 0),
            ocean: Float(layerVolumes[.oceanWaves] ?? 0),
            cafe: Float(layerVolumes[.cafeBrown] ?? 0)
        )
    }

    private func persistLayerVolumes() {
        var dict: [String: Double] = [:]
        for (layer, value) in layerVolumes {
            dict[layer.rawValue] = value
        }
        if let data = try? JSONEncoder().encode(dict) {
            UserDefaults.standard.set(data, forKey: Self.layerVolumesKey)
        }
    }

    private func installObservers() {
        configChangeObserver = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.rebuildAndRestartIfEnabled()
            }
        }

        interruptionObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            let typeRaw = (notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt) ?? 0
            Task { @MainActor [weak self] in
                guard let self else { return }
                if let type = AVAudioSession.InterruptionType(rawValue: typeRaw) {
                    switch type {
                    case .began:
                        self.audioEngine?.pause()
                    case .ended:
                        if self.isEnabled {
                            self.startEngine()
                        }
                    @unknown default:
                        break
                    }
                }
            }
        }

        routeObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.routeChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.isEnabled else { return }
                if self.audioEngine?.isRunning == false {
                    self.startEngine()
                }
            }
        }
    }
}
