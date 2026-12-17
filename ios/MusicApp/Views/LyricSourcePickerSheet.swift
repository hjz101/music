import MusicCore
import SwiftUI

struct LyricSourcePickerSheet: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.dismiss) private var dismiss

    let track: Track

    @State private var candidates: [CrossSourceLyricCandidate] = []
    @State private var isLoading = false
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            ZStack {
                PastelMeshBackground(artworkURL: track.artworkURL, artworkOpacity: 0.16)

                Group {
                    if isLoading && candidates.isEmpty {
                        VStack(spacing: 12) {
                            ProgressView()
                                .tint(AppTheme.accentPrimary)
                            Text("正在跨音源并发搜索歌词候选...")
                                .font(.subheadline)
                                .foregroundStyle(AppTheme.textSecondary)
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else if candidates.isEmpty {
                        VStack(spacing: 14) {
                            Image(systemName: "text.magnifyingglass")
                                .font(.system(size: 38))
                                .foregroundStyle(AppTheme.textTertiary)
                            Text("未搜索到其他词源候选")
                                .font(.headline)
                                .foregroundStyle(AppTheme.textPrimary)
                            Text("可检查已启用的目录音源插件，或点击重试。")
                                .font(.caption)
                                .foregroundStyle(AppTheme.textSecondary)
                            Button {
                                Task { await loadCandidates() }
                            } label: {
                                Label("重新搜索", systemImage: "arrow.clockwise")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(AppTheme.accentInkForeground)
                                    .padding(.horizontal, 16)
                                    .padding(.vertical, 9)
                                    .background(AppTheme.accentInk, in: Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                        .padding(24)
                    } else {
                        List {
                            if let errorMessage {
                                Section {
                                    Text(errorMessage)
                                        .font(.caption)
                                        .foregroundStyle(AppTheme.accentRose)
                                }
                                .listRowBackground(AppTheme.surfaceRow)
                            }

                            Section {
                                ForEach(candidates) { candidate in
                                    Button {
                                        applyCandidate(candidate)
                                    } label: {
                                        VStack(alignment: .leading, spacing: 6) {
                                            HStack(spacing: 6) {
                                                Text(candidate.sourceName)
                                                    .font(.subheadline.weight(.semibold))
                                                    .foregroundStyle(AppTheme.textPrimary)
                                                    .lineLimit(1)

                                                if candidate.document.hasWordTiming {
                                                    GlassBadge(text: "逐字", tint: AppTheme.accentPrimary)
                                                } else if candidate.document.isSynced {
                                                    GlassBadge(text: "时间轴", tint: AppTheme.accentSecondary)
                                                }

                                                if candidate.document.hasTranslation {
                                                    GlassBadge(text: "双语", tint: AppTheme.accentMint)
                                                }

                                                Spacer()

                                                Text("匹配 \(Int(candidate.matchScore.rounded()))%")
                                                    .font(.caption2.monospacedDigit().weight(.semibold))
                                                    .foregroundStyle(AppTheme.textSecondary)
                                            }

                                            Text("\(candidate.matchedTrack.title) · \(candidate.matchedTrack.artist)")
                                                .font(.caption)
                                                .foregroundStyle(AppTheme.textSecondary)
                                                .lineLimit(1)

                                            if !candidate.previewLines.isEmpty {
                                                Text(candidate.previewLines.joined(separator: "\n"))
                                                    .font(.caption2)
                                                    .foregroundStyle(AppTheme.textTertiary)
                                                    .lineLimit(2)
                                                    .padding(.top, 2)
                                            }
                                        }
                                        .padding(.vertical, 4)
                                    }
                                    .buttonStyle(.plain)
                                    .listRowBackground(AppTheme.surfaceRow)
                                }
                            } header: {
                                Text("为「\(track.title)」匹配到 \(candidates.count) 个候选词源")
                            } footer: {
                                Text("选择后将作为本曲自定义歌词保存（含双语翻译），随时可在歌词工具栏还原。")
                            }
                        }
                        .scrollContentBackground(.hidden)
                    }
                }
            }
            .navigationTitle("切换词源")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
                if env.lyricOverrideStore.hasCustomLyric(for: track) {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("还原默认") {
                            try? env.lyricOverrideStore.removeLyric(for: track)
                            env.playerService.reloadCurrentLyrics()
                            dismiss()
                        }
                        .foregroundStyle(AppTheme.accentRose)
                    }
                }
            }
            .task {
                await loadCandidates()
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func loadCandidates() async {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        var providers = env.pluginManager.enabledCatalogProviders()
        providers.append(LRCLIBProvider())
        candidates = await LyricMatcher.searchCrossSourceLyricCandidates(
            for: track,
            providers: providers,
            maxProviders: 7
        )
    }

    private func applyCandidate(_ candidate: CrossSourceLyricCandidate) {
        do {
            _ = try env.lyricOverrideStore.saveLyric(payload: candidate.payload, for: track)
            env.playerService.reloadCurrentLyrics()
            dismiss()
        } catch {
            errorMessage = LogRedactor.redact(error.localizedDescription)
        }
    }
}
