import MusicCore
import SwiftUI
import UIKit

/// Non-observable mutable frame state holder so 120Hz `TimelineView` updates stay free of SwiftUI state-mutation warnings.
@MainActor
private final class MetalShaderFrameTracker {
    private var previousUniforms: MetalAudioShaderUniforms?
    private var lastTimestamp: TimeInterval?
    private var accumulatedTime: Double = 0

    func step(
        date: Date,
        bands: [Float],
        isAnimating: Bool,
        smoothing: Float = 0.28
    ) -> (elapsed: Float, uniforms: MetalAudioShaderUniforms) {
        let now = date.timeIntervalSinceReferenceDate
        if let last = lastTimestamp, isAnimating {
            let dt = min(max(now - last, 0), 0.1)
            accumulatedTime = (accumulatedTime + dt).truncatingRemainder(dividingBy: 3600.0)
        }
        lastTimestamp = now

        let next = MetalAudioShaderUniforms.compute(
            from: bands,
            previous: previousUniforms,
            smoothing: smoothing
        )
        previousUniforms = next
        return (Float(accumulatedTime), next)
    }

    func reset() {
        previousUniforms = nil
        lastTimestamp = nil
        accumulatedTime = 0
    }
}

/// Real-time Apple Metal 120Hz audio-reactive shader canvas driven by `AudioPlayerService`.
struct MetalAudioVisualizerStageView: View {
    let player: AudioPlayerService
    let isSceneActive: Bool
    var primaryColor: Color = AppSkinTheme.aurora.primaryColor
    var secondaryColor: Color = AppSkinTheme.aurora.secondaryColor
    var presetOverride: MetalVisualizerPreset? = nil
    var intensityOverride: Double? = nil
    var simulateAudioWhenPaused: Bool = false
    var store: MetalVisualizerStore = .shared

    @State private var isLowPowerMode = ProcessInfo.processInfo.isLowPowerModeEnabled
    @State private var tracker = MetalShaderFrameTracker()

    private var activePreset: MetalVisualizerPreset {
        presetOverride ?? store.preset
    }

    private var effectiveIntensity: Double {
        let raw = intensityOverride ?? store.intensity
        return min(MetalVisualizerStore.maxIntensity, max(MetalVisualizerStore.minIntensity, raw))
    }

    private var isPlaying: Bool {
        player.status == .playing
    }

    private var shouldAnimate: Bool {
        guard activePreset.isActive, isSceneActive else { return false }
        return isPlaying || simulateAudioWhenPaused
    }

    private var frameInterval: TimeInterval {
        store.effectiveFrameInterval(isLowPowerMode: isLowPowerMode)
    }

    var body: some View {
        if activePreset.isActive {
            TimelineView(.animation(minimumInterval: frameInterval, paused: !shouldAnimate)) { timeline in
                let rawBands = sampleSpectrumBands(at: timeline.date)
                let frame = tracker.step(
                    date: timeline.date,
                    bands: rawBands,
                    isAnimating: shouldAnimate
                )

                GeometryReader { proxy in
                    let size = proxy.size
                    Rectangle()
                        .fill(Color.black)
                        .colorEffect(
                            shader(
                                for: activePreset,
                                size: size,
                                elapsed: frame.elapsed,
                                uniforms: frame.uniforms
                            )
                        )
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: .NSProcessInfoPowerStateDidChange)) { _ in
                isLowPowerMode = ProcessInfo.processInfo.isLowPowerModeEnabled
            }
            .onChange(of: activePreset) { _, _ in
                tracker.reset()
            }
        }
    }

    private func sampleSpectrumBands(at date: Date) -> [Float] {
        if isPlaying {
            let live = player.currentSpectrumBands(count: 24)
            if live.contains(where: { $0 > 0.001 }) {
                return live
            }
            // Gentle fallback motion when spectrum tap is warming up or silent passage plays.
            return syntheticAmbientBands(at: date, energyScale: 0.22)
        }
        if simulateAudioWhenPaused {
            return syntheticAmbientBands(at: date, energyScale: 0.72)
        }
        return Array(repeating: 0, count: 24)
    }

    private func syntheticAmbientBands(at date: Date, energyScale: Float) -> [Float] {
        let t = Float(date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 600.0))
        let beat = pow(max(0, sin(t * 3.14159)), 4.0)
        return (0..<24).map { idx in
            let norm = Float(idx) / 23.0
            let lowWeight = max(0, 1.0 - norm * 1.4) * (0.45 + 0.55 * beat)
            let midWave = (sin(t * 2.1 + Float(idx) * 0.45) * 0.5 + 0.5) * (1.0 - abs(norm - 0.45) * 1.4)
            let highSparkle = (sin(t * 5.3 + Float(idx) * 1.1) * 0.5 + 0.5) * norm * 0.55
            return min(1.0, max(0.0, (lowWeight + max(0, midWave) * 0.65 + highSparkle) * energyScale))
        }
    }

    private func shader(
        for preset: MetalVisualizerPreset,
        size: CGSize,
        elapsed: Float,
        uniforms: MetalAudioShaderUniforms
    ) -> Shader {
        let width = Float(max(1.0, size.width))
        let height = Float(max(1.0, size.height))
        let intensityFloat = Float(effectiveIntensity)

        switch preset {
        case .off, .fluidAurora:
            return ShaderLibrary.fluidAurora(
                .float2(width, height),
                .float(elapsed),
                .float(uniforms.bassEnergy),
                .float(uniforms.midEnergy),
                .float(uniforms.trebleEnergy),
                .float(intensityFloat),
                .color(primaryColor),
                .color(secondaryColor)
            )
        case .blackHoleNebula:
            return ShaderLibrary.blackHoleNebula(
                .float2(width, height),
                .float(elapsed),
                .float(uniforms.bassEnergy),
                .float(uniforms.midEnergy),
                .float(uniforms.trebleEnergy),
                .float(intensityFloat),
                .color(primaryColor),
                .color(secondaryColor)
            )
        case .spectrumTerrain:
            return ShaderLibrary.spectrumTerrain(
                .float2(width, height),
                .float(elapsed),
                .float(uniforms.bassEnergy),
                .float(uniforms.midEnergy),
                .float(uniforms.trebleEnergy),
                .float(intensityFloat),
                .float4(uniforms.band0, uniforms.band1, uniforms.band2, uniforms.band3),
                .float4(uniforms.band4, uniforms.band5, uniforms.band6, uniforms.band7),
                .color(primaryColor),
                .color(secondaryColor)
            )
        case .bokehRain:
            return ShaderLibrary.bokehRain(
                .float2(width, height),
                .float(elapsed),
                .float(uniforms.bassEnergy),
                .float(uniforms.midEnergy),
                .float(uniforms.trebleEnergy),
                .float(intensityFloat),
                .color(primaryColor),
                .color(secondaryColor)
            )
        }
    }
}

// MARK: - Full-Screen Immersive Metal Showroom Stage (TV / AirPlay / Showcase)

struct MetalVisualizerFullScreenStage: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.dismiss) private var dismiss

    var store: MetalVisualizerStore = .shared

    @State private var showControls = true
    @State private var isLowPowerMode = ProcessInfo.processInfo.isLowPowerModeEnabled
    @State private var fallbackPreset: MetalVisualizerPreset = .fluidAurora

    private var activePreset: MetalVisualizerPreset {
        store.preset.isActive ? store.preset : fallbackPreset
    }

    private var primaryColor: Color {
        if env.dynamicArtworkThemeEnabled, let palette = env.artworkPaletteStore.activePalette {
            return palette.primary.swiftUIColor
        }
        return env.skinTheme.primaryColor
    }

    private var secondaryColor: Color {
        if env.dynamicArtworkThemeEnabled, let palette = env.artworkPaletteStore.activePalette {
            return palette.secondary.swiftUIColor
        }
        return env.skinTheme.secondaryColor
    }

    private var targetFPSLabel: String {
        let fps = store.effectiveTargetFPS(isLowPowerMode: isLowPowerMode)
        if isLowPowerMode && store.throttleInLowPowerMode {
            return "Metal \(fps)Hz 省电"
        }
        return fps == 120 ? "Metal 120Hz ProMotion" : "Metal \(fps)Hz"
    }

    var body: some View {
        let player = env.playerService
        let track = player.currentTrack

        ZStack {
            MetalAudioVisualizerStageView(
                player: player,
                isSceneActive: env.isSceneActive,
                primaryColor: primaryColor,
                secondaryColor: secondaryColor,
                presetOverride: activePreset,
                simulateAudioWhenPaused: true,
                store: store
            )
            .ignoresSafeArea()
            .contentShape(Rectangle())
            .onTapGesture {
                withAnimation(.easeInOut(duration: 0.25)) {
                    showControls.toggle()
                }
            }

            if showControls {
                VStack(spacing: 0) {
                    topOverlayBar
                    Spacer()
                    bottomControlDeck(player: player, track: track)
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 16)
                .transition(.opacity)
            }
        }
        .background(Color.black)
        .statusBarHidden(true)
        .persistentSystemOverlays(.hidden)
        .onAppear {
            if !env.spectrumVisualizerEnabled {
                env.spectrumVisualizerEnabled = true
            }
            if store.preset.isActive {
                fallbackPreset = store.preset
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSProcessInfoPowerStateDidChange)) { _ in
            isLowPowerMode = ProcessInfo.processInfo.isLowPowerModeEnabled
        }
    }

    private var topOverlayBar: some View {
        HStack(spacing: 12) {
            HStack(spacing: 6) {
                Image(systemName: "sparkles")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(primaryColor)
                Text(targetFPSLabel)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.92))
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(.ultraThinMaterial, in: Capsule())
            .overlay(Capsule().strokeBorder(.white.opacity(0.18), lineWidth: 0.8))

            Spacer()

            Button {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                dismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 36, height: 36)
                    .background(.ultraThinMaterial, in: Circle())
                    .overlay(Circle().strokeBorder(.white.opacity(0.22), lineWidth: 0.8))
            }
            .buttonStyle(TactileScaleButtonStyle(pressedScale: 0.92))
            .accessibilityLabel("关闭沉浸式视觉舞台")
        }
    }

    private func bottomControlDeck(player: AudioPlayerService, track: Track?) -> some View {
        VStack(spacing: 14) {
            HStack(spacing: 12) {
                ArtworkView(
                    url: track?.artworkURL,
                    seed: track?.title ?? "Metal Stage",
                    cornerRadius: 10,
                    icon: "music.note",
                    iconSize: 16,
                    maxPixelSize: 120
                )
                .frame(width: 44, height: 44)

                VStack(alignment: .leading, spacing: 2) {
                    Text(track?.title ?? "未在播放")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    Text(track?.artist ?? activePreset.displayName)
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.72))
                        .lineLimit(1)
                }

                Spacer(minLength: 8)

                HStack(spacing: 10) {
                    Button {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        player.previous()
                    } label: {
                        Image(systemName: "backward.fill")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.9))
                            .frame(width: 34, height: 34)
                    }
                    .buttonStyle(TactileScaleButtonStyle(pressedScale: 0.9))
                    .accessibilityLabel("上一首")

                    Button {
                        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                        player.togglePlayPause()
                    } label: {
                        Image(systemName: player.status == .playing ? "pause.fill" : "play.fill")
                            .font(.system(size: 16, weight: .bold))
                            .foregroundStyle(.black)
                            .frame(width: 40, height: 40)
                            .background(.white, in: Circle())
                    }
                    .buttonStyle(TactileScaleButtonStyle(pressedScale: 0.92))
                    .accessibilityLabel(player.status == .playing ? "暂停" : "播放")

                    Button {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        player.next()
                    } label: {
                        Image(systemName: "forward.fill")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.9))
                            .frame(width: 34, height: 34)
                    }
                    .buttonStyle(TactileScaleButtonStyle(pressedScale: 0.9))
                    .accessibilityLabel("下一首")
                }
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(MetalVisualizerPreset.visualPresets) { preset in
                        let isSelected = activePreset == preset
                        Button {
                            withAnimation(.spring(response: 0.3, dampingFraction: 0.82)) {
                                fallbackPreset = preset
                                store.preset = preset
                            }
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: preset.systemImage)
                                    .font(.caption.weight(.semibold))
                                Text(preset.displayName)
                                    .font(.caption.weight(isSelected ? .bold : .medium))
                            }
                            .foregroundStyle(isSelected ? .white : .white.opacity(0.76))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .background(
                                Capsule().fill(
                                    isSelected
                                        ? AnyShapeStyle(
                                            LinearGradient(
                                                colors: [primaryColor.opacity(0.85), secondaryColor.opacity(0.85)],
                                                startPoint: .leading,
                                                endPoint: .trailing
                                            )
                                        )
                                        : AnyShapeStyle(.white.opacity(0.12))
                                )
                            )
                            .overlay(
                                Capsule().strokeBorder(
                                    isSelected ? .white.opacity(0.45) : .white.opacity(0.14),
                                    lineWidth: 0.8
                                )
                            )
                        }
                        .buttonStyle(TactileScaleButtonStyle(pressedScale: 0.95))
                    }
                }
            }
        }
        .padding(16)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .strokeBorder(.white.opacity(0.18), lineWidth: 0.8)
        )
        .environment(\.colorScheme, .dark)
    }
}
