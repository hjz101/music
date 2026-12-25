import Foundation
import Testing
@testable import MusicCore

@Suite("BatchX Apple Metal 120Hz Audio Visualizer Engine")
struct BatchX_MetalVisualizerTests {

    private func makeIsolatedDefaults() -> (UserDefaults, String) {
        let suiteName = "com.hjz101.music.tests.metalVisualizer.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        return (defaults, suiteName)
    }

    @Test("Empty input is safe: returns zero without previous and decays smoothly from previous")
    func emptyInputSafetyAndDecay() {
        let first = MetalAudioShaderUniforms.compute(from: [], previous: nil)
        #expect(first == .zero)
        #expect(first.compressedBands == Array(repeating: Float(0), count: 8))

        let hot = MetalAudioShaderUniforms(
            bassEnergy: 0.8,
            midEnergy: 0.6,
            trebleEnergy: 0.4,
            peakPulse: 0.9,
            band0: 0.8,
            band1: 0.8,
            band2: 0.6,
            band3: 0.6,
            band4: 0.6,
            band5: 0.4,
            band6: 0.4,
            band7: 0.4
        )
        let decayed = MetalAudioShaderUniforms.compute(from: [], previous: hot, smoothing: 0.25)
        #expect(decayed.bassEnergy > 0 && decayed.bassEnergy < hot.bassEnergy)
        #expect(decayed.midEnergy > 0 && decayed.midEnergy < hot.midEnergy)
        #expect(decayed.trebleEnergy > 0 && decayed.trebleEnergy < hot.trebleEnergy)
        #expect(decayed.peakPulse > 0 && decayed.peakPulse < hot.peakPulse)
        for band in decayed.compressedBands {
            #expect(band >= 0 && band <= 1)
        }
    }

    @Test("Band energy splitting accurately isolates bass, mid, and treble regions across 24 spectrum bands")
    func bandEnergySplitting() {
        // 24 bands -> 8 compressed bands of 3 bins each:
        // bass: indices 0..5 (bands 0..1), mid: indices 6..14 (bands 2..4), treble: indices 15..23 (bands 5..7)
        var bassOnly = Array(repeating: Float(0), count: 24)
        for i in 0..<6 { bassOnly[i] = 0.9 }
        let bassUniforms = MetalAudioShaderUniforms.compute(from: bassOnly, previous: nil)
        #expect(abs(bassUniforms.bassEnergy - 0.9) < 0.0001)
        #expect(bassUniforms.midEnergy == 0)
        #expect(bassUniforms.trebleEnergy == 0)
        #expect(abs(bassUniforms.band0 - 0.9) < 0.0001)
        #expect(abs(bassUniforms.band1 - 0.9) < 0.0001)
        #expect(bassUniforms.band2 == 0)
        #expect(bassUniforms.peakPulse >= 0.89)

        var midOnly = Array(repeating: Float(0), count: 24)
        for i in 6..<15 { midOnly[i] = 0.7 }
        let midUniforms = MetalAudioShaderUniforms.compute(from: midOnly, previous: nil)
        #expect(midUniforms.bassEnergy == 0)
        #expect(abs(midUniforms.midEnergy - 0.7) < 0.0001)
        #expect(midUniforms.trebleEnergy == 0)

        var trebleOnly = Array(repeating: Float(0), count: 24)
        for i in 15..<24 { trebleOnly[i] = 0.8 }
        let trebleUniforms = MetalAudioShaderUniforms.compute(from: trebleOnly, previous: nil)
        #expect(trebleUniforms.bassEnergy == 0)
        #expect(trebleUniforms.midEnergy == 0)
        #expect(abs(trebleUniforms.trebleEnergy - 0.8) < 0.0001)
        #expect(abs(trebleUniforms.band7 - 0.8) < 0.0001)
    }

    @Test("Attack smoothing responds faster to rising energy than decay smoothing responds to falling energy")
    func attackDecayAsymmetry() {
        let midBaseline = MetalAudioShaderUniforms.compute(
            from: Array(repeating: Float(0.5), count: 24),
            previous: nil
        )
        let rising = MetalAudioShaderUniforms.compute(
            from: Array(repeating: Float(1.0), count: 24),
            previous: midBaseline,
            smoothing: 0.28
        )
        let falling = MetalAudioShaderUniforms.compute(
            from: Array(repeating: Float(0.0), count: 24),
            previous: midBaseline,
            smoothing: 0.28
        )

        let attackDelta = rising.bassEnergy - midBaseline.bassEnergy
        let decayDelta = midBaseline.bassEnergy - falling.bassEnergy
        #expect(attackDelta > decayDelta)
        #expect(rising.bassEnergy < 1.0 && rising.bassEnergy > 0.5)
        #expect(falling.bassEnergy > 0.0 && falling.bassEnergy < 0.5)
    }

    @Test("Out-of-range, NaN, infinite, and short band arrays clamp cleanly into 0...1")
    func clampingAndShortInputSafety() {
        let dirty8: [Float] = [-2.5, 4.2, .nan, .infinity, -.infinity, 0.5, 1.8, -0.1]
        let uniforms8 = MetalAudioShaderUniforms.compute(from: dirty8, previous: nil)
        let allValues = [
            uniforms8.bassEnergy,
            uniforms8.midEnergy,
            uniforms8.trebleEnergy,
            uniforms8.peakPulse
        ] + uniforms8.compressedBands

        for v in allValues {
            #expect(v.isFinite)
            #expect(v >= 0.0 && v <= 1.0)
        }
        #expect(uniforms8.band0 == 0.0)
        #expect(uniforms8.band1 == 1.0)
        #expect(uniforms8.band2 == 0.0)
        #expect(uniforms8.band3 == 0.0)
        #expect(uniforms8.band5 == 0.5)
        #expect(uniforms8.band6 == 1.0)

        let shortDirty: [Float] = [-1.0, 2.5, 0.4]
        let shortUniforms = MetalAudioShaderUniforms.compute(from: shortDirty, previous: nil)
        for v in shortUniforms.compressedBands {
            #expect(v.isFinite && v >= 0.0 && v <= 1.0)
        }
        #expect(shortUniforms.band0 == 0.0)
        #expect(shortUniforms.band3 == 1.0)
        #expect(abs(shortUniforms.band7 - 0.4) < 0.0001)
    }

    @Test("MetalVisualizerStore persists all settings and clamps intensity bounds")
    @MainActor
    func storePersistenceAndClamping() {
        let (defaults, suiteName) = makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = MetalVisualizerStore(userDefaults: defaults)
        #expect(store.preset == .off)
        #expect(store.intensity == 1.0)
        #expect(store.prefer120HzProMotion == true)
        #expect(store.throttleInLowPowerMode == true)
        #expect(store.enableInNowPlayingBackdrop == true)
        #expect(store.enableInBedsideMode == true)

        store.preset = .blackHoleNebula
        store.intensity = 1.35
        store.prefer120HzProMotion = false
        store.throttleInLowPowerMode = false
        store.enableInNowPlayingBackdrop = false
        store.enableInBedsideMode = false

        let reloaded = MetalVisualizerStore(userDefaults: defaults)
        #expect(reloaded.preset == .blackHoleNebula)
        #expect(abs(reloaded.intensity - 1.35) < 0.0001)
        #expect(reloaded.prefer120HzProMotion == false)
        #expect(reloaded.throttleInLowPowerMode == false)
        #expect(reloaded.enableInNowPlayingBackdrop == false)
        #expect(reloaded.enableInBedsideMode == false)

        // Clamping checks
        reloaded.intensity = 0.01
        #expect(reloaded.intensity == MetalVisualizerStore.minIntensity)
        reloaded.intensity = 9.9
        #expect(reloaded.intensity == MetalVisualizerStore.maxIntensity)
        reloaded.intensity = .nan
        #expect(reloaded.intensity == MetalVisualizerStore.defaultIntensity)
    }

    @Test("effectiveFrameInterval returns 1/120s, 1/60s, and 1/30s according to ProMotion and Low Power settings")
    @MainActor
    func effectiveFrameIntervalModes() {
        let (defaults, suiteName) = makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = MetalVisualizerStore(userDefaults: defaults)

        // Default: 120Hz enabled, Low Power throttle enabled
        #expect(abs(store.effectiveFrameInterval(isLowPowerMode: false) - (1.0 / 120.0)) < 0.00001)
        #expect(store.effectiveTargetFPS(isLowPowerMode: false) == 120)

        // Low Power Mode throttles to 30Hz
        #expect(abs(store.effectiveFrameInterval(isLowPowerMode: true) - (1.0 / 30.0)) < 0.00001)
        #expect(store.effectiveTargetFPS(isLowPowerMode: true) == 30)

        // Disable 120Hz -> 60Hz normal, still 30Hz in Low Power Mode
        store.prefer120HzProMotion = false
        #expect(abs(store.effectiveFrameInterval(isLowPowerMode: false) - (1.0 / 60.0)) < 0.00001)
        #expect(store.effectiveTargetFPS(isLowPowerMode: false) == 60)
        #expect(abs(store.effectiveFrameInterval(isLowPowerMode: true) - (1.0 / 30.0)) < 0.00001)

        // Disable Low Power throttling -> respects 120Hz even when Low Power Mode is active
        store.prefer120HzProMotion = true
        store.throttleInLowPowerMode = false
        #expect(abs(store.effectiveFrameInterval(isLowPowerMode: true) - (1.0 / 120.0)) < 0.00001)
    }

    @Test("Preset metadata exposes exact Chinese display names and 4 active visual presets")
    func presetMetadata() {
        #expect(MetalVisualizerPreset.off.displayName == "关闭")
        #expect(MetalVisualizerPreset.fluidAurora.displayName == "流体液态极光")
        #expect(MetalVisualizerPreset.blackHoleNebula.displayName == "音频黑洞星云")
        #expect(MetalVisualizerPreset.spectrumTerrain.displayName == "3D 地形频谱")
        #expect(MetalVisualizerPreset.bokehRain.displayName == "胶片光斑雨")
        #expect(MetalVisualizerPreset.visualPresets.count == 4)
        #expect(!MetalVisualizerPreset.off.isActive)
        let allActive = MetalVisualizerPreset.visualPresets.allSatisfy(\.isActive)
        #expect(allActive)
    }
}
