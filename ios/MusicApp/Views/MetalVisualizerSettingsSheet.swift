import MusicCore
import SwiftUI
import UIKit

/// Control sheet for selecting native Apple Metal 120Hz audio shader presets, intensity, and power/display options.
struct MetalVisualizerSettingsSheet: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.dismiss) private var dismiss

    var store: MetalVisualizerStore = .shared

    @State private var showFullScreenStage = false
    @State private var isLowPowerMode = ProcessInfo.processInfo.isLowPowerModeEnabled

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

    private var previewPreset: MetalVisualizerPreset {
        store.preset.isActive ? store.preset : .fluidAurora
    }

    private var effectiveFPS: Int {
        store.effectiveTargetFPS(isLowPowerMode: isLowPowerMode)
    }

    private let presetColumns = [
        GridItem(.flexible(), spacing: 10),
        GridItem(.flexible(), spacing: 10)
    ]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 18) {
                    livePreviewCard
                    fullScreenStageButton
                    presetSelectorCard
                    intensityControlCard
                    performanceAndDisplayCard
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 14)
            }
            .background(AppTheme.canvasTop.ignoresSafeArea())
            .navigationTitle("Metal 120Hz 视觉舞台")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") {
                        dismiss()
                    }
                    .fontWeight(.semibold)
                }
            }
        }
        .fullScreenCover(isPresented: $showFullScreenStage) {
            MetalVisualizerFullScreenStage(store: store)
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSProcessInfoPowerStateDidChange)) { _ in
            isLowPowerMode = ProcessInfo.processInfo.isLowPowerModeEnabled
        }
    }

    // MARK: - Live Interactive Preview

    private var livePreviewCard: some View {
        ZStack(alignment: .bottomLeading) {
            MetalAudioVisualizerStageView(
                player: env.playerService,
                isSceneActive: env.isSceneActive,
                primaryColor: primaryColor,
                secondaryColor: secondaryColor,
                presetOverride: previewPreset,
                simulateAudioWhenPaused: true,
                store: store
            )
            .frame(height: 196)
            .overlay(
                LinearGradient(
                    colors: [.clear, .black.opacity(0.55)],
                    startPoint: .center,
                    endPoint: .bottom
                )
            )
            .opacity(store.preset.isActive ? 1.0 : 0.42)

            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    Label(
                        store.preset.isActive ? store.preset.displayName : "已关闭（预览：\(previewPreset.displayName)）",
                        systemImage: previewPreset.systemImage
                    )
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(.ultraThinMaterial, in: Capsule())

                    Spacer()

                    Text("\(effectiveFPS)Hz")
                        .font(.caption2.monospacedDigit().weight(.bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 5)
                        .background(
                            Capsule().fill(
                                effectiveFPS == 120
                                    ? primaryColor.opacity(0.82)
                                    : Color.white.opacity(0.22)
                            )
                        )
                }

                Text(store.preset.isActive ? store.preset.subtitle : "选择下方任一着色器即可实时驱动 120Hz 原生 Metal 渲染")
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.86))
                    .lineLimit(2)
            }
            .padding(14)
        }
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(AppTheme.borderHairline, lineWidth: 1)
        )
        .shadow(color: primaryColor.opacity(0.18), radius: 14, y: 6)
        .contentShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .onTapGesture {
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            showFullScreenStage = true
        }
    }

    private var fullScreenStageButton: some View {
        Button {
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            if !store.preset.isActive {
                store.preset = .fluidAurora
            }
            if !env.spectrumVisualizerEnabled {
                env.spectrumVisualizerEnabled = true
            }
            showFullScreenStage = true
        } label: {
            HStack(spacing: 10) {
                Image(systemName: "arrow.up.left.and.arrow.down.right")
                    .font(.subheadline.weight(.bold))
                Text("进入全屏沉浸舞台")
                    .font(.subheadline.weight(.bold))
                Spacer()
                Text("TV / AirPlay 展厅")
                    .font(.caption.weight(.medium))
                    .opacity(0.86)
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
            .background(
                LinearGradient(
                    colors: [primaryColor, secondaryColor],
                    startPoint: .leading,
                    endPoint: .trailing
                ),
                in: RoundedRectangle(cornerRadius: 16, style: .continuous)
            )
            .shadow(color: primaryColor.opacity(0.26), radius: 10, y: 4)
        }
        .buttonStyle(TactileScaleButtonStyle(pressedScale: 0.97))
    }

    // MARK: - Preset Grid

    private var presetSelectorCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("原生着色器预设")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(AppTheme.textPrimary)
                Spacer()
                Button {
                    withAnimation(.spring(response: 0.28, dampingFraction: 0.85)) {
                        store.preset = .off
                    }
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: MetalVisualizerPreset.off.systemImage)
                            .font(.caption.weight(.semibold))
                        Text(MetalVisualizerPreset.off.displayName)
                            .font(.caption.weight(.semibold))
                    }
                    .foregroundStyle(store.preset == .off ? primaryColor : AppTheme.textSecondary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(
                        Capsule().fill(
                            store.preset == .off ? primaryColor.opacity(0.16) : AppTheme.surfaceSubtle
                        )
                    )
                    .overlay(
                        Capsule().strokeBorder(
                            store.preset == .off ? primaryColor.opacity(0.75) : AppTheme.borderHairline,
                            lineWidth: 0.9
                        )
                    )
                }
                .buttonStyle(TactileScaleButtonStyle(pressedScale: 0.94))
            }

            LazyVGrid(columns: presetColumns, spacing: 10) {
                ForEach(MetalVisualizerPreset.visualPresets) { preset in
                    let isSelected = store.preset == preset
                    Button {
                        withAnimation(.spring(response: 0.3, dampingFraction: 0.82)) {
                            store.preset = preset
                        }
                        if !env.spectrumVisualizerEnabled {
                            env.spectrumVisualizerEnabled = true
                        }
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    } label: {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Image(systemName: preset.systemImage)
                                    .font(.system(size: 16, weight: .semibold))
                                    .foregroundStyle(
                                        isSelected
                                            ? AnyShapeStyle(
                                                LinearGradient(
                                                    colors: [primaryColor, secondaryColor],
                                                    startPoint: .topLeading,
                                                    endPoint: .bottomTrailing
                                                )
                                            )
                                            : AnyShapeStyle(AppTheme.textSecondary)
                                    )
                                Spacer()
                                if isSelected {
                                    Image(systemName: "checkmark.circle.fill")
                                        .font(.system(size: 15, weight: .semibold))
                                        .foregroundStyle(primaryColor)
                                }
                            }

                            Text(preset.displayName)
                                .font(.subheadline.weight(isSelected ? .bold : .semibold))
                                .foregroundStyle(AppTheme.textPrimary)
                                .lineLimit(1)

                            Text(preset.subtitle)
                                .font(.caption2)
                                .foregroundStyle(AppTheme.textSecondary)
                                .lineLimit(2)
                                .multilineTextAlignment(.leading)
                        }
                        .frame(maxWidth: .infinity, minHeight: 92, alignment: .topLeading)
                        .padding(12)
                        .background(
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .fill(isSelected ? primaryColor.opacity(0.14) : AppTheme.surfaceSubtle)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .strokeBorder(
                                    isSelected ? primaryColor.opacity(0.85) : AppTheme.borderHairline,
                                    lineWidth: isSelected ? 1.4 : 0.8
                                )
                        )
                    }
                    .buttonStyle(TactileScaleButtonStyle(pressedScale: 0.96))
                }
            }
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(AppTheme.surfacePill)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(AppTheme.borderHairline, lineWidth: 0.8)
        )
    }

    // MARK: - Intensity Control

    private var intensityControlCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("律动响应强度", systemImage: "dial.medium.fill")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(AppTheme.textPrimary)
                Spacer()
                Text("\(Int((store.intensity * 100).rounded()))%")
                    .font(.subheadline.monospacedDigit().weight(.bold))
                    .foregroundStyle(primaryColor)
            }

            Slider(
                value: Binding(
                    get: { store.intensity },
                    set: { store.intensity = $0 }
                ),
                in: MetalVisualizerStore.minIntensity...MetalVisualizerStore.maxIntensity,
                step: 0.05
            )
            .tint(primaryColor)

            HStack {
                Text("柔和 25%")
                Spacer()
                Text("标准 100%")
                Spacer()
                Text("爆发 150%")
            }
            .font(.caption2)
            .foregroundStyle(AppTheme.textSecondary)
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(AppTheme.surfacePill)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(AppTheme.borderHairline, lineWidth: 0.8)
        )
    }

    // MARK: - Performance & Surface Toggles

    private var performanceAndDisplayCard: some View {
        VStack(spacing: 0) {
            toggleRow(
                title: "120Hz ProMotion 高帧率",
                subtitle: "在支持 ProMotion 的设备上以 120fps 驱动 Metal 着色器",
                icon: "gauge.with.needle.fill",
                isOn: Binding(
                    get: { store.prefer120HzProMotion },
                    set: { store.prefer120HzProMotion = $0 }
                )
            )
            Divider().padding(.leading, 40)
            toggleRow(
                title: "低电量模式自动限帧",
                subtitle: isLowPowerMode ? "当前处于低电量模式，已自动降至 30Hz" : "低电量模式下自动降为 30Hz 以延长续航",
                icon: "battery.25percent",
                isOn: Binding(
                    get: { store.throttleInLowPowerMode },
                    set: { store.throttleInLowPowerMode = $0 }
                )
            )
            Divider().padding(.leading, 40)
            toggleRow(
                title: "正在播放页面背景舞台",
                subtitle: "在 NowPlaying 播放页实时叠加 Metal 音频律动背景",
                icon: "play.rectangle.fill",
                isOn: Binding(
                    get: { store.enableInNowPlayingBackdrop },
                    set: { store.enableInNowPlayingBackdrop = $0 }
                )
            )
            Divider().padding(.leading, 40)
            toggleRow(
                title: "床头时钟模式背景舞台",
                subtitle: "在床头黑胶时钟界面启用柔和 Metal 动态背景",
                icon: "bed.double.fill",
                isOn: Binding(
                    get: { store.enableInBedsideMode },
                    set: { store.enableInBedsideMode = $0 }
                )
            )
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(AppTheme.surfacePill)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(AppTheme.borderHairline, lineWidth: 0.8)
        )
    }

    private func toggleRow(
        title: String,
        subtitle: String,
        icon: String,
        isOn: Binding<Bool>
    ) -> some View {
        Toggle(isOn: isOn) {
            HStack(alignment: .center, spacing: 12) {
                Image(systemName: icon)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(primaryColor)
                    .frame(width: 24)

                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(AppTheme.textPrimary)
                    Text(subtitle)
                        .font(.caption2)
                        .foregroundStyle(AppTheme.textSecondary)
                }
            }
        }
        .tint(primaryColor)
        .padding(.vertical, 10)
    }
}
