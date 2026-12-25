import MusicCore
import SwiftUI

struct LyricPhoneticSettingsSheet: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.dismiss) private var dismiss

    @Bindable var store: LyricPhoneticStore
    var document: LyricDocument? = nil
    var track: Track? = nil

    init(
        store: LyricPhoneticStore = .shared,
        document: LyricDocument? = nil,
        track: Track? = nil
    ) {
        self.store = store
        self.document = document
        self.track = track
    }

    private var activeDocument: LyricDocument? {
        document ?? env.playerService.lyrics
    }

    private var activeTrack: Track? {
        track ?? env.playerService.currentTrack
    }

    private var detectedScript: LyricScriptKind {
        guard let activeDocument else { return .other }
        return LyricPhoneticAnnotator.detectScript(in: activeDocument)
    }

    private var previewPairs: [(original: String, phonetic: String?)] {
        if let doc = activeDocument {
            let candidates = doc.lines
                .map(\.text)
                .filter { !LyricPhoneticAnnotator.shouldSkipLine($0) }
                .prefix(4)
            if !candidates.isEmpty {
                let docScript = LyricPhoneticAnnotator.detectScript(in: doc)
                return candidates.map { line in
                    (
                        line,
                        LyricPhoneticAnnotator.annotateLine(line, mode: store.mode, documentScript: docScript)
                    )
                }
            }
        }

        // Fallback sample lines so users can immediately preview every phonetic mode.
        let samples: [String]
        switch store.mode {
        case .japaneseRomaji, .japaneseKana:
            samples = ["桜が咲く夜に君を想う", "東京の空を見上げて"]
        case .koreanRomaji:
            samples = ["사랑해 너를 기다려", "음악이 흐르는 밤"]
        case .cantoneseJyutping:
            samples = ["我係真係好鍾意你", "冷雨夜風吹過海"]
        case .auto, .off:
            samples = ["桜が咲く夜に君を想う", "사랑해 너를 기다려", "我係真係好鍾意你"]
        }
        return samples.map { line in
            (line, LyricPhoneticAnnotator.annotateLine(line, mode: store.mode))
        }
    }

    var body: some View {
        NavigationStack {
            ZStack {
                PastelMeshBackground(artworkURL: activeTrack?.artworkURL, artworkOpacity: 0.16)

                ScrollView {
                    VStack(spacing: 16) {
                        headerCard
                        modeSelectorCard
                        livePreviewCard
                        typographyCard
                    }
                    .padding(18)
                }
            }
            .navigationTitle("外语歌词注音")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("重置") {
                        withAnimation(.snappy) {
                            store.resetDefaults()
                        }
                    }
                    .foregroundStyle(AppTheme.accentPrimary)
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private var headerCard: some View {
        HStack(spacing: 12) {
            if let activeTrack {
                ArtworkView(url: activeTrack.artworkURL, seed: activeTrack.id, cornerRadius: 12)
                    .frame(width: 48, height: 48)
            } else {
                ZStack {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(AppTheme.primaryGradient)
                    Image(systemName: "character.phonetic")
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(.white)
                }
                .frame(width: 48, height: 48)
            }

            VStack(alignment: .leading, spacing: 3) {
                Text(activeTrack?.title ?? "实时注音引擎")
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(AppTheme.textPrimary)
                    .lineLimit(1)
                Text(activeTrack?.artist ?? "支持日语假名/罗马音、韩语罗马音、粤语粤拼")
                    .font(.caption)
                    .foregroundStyle(AppTheme.textSecondary)
                    .lineLimit(1)
            }

            Spacer()

            if activeDocument != nil {
                GlassBadge(
                    text: "识别：\(detectedScript.displayName)",
                    tint: detectedScript == .other ? AppTheme.textSecondary : AppTheme.accentPrimary
                )
            }
        }
        .padding(14)
        .glassCard(cornerRadius: 20)
    }

    private var modeSelectorCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("注音模式")
                .font(.caption.weight(.semibold))
                .foregroundStyle(AppTheme.textSecondary)
                .padding(.horizontal, 2)

            VStack(spacing: 8) {
                ForEach(LyricPhoneticMode.allCases) { mode in
                    let isSelected = store.mode == mode
                    Button {
                        withAnimation(.snappy) {
                            store.mode = mode
                        }
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: iconName(for: mode))
                                .font(.system(size: 16, weight: .semibold))
                                .foregroundStyle(isSelected ? AppTheme.accentPrimary : AppTheme.textSecondary)
                                .frame(width: 28, height: 28)
                                .background(
                                    (isSelected ? AppTheme.accentPrimary.opacity(0.14) : AppTheme.surfaceSubtle),
                                    in: Circle()
                                )

                            VStack(alignment: .leading, spacing: 2) {
                                Text(mode.displayName)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(AppTheme.textPrimary)
                                Text(mode.subtitle)
                                    .font(.caption2)
                                    .foregroundStyle(AppTheme.textSecondary)
                            }

                            Spacer()

                            Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                                .font(.system(size: 18))
                                .foregroundStyle(isSelected ? AppTheme.accentPrimary : AppTheme.textTertiary)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 10)
                        .background(
                            isSelected ? AppTheme.surfaceRowActive : AppTheme.surfaceRow,
                            in: RoundedRectangle(cornerRadius: 14, style: .continuous)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .strokeBorder(
                                    isSelected ? AppTheme.accentPrimary.opacity(0.55) : AppTheme.borderHairline.opacity(0.45),
                                    lineWidth: isSelected ? 1.1 : 0.6
                                )
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(16)
        .glassCard(cornerRadius: 22)
    }

    private var livePreviewCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("实时渲染预览")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(AppTheme.textSecondary)
                Spacer()
                GlassBadge(text: store.mode.shortLabel, tint: AppTheme.accentSecondary)
            }

            VStack(alignment: .leading, spacing: 12) {
                ForEach(Array(previewPairs.enumerated()), id: \.offset) { _, pair in
                    VStack(alignment: .leading, spacing: 3) {
                        if let phonetic = pair.phonetic, store.mode != .off {
                            Text(phonetic)
                                .font(.system(size: 12.0 * store.fontScale, weight: .medium, design: .rounded))
                                .foregroundStyle(AppTheme.accentPrimary.opacity(store.opacity))
                        }
                        Text(pair.original)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(AppTheme.textPrimary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }

                if store.mode == .off {
                    Text("当前已关闭注音，选择上方任意模式即可实时预览。")
                        .font(.caption)
                        .foregroundStyle(AppTheme.textTertiary)
                }
            }
            .padding(14)
            .background(AppTheme.surfaceRow, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .padding(16)
        .glassCard(cornerRadius: 22)
    }

    private var typographyCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("字号与透明度")
                .font(.caption.weight(.semibold))
                .foregroundStyle(AppTheme.textSecondary)

            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("注音字号缩放")
                        .font(.subheadline)
                        .foregroundStyle(AppTheme.textPrimary)
                    Spacer()
                    Text(String(format: "%.0f%%", store.fontScale * 100))
                        .font(.caption.monospacedDigit().weight(.semibold))
                        .foregroundStyle(AppTheme.accentPrimary)
                }
                Slider(value: $store.fontScale, in: 0.7...1.4, step: 0.05)
                    .tint(AppTheme.accentPrimary)
            }

            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("注音透明度")
                        .font(.subheadline)
                        .foregroundStyle(AppTheme.textPrimary)
                    Spacer()
                    Text(String(format: "%.0f%%", store.opacity * 100))
                        .font(.caption.monospacedDigit().weight(.semibold))
                        .foregroundStyle(AppTheme.accentSecondary)
                }
                Slider(value: $store.opacity, in: 0.35...1.0, step: 0.05)
                    .tint(AppTheme.accentSecondary)
            }
        }
        .padding(16)
        .glassCard(cornerRadius: 22)
    }

    private func iconName(for mode: LyricPhoneticMode) -> String {
        switch mode {
        case .off: return "eye.slash"
        case .auto: return "sparkles"
        case .japaneseRomaji: return "a.book.closed"
        case .japaneseKana: return "character.ja"
        case .koreanRomaji: return "character.ko"
        case .cantoneseJyutping: return "character.zh"
        }
    }
}
