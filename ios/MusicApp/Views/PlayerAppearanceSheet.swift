import MusicCore
import SwiftUI

struct PlayerAppearanceSheet: View {
    @Environment(AppEnvironment.self) private var env
    @AppStorage("com.hjz101.music.playerVisualStyle") private var visualStyleRaw: String = PlayerVisualStyle.frostedCover.rawValue
    @AppStorage("com.hjz101.music.visualizerStyle") private var visualizerStyleRaw: String = AudioVisualizerStyle.spectrum.rawValue

    let accentPrimary: Color
    let accentSecondary: Color

    private var activeSkin: PlayerVisualStyle {
        PlayerVisualStyle(rawValue: visualStyleRaw) ?? .frostedCover
    }

    private var activeVisualizer: AudioVisualizerStyle {
        AudioVisualizerStyle(rawValue: visualizerStyleRaw) ?? .spectrum
    }

    private let visualizerColumns = [
        GridItem(.flexible(), spacing: 8),
        GridItem(.flexible(), spacing: 8),
        GridItem(.flexible(), spacing: 8),
        GridItem(.flexible(), spacing: 8)
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("外观与律动")
                        .font(.headline.bold())
                        .foregroundStyle(AppTheme.textPrimary)
                    Text("\(activeSkin.displayName) · \(env.spectrumVisualizerEnabled ? activeVisualizer.displayName : "律动已关闭")")
                        .font(.caption)
                        .foregroundStyle(AppTheme.textSecondary)
                }

                Spacer()

                Toggle(
                    "律动",
                    isOn: Binding(
                        get: { env.spectrumVisualizerEnabled },
                        set: { env.spectrumVisualizerEnabled = $0 }
                    )
                )
                .labelsHidden()
                .tint(accentPrimary)
                .accessibilityLabel("开关音频律动可视化")
            }

            VStack(alignment: .leading, spacing: 10) {
                Text("播放器样式")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(AppTheme.textSecondary)

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(PlayerVisualStyle.allCases) { style in
                            let selected = (style == activeSkin)
                            Button {
                                withAnimation(.spring(response: 0.34, dampingFraction: 0.82)) {
                                    visualStyleRaw = style.rawValue
                                }
                                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            } label: {
                                VStack(spacing: 8) {
                                    ZStack {
                                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                                            .fill(selected ? accentPrimary.opacity(0.18) : AppTheme.surfaceSubtle)
                                        Image(systemName: style.systemImage)
                                            .font(.system(size: 22, weight: .semibold))
                                            .foregroundStyle(
                                                selected
                                                    ? AnyShapeStyle(
                                                        LinearGradient(
                                                            colors: [accentPrimary, accentSecondary],
                                                            startPoint: .topLeading,
                                                            endPoint: .bottomTrailing
                                                        )
                                                    )
                                                    : AnyShapeStyle(AppTheme.textSecondary)
                                            )
                                    }
                                    .frame(width: 58, height: 48)

                                    Text(style.displayName)
                                        .font(.caption2.weight(selected ? .bold : .medium))
                                        .foregroundStyle(selected ? AppTheme.textPrimary : AppTheme.textSecondary)
                                        .lineLimit(1)

                                    Capsule()
                                        .fill(selected ? accentPrimary : .clear)
                                        .frame(width: 18, height: 2.5)
                                }
                                .padding(.horizontal, 8)
                                .padding(.vertical, 8)
                                .background(
                                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                                        .fill(AppTheme.surfacePill)
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                                        .strokeBorder(
                                            selected ? accentPrimary.opacity(0.85) : AppTheme.borderHairline,
                                            lineWidth: selected ? 1.4 : 0.8
                                        )
                                )
                                .shadow(color: selected ? accentPrimary.opacity(0.24) : .clear, radius: 10, y: 4)
                            }
                            .buttonStyle(TactileScaleButtonStyle(pressedScale: 0.94))
                        }
                    }
                    .padding(.vertical, 2)
                }
            }

            VStack(alignment: .leading, spacing: 10) {
                Text("音频律动")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(AppTheme.textSecondary)

                LazyVGrid(columns: visualizerColumns, spacing: 8) {
                    ForEach(AudioVisualizerStyle.allCases) { style in
                        let selected = env.spectrumVisualizerEnabled && (style == activeVisualizer)
                        Button {
                            if !env.spectrumVisualizerEnabled {
                                env.spectrumVisualizerEnabled = true
                            }
                            visualizerStyleRaw = style.rawValue
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        } label: {
                            VStack(spacing: 5) {
                                Image(systemName: style.systemImage)
                                    .font(.system(size: 14, weight: .semibold))
                                    .foregroundStyle(selected ? accentPrimary : AppTheme.textSecondary)
                                Text(style.displayName)
                                    .font(.system(size: 11, weight: selected ? .bold : .medium))
                                    .foregroundStyle(selected ? AppTheme.textPrimary : AppTheme.textSecondary)
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.85)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                            .padding(.horizontal, 4)
                            .background(
                                RoundedRectangle(cornerRadius: 13, style: .continuous)
                                    .fill(selected ? accentPrimary.opacity(0.16) : AppTheme.surfacePill)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 13, style: .continuous)
                                    .strokeBorder(
                                        selected ? accentPrimary.opacity(0.82) : AppTheme.borderHairline,
                                        lineWidth: selected ? 1.2 : 0.7
                                    )
                            )
                        }
                        .buttonStyle(TactileScaleButtonStyle(pressedScale: 0.94))
                    }
                }
                .opacity(env.spectrumVisualizerEnabled ? 1.0 : 0.55)
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 18)
        .padding(.bottom, 16)
    }
}
