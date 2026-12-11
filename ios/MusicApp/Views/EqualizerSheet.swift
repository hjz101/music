import MusicCore
import SwiftUI

struct EqualizerSheet: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let settings = env.equalizerSettings
        NavigationStack {
            ZStack {
                PastelMeshBackground()

                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 18) {
                        Toggle(
                            isOn: Binding(
                                get: { settings.isEnabled },
                                set: { enabled in
                                    var next = env.equalizerSettings
                                    next.isEnabled = enabled
                                    env.equalizerSettings = next
                                }
                            )
                        ) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("启用 5 段均衡器")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(AppTheme.textPrimary)
                                Text(
                                    settings.isEffectivelyActive
                                        ? activeStatusSummary(settings)
                                        : "当前为直通模式（零额外开销）"
                                )
                                    .font(.caption)
                                    .foregroundStyle(AppTheme.textSecondary)
                            }
                        }
                        .tint(AppTheme.accentPrimary)
                        .padding(14)
                        .glassCard(cornerRadius: 20)

                        VStack(alignment: .leading, spacing: 10) {
                            Text("音效预设")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(AppTheme.textPrimary)

                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 8) {
                                    ForEach(EqualizerPreset.allCases, id: \.self) { preset in
                                        let selected = settings.preset == preset
                                        Button {
                                            if preset == .flat {
                                                let keepPreamp = env.equalizerSettings.preampGainDB
                                                let keepBalance = env.equalizerSettings.balance
                                                let keepLoudness = env.equalizerSettings.loudnessNormalizationEnabled
                                                env.equalizerSettings = EqualizerSettings(
                                                    isEnabled: abs(keepPreamp) >= 0.05 || abs(keepBalance) >= 0.01 || keepLoudness,
                                                    preset: .flat,
                                                    bandGainsDB: EqualizerPreset.flat.defaultGainsDB,
                                                    preampGainDB: keepPreamp,
                                                    balance: keepBalance,
                                                    loudnessNormalizationEnabled: keepLoudness
                                                )
                                            } else if preset == .custom {
                                                var next = env.equalizerSettings
                                                next.isEnabled = true
                                                next.preset = .custom
                                                env.equalizerSettings = next
                                            } else {
                                                var next = EqualizerSettings.preset(
                                                    preset,
                                                    enabled: true,
                                                    preampGainDB: env.equalizerSettings.preampGainDB,
                                                    balance: env.equalizerSettings.balance,
                                                    loudnessNormalizationEnabled: env.equalizerSettings.loudnessNormalizationEnabled
                                                )
                                                next.isEnabled = true
                                                env.equalizerSettings = next
                                            }
                                        } label: {
                                            Text(preset.displayName)
                                                .font(.caption.weight(.semibold))
                                                .foregroundStyle(selected ? AppTheme.accentInkForeground : AppTheme.textSecondary)
                                                .padding(.horizontal, 13)
                                                .padding(.vertical, 7)
                                                .background(
                                                    selected ? AppTheme.accentInk : AppTheme.surfacePill,
                                                    in: Capsule()
                                                )
                                                .overlay(
                                                    Capsule().strokeBorder(
                                                        selected ? Color.clear : AppTheme.borderHairline,
                                                        lineWidth: 0.7
                                                    )
                                                )
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                            }
                        }

                        VStack(spacing: 14) {
                            ForEach(0..<EqualizerSettings.bandLabels.count, id: \.self) { index in
                                let gain = index < settings.bandGainsDB.count ? settings.bandGainsDB[index] : 0
                                HStack(spacing: 12) {
                                    Text(EqualizerSettings.bandLabels[index])
                                        .font(.caption.monospacedDigit().weight(.semibold))
                                        .foregroundStyle(AppTheme.textSecondary)
                                        .frame(width: 44, alignment: .leading)

                                    Slider(
                                        value: Binding(
                                            get: {
                                                index < env.equalizerSettings.bandGainsDB.count
                                                    ? env.equalizerSettings.bandGainsDB[index]
                                                    : 0
                                            },
                                            set: { newVal in
                                                var next = env.equalizerSettings
                                                var gains = EqualizerSettings.normalizedGains(next.bandGainsDB)
                                                gains[index] = (newVal * 2).rounded() / 2
                                                next.bandGainsDB = gains
                                                next.preset = .custom
                                                next.isEnabled = true
                                                env.equalizerSettings = next
                                            }
                                        ),
                                        in: EqualizerSettings.minGainDB...EqualizerSettings.maxGainDB
                                    )
                                    .tint(AppTheme.accentPrimary)

                                    Text(String(format: "%+.1f dB", gain))
                                        .font(.caption.monospacedDigit())
                                        .foregroundStyle(abs(gain) < 0.05 ? AppTheme.textTertiary : AppTheme.accentPrimary)
                                        .frame(width: 56, alignment: .trailing)
                                }
                            }
                        }
                        .padding(16)
                        .glassCard(cornerRadius: 22)

                        VStack(alignment: .leading, spacing: 10) {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("前级播放增益（Preamp）")
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(AppTheme.textPrimary)
                                    Text("统一调节播放响度（-6 ~ +6 dB），正增益请注意避免削波")
                                        .font(.caption2)
                                        .foregroundStyle(AppTheme.textSecondary)
                                }
                                Spacer()
                                Text(String(format: "%+.1f dB", settings.preampGainDB))
                                    .font(.caption.monospacedDigit().weight(.semibold))
                                    .foregroundStyle(abs(settings.preampGainDB) < 0.05 ? AppTheme.textTertiary : AppTheme.accentPrimary)
                            }

                            Slider(
                                value: Binding(
                                    get: { env.equalizerSettings.preampGainDB },
                                    set: { newVal in
                                        var next = env.equalizerSettings
                                        let snapped = (newVal * 2).rounded() / 2
                                        next.preampGainDB = snapped
                                        if abs(snapped) >= 0.05 {
                                            next.isEnabled = true
                                        }
                                        env.equalizerSettings = next
                                    }
                                ),
                                in: EqualizerSettings.minPreampDB...EqualizerSettings.maxPreampDB
                            )
                            .tint(AppTheme.accentPrimary)
                        }
                        .padding(16)
                        .glassCard(cornerRadius: 22)

                        VStack(alignment: .leading, spacing: 14) {
                            Toggle(
                                isOn: Binding(
                                    get: { env.equalizerSettings.loudnessNormalizationEnabled },
                                    set: { enabled in
                                        var next = env.equalizerSettings
                                        next.loudnessNormalizationEnabled = enabled
                                        if enabled { next.isEnabled = true }
                                        env.equalizerSettings = next
                                    }
                                )
                            ) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("自动响度均衡（ReplayGain / RMS）")
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(AppTheme.textPrimary)
                                    Text("实时平滑不同曲目与音源的音量差异，防止切歌忽大忽小")
                                        .font(.caption2)
                                        .foregroundStyle(AppTheme.textSecondary)
                                }
                            }
                            .tint(AppTheme.accentPrimary)

                            Divider().opacity(0.35)

                            VStack(alignment: .leading, spacing: 8) {
                                HStack {
                                    Text("左右声道平衡（L / R）")
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(AppTheme.textPrimary)
                                    Spacer()
                                    Button {
                                        var next = env.equalizerSettings
                                        next.balance = 0
                                        env.equalizerSettings = next
                                    } label: {
                                        Text(balanceLabel(settings.balance))
                                            .font(.caption.monospacedDigit().weight(.semibold))
                                            .foregroundStyle(abs(settings.balance) < 0.01 ? AppTheme.textTertiary : AppTheme.accentPrimary)
                                    }
                                    .buttonStyle(.plain)
                                }

                                HStack(spacing: 10) {
                                    Text("L")
                                        .font(.caption2.bold())
                                        .foregroundStyle(AppTheme.textSecondary)
                                    Slider(
                                        value: Binding(
                                            get: { env.equalizerSettings.balance },
                                            set: { newVal in
                                                var next = env.equalizerSettings
                                                let snapped = (newVal * 20).rounded() / 20
                                                next.balance = abs(snapped) < 0.03 ? 0 : snapped
                                                if abs(next.balance) >= 0.01 {
                                                    next.isEnabled = true
                                                }
                                                env.equalizerSettings = next
                                            }
                                        ),
                                        in: EqualizerSettings.minBalance...EqualizerSettings.maxBalance
                                    )
                                    .tint(AppTheme.accentPrimary)
                                    Text("R")
                                        .font(.caption2.bold())
                                        .foregroundStyle(AppTheme.textSecondary)
                                }
                            }
                        }
                        .padding(16)
                        .glassCard(cornerRadius: 22)

                        Text("提示：调节实时生效；AirPlay 隔空播放直传模式下，系统可能会绕过本地音频处理。")
                            .font(.caption2)
                            .foregroundStyle(AppTheme.textTertiary)
                            .padding(.horizontal, 4)
                    }
                    .padding(18)
                }
            }
            .navigationTitle("均衡器")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("重置") {
                        env.equalizerSettings = EqualizerSettings()
                    }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func activeStatusSummary(_ settings: EqualizerSettings) -> String {
        var parts = ["预设：\(settings.preset.displayName)"]
        if abs(settings.preampGainDB) >= 0.05 {
            parts.append(String(format: "前级 %+.1f dB", settings.preampGainDB))
        }
        if settings.loudnessNormalizationEnabled {
            parts.append("响度均衡")
        }
        if abs(settings.balance) >= 0.01 {
            parts.append(balanceLabel(settings.balance))
        }
        return parts.joined(separator: " · ")
    }

    private func balanceLabel(_ balance: Double) -> String {
        if abs(balance) < 0.01 { return "居中" }
        let pct = Int((abs(balance) * 100).rounded())
        return balance < 0 ? "偏左 \(pct)%" : "偏右 \(pct)%"
    }
}

enum TrackSortOption: String, CaseIterable, Identifiable {
    case defaultOrder
    case title
    case artist

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .defaultOrder: return "默认排序"
        case .title: return "按歌名"
        case .artist: return "按歌手"
        }
    }

    func apply(to tracks: [Track], query: String) -> [Track] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let filtered: [Track]
        if trimmed.isEmpty {
            filtered = tracks
        } else {
            filtered = tracks.filter {
                $0.title.localizedCaseInsensitiveContains(trimmed)
                    || $0.artist.localizedCaseInsensitiveContains(trimmed)
                    || ($0.album?.localizedCaseInsensitiveContains(trimmed) == true)
            }
        }
        switch self {
        case .defaultOrder:
            return filtered
        case .title:
            return filtered.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        case .artist:
            return filtered.sorted {
                let cmp = $0.artist.localizedStandardCompare($1.artist)
                if cmp != .orderedSame { return cmp == .orderedAscending }
                return $0.title.localizedStandardCompare($1.title) == .orderedAscending
            }
        }
    }
}

struct BatchAddToPlaylistSheet: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.dismiss) private var dismiss
    let tracks: [Track]

    var body: some View {
        NavigationStack {
            ZStack {
                PastelMeshBackground()
                List {
                    if env.libraryStore.playlists.isEmpty {
                        ContentUnavailableView(
                            "暂无自建歌单",
                            systemImage: "music.note.list",
                            description: Text("请先在曲库页创建一个歌单")
                        )
                        .listRowBackground(Color.clear)
                    } else {
                        ForEach(env.libraryStore.playlists, id: \.playlistId) { playlist in
                            Button {
                                env.libraryStore.addTracks(tracks, toPlaylist: playlist.playlistId)
                                dismiss()
                            } label: {
                                HStack {
                                    Text(playlist.name)
                                        .foregroundStyle(AppTheme.textPrimary)
                                    Spacer()
                                    Text("\(playlist.decodedTracks().count) 首")
                                        .font(.caption)
                                        .foregroundStyle(AppTheme.textSecondary)
                                }
                            }
                            .listRowBackground(AppTheme.surfaceRow)
                        }
                    }
                }
                .scrollContentBackground(.hidden)
            }
            .navigationTitle("批量加入歌单（\(tracks.count) 首）")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium])
    }
}
