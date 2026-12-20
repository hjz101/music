import MusicCore
import SwiftUI

struct ListeningStatsView: View {
    @Environment(AppEnvironment.self) private var env
    @State private var selectedPeriod: ListeningStatsPeriod = .allTime
    @State private var stats: ListeningStats?
    @State private var heatmap: ListeningHeatmapSummary?
    @State private var selectedHeatmapCell: ListeningHeatmapCell?
    @State private var showRecapPoster = false
    @State private var showWrappedStory = false
    @State private var showFilmstripDiary = false

    var body: some View {
        ZStack {
            PastelMeshBackground(artworkURL: env.playerService.currentTrack?.artworkURL, artworkOpacity: 0.16)

            if showFilmstripDiary {
                if env.libraryStore.playHistory.isEmpty {
                    ContentUnavailableView(
                        "暂无听歌日记",
                        systemImage: "film",
                        description: Text("播放歌曲后会自动按时间轴记录你的声音胶片")
                    )
                } else {
                    SoundFilmstripTimelineView(tracks: env.libraryStore.playHistory) { idx in
                        env.playerService.play(tracks: env.libraryStore.playHistory, startIndex: idx)
                    }
                }
            } else if let currentStats = stats {
                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 20) {
                        Picker("统计周期", selection: $selectedPeriod) {
                            ForEach(ListeningStatsPeriod.allCases) { period in
                                Text(period.displayName).tag(period)
                            }
                        }
                        .pickerStyle(.segmented)

                        if currentStats.totalPlays > 0 {
                            summaryGrid(currentStats)
                            if let heatmap, heatmap.activeDays > 0 {
                                heatmapSection(heatmap)
                            }
                            sourceBreakdownSection(currentStats)

                            if !currentStats.topArtists.isEmpty {
                                topArtistsSection(currentStats.topArtists)
                            }

                            if !currentStats.topTracks.isEmpty {
                                topTracksSection(currentStats.topTracks)
                            }
                        } else {
                            if let heatmap, heatmap.activeDays > 0 {
                                heatmapSection(heatmap)
                            }
                            ContentUnavailableView(
                                selectedPeriod == .allTime ? "暂无听歌统计" : "\(selectedPeriod.displayName)暂无播放记录",
                                systemImage: "chart.bar.xaxis",
                                description: Text("播放歌曲后会自动统计收听时长、最常听歌曲与歌手排行")
                            )
                            .padding(.top, 24)
                        }
                    }
                    .padding(.horizontal, 18)
                    .padding(.top, 8)
                    .padding(.bottom, env.playerService.currentTrack == nil ? 36 : 108)
                }
                .refreshable {
                    reloadStats()
                }
            } else {
                ProgressView()
                    .tint(AppTheme.accentInk)
            }
        }
        .navigationTitle(showFilmstripDiary ? "听歌日记" : "听歌统计")
        .navigationBarTitleDisplayMode(.large)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button {
                    withAnimation(.spring(response: 0.32, dampingFraction: 0.85)) {
                        showFilmstripDiary.toggle()
                    }
                } label: {
                    Image(systemName: showFilmstripDiary ? "chart.bar.fill" : "film")
                }
                .accessibilityLabel(showFilmstripDiary ? "查看听歌统计" : "查看声音胶片时间轴")

                Button {
                    showWrappedStory = true
                } label: {
                    Label("互动报告", systemImage: "sparkles.tv")
                        .font(.subheadline.weight(.semibold))
                }
                .disabled((stats?.totalPlays ?? 0) == 0)

                Button {
                    showRecapPoster = true
                } label: {
                    Label("回顾海报", systemImage: "square.and.arrow.up")
                        .font(.subheadline.weight(.semibold))
                }
                .disabled((stats?.totalPlays ?? 0) == 0)
            }
        }
        .sheet(isPresented: $showRecapPoster) {
            ListeningRecapPosterView(initialPeriod: selectedPeriod)
                .environment(env)
                .preferredColorScheme(env.appearanceMode.colorScheme)
        }
        .fullScreenCover(isPresented: $showWrappedStory) {
            ListeningWrappedStoryView(initialPeriod: selectedPeriod)
                .environment(env)
        }
        .task {
            reloadStats()
        }
        .onChange(of: selectedPeriod) { _, _ in
            reloadStats()
        }
        .onChange(of: env.libraryStore.historyRevision) { _, _ in
            reloadStats()
        }
    }

    private func reloadStats() {
        stats = env.libraryStore.computeListeningStats(period: selectedPeriod)
        let freshHeatmap = env.libraryStore.compute365DayHeatmap()
        heatmap = freshHeatmap
        if let prevId = selectedHeatmapCell?.id {
            selectedHeatmapCell = freshHeatmap.cells.first(where: { $0.id == prevId })
        }
    }

    private func heatmapSection(_ summary: ListeningHeatmapSummary) -> some View {
        let totalSlots = summary.leadingWeekdayOffset + summary.cells.count
        let weekCount = (totalSlots + 6) / 7
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("365 天听歌热力图")
                    .font(.headline)
                    .foregroundStyle(AppTheme.textPrimary)
                Spacer()
                Text("活跃 \(summary.activeDays) 天 · 最长连续 \(summary.longestStreakDays) 天")
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(AppTheme.textSecondary)
            }

            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 3) {
                        ForEach(0..<weekCount, id: \.self) { week in
                            VStack(spacing: 3) {
                                ForEach(0..<7, id: \.self) { day in
                                    let slot = week * 7 + day
                                    let idx = slot - summary.leadingWeekdayOffset
                                    if idx >= 0 && idx < summary.cells.count {
                                        let cell = summary.cells[idx]
                                        RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                                            .fill(heatmapColor(for: cell.level))
                                            .frame(width: 11, height: 11)
                                            .overlay(
                                                RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                                                    .strokeBorder(
                                                        selectedHeatmapCell?.id == cell.id ? AppTheme.textPrimary : .clear,
                                                        lineWidth: 1
                                                    )
                                            )
                                            .onTapGesture {
                                                selectedHeatmapCell = cell
                                            }
                                    } else {
                                        Color.clear.frame(width: 11, height: 11)
                                    }
                                }
                            }
                            .id(week)
                        }
                    }
                    .padding(.vertical, 2)
                }
                .onAppear {
                    if weekCount > 0 {
                        proxy.scrollTo(weekCount - 1, anchor: .trailing)
                    }
                }
            }

            HStack {
                if let cell = selectedHeatmapCell {
                    let mins = Int((cell.listenSeconds / 60.0).rounded())
                    Text("\(cell.id) · 播放 \(cell.playCount) 次 · \(mins) 分钟")
                        .font(.caption2.monospacedDigit().weight(.medium))
                        .foregroundStyle(AppTheme.accentPrimary)
                } else {
                    Text("当前连续 \(summary.currentStreakDays) 天 · 轻点任意方格查看当日详情")
                        .font(.caption2)
                        .foregroundStyle(AppTheme.textTertiary)
                }
                Spacer()
                HStack(spacing: 3) {
                    Text("少")
                        .font(.caption2)
                        .foregroundStyle(AppTheme.textTertiary)
                    ForEach(0...4, id: \.self) { lvl in
                        RoundedRectangle(cornerRadius: 2, style: .continuous)
                            .fill(heatmapColor(for: lvl))
                            .frame(width: 9, height: 9)
                    }
                    Text("多")
                        .font(.caption2)
                        .foregroundStyle(AppTheme.textTertiary)
                }
            }
        }
        .padding(16)
        .glassCard(cornerRadius: 22)
    }

    private func heatmapColor(for level: Int) -> Color {
        switch level {
        case 1: return AppTheme.accentPrimary.opacity(0.28)
        case 2: return AppTheme.accentPrimary.opacity(0.50)
        case 3: return AppTheme.accentPrimary.opacity(0.76)
        case 4: return AppTheme.accentPrimary
        default: return AppTheme.surfaceRowActive
        }
    }

    private func summaryGrid(_ stats: ListeningStats) -> some View {
        let columns = [
            GridItem(.flexible(), spacing: 12),
            GridItem(.flexible(), spacing: 12),
            GridItem(.flexible(), spacing: 12)
        ]
        return LazyVGrid(columns: columns, spacing: 12) {
            statTile(title: "总播放", value: "\(stats.totalPlays)", unit: "次", tint: AppTheme.accentPrimary)
            statTile(title: "累计时长", value: formatDurationValue(stats.totalListenSeconds), unit: formatDurationUnit(stats.totalListenSeconds), tint: AppTheme.accentRose)
            statTile(title: "听过曲目", value: "\(stats.uniqueTrackCount)", unit: "首", tint: AppTheme.accentMint)
        }
    }

    private func statTile(title: String, value: String, unit: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.caption)
                .foregroundStyle(AppTheme.textSecondary)
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(value)
                    .font(.title2.bold().monospacedDigit())
                    .foregroundStyle(AppTheme.textPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                Text(unit)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(tint)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .glassCard(cornerRadius: 20, tint: tint)
    }

    private func sourceBreakdownSection(_ stats: ListeningStats) -> some View {
        let items: [(String, Int, Color)] = [
            ("在线插件", stats.sourceCounts[.plugin] ?? 0, AppTheme.accentPrimary),
            ("本地音乐", stats.sourceCounts[.local] ?? 0, AppTheme.accentLavender),
            ("WebDAV", stats.sourceCounts[.webdav] ?? 0, AppTheme.accentMint),
            ("Subsonic", stats.sourceCounts[.opensubsonic] ?? 0, AppTheme.accentRose)
        ].filter { $0.1 > 0 }

        return VStack(alignment: .leading, spacing: 10) {
            GlassSectionHeader(title: "音源分布")
            VStack(spacing: 10) {
                ForEach(items, id: \.0) { label, count, tint in
                    let ratio = stats.totalPlays > 0 ? Double(count) / Double(stats.totalPlays) : 0
                    VStack(alignment: .leading, spacing: 5) {
                        HStack {
                            Text(label)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(AppTheme.textPrimary)
                            Spacer()
                            Text("\(count) 次 · \(Int((ratio * 100).rounded()))%")
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(AppTheme.textSecondary)
                        }
                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                Capsule().fill(AppTheme.surfaceSubtle)
                                Capsule()
                                    .fill(tint)
                                    .frame(width: max(8, geo.size.width * ratio))
                            }
                        }
                        .frame(height: 6)
                    }
                }
            }
            .padding(14)
            .glassCard(cornerRadius: 20)
        }
    }

    private func topArtistsSection(_ artists: [TopArtistStat]) -> some View {
        let maxPlays = max(1, artists.first?.playCount ?? 1)
        return VStack(alignment: .leading, spacing: 10) {
            GlassSectionHeader(title: "最常听歌手")
            VStack(spacing: 12) {
                ForEach(Array(artists.enumerated()), id: \.element.id) { idx, item in
                    let isNavigable = EntityDetailAggregator.isMeaningfulName(item.artist)
                    Group {
                        if isNavigable {
                            NavigationLink {
                                EntityDetailView(
                                    query: MusicEntityQuery(
                                        kind: .artist,
                                        name: EntityDetailAggregator.primaryArtistName(from: item.artist)
                                    )
                                )
                            } label: {
                                topArtistRowContent(idx: idx, item: item, maxPlays: maxPlays, showChevron: true)
                            }
                            .buttonStyle(.plain)
                        } else {
                            topArtistRowContent(idx: idx, item: item, maxPlays: maxPlays, showChevron: false)
                        }
                    }
                }
            }
            .padding(14)
            .glassCard(cornerRadius: 20)
        }
    }

    private func topArtistRowContent(idx: Int, item: TopArtistStat, maxPlays: Int, showChevron: Bool) -> some View {
        HStack(spacing: 12) {
            Text("\(idx + 1)")
                .font(.caption.bold().monospacedDigit())
                .foregroundStyle(idx == 0 ? AppTheme.accentPrimary : AppTheme.textTertiary)
                .frame(width: 20)
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(item.artist)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(AppTheme.textPrimary)
                        .lineLimit(1)
                    Spacer()
                    Text("\(item.playCount) 次")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(AppTheme.textSecondary)
                    if showChevron {
                        Image(systemName: "chevron.right")
                            .font(.caption2.bold())
                            .foregroundStyle(AppTheme.textTertiary)
                    }
                }
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(AppTheme.surfaceSubtle)
                        Capsule()
                            .fill(AppTheme.primaryGradient)
                            .frame(width: max(8, geo.size.width * (Double(item.playCount) / Double(maxPlays))))
                    }
                }
                .frame(height: 5)
            }
        }
    }

    private func topTracksSection(_ tracks: [TopTrackStat]) -> some View {
        let playlist = tracks.map(\.track)
        return VStack(alignment: .leading, spacing: 10) {
            GlassSectionHeader(
                title: "最常听歌曲",
                actionTitle: "播放全部",
                action: {
                    env.playerService.play(tracks: playlist, startIndex: 0)
                }
            )
            VStack(spacing: 0) {
                ForEach(Array(tracks.enumerated()), id: \.element.id) { idx, stat in
                    Button {
                        env.playerService.play(tracks: playlist, startIndex: idx)
                    } label: {
                        HStack(spacing: 10) {
                            Text("\(idx + 1)")
                                .font(.caption.bold().monospacedDigit())
                                .foregroundStyle(idx < 3 ? AppTheme.accentPrimary : AppTheme.textTertiary)
                                .frame(width: 20)
                            TrackRowContent(
                                track: stat.track,
                                isPlaying: env.playerService.currentTrack?.id == stat.track.id
                                    && env.playerService.currentTrack?.sourceId == stat.track.sourceId,
                                isDownloaded: env.downloadManager.isDownloaded(stat.track)
                            )
                            Text("\(stat.playCount)次")
                                .font(.caption2.monospacedDigit().weight(.semibold))
                                .foregroundStyle(AppTheme.textSecondary)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(AppTheme.surfaceSubtle, in: Capsule())
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 10)
                    }
                    .buttonStyle(.plain)

                    if idx < tracks.count - 1 {
                        Divider()
                            .overlay(AppTheme.surfaceSubtle)
                            .padding(.leading, 44)
                    }
                }
            }
            .glassCard(cornerRadius: 22)
        }
    }

    private func formatDurationValue(_ seconds: TimeInterval) -> String {
        if seconds >= 3600 {
            return String(format: "%.1f", seconds / 3600)
        }
        if seconds >= 60 {
            return "\(Int((seconds / 60).rounded()))"
        }
        return "\(max(0, Int(seconds.rounded())))"
    }

    private func formatDurationUnit(_ seconds: TimeInterval) -> String {
        if seconds >= 3600 { return "小时" }
        if seconds >= 60 { return "分钟" }
        return "秒"
    }
}
