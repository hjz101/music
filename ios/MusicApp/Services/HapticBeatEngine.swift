import Foundation
import MusicCore
import Observation

#if canImport(CoreHaptics)
import CoreHaptics
#endif

/// Sensitivity presets controlling how strongly bass transients trigger CoreHaptics pulses.
enum HapticBeatSensitivity: String, CaseIterable, Identifiable, Sendable {
    case gentle
    case balanced
    case punchy

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .gentle: return "柔和"
        case .balanced: return "均衡"
        case .punchy: return "强劲"
        }
    }

    /// Multiplicative threshold above the rolling bass moving average.
    var peakRatioThreshold: Float {
        switch self {
        case .gentle: return 1.48
        case .balanced: return 1.32
        case .punchy: return 1.18
        }
    }

    /// Absolute minimum bass band energy required before firing a pulse.
    var minimumBassFloor: Float {
        switch self {
        case .gentle: return 0.34
        case .balanced: return 0.24
        case .punchy: return 0.16
        }
    }

    /// Minimum debounce interval between consecutive beat pulses (seconds).
    var cooldownSeconds: TimeInterval {
        switch self {
        case .gentle: return 0.32
        case .balanced: return 0.22
        case .punchy: return 0.16
        }
    }
}

/// CoreHaptics bass-peak tactile pulse engine with adaptive beat detection, cooldown debounce,
/// automatic engine reset/restart, and graceful no-op fallback on Simulator or unsupported devices.
@Observable
@MainActor
final class HapticBeatEngine {
    static let shared = HapticBeatEngine()

    private static let enabledKey = "com.hjz101.music.hapticBeatEnabled"
    private static let intensityKey = "com.hjz101.music.hapticBeatIntensity"
    private static let sensitivityKey = "com.hjz101.music.hapticBeatSensitivity"

    var isEnabled: Bool {
        didSet {
            UserDefaults.standard.set(isEnabled, forKey: Self.enabledKey)
            if isEnabled {
                prepareEngineIfNeeded()
                startPollingIfAttached()
            } else {
                stopPolling()
                stopEngine()
            }
        }
    }

    /// Tactile pulse intensity in `0...1`.
    var intensity: Double {
        didSet {
            let clamped = min(1.0, max(0.0, intensity.isFinite ? intensity : 0.7))
            if intensity != clamped {
                intensity = clamped
                return
            }
            UserDefaults.standard.set(clamped, forKey: Self.intensityKey)
        }
    }

    var sensitivity: HapticBeatSensitivity {
        didSet {
            UserDefaults.standard.set(sensitivity.rawValue, forKey: Self.sensitivityKey)
        }
    }

    /// Most recent beat pulse intensity (`0...1`) for optional UI feedback rings.
    private(set) var lastPulseStrength: Double = 0
    private(set) var lastBeatDate: Date?
    private(set) var engineStateNote: String?

    var supportsHaptics: Bool {
        #if canImport(CoreHaptics) && !targetEnvironment(simulator)
        return CHHapticEngine.capabilitiesForHardware().supportsHaptics
        #else
        return false
        #endif
    }

    var statusDescription: String {
        if !supportsHaptics {
            #if targetEnvironment(simulator)
            return "当前为模拟器环境，已自动静默降级（真机 Taptic Engine 可用）。"
            #else
            return "当前设备硬件不支持 CoreHaptics 触觉引擎，已自动静默跳过。"
            #endif
        }
        if let engineStateNote {
            return engineStateNote
        }
        return isEnabled ? "低频鼓点实时触觉反馈运行中" : "已关闭低频鼓点触觉反馈"
    }

    #if canImport(CoreHaptics)
    private var hapticEngine: CHHapticEngine?
    private var isEngineRunning = false
    #endif

    private var bassMovingAverage: Float = 0.12
    private var previousBassEnergy: Float = 0
    private var lastTriggerUptime: TimeInterval = 0
    private weak var monitoredPlayer: AudioPlayerService?
    private var monitorTask: Task<Void, Never>?

    private init() {
        let defaults = UserDefaults.standard
        self.isEnabled = defaults.bool(forKey: Self.enabledKey)
        let savedIntensity = defaults.object(forKey: Self.intensityKey) as? Double ?? 0.72
        self.intensity = min(1.0, max(0.0, savedIntensity))
        let savedSensitivity = defaults.string(forKey: Self.sensitivityKey).flatMap(HapticBeatSensitivity.init(rawValue:)) ?? .balanced
        self.sensitivity = savedSensitivity
    }

    /// Attaches an `AudioPlayerService` so bass energy is sampled automatically while playing.
    func attach(player: AudioPlayerService) {
        monitoredPlayer = player
        if isEnabled {
            prepareEngineIfNeeded()
            startPollingIfAttached()
        }
    }

    func handleScenePhaseChanged(isActive: Bool) {
        if isActive {
            if isEnabled {
                prepareEngineIfNeeded()
                startPollingIfAttached()
            }
        } else {
            stopPolling()
            stopEngine()
        }
    }

    /// Evaluates a single FFT visualizer snapshot and fires a tactile beat pulse when a bass peak passes cooldown.
    func processVisualizerSnapshot(_ snapshot: AudioVisualizerSnapshot, uptime: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        guard isEnabled, intensity > 0.01 else { return }
        guard !snapshot.isSilent, snapshot.bands.count >= 3 else {
            bassMovingAverage = bassMovingAverage * 0.92
            previousBassEnergy = 0
            return
        }

        // Weighted sub-bass + kick-drum energy from lowest FFT bands.
        let b0 = min(1.0, max(0.0, snapshot.bands[0]))
        let b1 = min(1.0, max(0.0, snapshot.bands[1]))
        let b2 = min(1.0, max(0.0, snapshot.bands[2]))
        let b3 = snapshot.bands.count > 3 ? min(1.0, max(0.0, snapshot.bands[3])) : b2
        let bassEnergy = b0 * 0.40 + b1 * 0.32 + b2 * 0.18 + b3 * 0.10

        let adaptiveThreshold = max(sensitivity.minimumBassFloor, bassMovingAverage * sensitivity.peakRatioThreshold)
        let isRisingEdge = bassEnergy > previousBassEnergy + 0.035
        let cooldownElapsed = (uptime - lastTriggerUptime) >= sensitivity.cooldownSeconds

        // Exponentially smooth baseline so sustained pads do not false-trigger.
        bassMovingAverage = bassMovingAverage * 0.88 + bassEnergy * 0.12
        previousBassEnergy = bassEnergy

        guard bassEnergy >= adaptiveThreshold, isRisingEdge, cooldownElapsed else {
            return
        }

        lastTriggerUptime = uptime
        let normalizedPeak = min(1.0, max(0.25, Double((bassEnergy - adaptiveThreshold * 0.65) / max(0.25, 1.0 - adaptiveThreshold * 0.65))))
        let effectiveStrength = min(1.0, max(0.08, normalizedPeak * intensity))
        let sharpness = Float(min(0.85, max(0.22, 0.28 + normalizedPeak * 0.45)))

        lastPulseStrength = effectiveStrength
        lastBeatDate = Date()
        fireTransient(intensity: Float(effectiveStrength), sharpness: sharpness)
    }

    /// Fires a single tactile preview pulse using the current intensity setting.
    func triggerPreviewPulse() {
        let strength = Float(min(1.0, max(0.15, intensity)))
        lastPulseStrength = Double(strength)
        lastBeatDate = Date()
        fireTransient(intensity: strength, sharpness: 0.48)
    }

    // MARK: - CoreHaptics Lifecycle

    private func prepareEngineIfNeeded() {
        #if canImport(CoreHaptics) && !targetEnvironment(simulator)
        guard supportsHaptics else { return }
        if hapticEngine == nil {
            do {
                let engine = try CHHapticEngine()
                engine.playsHapticsOnly = true
                engine.isAutoShutdownEnabled = true

                engine.stoppedHandler = { [weak self] reason in
                    Task { @MainActor [weak self] in
                        guard let self else { return }
                        self.isEngineRunning = false
                        switch reason {
                        case .audioSessionInterrupt, .applicationSuspended:
                            self.engineStateNote = "音频会话中断，恢复播放后自动重连触觉引擎。"
                        case .idleTimeout:
                            self.engineStateNote = nil
                        default:
                            self.engineStateNote = "触觉引擎已暂停，将在下次节拍自动重启。"
                        }
                    }
                }

                engine.resetHandler = { [weak self] in
                    Task { @MainActor [weak self] in
                        guard let self else { return }
                        self.isEngineRunning = false
                        if self.isEnabled {
                            self.startEngineIfNeeded()
                        }
                    }
                }

                self.hapticEngine = engine
            } catch {
                self.engineStateNote = "CoreHaptics 初始化失败：\(error.localizedDescription)"
                return
            }
        }
        startEngineIfNeeded()
        #endif
    }

    private func startEngineIfNeeded() {
        #if canImport(CoreHaptics) && !targetEnvironment(simulator)
        guard supportsHaptics, let engine = hapticEngine, !isEngineRunning else { return }
        do {
            try engine.start()
            isEngineRunning = true
            engineStateNote = nil
        } catch {
            isEngineRunning = false
            engineStateNote = "触觉引擎启动受限：\(error.localizedDescription)"
        }
        #endif
    }

    private func stopEngine() {
        #if canImport(CoreHaptics) && !targetEnvironment(simulator)
        guard isEngineRunning else { return }
        hapticEngine?.stop(completionHandler: nil)
        isEngineRunning = false
        #endif
    }

    private func fireTransient(intensity: Float, sharpness: Float) {
        #if canImport(CoreHaptics) && !targetEnvironment(simulator)
        guard supportsHaptics else { return }
        if hapticEngine == nil {
            prepareEngineIfNeeded()
        } else if !isEngineRunning {
            startEngineIfNeeded()
        }
        guard let engine = hapticEngine, isEngineRunning else { return }

        let intensityParam = CHHapticEventParameter(parameterID: .hapticIntensity, value: min(1.0, max(0.05, intensity)))
        let sharpnessParam = CHHapticEventParameter(parameterID: .hapticSharpness, value: min(1.0, max(0.05, sharpness)))
        let event = CHHapticEvent(
            eventType: .hapticTransient,
            parameters: [intensityParam, sharpnessParam],
            relativeTime: 0
        )

        do {
            let pattern = try CHHapticPattern(events: [event], parameters: [])
            let player = try engine.makePlayer(with: pattern)
            try player.start(atTime: CHHapticTimeImmediate)
        } catch {
            // Engine may have auto-shutdown; retry once on next beat.
            isEngineRunning = false
        }
        #else
        _ = intensity
        _ = sharpness
        #endif
    }

    // MARK: - Background Snapshot Polling

    private func startPollingIfAttached() {
        guard monitorTask == nil, monitoredPlayer != nil else { return }
        monitorTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                if self.isEnabled, let player = self.monitoredPlayer, player.status == .playing {
                    let snapshot = player.currentVisualizerSnapshot()
                    self.processVisualizerSnapshot(snapshot)
                    try? await Task.sleep(nanoseconds: 33_000_000) // ~30 Hz
                } else {
                    self.bassMovingAverage = 0.12
                    self.previousBassEnergy = 0
                    try? await Task.sleep(nanoseconds: 250_000_000)
                }
            }
        }
    }

    private func stopPolling() {
        monitorTask?.cancel()
        monitorTask = nil
    }
}
