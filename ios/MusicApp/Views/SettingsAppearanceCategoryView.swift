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

    private let twoColumns = [
        GridItem(.flexible(), spacing: 14),
        GridItem(.flexible(), spacing: 14)
    ]

    @AppStorage("com.hjz101.music.playerVisualStyle") private var playerVisualStyleRaw: String = PlayerVisualStyle.frostedCover.rawValue
    @AppStorage("com.hjz101.music.visualizerStyle") private var visualizerStyleRaw: String = AudioVisualizerStyle.spectrum.rawValue

    @State private var activeSheet: ActiveSheet?
    @State private var activeAppIconName: String? = UIApplication.shared.alternateIconName
    @State private var isUpdatingAppIcon = false
    @State private var isStageDrawerExpanded = false
    @State private var feedbackMessage: String?

    private var activePlayerSkin: PlayerVisualStyle {
        PlayerVisualStyle(rawValue: playerVisualStyleRaw) ?? .frostedCover
    }

    private var activeVisualizerStyle: AudioVisualizerStyle {
        AudioVisualizerStyle(rawValue: visualizerStyleRaw) ?? .spectrum
    }

    private var activeAppIconTitle: String {
        Self.alternateIcons.first(where: { $0.iconName == activeAppIconName })?.title ?? "晴空玻璃"
    }

    private var activeThemePill: String {
        if env.customThemeStore.config.isEnabled {
            let trimmed = env.customThemeStore.config.name.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? "自定义" : trimmed
        }
        return env.skinTheme.displayName
    }

    var body: some View {
        ZStack {
            SettingsBackdropView()

            ScrollView(showsIndicators: false) {
                LazyVStack(alignment: .leading, spacing: 15) {
                    topStageTilesGrid
                    appearanceAndThemeHeroCard
                    typographyAndVisualsGrid
                    lyricsToolsGrid
                    layoutCustomizationCard
                    alternateIconHorizontalCard
                    stageAndArtworkCollapsibleDrawer
                }
                .padding(.horizontal, 18)
                .padding(.top, 12)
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

    // MARK: - Top 2-Column Stage Tiles

    private var topStageTilesGrid: some View {
        let metalStore = MetalVisualizerStore.shared
        let archStore = NowPlayingArchitectureStore.shared
        return LazyVGrid(columns: twoColumns, spacing: 14) {
            Button {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                activeSheet = .architecturePicker
            } label: {
                AppearancePlanDTileLabel(
                    icon: "rectangle.stack.fill",
                    title: "播放页形态",
                    pill: archStore.layout.displayName,
                    tint: AppTheme.accentLavender,
                    minHeight: 126
                )
            }
            .buttonStyle(.plain)

            Button {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                activeSheet = .metalVisualizer
            } label: {
                AppearancePlanDTileLabel(
                    icon: "sparkles.tv.fill",
                    title: "Metal 120Hz 舞台",
                    pill: metalStore.isEnabled ? metalStore.preset.displayName : "未开启",
                    tint: AppTheme.accentPrimary,
                    minHeight: 126
                )
            }
            .buttonStyle(.plain)
        }
    }

    // MARK: - Appearance & Custom Theme Hero Card

    private var appearanceAndThemeHeroCard: some View {
        let swatchColors: [Color] = [
            env.skinTheme.primaryColor,
            env.skinTheme.secondaryColor,
            AppTheme.accentRose
        ]

        return VStack(alignment: .leading, spacing: 14) {
            Button {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                activeSheet = .customTheme
            } label: {
                HStack(spacing: 14) {
                    AppearancePlanDEmblem(icon: "paintpalette.fill", tint: AppTheme.accentPrimary, size: 44)

                    VStack(alignment: .leading, spacing: 6) {
                        Text("外观与自定义主题")
                            .font(.system(size: 16, weight: .bold))
                            .foregroundStyle(AppTheme.textPrimary)
                            .lineLimit(1)

                        AppearancePlanDPill(text: activeThemePill, tint: AppTheme.accentPrimary)
                    }

                    Spacer(minLength: 8)

                    HStack(spacing: -10) {
                        ForEach(Array(swatchColors.enumerated()), id: \.offset) { idx, color in
                            Circle()
                                .fill(
                                    LinearGradient(
                                        colors: [color, color.opacity(0.68)],
                                        startPoint: .topLeading,
                                        endPoint: .bottomTrailing
                                    )
                                )
                                .frame(width: 26, height: 26)
                                .overlay(
                                    Circle()
                                        .strokeBorder(Color.white.opacity(0.85), lineWidth: 1.8)
                                )
                                .zIndex(Double(swatchColors.count - idx))
                        }
                    }

                    Image(systemName: "chevron.right")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(AppTheme.textTertiary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Picker(
                "外观模式",
                selection: Binding(
                    get: { env.appearanceMode },
                    set: { newMode in
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        env.appearanceMode = newMode
                    }
                )
            ) {
                Text("跟随系统").tag(AppAppearanceMode.system)
                Text("雾白浅色").tag(AppAppearanceMode.light)
                Text("暗夜深色").tag(AppAppearanceMode.dark)
            }
            .pickerStyle(.segmented)
        }
        .padding(16)
        .frame(maxWidth: .infinity, minHeight: 100, alignment: .leading)
        .appearancePlanDSurface(tint: AppTheme.accentPrimary)
    }

    // MARK: - Typography & Creative Visuals Grid

    private var typographyAndVisualsGrid: some View {
        let fontName = env.globalFontChoice.displayName(customFonts: env.customFontManager.importedFonts)
        return LazyVGrid(columns: twoColumns, spacing: 14) {
            Button {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                activeSheet = .fontAndLyric
            } label: {
                AppearancePlanDTileLabel(
                    icon: "textformat",
                    title: "字体与歌词样式",
                    pill: fontName,
                    tint: AppTheme.accentSecondary,
                    minHeight: 116
                )
            }
            .buttonStyle(.plain)

            Button {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                activeSheet = .creativeVisualHub
            } label: {
                AppearancePlanDTileLabel(
                    icon: "safari.fill",
                    title: "创意视觉馆",
                    pill: "罗盘·黑胶",
                    tint: AppTheme.accentLavender,
                    minHeight: 116
                )
            }
            .buttonStyle(.plain)
        }
    }

    // MARK: - Lyrics Tools Grid

    private var lyricsToolsGrid: some View {
        LazyVGrid(columns: twoColumns, spacing: 14) {
            Button {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                activeSheet = .lyricPhonetics
            } label: {
                AppearancePlanDTileLabel(
                    icon: "character.phonetic",
                    title: "外语歌词注音",
                    pill: "日/韩/粤",
                    tint: AppTheme.accentRose,
                    minHeight: 116
                )
            }
            .buttonStyle(.plain)

            Button {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                activeSheet = .speechToLyrics
            } label: {
                AppearancePlanDTileLabel(
                    icon: "waveform.badge.mic",
                    title: "离线语音转词",
                    pill: "Apple Speech",
                    tint: AppTheme.accentPrimary,
                    minHeight: 116
                )
            }
            .buttonStyle(.plain)
        }
    }

    // MARK: - Compact Layout Customization Card

    private var layoutCustomizationCard: some View {
        Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            activeSheet = .layoutCustomization
        } label: {
            HStack(spacing: 14) {
                AppearancePlanDEmblem(
                    icon: "slider.horizontal.2.rectangle.and.arrow.trianglehead.2.clockwise.rotate.90",
                    tint: AppTheme.accentMint,
                    size: 42
                )

                VStack(alignment: .leading, spacing: 5) {
                    Text("首页与播放页模块定制")
                        .font(.system(size: 15.5, weight: .bold))
                        .foregroundStyle(AppTheme.textPrimary)
                        .lineLimit(1)

                    AppearancePlanDPill(text: "排序·精简", tint: AppTheme.accentMint)
                }

                Spacer(minLength: 8)

                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(AppTheme.textTertiary)
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .appearancePlanDSurface(tint: AppTheme.accentMint)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: - Compact Horizontal App Icon Card

    private var alternateIconHorizontalCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                AppearancePlanDEmblem(icon: "app.badge.checkmark.fill", tint: AppTheme.accentSecondary, size: 34)
                Text("App 图标切换")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(AppTheme.textPrimary)
                Spacer()
                AppearancePlanDPill(text: activeAppIconTitle, tint: AppTheme.accentSecondary)
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 12) {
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
                                        .frame(width: 54, height: 54)
                                        .overlay(
                                            Circle()
                                                .fill(.white.opacity(0.18))
                                                .frame(width: 34, height: 34)
                                        )
                                        .overlay(
                                            Image(systemName: "music.note")
                                                .font(.system(size: 20, weight: .bold))
                                                .foregroundStyle(.white)
                                        )
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 15, style: .continuous)
                                                .strokeBorder(
                                                    selected ? AppTheme.accentPrimary : Color.white.opacity(0.35),
                                                    lineWidth: selected ? 2.4 : 1
                                                )
                                        )

                                    if selected {
                                        Image(systemName: "checkmark.circle.fill")
                                            .font(.caption)
                                            .foregroundStyle(.white, AppTheme.accentPrimary)
                                            .offset(x: 21, y: -21)
                                    }
                                }

                                Text(choice.title)
                                    .font(.caption2.weight(selected ? .bold : .medium))
                                    .foregroundStyle(selected ? AppTheme.textPrimary : AppTheme.textSecondary)
                                    .lineLimit(1)
                            }
                            .frame(width: 62)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.vertical, 2)
            }
        }
        .padding(16)
        .appearancePlanDSurface(tint: AppTheme.accentSecondary)
    }

    // MARK: - Collapsible Drawer: Skin Palette, Player Stage, Visualizer & Dynamic Artwork

    private var stageAndArtworkCollapsibleDrawer: some View {
        let modes = AppExperienceModesStore.shared
        return VStack(alignment: .leading, spacing: 0) {
            Button {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) {
                    isStageDrawerExpanded.toggle()
                }
            } label: {
                HStack(spacing: 12) {
                    AppearancePlanDEmblem(icon: "sparkles", tint: AppTheme.accentLavender, size: 36)

                    VStack(alignment: .leading, spacing: 4) {
                        Text("舞台样式、律动与动态封面")
                            .font(.system(size: 14.5, weight: .bold))
                            .foregroundStyle(AppTheme.textPrimary)
                            .lineLimit(1)

                        AppearancePlanDPill(
                            text: isStageDrawerExpanded ? "收起选项" : activePlayerSkin.displayName,
                            tint: AppTheme.accentLavender
                        )
                    }

                    Spacer(minLength: 6)

                    Image(systemName: "chevron.down")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(AppTheme.textTertiary)
                        .rotationEffect(.degrees(isStageDrawerExpanded ? 180 : 0))
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if isStageDrawerExpanded {
                VStack(alignment: .leading, spacing: 16) {
                    Divider().overlay(AppTheme.surfaceSubtle).padding(.top, 14)

                    // App Skin Theme Palette
                    VStack(alignment: .leading, spacing: 10) {
                        Text("主题皮肤色调")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(AppTheme.textSecondary)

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
                                        VStack(spacing: 5) {
                                            ZStack {
                                                RoundedRectangle(cornerRadius: 13, style: .continuous)
                                                    .fill(
                                                        LinearGradient(
                                                            colors: skin.previewColors,
                                                            startPoint: .topLeading,
                                                            endPoint: .bottomTrailing
                                                        )
                                                    )
                                                    .frame(width: 56, height: 42)
                                                    .overlay(
                                                        RoundedRectangle(cornerRadius: 13, style: .continuous)
                                                            .strokeBorder(
                                                                isSelected ? AppTheme.textPrimary : Color.white.opacity(0.4),
                                                                lineWidth: isSelected ? 2.2 : 0.8
                                                            )
                                                    )
                                                if isSelected {
                                                    Image(systemName: "checkmark.circle.fill")
                                                        .font(.caption.weight(.bold))
                                                        .foregroundStyle(.white)
                                                }
                                            }
                                            Text(skin.displayName)
                                                .font(.caption2.weight(isSelected ? .bold : .medium))
                                                .foregroundStyle(isSelected ? AppTheme.textPrimary : AppTheme.textSecondary)
                                                .lineLimit(1)
                                        }
                                        .frame(width: 62)
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            .padding(.vertical, 2)
                        }
                    }

                    Divider().overlay(AppTheme.surfaceSubtle)

                    // Player Stage Style
                    VStack(alignment: .leading, spacing: 10) {
                        Text("播放器舞台皮肤")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(AppTheme.textSecondary)

                        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                            ForEach(PlayerVisualStyle.allCases) { style in
                                let selected = activePlayerSkin == style
                                Button {
                                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                    playerVisualStyleRaw = style.rawValue
                                } label: {
                                    VStack(spacing: 5) {
                                        Image(systemName: style.systemImage)
                                            .font(.system(size: 16, weight: .semibold))
                                            .foregroundStyle(selected ? env.skinTheme.primaryColor : AppTheme.textSecondary)
                                        Text(style.displayName)
                                            .font(.caption2.weight(selected ? .bold : .medium))
                                            .foregroundStyle(selected ? AppTheme.textPrimary : AppTheme.textSecondary)
                                            .lineLimit(1)
                                    }
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 9)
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

                    Divider().overlay(AppTheme.surfaceSubtle)

                    // 360° Visualizer
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text("360° 环绕律动")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(AppTheme.textPrimary)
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

                    Divider().overlay(AppTheme.surfaceSubtle)

                    // Dynamic Artwork Toggles
                    Toggle(
                        "动态封面取色主题",
                        isOn: Binding(
                            get: { env.dynamicArtworkThemeEnabled },
                            set: { env.dynamicArtworkThemeEnabled = $0 }
                        )
                    )
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(AppTheme.textPrimary)
                    .tint(AppTheme.accentPrimary)

                    Toggle(
                        "动态封面流光动效",
                        isOn: Binding(
                            get: { modes.animatedArtworkEnabled },
                            set: { modes.animatedArtworkEnabled = $0 }
                        )
                    )
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(AppTheme.textPrimary)
                    .tint(AppTheme.accentLavender)
                }
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .padding(16)
        .appearancePlanDSurface(tint: AppTheme.accentLavender)
    }

    // MARK: - Actions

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

// MARK: - Plan D Self-Contained Card Primitives

fileprivate struct AppearancePlanDEmblem: View {
    let icon: String
    let tint: Color
    var size: CGFloat = 40

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.32, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [tint, tint.opacity(0.72)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                .shadow(color: tint.opacity(0.24), radius: 6, y: 3)
            Image(systemName: icon)
                .font(.system(size: size * 0.44, weight: .bold))
                .foregroundStyle(.white)
        }
        .frame(width: size, height: size)
    }
}

fileprivate struct AppearancePlanDPill: View {
    let text: String
    let tint: Color

    var body: some View {
        Text(text)
            .font(.system(size: 11.5, weight: .semibold))
            .foregroundStyle(tint)
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .background(tint.opacity(0.14), in: Capsule())
            .overlay(Capsule().strokeBorder(tint.opacity(0.22), lineWidth: 0.6))
    }
}

fileprivate struct AppearancePlanDTileLabel: View {
    let icon: String
    let title: String
    let pill: String
    let tint: Color
    var minHeight: CGFloat = 116

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top) {
                AppearancePlanDEmblem(icon: icon, tint: tint, size: 40)
                Spacer(minLength: 4)
                Image(systemName: "arrow.up.right")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(AppTheme.textTertiary)
            }

            Spacer(minLength: 4)

            VStack(alignment: .leading, spacing: 6) {
                Text(title)
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(AppTheme.textPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)

                AppearancePlanDPill(text: pill, tint: tint)
            }
        }
        .padding(15)
        .frame(maxWidth: .infinity, minHeight: minHeight, alignment: .leading)
        .appearancePlanDSurface(tint: tint)
        .contentShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
    }
}

fileprivate extension View {
    func appearancePlanDSurface(tint: Color, cornerRadius: CGFloat = 26) -> some View {
        self
            .background(
                LinearGradient(
                    colors: [tint.opacity(0.14), tint.opacity(0.04)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                ),
                in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            )
            .glassCard(cornerRadius: cornerRadius, tint: tint)
    }
}
