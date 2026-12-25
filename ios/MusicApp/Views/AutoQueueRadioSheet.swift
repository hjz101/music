import MusicCore
import SwiftUI

struct AutoQueueRadioSheet: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.dismiss) private var dismiss

    @State private var store: AutoQueueRadioStore
    @State private var recommendations: [AutoQueueCandidateScore] = []
    @State private var feedbackBanner: String?

    init(store: AutoQueueRadioStore = .shared) {
        self._store = State(initialValue: store)
    }

    var body: some View {
        NavigationStack {
            ZStack {
                PastelMeshBackground(artworkURL: activeSeedTrack?.artworkURL, artworkOpacity: 0.16)

                List {
                    headerSection
                    modeAndBatchSection
                    previewSection
                }
                .scrollContentBackground(.hidden)
            }
            .navigationTitle("无限相似电台")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        recomputeRecommendations()
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .accessibilityLabel("刷新推荐预览")
                }
            }
            .onAppear {
                recomputeRecommendations()
            }
            .onChange(of: store.mode) { _, _ in
                recomputeRecommendations()
            }
            .onChange(of: store.batchSize) { _, _ in
                recomputeRecommendations()
            }
            .onChange(of: env.playerService.currentTrack?.id) { _, _ in
                recomputeRecommendations()
            }
        }
    }

    private var activeSeedTrack: Track? {
        env.playerService.currentTrack
            ?? env.libraryStore.playHistory.first
            ?? env.libraryStore.favorites.first
            ?? env.localLibraryManager.allTracks.first
    }

    @ViewBuilder
    private var headerSection: some View {
        Section {
            Toggle(isOn: Binding(
                get: { store.isEnabled },
                set: { store.isEnabled = $0 }
            )) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("自动声学相似续播")
                        .font(.headline)
                        .foregroundStyle(AppTheme.textPrimary)
                    Text("队列即将播完时，按情绪象限、BPM 节拍与歌手关联自动续排下一批歌曲。")
                        .font(.caption)
                        .foregroundStyle(AppTheme.textSecondary)
                }
            }
            .tint(AppTheme.accentPrimary)
            .listRowBackground(AppTheme.surfaceRow)

            if let seed = activeSeedTrack {
                let seedKey = AutoQueueRadioEngine.trackKey(for: seed)
                let mood = TrackMoodProfileCache.shared.profile(for: seedKey)
                    ?? TrackMoodEnergyAnalyzer.heuristicProfile(for: seed)
                let bpm = BPMAndBeatMixAnalyzer.shared.cache.analysis(forKey: seedKey)

                HStack(spacing: 12) {
                    Image(systemName: mood.quadrant.systemImage)
                        .font(.title3)
                        .foregroundStyle(AppTheme.accentPrimary)
                        .frame(width: 40, height: 40)
                        .background(AppTheme.surfaceRowActive, in: RoundedRectangle(cornerRadius: 10, style: .continuous))

                    VStack(alignment: .leading, spacing: 3) {
                        Text("当前种子：\(seed.title)")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(AppTheme.textPrimary)
                            .lineLimit(1)
                        HStack(spacing: 6) {
                            Text(seed.artist)
                                .lineLimit(1)
                            Text("·")
                            Text(mood.quadrant.rawValue)
                            if let bpm, bpm.isReliable {
                                Text("· \(Int(bpm.bpm.rounded())) BPM")
                            }
                        }
                        .font(.caption)
                        .foregroundStyle(AppTheme.textSecondary)
                    }
                    Spacer()
                }
                .listRowBackground(AppTheme.surfaceRow)
            }

            if let summary = feedbackBanner ?? store.lastReasonSummary {
                HStack(spacing: 8) {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(AppTheme.accentPrimary)
                    Text(summary)
                        .font(.caption)
                        .foregroundStyle(AppTheme.textSecondary)
                }
                .listRowBackground(AppTheme.surfaceRow)
            }
        }
    }

    @ViewBuilder
    private var modeAndBatchSection: some View {
        Section("续播策略") {
            ForEach(AutoQueueRadioMode.allCases) { mode in
                Button {
                    store.mode = mode
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: mode.systemImage)
                            .font(.body)
                            .foregroundStyle(store.mode == mode ? AppTheme.accentPrimary : AppTheme.textSecondary)
                            .frame(width: 24)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(mode.displayName)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(AppTheme.textPrimary)
                            Text(mode.subtitle)
                                .font(.caption)
                                .foregroundStyle(AppTheme.textSecondary)
                        }
                        Spacer()
                        if store.mode == mode {
                            Image(systemName: "checkmark")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(AppTheme.accentPrimary)
                        }
                    }
                }
                .listRowBackground(store.mode == mode ? AppTheme.surfaceRowActive : AppTheme.surfaceRow)
            }

            Stepper(
                value: Binding(
                    get: { store.batchSize },
                    set: { store.batchSize = $0 }
                ),
                in: AutoQueueRadioStore.minBatchSize...15
            ) {
                HStack {
                    Text("每次续排曲目数")
                        .foregroundStyle(AppTheme.textPrimary)
                    Spacer()
                    Text("\(store.batchSize) 首")
                        .font(.subheadline.monospacedDigit().weight(.semibold))
                        .foregroundStyle(AppTheme.accentPrimary)
                }
            }
            .listRowBackground(AppTheme.surfaceRow)
        }
    }

    @ViewBuilder
    private var previewSection: some View {
        Section {
            if recommendations.isEmpty {
                Text("暂无可续排的候选歌曲。请先收藏、导入本地音乐或收听更多曲目。")
                    .font(.caption)
                    .foregroundStyle(AppTheme.textSecondary)
                    .listRowBackground(AppTheme.surfaceRow)
            } else {
                ForEach(recommendations) { item in
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(item.track.title)
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(AppTheme.textPrimary)
                                .lineLimit(1)
                            Text(item.track.artist)
                                .font(.caption)
                                .foregroundStyle(AppTheme.textSecondary)
                                .lineLimit(1)
                        }
                        Spacer()
                        VStack(alignment: .trailing, spacing: 3) {
                            Text(item.reason)
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(AppTheme.accentPrimary)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(AppTheme.surfaceRowActive, in: Capsule())
                            Text("匹配 \(Int((item.score * 100).rounded()))%")
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(AppTheme.textTertiary)
                        }
                    }
                    .listRowBackground(AppTheme.surfaceRow)
                }

                Button {
                    enqueueRecommendationsNow()
                } label: {
                    Label("立即续排入队（\(recommendations.count) 首）", systemImage: "text.badge.plus")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(AppTheme.accentPrimary)
                .listRowBackground(AppTheme.surfaceRow)
            }
        } header: {
            Text("下一批推荐预览")
        }
    }

    private func recomputeRecommendations() {
        guard let seed = activeSeedTrack else {
            recommendations = []
            return
        }
        let candidates = env.allCuratableTracks
            + env.libraryStore.favorites
            + env.localLibraryManager.allTracks
            + env.libraryStore.playHistory
        let existingQueueKeys = Set(env.playerService.queue.map { AutoQueueRadioEngine.trackKey(for: $0) })
        let recentHistoryKeys = Set(env.libraryStore.playHistory.prefix(12).map { AutoQueueRadioEngine.trackKey(for: $0) })

        recommendations = AutoQueueRadioEngine.recommendNext(
            seed: seed,
            candidates: candidates,
            existingQueueKeys: existingQueueKeys,
            recentHistoryKeys: recentHistoryKeys,
            mode: store.mode,
            limit: store.batchSize,
            moodCache: TrackMoodProfileCache.shared,
            bpmCache: BPMAndBeatMixAnalyzer.shared.cache
        )
    }

    private func enqueueRecommendationsNow() {
        guard !recommendations.isEmpty else { return }
        let tracks = recommendations.map(\.track)
        let topReason = recommendations.first?.reason
        env.playerService.enqueueNext(tracks)
        store.recordEnqueueSummary(count: tracks.count, topReason: topReason)
        feedbackBanner = "已将 \(tracks.count) 首相似曲目加入下一首播单"
        recomputeRecommendations()
    }
}
