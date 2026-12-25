import MusicCore
import SwiftUI
import UIKit

struct SettingsAppearanceCategoryView: View {
    @Environment(AppEnvironment.self) private var env

    private enum ActiveSheet: String, Identifiable {
        case customTheme
        case layoutCustomization
        case fontAndLyric
        case creativeVisualHub
        case lyricPhonetics
        case speechToLyrics
        case metalVisualizer
        case architecturePicker
        var id: String { rawValue }
    }

    private struct AlternateIconChoice: Identifiable {
        let id: String
        let iconName: String?
        let title: String
        let colors: [Color]
    }

    private static let alternateIcons: [AlternateIconChoice] = [
        AlternateIconChoice(id: "default", iconName: nil, title: "晴空玻璃", colors: [Color(red: 0.72, green: 0.88, blue: 1.0), Color(red: 0.90, green: 0.76, blue: 0.98)]),
        AlternateIconChoice(id: "midnight", iconName: "AppIconMidnight", title: "午夜极光", colors: [Color(red: 0.06, green: 0.12, blue: 0.28), Color(red: 0.14, green: 0.44, blue: 0.68)]),
        AlternateIconChoice(id: "rose", iconName: "AppIconRose", title: "樱雾流光", colors: [Color(red: 0.44, green: 0.12, blue: 0.28), Color(red: 0.92, green: 0.52, blue: 0.48)]),
        AlternateIconChoice(id: "emerald", iconName: "AppIconEmerald", title: "翡翠黑胶", colors: [Color(red: 0.04, green: 0.24, blue: 0.20), Color(red: 0.20, green: 0.76, blue: 0.58)]),
        AlternateIconChoice(id: "obsidian", iconName: "AppIconObsidian", title: "黑曜流金", colors: [Color(red: 0.09, green: 0.09, blue: 0.11), Color(red: 0.86, green: 0.64, blue: 0.26)])
    ]

    @AppStorage("com.hjz101.music.playerVisualStyle") private var playerVisualStyleRaw: String = PlayerVisualStyle.frostedCover.rawValue
    @AppStorage("com.hjz101.music.visualizerStyle") private var visualizerStyleRaw: String = AudioVisualizerStyle.spectrum.rawValue

    @State private var activeSheet: ActiveSheet?
    @State private var activeAppIconName: String? = UIApplication.shared.alternateIconName
    @State private var isUpdatingAppIcon = false
    @State private var feedbackMessage: String?

    private var activePlayerSkin: PlayerVisualStyle {
        PlayerVisualStyle(rawValue: playerVisualStyleRaw) ?? .frostedCover
    }

    private var activeVisualizerStyle: AudioVisualizerStyle {
        AudioVisualizerStyle(rawValue: visualizerStyleRaw) ?? .spectrum
    }

    var body: some View {
        ZStack {
            SettingsBackdropView()

            ScrollView(showsIndicators: false) {
                LazyVStack(alignment: .leading, spacing: 16) {
                    appearanceModeCard
                    skinThemePaletteCard
                    playerStageStyleCard
                    visualizerStyleCard
                    dynamicArtworkTogglesCard
                    customizationLinksCard
                    lyricsToolsCard
                    alternateIconCard
                }
                .padding(.horizontal, 18)
                .padding(.top, 10)
                .padding(.bottom, 156)
            }
            .safeAreaInset(edge: .top, spacing: 0) {
                SettingsFeedbackBanner(isLoading: false, message: feedbackMessage) {
                    feedbackMessage = nil
                }
            }
        }
        .navigationTitle("外观与歌词")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.hidden, for: .navigationBar)
        .onAppear {
            activeAppIconName = UIApplication.shared.alternateIconName
        }
        .sheet(item: $activeSheet) { sheet in
            Group {
                switch sheet {
                case .customTheme:
                    CustomThemeEditorSheet()
                case .layoutCustomization:
                    UILayoutCustomizationSheet()
                case .fontAndLyric:
                    FontAndLyricStyleSheet(initialSection: .globalFont)
                        .presentationDetents([.medium, .large])
                        .presentationDragIndicator(.visible)
                case .creativeVisualHub:
                    CreativeVisualHubView()
                case .lyricPhonetics:
                    LyricPhoneticSettingsSheet(store: .shared)
                case .speechToLyrics:
                    SpeechToLyricsSheet()
                case .metalVisualizer:
                    MetalVisualizerSettingsSheet()
                case .architecturePicker:
                    NowPlayingArchitecturePickerSheet(
                        accentPrimary: env.skinTheme.primaryColor,
                        accentSecondary: env.skinTheme.secondaryColor
                    )
                }
            }
            .environment(env)
            .preferredColorScheme(env.appearanceMode.colorScheme)
        }
    }

    // MARK: - Appearance Mode

    private var appearanceModeCard: some View {
        let isAutoAppearance = env.appearanceMode == .system
        return VStack(alignment: .leading, spacing: 10) {
            Toggle(
                isOn: Binding(
                    get: { isAutoAppearance },
                    set: { env.appearanceMode = $0 ? .system : .light }
                )
            ) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("自动适应深浅色外观")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(AppTheme.textPrimary)
                    Text(isAutoAppearance ? "跟随系统日夜模式自动切换雾白 / 暗夜" : "当前手动锁定为「\(env.appearanceMode.displayName)」")
                        .font(.caption)
                        .foregroundStyle(AppTheme.textSecondary)
                }
            }
            .tint(AppTheme.accentPrimary)

            if !isAutoAppearance {
                Picker(
                    "手动外观",
                    selection: Binding(
                        get: { env.appearanceMode == .dark ? AppAppearanceMode.dark : AppAppearanceMode.light },
                        set: { env.appearanceMode = $0 }
                    )
                ) {
                    Text("雾白浅色").tag(AppAppearanceMode.light)
                    Text("暗夜深色").tag(AppAppearanceMode.dark)
                }
                .pickerStyle(.segmented)
            }
        }
        .padding(14)
        .glassCard(cornerRadius: 22)
    }

    // MARK: - App Skin Theme Palette

    private var skinThemePaletteCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("应用主题皮肤")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(AppTheme.textPrimary)
                Text("自定义全局极光氛围背景与主题主色调")
                    .font(.caption)
                    .foregroundStyle(AppTheme.textSecondary)
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(AppSkinTheme.allCases) { skin in
                        let isSelected = env.skinTheme == skin
                        Button {
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            withAnimation(.spring(response: 0.32, dampingFraction: 0.84)) {
                                env.skinTheme = skin
                            }
                        } label: {
                            VStack(spacing: 6) {
                                ZStack {
                                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                                        .fill(
                                            LinearGradient(
                                                colors: skin.previewColors,
                                                startPoint: .topLeading,
                                                endPoint: .bottomTrailing
                                            )
                                        )
                                        .frame(width: 60, height: 48)
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                                .strokeBorder(
                                                    isSelected ? AppTheme.textPrimary : Color.white.opacity(0.4),
                                                    lineWidth: isSelected ? 2.2 : 0.8
                                                )
                                        )
                                    if isSelected {
                                        Image(systemName: "checkmark.circle.fill")
                                            .font(.subheadline.weight(.bold))
                                            .foregroundStyle(.white)
                                    }
                                }
                                Text(skin.displayName)
                                    .font(.caption2.weight(isSelected ? .bold : .medium))
                                    .foregroundStyle(isSelected ? AppTheme.textPrimary : AppTheme.textSecondary)
                                    .lineLimit(1)
                            }
                            .frame(width: 66)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.vertical, 2)
            }
        }
        .padding(14)
        .glassCard(cornerRadius: 22)
    }

    // MARK: - Player Stage Skins

    private var playerStageStyleCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("播放器皮肤样式")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(AppTheme.textPrimary)
                Text("同步应用到播放页中央舞台（含星轨光球）")
                    .font(.caption)
                    .foregroundStyle(AppTheme.textSecondary)
            }

            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
                ForEach(PlayerVisualStyle.allCases) { style in
                    let selected = activePlayerSkin == style
                    Button {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        playerVisualStyleRaw = style.rawValue
                    } label: {
                        VStack(spacing: 6) {
                            Image(systemName: style.systemImage)
                                .font(.system(size: 18, weight: .semibold))
                                .foregroundStyle(selected ? env.skinTheme.primaryColor : AppTheme.textSecondary)
                            Text(style.displayName)
                                .font(.caption2.weight(selected ? .bold : .medium))
                                .foregroundStyle(selected ? AppTheme.textPrimary : AppTheme.textSecondary)
                                .lineLimit(1)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .background(
                            selected ? env.skinTheme.primaryColor.opacity(0.16) : AppTheme.surfaceSubtle,
                            in: RoundedRectangle(cornerRadius: 14, style: .continuous)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .strokeBorder(
                                    selected ? env.skinTheme.primaryColor.opacity(0.7) : Color.clear,
                                    lineWidth: 1.2
                                )
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(14)
        .glassCard(cornerRadius: 22)
    }

    // MARK: - 360° Visualizer Styles

    private var visualizerStyleCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("360° 环绕律动")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(AppTheme.textPrimary)
                    Text("选择围绕封面播放的实时音频动效")
                        .font(.caption)
                        .foregroundStyle(AppTheme.textSecondary)
                }
                Spacer()
                Toggle(
                    "",
                    isOn: Binding(
                        get: { env.spectrumVisualizerEnabled },
                        set: { env.spectrumVisualizerEnabled = $0 }
                    )
                )
                .labelsHidden()
                .tint(AppTheme.accentPrimary)
            }

            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                ForEach(AudioVisualizerStyle.allCases) { style in
                    let selected = env.spectrumVisualizerEnabled && activeVisualizerStyle == style
                    Button {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        if !env.spectrumVisualizerEnabled {
                            env.spectrumVisualizerEnabled = true
                        }
                        visualizerStyleRaw = style.rawValue
                    } label: {
                        VStack(spacing: 4) {
                            Image(systemName: style.systemImage)
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(selected ? env.skinTheme.primaryColor : AppTheme.textSecondary)
                            Text(style.displayName)
                                .font(.system(size: 11, weight: selected ? .bold : .medium))
                                .foregroundStyle(selected ? AppTheme.textPrimary : AppTheme.textSecondary)
                                .lineLimit(1)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                        .background(
                            selected ? env.skinTheme.primaryColor.opacity(0.16) : AppTheme.surfaceSubtle,
                            in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(14)
        .glassCard(cornerRadius: 22)
    }

    // MARK: - Dynamic Artwork Toggles

    private var dynamicArtworkTogglesCard: some View {
        let modes = AppExperienceModesStore.shared
        return VStack(spacing: 14) {
            Toggle(
                isOn: Binding(
                    get: { env.dynamicArtworkThemeEnabled },
                    set: { env.dynamicArtworkThemeEnabled = $0 }
                )
            ) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("动态封面取色主题")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(AppTheme.textPrimary)
                    Text("实时提取当前封面主辅色调驱动播放页光晕与频谱渐变")
                        .font(.caption)
                        .foregroundStyle(AppTheme.textSecondary)
                }
            }
            .tint(AppTheme.accentPrimary)

            Divider().overlay(AppTheme.surfaceSubtle)

            Toggle(
                isOn: Binding(
                    get: { modes.animatedArtworkEnabled },
                    set: { modes.animatedArtworkEnabled = $0 }
                )
            ) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("动态封面动效")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(AppTheme.textPrimary)
                    Text("在播放页启用封面微动效与流光呼吸层次")
                        .font(.caption)
                        .foregroundStyle(AppTheme.textSecondary)
                }
            }
            .tint(AppTheme.accentLavender)
        }
        .padding(14)
        .glassCard(cornerRadius: 22)
    }

    // MARK: - Theme, Layout & Font Links

    private var customizationLinksCard: some View {
        VStack(spacing: 14) {
            SettingsFeatureRow(
                icon: "sparkles.tv.fill",
                tint: AppTheme.accentLavender,
                title: "Metal 120Hz 原生着色器视觉舞台",
                subtitle: MetalVisualizerStore.shared.isEnabled
                    ? "已启用：\(MetalVisualizerStore.shared.preset.displayName)"
                    : "流体极光 · 黑洞星云 · 3D 地形频谱 · 胶片光斑雨"
            ) {
                activeSheet = .metalVisualizer
            }

            Divider().overlay(AppTheme.surfaceSubtle)

            SettingsFeatureRow(
                icon: "rectangle.stack.fill.badge.person.crop",
                tint: AppTheme.accentMint,
                title: "多架构播放页皮肤引擎",
                subtitle: "当前：\(NowPlayingArchitectureStore.shared.layout.displayName) · 4 套形态随主题码分享"
            ) {
                activeSheet = .architecturePicker
            }

            Divider().overlay(AppTheme.surfaceSubtle)

            SettingsFeatureRow(
                icon: "paintpalette.fill",
                tint: AppTheme.accentPrimary,
                title: "自定义主题编辑器与主题码",
                subtitle: env.customThemeStore.config.isEnabled ? "已启用：\(env.customThemeStore.config.name)" : "自由调色、上传背景壁纸、导出/导入主题码"
            ) {
                activeSheet = .customTheme
            }

            Divider().overlay(AppTheme.surfaceSubtle)

            SettingsFeatureRow(
                icon: "textformat",
                tint: AppTheme.accentSecondary,
                title: "全局字体与歌词样式",
                subtitle: "当前字体：\(env.globalFontChoice.displayName(customFonts: env.customFontManager.importedFonts)) · 支持自定义 .ttf/.otf 与歌词改色"
            ) {
                activeSheet = .fontAndLyric
            }

            Divider().overlay(AppTheme.surfaceSubtle)

            SettingsFeatureRow(
                icon: "slider.horizontal.2.rectangle.and.arrow.trianglehead.2.clockwise.rotate.90",
                tint: AppTheme.accentMint,
                title: "首页与播放页模块定制",
                subtitle: "自由排序/隐藏发现页卡片与播放页工具，一键精简界面"
            ) {
                activeSheet = .layoutCustomization
            }

            Divider().overlay(AppTheme.surfaceSubtle)

            SettingsFeatureRow(
                icon: "safari.fill",
                tint: AppTheme.accentLavender,
                title: "创意音乐视觉馆",
                subtitle: "情绪罗盘 · 3D 黑胶箱 · 音乐星图 · 声波胶片时间轴"
            ) {
                activeSheet = .creativeVisualHub
            }
        }
        .padding(14)
        .glassCard(cornerRadius: 22)
    }

    // MARK: - Lyrics Tools

    private var lyricsToolsCard: some View {
        VStack(spacing: 14) {
            SettingsFeatureRow(
                icon: "character.phonetic",
                tint: AppTheme.accentRose,
                title: "外语歌词注音与罗马音",
                subtitle: "日语假名 / 韩语罗马音 / 粤拼双行标注与字号样式"
            ) {
                activeSheet = .lyricPhonetics
            }

            Divider().overlay(AppTheme.surfaceSubtle)

            SettingsFeatureRow(
                icon: "waveform.badge.mic",
                tint: AppTheme.accentPrimary,
                title: "离线语音转歌词",
                subtitle: "本地人声听写生成带时间戳的 LRC 歌词，支持手动微调"
            ) {
                activeSheet = .speechToLyrics
            }
        }
        .padding(14)
        .glassCard(cornerRadius: 22)
    }

    // MARK: - Alternate App Icons

    private var alternateIconCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("桌面图标（Liquid Glass）")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(AppTheme.textPrimary)
                Text("切换主屏幕应用图标风格")
                    .font(.caption)
                    .foregroundStyle(AppTheme.textSecondary)
            }

            LazyVGrid(
                columns: [GridItem(.adaptive(minimum: 64), spacing: 12)],
                spacing: 14
            ) {
                ForEach(Self.alternateIcons) { choice in
                    let selected = activeAppIconName == choice.iconName
                    Button {
                        applyAlternateIcon(choice.iconName)
                    } label: {
                        VStack(spacing: 6) {
                            ZStack {
                                RoundedRectangle(cornerRadius: 15, style: .continuous)
                                    .fill(
                                        LinearGradient(
                                            colors: choice.colors,
                                            startPoint: .topLeading,
                                            endPoint: .bottomTrailing
                                        )
                                    )
                                    .frame(width: 56, height: 56)
                                    .overlay(
                                        Circle()
                                            .fill(.white.opacity(0.18))
                                            .frame(width: 36, height: 36)
                                    )
                                    .overlay(
                                        Image(systemName: "music.note")
                                            .font(.system(size: 21, weight: .bold))
                                            .foregroundStyle(.white)
                                    )
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 15, style: .continuous)
                                            .strokeBorder(
                                                selected ? AppTheme.accentPrimary : Color.white.opacity(0.35),
                                                lineWidth: selected ? 2.5 : 1
                                            )
                                    )
                                if selected {
                                    Image(systemName: "checkmark.circle.fill")
                                        .font(.caption)
                                        .foregroundStyle(.white, AppTheme.accentPrimary)
                                        .offset(x: 22, y: -22)
                                }
                            }
                            Text(choice.title)
                                .font(.caption2.weight(selected ? .semibold : .regular))
                                .foregroundStyle(selected ? AppTheme.textPrimary : AppTheme.textSecondary)
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(14)
        .glassCard(cornerRadius: 22)
    }

    private func applyAlternateIcon(_ iconName: String?) {
        guard !isUpdatingAppIcon else { return }
        guard UIApplication.shared.supportsAlternateIcons else {
            feedbackMessage = "当前系统不支持切换替代桌面图标"
            return
        }
        guard UIApplication.shared.alternateIconName != iconName else {
            activeAppIconName = iconName
            return
        }
        isUpdatingAppIcon = true
        UIApplication.shared.setAlternateIconName(iconName) { error in
            Task { @MainActor in
                isUpdatingAppIcon = false
                if let error {
                    feedbackMessage = "切换桌面图标失败：\(LogRedactor.redact(error.localizedDescription))"
                } else {
                    activeAppIconName = iconName
                }
            }
        }
    }
}
