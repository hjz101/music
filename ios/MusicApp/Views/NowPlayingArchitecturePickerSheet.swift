import MusicCore
import SwiftUI
import UIKit

/// Interactive gallery for switching between all 5 NowPlaying architectural layouts
/// and bundling the active theme + architecture into a single `XINRAN-THEME:` share code.
struct NowPlayingArchitecturePickerSheet: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.dismiss) private var dismiss

    var accentPrimary: Color = AppTheme.accentPrimary
    var accentSecondary: Color = AppTheme.accentMint

    private let architectureStore = NowPlayingArchitectureStore.shared
    @State private var copiedStatusMessage: String?

    private let gridColumns = [
        GridItem(.flexible(), spacing: 12),
        GridItem(.flexible(), spacing: 12)
    ]

    var body: some View {
        let activeLayout = architectureStore.layout

        NavigationStack {
            ZStack {
                PastelMeshBackground()

                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 18) {
                        // Header summary banner
                        HStack(spacing: 12) {
                            ZStack {
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .fill(
                                        LinearGradient(
                                            colors: [accentPrimary.opacity(0.24), accentSecondary.opacity(0.22)],
                                            startPoint: .topLeading,
                                            endPoint: .bottomTrailing
                                        )
                                    )
                                Image(systemName: activeLayout.systemImage)
                                    .font(.system(size: 18, weight: .semibold))
                                    .foregroundStyle(accentPrimary)
                            }
                            .frame(width: 44, height: 44)

                            VStack(alignment: .leading, spacing: 2) {
                                Text("当前播放页架构：\(activeLayout.displayName)")
                                    .font(.subheadline.bold())
                                    .foregroundStyle(AppTheme.textPrimary)
                                Text(activeLayout.subtitle)
                                    .font(.caption)
                                    .foregroundStyle(AppTheme.textSecondary)
                                    .lineLimit(2)
                            }
                            Spacer(minLength: 0)
                        }
                        .padding(14)
                        .glassCard(cornerRadius: 18, tint: accentPrimary)

                        // 5-architecture miniature wireframe gallery
                        LazyVGrid(columns: gridColumns, spacing: 12) {
                            ForEach(NowPlayingArchitectureLayout.allCases) { layout in
                                let isSelected = (layout == activeLayout)
                                Button {
                                    selectLayout(layout)
                                } label: {
                                    architectureCard(layout: layout, isSelected: isSelected)
                                }
                                .buttonStyle(TactileScaleButtonStyle(pressedScale: 0.96))
                                .accessibilityLabel("\(layout.displayName)，\(layout.subtitle)\(isSelected ? "，已选中" : "")")
                            }
                        }

                        // One-tap bundle theme + architecture into XINRAN-THEME share code
                        VStack(alignment: .leading, spacing: 10) {
                            Button {
                                bundleAndCopyShareCode()
                            } label: {
                                HStack(spacing: 10) {
                                    Image(systemName: "square.and.arrow.up.on.square")
                                        .font(.system(size: 16, weight: .semibold))
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text("打包当前主题+架构生成分享码")
                                            .font(.subheadline.bold())
                                        Text("自动包含配色与「\(activeLayout.displayName)」布局")
                                            .font(.caption2)
                                            .opacity(0.86)
                                    }
                                    Spacer()
                                    Image(systemName: "doc.on.doc")
                                        .font(.system(size: 14, weight: .semibold))
                                }
                                .foregroundStyle(.white)
                                .padding(.horizontal, 16)
                                .padding(.vertical, 14)
                                .background(
                                    LinearGradient(
                                        colors: [accentPrimary, accentSecondary],
                                        startPoint: .leading,
                                        endPoint: .trailing
                                    ),
                                    in: RoundedRectangle(cornerRadius: 16, style: .continuous)
                                )
                                .shadow(color: accentPrimary.opacity(0.28), radius: 12, y: 5)
                            }
                            .buttonStyle(TactileScaleButtonStyle(pressedScale: 0.97))

                            if let copiedStatusMessage {
                                HStack(spacing: 6) {
                                    Image(systemName: "checkmark.circle.fill")
                                        .foregroundStyle(AppTheme.accentMint)
                                    Text(copiedStatusMessage)
                                        .font(.caption)
                                        .foregroundStyle(AppTheme.textSecondary)
                                }
                                .transition(.opacity.combined(with: .move(edge: .top)))
                            }
                        }
                        .padding(.top, 4)
                    }
                    .padding(.horizontal, 18)
                    .padding(.vertical, 16)
                }
            }
            .navigationTitle("播放页架构皮肤")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
        }
    }

    private func selectLayout(_ layout: NowPlayingArchitectureLayout) {
        withAnimation(.spring(response: 0.34, dampingFraction: 0.82)) {
            architectureStore.select(layout)
            var updatedTheme = env.customThemeStore.config
            updatedTheme.layoutArchitecture = layout
            env.customThemeStore.update(updatedTheme)
        }
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
    }

    private func bundleAndCopyShareCode() {
        var config = env.customThemeStore.config
        config.layoutArchitecture = architectureStore.layout
        if !config.isEnabled {
            config.primaryHex = accentPrimary.toHexString() ?? config.primaryHex
            config.secondaryHex = accentSecondary.toHexString() ?? config.secondaryHex
        }
        guard let code = config.encodeShareCode() else { return }
        UIPasteboard.general.string = code
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        withAnimation(.easeInOut(duration: 0.22)) {
            copiedStatusMessage = "已复制 XINRAN-THEME 分享码（含「\(architectureStore.layout.displayName)」），好友粘贴导入即可同步主题与架构"
        }
    }

    private func architectureCard(layout: NowPlayingArchitectureLayout, isSelected: Bool) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            ZStack(alignment: .topTrailing) {
                ArchitectureWireframePreview(
                    layout: layout,
                    accentPrimary: accentPrimary,
                    accentSecondary: accentSecondary
                )
                .frame(height: 146)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))

                if isSelected {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 20, weight: .bold))
                        .foregroundStyle(.white, accentPrimary)
                        .shadow(color: .black.opacity(0.28), radius: 4, y: 2)
                        .padding(8)
                }
            }

            VStack(alignment: .leading, spacing: 3) {
                Text(layout.displayName)
                    .font(.system(size: 13.5, weight: .bold))
                    .foregroundStyle(AppTheme.textPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.86)

                Text(layout.subtitle)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(AppTheme.textSecondary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 2)
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(isSelected ? accentPrimary.opacity(0.12) : AppTheme.surfacePill)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(
                    isSelected ? accentPrimary.opacity(0.92) : AppTheme.borderHairline,
                    lineWidth: isSelected ? 1.8 : 0.8
                )
        )
        .shadow(color: isSelected ? accentPrimary.opacity(0.22) : .clear, radius: 10, y: 4)
    }
}

// MARK: - Miniature Architectural Wireframe Previews

private struct ArchitectureWireframePreview: View {
    let layout: NowPlayingArchitectureLayout
    let accentPrimary: Color
    let accentSecondary: Color

    var body: some View {
        switch layout {
        case .xinranClassic:
            xinranClassicMini
        case .appleMusicFluid:
            appleMusicFluidMini
        case .classicVinylDeck:
            classicVinylMini
        case .retroTTPlayer:
            retroTTPlayerMini
        case .editorialMagazine:
            editorialMagazineMini
        }
    }

    private var xinranClassicMini: some View {
        ZStack {
            LinearGradient(
                colors: [accentPrimary.opacity(0.32), accentSecondary.opacity(0.24), Color(white: 0.12)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            VStack(spacing: 8) {
                // 3-page indicator (推荐 · 歌曲 · 歌词)
                HStack(spacing: 5) {
                    Capsule().fill(.white.opacity(0.35)).frame(width: 14, height: 3)
                    Capsule().fill(.white).frame(width: 18, height: 3)
                    Capsule().fill(.white.opacity(0.35)).frame(width: 14, height: 3)
                }
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(
                        LinearGradient(colors: [accentPrimary, accentSecondary], startPoint: .topLeading, endPoint: .bottomTrailing)
                    )
                    .frame(width: 58, height: 58)
                    .shadow(color: accentPrimary.opacity(0.4), radius: 6, y: 3)
                VStack(spacing: 4) {
                    Capsule().fill(.white.opacity(0.85)).frame(width: 64, height: 4)
                    Capsule().fill(.white.opacity(0.35)).frame(width: 44, height: 3)
                }
                HStack(spacing: 12) {
                    Circle().fill(.white.opacity(0.45)).frame(width: 8, height: 8)
                    Circle().fill(.white).frame(width: 18, height: 18)
                    Circle().fill(.white.opacity(0.45)).frame(width: 8, height: 8)
                }
            }
            .padding(10)
        }
    }

    private var appleMusicFluidMini: some View {
        ZStack {
            LinearGradient(
                colors: [accentPrimary.opacity(0.68), accentSecondary.opacity(0.45), Color.black.opacity(0.85)],
                startPoint: .top,
                endPoint: .bottom
            )
            VStack(alignment: .leading, spacing: 7) {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(
                        LinearGradient(colors: [.white.opacity(0.9), accentPrimary.opacity(0.8)], startPoint: .topLeading, endPoint: .bottomTrailing)
                    )
                    .frame(width: 62, height: 54)
                    .frame(maxWidth: .infinity)
                    .shadow(color: .black.opacity(0.35), radius: 6, y: 4)

                // Bold left-aligned title + 2-line synced lyric preview
                VStack(alignment: .leading, spacing: 3) {
                    Capsule().fill(.white).frame(width: 72, height: 5)
                    Capsule().fill(.white.opacity(0.55)).frame(width: 48, height: 3)
                }
                VStack(alignment: .leading, spacing: 2.5) {
                    Capsule().fill(.white.opacity(0.85)).frame(width: 82, height: 3)
                    Capsule().fill(.white.opacity(0.38)).frame(width: 58, height: 2.5)
                }
                .padding(.horizontal, 6)
                .padding(.vertical, 4)
                .background(.white.opacity(0.14), in: RoundedRectangle(cornerRadius: 5, style: .continuous))

                // Thick capsule scrubber
                ZStack(alignment: .leading) {
                    Capsule().fill(.white.opacity(0.26)).frame(height: 5)
                    Capsule().fill(.white).frame(width: 52, height: 5)
                }
            }
            .padding(11)
        }
    }

    private var classicVinylMini: some View {
        let amber = Color(red: 1.0, green: 0.72, blue: 0.28)
        return ZStack {
            LinearGradient(
                colors: [Color(red: 0.16, green: 0.12, blue: 0.09), Color(red: 0.06, green: 0.05, blue: 0.045)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            VStack(spacing: 8) {
                HStack {
                    HStack(spacing: 3) {
                        Circle().fill(amber).frame(width: 5, height: 5)
                        Text("33⅓").font(.system(size: 7.5, weight: .bold, design: .monospaced)).foregroundStyle(amber)
                    }
                    Spacer()
                }
                ZStack(alignment: .topTrailing) {
                    ZStack {
                        Circle().fill(Color(white: 0.56)).frame(width: 70, height: 70)
                        Circle().fill(Color(white: 0.08)).frame(width: 62, height: 62)
                        Circle().strokeBorder(.white.opacity(0.14), lineWidth: 0.6).frame(width: 46, height: 46)
                        Circle().fill(accentPrimary).frame(width: 24, height: 24)
                        Circle().fill(amber).frame(width: 5, height: 5)
                    }
                    // Miniature angled tonearm
                    Capsule()
                        .fill(Color(white: 0.85))
                        .frame(width: 3, height: 42)
                        .rotationEffect(.degrees(22), anchor: .top)
                        .offset(x: 6, y: 2)
                }
                HStack(spacing: 10) {
                    Circle().fill(.white.opacity(0.22)).frame(width: 10, height: 10)
                    RoundedRectangle(cornerRadius: 4).fill(amber.opacity(0.75)).frame(width: 24, height: 12)
                    Circle().fill(.white.opacity(0.22)).frame(width: 10, height: 10)
                }
            }
            .padding(10)
        }
    }

    private var retroTTPlayerMini: some View {
        let green = Color(red: 0.22, green: 0.98, blue: 0.56)
        let amber = Color(red: 1.0, green: 0.74, blue: 0.20)
        let red = Color(red: 1.0, green: 0.25, blue: 0.32)
        let barHeights: [CGFloat] = [0.35, 0.72, 0.90, 0.58, 0.82, 0.96, 0.65, 0.48, 0.78, 0.40]

        return ZStack {
            LinearGradient(
                colors: [Color(red: 0.16, green: 0.20, blue: 0.26), Color(red: 0.09, green: 0.11, blue: 0.15)],
                startPoint: .top,
                endPoint: .bottom
            )
            VStack(spacing: 7) {
                // Mini LCD screen
                VStack(alignment: .leading, spacing: 5) {
                    Text("02:41  FLAC 320K")
                        .font(.system(size: 8.5, weight: .bold, design: .monospaced))
                        .foregroundStyle(green)
                    HStack(alignment: .bottom, spacing: 2.5) {
                        ForEach(Array(barHeights.enumerated()), id: \.offset) { _, ratio in
                            RoundedRectangle(cornerRadius: 1)
                                .fill(
                                    LinearGradient(
                                        colors: [green, amber, red],
                                        startPoint: .bottom,
                                        endPoint: .top
                                    )
                                )
                                .frame(maxWidth: .infinity)
                                .frame(height: 36 * ratio)
                        }
                    }
                    .frame(height: 38, alignment: .bottom)
                }
                .padding(7)
                .background(Color(red: 0.03, green: 0.08, blue: 0.06), in: RoundedRectangle(cornerRadius: 4))
                .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(Color(white: 0.35), lineWidth: 0.8))

                // Square bevel transport keys
                HStack(spacing: 4) {
                    ForEach(["|<", "|>", "||", ">|"], id: \.self) { label in
                        Text(label)
                            .font(.system(size: 8, weight: .bold, design: .monospaced))
                            .foregroundStyle(label == "|>" ? green : Color(white: 0.86))
                            .frame(maxWidth: .infinity)
                            .frame(height: 20)
                            .background(Color(white: 0.22), in: RoundedRectangle(cornerRadius: 3))
                            .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(.white.opacity(0.25), lineWidth: 0.6))
                    }
                }
            }
            .padding(10)
        }
    }

    private var editorialMagazineMini: some View {
        let ink = Color(red: 0.05, green: 0.05, blue: 0.07)
        return ZStack(alignment: .top) {
            ink
            VStack(spacing: 0) {
                ZStack(alignment: .bottom) {
                    LinearGradient(
                        colors: [accentPrimary, accentSecondary.opacity(0.85)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                    .frame(height: 88)
                    LinearGradient(colors: [.clear, ink], startPoint: .top, endPoint: .bottom)
                        .frame(height: 36)
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text("ARTIST · ISSUE")
                        .font(.system(size: 6.5, weight: .semibold))
                        .tracking(1.6)
                        .foregroundStyle(.white.opacity(0.55))
                    Text("Editorial")
                        .font(.system(size: 16, weight: .bold, design: .serif))
                        .foregroundStyle(.white)
                    Rectangle()
                        .fill(.white.opacity(0.65))
                        .frame(height: 1.2)
                        .padding(.top, 2)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 10)
                .padding(.top, 2)
            }
        }
    }
}
