import MusicCore
import SwiftUI

struct LibraryDeduplicateSheet: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.dismiss) private var dismiss

    @State private var durationTolerance: Double = 8.0
    @State private var enableFuzzyMatch = true
    @State private var clusters: [DuplicateCluster] = []
    @State private var customKeepByClusterId: [String: String] = [:]
    @State private var summaryBanner: String?
    @State private var hasScanned = false

    private var totalRedundantCount: Int {
        clusters.reduce(0) { $0 + max(0, $1.candidates.count - 1) }
    }

    var body: some View {
        NavigationStack {
            ZStack {
                PastelMeshBackground()

                List {
                    controlsSection

                    if let summaryBanner {
                        Section {
                            HStack {
                                Label(summaryBanner, systemImage: "info.circle.fill")
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(AppTheme.accentMint)
                                Spacer()
                                Button("知道了") { self.summaryBanner = nil }
                                    .font(.caption.weight(.semibold))
                            }
                            .listRowBackground(AppTheme.surfaceRowActive)
                        }
                    }

                    if clusters.isEmpty {
                        Section {
                            ContentUnavailableView(
                                hasScanned ? "曲库无重复曲目" : "智能重复歌曲清理",
                                systemImage: hasScanned ? "checkmark.circle.fill" : "sparkles.rectangle.stack",
                                description: Text(hasScanned
                                    ? "当前容差设置下未检测到重复版本。"
                                    : "按标准化曲名+歌手模糊匹配与时长容差聚类，并按 Hi-Res > FLAC > 320k > 128k 推荐保留最高音质版本。")
                            )
                            .listRowBackground(Color.clear)
                        }
                    } else {
                        overviewActionSection

                        ForEach(clusters) { cluster in
                            clusterSection(cluster)
                        }
                    }
                }
                .scrollContentBackground(.hidden)
            }
            .navigationTitle("智能去重与高音质优选")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("重新扫描") {
                        runScan()
                    }
                }
            }
            .onAppear {
                if !hasScanned { runScan() }
            }
            .onChange(of: durationTolerance) { _, _ in runScan() }
            .onChange(of: enableFuzzyMatch) { _, _ in runScan() }
        }
    }

    // MARK: - Sections

    private var controlsSection: some View {
        Section {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("时长容差")
                        .font(.subheadline.weight(.medium))
                    Spacer()
                    Text("±\(Int(durationTolerance)) 秒")
                        .font(.caption.monospacedDigit().weight(.semibold))
                        .foregroundStyle(AppTheme.accentPrimary)
                }
                Slider(value: $durationTolerance, in: 2...20, step: 1)
                    .tint(AppTheme.accentPrimary)

                Toggle("启用曲名/歌手模糊匹配（识别括号、Live/Remaster 与轻微拼写差异）", isOn: $enableFuzzyMatch)
                    .font(.caption)
                    .tint(AppTheme.accentPrimary)
            }
            .padding(.vertical, 4)
            .listRowBackground(AppTheme.surfaceRow)
        } header: {
            Text("匹配策略")
        }
    }

    private var overviewActionSection: some View {
        Section {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("发现 \(clusters.count) 组重复曲目")
                            .font(.headline)
                            .foregroundStyle(AppTheme.textPrimary)
                        Text("共 \(totalRedundantCount) 个其他版本。仅迁移收藏、歌单和历史引用，保留本地音频，扫描时仍会显示本地副本。")
                            .font(.caption)
                            .foregroundStyle(AppTheme.textSecondary)
                    }
                    Spacer()
                }

                Button {
                    mergeReferences(in: clusters)
                } label: {
                    Label("按所选版本合并引用（共 \(clusters.count) 组）", systemImage: "wand.and.stars")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(AppTheme.accentPrimary)
            }
            .padding(.vertical, 4)
            .listRowBackground(AppTheme.surfaceRowActive)
        }
    }

    private func clusterSection(_ cluster: DuplicateCluster) -> some View {
        let keepId = customKeepByClusterId[cluster.id] ?? cluster.recommendedKeepId
        return Section {
            ForEach(cluster.candidates) { candidate in
                let isKept = candidate.id == keepId
                Button {
                    customKeepByClusterId[cluster.id] = candidate.id
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: isKept ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(isKept ? AppTheme.accentPrimary : AppTheme.textTertiary)

                        ArtworkView(
                            url: candidate.track.artworkURL,
                            seed: candidate.id,
                            cornerRadius: 8
                        )
                        .frame(width: 40, height: 40)

                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 6) {
                                Text(candidate.track.title)
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(AppTheme.textPrimary)
                                    .lineLimit(1)
                                GlassBadge(
                                    text: candidate.qualityTier.displayName,
                                    tint: qualityTint(candidate.qualityTier)
                                )
                                if candidate.id == cluster.recommendedKeepId {
                                    GlassBadge(text: "推荐保留", tint: AppTheme.accentMint)
                                }
                            }

                            HStack(spacing: 6) {
                                Text("\(candidate.track.artist) · \(sourceLabel(candidate.track))")
                                if let dur = candidate.track.duration, dur > 0 {
                                    Text("· \(formatDuration(dur))")
                                }
                            }
                            .font(.caption)
                            .foregroundStyle(AppTheme.textSecondary)
                            .lineLimit(1)

                            if !candidate.locations.isEmpty {
                                Text(candidate.locations.joined(separator: " / "))
                                    .font(.caption2)
                                    .foregroundStyle(AppTheme.textTertiary)
                                    .lineLimit(1)
                            }
                        }
                        Spacer()
                    }
                }
                .buttonStyle(.plain)
                .listRowBackground(isKept ? AppTheme.surfaceRowActive : AppTheme.surfaceRow)
            }

            Button {
                mergeReferences(in: [cluster])
            } label: {
                Label("将此组引用合并到选中版本", systemImage: "arrow.triangle.merge")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(AppTheme.accentPrimary)
            }
            .listRowBackground(AppTheme.surfaceRow)
        } header: {
            VStack(alignment: .leading, spacing: 2) {
                Text("\(cluster.canonicalTitle) — \(cluster.canonicalArtist)")
                Text(cluster.matchReason)
                    .font(.caption2)
                    .foregroundStyle(AppTheme.textTertiary)
            }
        }
    }

    // MARK: - Actions

    private func runScan() {
        let playlistTuples = env.libraryStore.playlists.map { ($0.name, $0.decodedTracks()) }
        var downloadedQualities: [String: AudioQuality] = [:]
        for record in env.downloadManager.downloadedRecords {
            downloadedQualities[record.trackKey] = record.quality
        }

        let minSim = enableFuzzyMatch ? 0.84 : 1.0
        let found = LibraryDeduplicator.scanLibrary(
            favorites: env.libraryStore.favorites,
            playlists: playlistTuples,
            localTracks: env.localLibraryManager.allTracks,
            downloadedQualities: downloadedQualities,
            durationTolerance: durationTolerance,
            minTitleSimilarity: minSim
        )

        clusters = found
        for cluster in found where !cluster.candidates.contains(where: { $0.id == customKeepByClusterId[cluster.id] }) {
            customKeepByClusterId[cluster.id] = cluster.recommendedKeepId
        }
        hasScanned = true
    }

    private func mergeReferences(in selection: [DuplicateCluster]) {
        let actions = LibraryDeduplicator.planKeepHighestQualityCleanup(
            clusters: selection, customKeepIdByCluster: customKeepByClusterId
        )
        let summary = LibraryDeduplicator.applyCleanup(actions: actions) { oldTrack, newTrack in
            env.migrateTrack(oldTrack, to: newTrack, mergingDuplicate: true)
        }
        runScan()
        if summary.tracksMergedOrRemoved == 0 {
            summaryBanner = "未迁移任何引用。本地文件和独立版本仍保留在曲库中。"
        } else {
            summaryBanner = "已将 \(summary.clustersProcessed) 组中 \(summary.tracksMergedOrRemoved) 个版本的 \(summary.referencesMigrated) 处引用合并到选中版本。本地文件已保留。"
        }
    }

    private func qualityTint(_ tier: TrackQualityTier) -> Color {
        switch tier {
        case .hiRes: return AppTheme.accentLavender
        case .losslessFLAC: return AppTheme.accentMint
        case .lossy320k: return AppTheme.accentPrimary
        case .lossy128k: return AppTheme.accentRose
        case .unknown: return AppTheme.textSecondary
        }
    }

    private func sourceLabel(_ track: Track) -> String {
        switch track.sourceKind {
        case .local: return "本地音频"
        case .webdav: return "WebDAV"
        case .opensubsonic: return "Subsonic"
        case .jellyfin: return "Jellyfin/Emby"
        case .plex: return "Plex"
        case .podcast: return "播客"
        case .plugin: return track.platformCode?.displayName ?? track.sourceId
        }
    }

    private func formatDuration(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds.rounded()))
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}
