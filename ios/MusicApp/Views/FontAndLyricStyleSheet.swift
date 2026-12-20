import MusicCore
import SwiftUI
import UIKit

/// Unified customization sheet for Global App Font, Dedicated Lyric Font (with `.ttf`/`.otf` import),
/// Lyric Font Size, and Lyric Highlight Color (presets + custom ColorPicker).
struct FontAndLyricStyleSheet: View {
    enum InitialSection: Int {
        case globalFont = 0
        case lyrics = 1
    }

    @Environment(AppEnvironment.self) private var env
    @Environment(\.dismiss) private var dismiss

    @AppStorage(LyricColorPreset.lyricFontIdStorageKey) private var lyricFontId: String = AppFontChoice.followGlobalToken
    @AppStorage(LyricColorPreset.presetStorageKey) private var lyricColorPresetRaw: String = LyricColorPreset.followArtwork.rawValue
    @AppStorage(LyricColorPreset.customHexStorageKey) private var lyricCustomColorHex: String = "#737AF5"
    @AppStorage(LyricColorPreset.lyricFontScaleStorageKey) private var lyricFontScale: Double = 1.0

    @State private var activeSection: Int
    @State private var importNotice: String?

    init(initialSection: InitialSection = .globalFont) {
        _activeSection = State(initialValue: initialSection.rawValue)
    }

    private var activeLyricColorPreset: LyricColorPreset {
        LyricColorPreset(rawValue: lyricColorPresetRaw) ?? .followArtwork
    }

    private var effectiveLyricFontChoice: AppFontChoice {
        if lyricFontId == AppFontChoice.followGlobalToken {
            return env.globalFontChoice
        }
        return AppFontChoice(storedId: lyricFontId)
    }

    private var effectiveLyricHighlightColor: Color {
        activeLyricColorPreset.resolvedColor(
            customHex: lyricCustomColorHex,
            fallback: env.skinTheme.primaryColor
        )
    }

    var body: some View {
        NavigationStack {
            ZStack {
                PastelMeshBackground(
                    artworkURL: env.playerService.currentTrack?.artworkURL,
                    artworkOpacity: 0.14
                )

                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 16) {
                        Picker("样式分类", selection: $activeSection) {
                            Text("全局字体").tag(0)
                            Text("歌词字体与颜色").tag(1)
                        }
                        .pickerStyle(.segmented)

                        if let importNotice {
                            HStack(spacing: 8) {
                                Image(systemName: "checkmark.circle.fill")
                                    .foregroundStyle(AppTheme.accentMint)
                                Text(importNotice)
                                    .font(.caption)
                                    .foregroundStyle(AppTheme.textPrimary)
                                Spacer()
                            }
                            .padding(12)
                            .glassCard(cornerRadius: 14, tint: AppTheme.accentMint)
                        }

                        if activeSection == 0 {
                            globalFontSection
                        } else {
                            lyricStyleSection
                        }

                        customFontLibrarySection
                    }
                    .padding(18)
                }
            }
            .navigationTitle("字体与歌词样式")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                        .fontWeight(.semibold)
                }
            }
        }
    }

    // MARK: - Tab 0: Global App Font

    private var globalFontSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 6) {
                Text("全局预览")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(AppTheme.textTertiary)
                Text("欣然音乐 · 每一首歌都有温度")
                    .font(env.globalFontChoice.font(size: 19, weight: .bold))
                    .foregroundStyle(AppTheme.textPrimary)
                Text("支持系统多款预设与从「文件」导入 .ttf / .otf 字体")
                    .font(env.globalFontChoice.font(size: 13))
                    .foregroundStyle(AppTheme.textSecondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
            .glassCard(cornerRadius: 20)

            VStack(alignment: .leading, spacing: 10) {
                Text("选择全局字体")
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(AppTheme.textPrimary)

                ForEach(BuiltInFontPreset.allCases) { preset in
                    let isSelected = env.globalFontId == preset.rawValue
                    fontRow(
                        title: preset.displayName,
                        subtitle: preset.previewSample,
                        previewFont: preset.font(size: 15, weight: .semibold),
                        isSelected: isSelected
                    ) {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        env.globalFontId = preset.rawValue
                    }
                }

                ForEach(env.customFontManager.importedFonts) { record in
                    let token = AppFontChoice.custom(postScriptName: record.postScriptName).storedId
                    let isSelected = env.globalFontId == token
                    fontRow(
                        title: record.displayName,
                        subtitle: "自定义导入 · \(record.postScriptName)",
                        previewFont: AppFontChoice.custom(postScriptName: record.postScriptName).font(size: 15),
                        isSelected: isSelected
                    ) {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        env.globalFontId = token
                    }
                }
            }
            .padding(14)
            .glassCard(cornerRadius: 20)
        }
    }

    // MARK: - Tab 1: Lyric Font, Size & Color

    private var lyricStyleSection: some View {
        let clampedScale = min(1.35, max(0.85, lyricFontScale))

        return VStack(alignment: .leading, spacing: 14) {
            // Live Lyric Preview Card
            VStack(spacing: 8) {
                Text("我愿化身成一道彩虹")
                    .font(effectiveLyricFontChoice.font(size: 21 * clampedScale, weight: .bold))
                    .foregroundStyle(effectiveLyricHighlightColor)
                    .shadow(color: effectiveLyricHighlightColor.opacity(0.35), radius: 8)
                Text("在即将来临的冬，为你点亮整片星空")
                    .font(effectiveLyricFontChoice.font(size: 15 * clampedScale, weight: .medium))
                    .foregroundStyle(AppTheme.textPrimary.opacity(0.50))
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 20)
            .padding(.horizontal, 14)
            .glassCard(cornerRadius: 20, tint: effectiveLyricHighlightColor)

            // Lyric Highlight Color Picker
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("歌词高亮颜色")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(AppTheme.textPrimary)
                    Spacer()
                    Text(activeLyricColorPreset.displayName)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(effectiveLyricHighlightColor)
                }

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(LyricColorPreset.allCases.filter { $0 != .custom }) { preset in
                            let selected = activeLyricColorPreset == preset
                            let swatch = preset.resolvedColor(customHex: lyricCustomColorHex, fallback: env.skinTheme.primaryColor)
                            Button {
                                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                lyricColorPresetRaw = preset.rawValue
                            } label: {
                                VStack(spacing: 5) {
                                    ZStack {
                                        Circle()
                                            .fill(swatch)
                                            .frame(width: 34, height: 34)
                                            .overlay(
                                                Circle().strokeBorder(
                                                    selected ? AppTheme.textPrimary : AppTheme.borderHairline,
                                                    lineWidth: selected ? 2.2 : 1
                                                )
                                            )
                                        if selected {
                                            Image(systemName: "checkmark")
                                                .font(.caption2.bold())
                                                .foregroundStyle(preset == .pureWhite ? .black : .white)
                                        }
                                    }
                                    Text(preset.displayName)
                                        .font(.system(size: 10, weight: selected ? .bold : .medium))
                                        .foregroundStyle(selected ? AppTheme.textPrimary : AppTheme.textSecondary)
                                        .lineLimit(1)
                                }
                                .frame(width: 52)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.vertical, 2)
                }

                Divider().overlay(AppTheme.surfaceSubtle)

                ColorPicker(
                    selection: Binding(
                        get: {
                            LyricColorPreset.color(fromHex: lyricCustomColorHex) ?? env.skinTheme.primaryColor
                        },
                        set: { newColor in
                            lyricCustomColorHex = LyricColorPreset.hexString(from: newColor)
                            lyricColorPresetRaw = LyricColorPreset.custom.rawValue
                        }
                    ),
                    supportsOpacity: false
                ) {
                    HStack(spacing: 8) {
                        Image(systemName: "eyedropper.halffull")
                            .foregroundStyle(AppTheme.accentPrimary)
                        Text("自定义任意歌词颜色")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(AppTheme.textPrimary)
                    }
                }
            }
            .padding(14)
            .glassCard(cornerRadius: 20)

            // Lyric Font Size Slider
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("歌词字号")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(AppTheme.textPrimary)
                    Spacer()
                    Text("\(Int((clampedScale * 100).rounded()))%")
                        .font(.caption.monospacedDigit().weight(.semibold))
                        .foregroundStyle(AppTheme.accentPrimary)
                }
                Slider(value: $lyricFontScale, in: 0.85...1.35, step: 0.05)
                    .tint(AppTheme.accentPrimary)
            }
            .padding(14)
            .glassCard(cornerRadius: 20)

            // Dedicated Lyric Font Selector
            VStack(alignment: .leading, spacing: 10) {
                Text("歌词字体")
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(AppTheme.textPrimary)

                fontRow(
                    title: "跟随全局字体",
                    subtitle: "当前：\(env.globalFontChoice.displayName(customFonts: env.customFontManager.importedFonts))",
                    previewFont: env.globalFontChoice.font(size: 15, weight: .semibold),
                    isSelected: lyricFontId == AppFontChoice.followGlobalToken
                ) {
                    lyricFontId = AppFontChoice.followGlobalToken
                }

                ForEach(BuiltInFontPreset.allCases) { preset in
                    fontRow(
                        title: preset.displayName,
                        subtitle: preset.previewSample,
                        previewFont: preset.font(size: 15, weight: .semibold),
                        isSelected: lyricFontId == preset.rawValue
                    ) {
                        lyricFontId = preset.rawValue
                    }
                }

                ForEach(env.customFontManager.importedFonts) { record in
                    let token = AppFontChoice.custom(postScriptName: record.postScriptName).storedId
                    fontRow(
                        title: record.displayName,
                        subtitle: "自定义导入 · \(record.postScriptName)",
                        previewFont: AppFontChoice.custom(postScriptName: record.postScriptName).font(size: 15),
                        isSelected: lyricFontId == token
                    ) {
                        lyricFontId = token
                    }
                }
            }
            .padding(14)
            .glassCard(cornerRadius: 20)
        }
    }

    // MARK: - Local .ttf / .otf Font File Importer

    private var customFontLibrarySection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("自定义字体文件（.ttf / .otf）")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(AppTheme.textPrimary)
                    Text("从「文件」App 导入字体后可用于全局或单独用于歌词")
                        .font(.caption)
                        .foregroundStyle(AppTheme.textSecondary)
                }
                Spacer()
                Button {
                    presentFontImporter()
                } label: {
                    Label("导入字体", systemImage: "plus")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(AppTheme.accentInkForeground)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(AppTheme.accentInk, in: Capsule())
                }
                .buttonStyle(.plain)
            }

            if !env.customFontManager.importedFonts.isEmpty {
                ForEach(env.customFontManager.importedFonts) { record in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(record.displayName)
                                .font(AppFontChoice.custom(postScriptName: record.postScriptName).font(size: 14))
                                .foregroundStyle(AppTheme.textPrimary)
                            Text(record.postScriptName)
                                .font(.caption2)
                                .foregroundStyle(AppTheme.textTertiary)
                        }
                        Spacer()
                        Button(role: .destructive) {
                            let token = AppFontChoice.custom(postScriptName: record.postScriptName).storedId
                            if env.globalFontId == token {
                                env.globalFontId = BuiltInFontPreset.system.rawValue
                            }
                            if lyricFontId == token {
                                lyricFontId = AppFontChoice.followGlobalToken
                            }
                            env.customFontManager.deleteFont(record)
                            importNotice = "已移除自定义字体「\(record.displayName)」"
                        } label: {
                            Image(systemName: "trash")
                                .font(.caption)
                                .foregroundStyle(AppTheme.accentRose)
                                .padding(7)
                                .background(AppTheme.accentRose.opacity(0.12), in: Circle())
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.vertical, 2)
                }
            }
        }
        .padding(14)
        .glassCard(cornerRadius: 20)
    }

    private func fontRow(
        title: String,
        subtitle: String,
        previewFont: Font,
        isSelected: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(previewFont)
                        .foregroundStyle(AppTheme.textPrimary)
                    Text(subtitle)
                        .font(.caption2)
                        .foregroundStyle(AppTheme.textSecondary)
                }
                Spacer()
                if isSelected {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(AppTheme.accentPrimary)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .background(
                isSelected ? AppTheme.accentPrimary.opacity(0.12) : AppTheme.surfaceSubtle,
                in: RoundedRectangle(cornerRadius: 12, style: .continuous)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func presentFontImporter() {
        DocumentPickerPresenter.shared.present(mode: .fontFiles) { urls in
            guard let url = urls.first else { return }
            let accessed = url.startAccessingSecurityScopedResource()
            defer {
                if accessed { url.stopAccessingSecurityScopedResource() }
                DocumentPickerPresenter.cleanupTemporaryCopyIfNeeded(url)
            }
            do {
                let record = try env.customFontManager.importFont(from: url)
                let token = AppFontChoice.custom(postScriptName: record.postScriptName).storedId
                if activeSection == 0 {
                    env.globalFontId = token
                } else {
                    lyricFontId = token
                }
                importNotice = "已导入并启用字体「\(record.displayName)」"
            } catch {
                importNotice = LogRedactor.redact(error.localizedDescription)
            }
        }
    }
}
