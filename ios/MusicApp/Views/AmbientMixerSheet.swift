import MusicCore
import SwiftUI

/// Ambient procedural soundscape mixer (#14) + CoreHaptics beat tactile intensity controls (#13).
struct AmbientMixerSheet: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.dismiss) private var dismiss

    @State private var ambient = AmbientSoundscapeEngine.shared
    @State private var haptics = HapticBeatEngine.shared

    var body: some View {
        NavigationStack {
            ZStack {
                PastelMeshBackground(artworkURL: env.playerService.currentTrack?.artworkURL, artworkOpacity: 0.18)

                ScrollView {
                    VStack(spacing: 16) {
                        ambientMasterCard
                        presetsStrip
                        layersCard
                        hapticBeatCard
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 10)
                    .padding(.bottom, 28)
                }
            }
            .navigationTitle("环境混音与节拍触觉")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                        .fontWeight(.semibold)
                }
            }
            .onAppear {
                haptics.attach(player: env.playerService)
            }
        }
    }

    // MARK: - Ambient Master Control

    private var ambientMasterCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                ZStack {
                    Circle()
                        .fill(ambient.isEnabled ? AppTheme.accentMint.opacity(0.22) : AppTheme.surfaceSubtle)
                        .frame(width: 44, height: 44)
                    Image(systemName: ambient.isEnabled ? "waveform.circle.fill" : "waveform.circle")
                        .font(.system(size: 22, weight: .semibold))
                        .foregroundStyle(ambient.isEnabled ? AppTheme.accentMint : AppTheme.textSecondary)
                }

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text("实时程序化环境音")
                            .font(.headline)
                            .foregroundStyle(AppTheme.textPrimary)
                        if ambient.isEnabled {
                            GlassBadge(text: "\(ambient.activeLayerCount) 层混音中", tint: AppTheme.accentMint)
                        }
                    }
                    Text("纯 DSP 实时合成 · 零音频包体积 · 与音乐同步混播")
                        .font(.caption)
                        .foregroundStyle(AppTheme.textSecondary)
                }

                Spacer()

                Toggle("", isOn: Binding(
                    get: { ambient.isEnabled },
                    set: { ambient.isEnabled = $0 }
                ))
                .labelsHidden()
                .tint(AppTheme.accentMint)
            }

            HStack(spacing: 12) {
                Image(systemName: "speaker.wave.1.fill")
                    .font(.caption)
                    .foregroundStyle(AppTheme.textSecondary)

                Slider(
                    value: Binding(
                        get: { ambient.masterVolume },
                        set: { ambient.masterVolume = $0 }
                    ),
                    in: 0...1
                )
                .tint(AppTheme.accentMint)

                Text("\(Int((ambient.masterVolume * 100).rounded()))%")
                    .font(.caption.monospacedDigit().weight(.semibold))
                    .foregroundStyle(AppTheme.textSecondary)
                    .frame(width: 38, alignment: .trailing)
            }

            if let error = ambient.lastErrorMessage {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(AppTheme.accentRose)
            }
        }
        .padding(16)
        .glassCard(cornerRadius: 22)
    }

    // MARK: - Curated Mix Presets

    private var presetsStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                ForEach(AmbientSoundPreset.builtIn) { preset in
                    Button {
                        ambient.applyPreset(preset)
                    } label: {
                        Label(preset.name, systemImage: preset.icon)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(AppTheme.textPrimary)
                            .padding(.horizontal, 13)
                            .padding(.vertical, 8)
                            .background(AppTheme.surfacePill, in: Capsule())
                            .overlay(Capsule().strokeBorder(AppTheme.borderHairline, lineWidth: 0.7))
                    }
                    .buttonStyle(TactileScaleButtonStyle())
                }

                Button {
                    ambient.resetAllLayers()
                } label: {
                    Label("清空", systemImage: "arrow.counterclockwise")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(AppTheme.textSecondary)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(AppTheme.surfaceSubtle, in: Capsule())
                }
                .buttonStyle(TactileScaleButtonStyle())
            }
            .padding(.horizontal, 2)
        }
    }

    // MARK: - 5 Ambient Soundscape Layers

    private var layersCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("环境声景层")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(AppTheme.textSecondary)

            ForEach(AmbientSoundLayer.allCases) { layer in
                let vol = ambient.volume(for: layer)
                let isActive = ambient.isEnabled && vol > 0.01
                let tint = tintColor(for: layer)

                VStack(spacing: 8) {
                    HStack(spacing: 11) {
                        Button {
                            ambient.toggleLayer(layer)
                        } label: {
                            ZStack {
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .fill(isActive ? tint.opacity(0.20) : AppTheme.surfaceSubtle)
                                    .frame(width: 38, height: 38)
                                Image(systemName: layer.systemImage)
                                    .font(.system(size: 16, weight: .semibold))
                                    .foregroundStyle(isActive ? tint : AppTheme.textSecondary)
                            }
                        }
                        .buttonStyle(.plain)

                        VStack(alignment: .leading, spacing: 1) {
                            Text(layer.displayName)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(AppTheme.textPrimary)
                            Text(layer.subtitle)
                                .font(.caption2)
                                .foregroundStyle(AppTheme.textSecondary)
                                .lineLimit(1)
                        }

                        Spacer()

                        Text("\(Int((vol * 100).rounded()))%")
                            .font(.caption.monospacedDigit().weight(.semibold))
                            .foregroundStyle(isActive ? tint : AppTheme.textTertiary)
                            .frame(width: 38, alignment: .trailing)
                    }

                    Slider(
                        value: Binding(
                            get: { ambient.volume(for: layer) },
                            set: { ambient.setVolume($0, for: layer) }
                        ),
                        in: 0...1
                    )
                    .tint(tint)
                }

                if layer != AmbientSoundLayer.allCases.last {
                    Divider()
                        .opacity(0.35)
                }
            }
        }
        .padding(16)
        .glassCard(cornerRadius: 22)
    }

    // MARK: - CoreHaptics Beat Tactile Card (#13)

    private var hapticBeatCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                ZStack {
                    Circle()
                        .fill(haptics.isEnabled ? AppTheme.accentPrimary.opacity(0.22) : AppTheme.surfaceSubtle)
                        .frame(width: 44, height: 44)
                    Image(systemName: "iphone.radiowaves.left.and.right")
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(haptics.isEnabled ? AppTheme.accentPrimary : AppTheme.textSecondary)
                }

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text("低频节拍触觉反馈")
                            .font(.headline)
                            .foregroundStyle(AppTheme.textPrimary)
                        GlassBadge(
                            text: haptics.supportsHaptics ? "CoreHaptics" : "静默降级",
                            tint: haptics.supportsHaptics ? AppTheme.accentPrimary : AppTheme.textTertiary
                        )
                    }
                    Text(haptics.statusDescription)
                        .font(.caption)
                        .foregroundStyle(AppTheme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer()

                Toggle("", isOn: Binding(
                    get: { haptics.isEnabled },
                    set: { enabled in
                        haptics.attach(player: env.playerService)
                        haptics.isEnabled = enabled
                        if enabled {
                            haptics.triggerPreviewPulse()
                        }
                    }
                ))
                .labelsHidden()
                .tint(AppTheme.accentPrimary)
            }

            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("震感强度")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(AppTheme.textSecondary)
                    Spacer()
                    Text("\(Int((haptics.intensity * 100).rounded()))%")
                        .font(.caption.monospacedDigit().weight(.semibold))
                        .foregroundStyle(AppTheme.accentPrimary)
                }

                Slider(
                    value: Binding(
                        get: { haptics.intensity },
                        set: { haptics.intensity = $0 }
                    ),
                    in: 0...1,
                    onEditingChanged: { editing in
                        if !editing && haptics.isEnabled {
                            haptics.triggerPreviewPulse()
                        }
                    }
                )
                .tint(AppTheme.accentPrimary)
            }

            HStack(spacing: 10) {
                Picker("灵敏度", selection: Binding(
                    get: { haptics.sensitivity },
                    set: { haptics.sensitivity = $0 }
                )) {
                    ForEach(HapticBeatSensitivity.allCases) { mode in
                        Text(mode.displayName).tag(mode)
                    }
                }
                .pickerStyle(.segmented)

                Button {
                    haptics.triggerPreviewPulse()
                } label: {
                    Label("试震", systemImage: "bolt.heart.fill")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(AppTheme.primaryGradient, in: Capsule())
                }
                .buttonStyle(TactileScaleButtonStyle())
            }
        }
        .padding(16)
        .glassCard(cornerRadius: 22)
    }

    private func tintColor(for layer: AmbientSoundLayer) -> Color {
        switch layer {
        case .rain: return AppTheme.accentSecondary
        case .vinylCrackle: return AppTheme.accentLavender
        case .fireplace: return Color(red: 0.96, green: 0.52, blue: 0.26)
        case .oceanWaves: return AppTheme.accentMint
        case .cafeBrown: return Color(red: 0.82, green: 0.62, blue: 0.36)
        }
    }
}
