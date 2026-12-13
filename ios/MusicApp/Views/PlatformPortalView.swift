import MusicCore
import SwiftUI

struct PlatformPortalView: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.colorScheme) private var colorScheme

    let platform: PlatformCode
    let title: String
    var preferredSourceId: String? = nil
    var onOpenSourceConfig: (() -> Void)? = nil

    @State private var topListGroups: [TopListGroup] = []
    @State private var featuredCharts: [FeaturedChartPreview] = []
    @State private var dailyTracks: [Track] = []
    @State private var freshTracks: [Track] = []
    @State private var newAlbums: [OfficialAlbumSummary] = []
    @State private var recommendSheets: [RemotePlaylist] = []
    @State private var primaryOrigin: CatalogDataOrigin?
    @State private var isLoading = false
    @State private var hasCompletedInitialLoad = false
    @State private var errorMessage: String?
    @State private var showAllChartsSheet = false
    @State private var showAlbumsSheetMode: AlbumSheetMode?
    @State private var showAllFreshTracksSheet = false
    @State private var showAllPlaylistsSheet = false
    @State private var showInPlatformSearchSheet = false
    @State private var trackForPlaylist: Track?
    @State private var loadGeneration: UInt64 = 0

    private enum AlbumSheetMode: String, Identifiable {
        case albumChart = "专辑榜"
        case newReleases = "新专速递"
        var id: String { rawValue }
    }

    private var matchingProviders: [any MusicSourceProvider] {
        env.pluginManager.catalogProviders(forPlatform: platform, preferredSourceId: preferredSourceId)
    }

    private var allCharts: [TopListSummary] {
        topListGroups.flatMap(\.lists)
    }

    private var albumRelatedCharts: [TopListSummary] {
        let keywords = ["专辑", "新碟", "畅销", "数字专辑", "热销"]
        let matched = allCharts.filter { item in
            keywords.contains { item.title.localizedCaseInsensitiveContains($0) }
        }
        return matched
    }

    private var todayBadgeText: String {
        let comps = Calendar.current.dateComponents([.month, .day], from: Date())
        let m = comps.month ?? 1
        let d = comps.day ?? 1
        return "\(m)月\(d)日"
    }

    private var dailySubtitleText: String {
        let titles = dailyTracks.prefix(2).map(\.title)
        if titles.count >= 2 {
            return "\(titles[0]) · \(titles[1])"
        } else if let first = titles.first {
            return first
        }
        return "\(title)精选推荐好歌"
    }

    private var isPortalCompletelyEmpty: Bool {
        dailyTracks.isEmpty && allCharts.isEmpty && freshTracks.isEmpty && recommendSheets.isEmpty && newAlbums.isEmpty
    }

    var body: some View {
        Group {
            if hasCompletedInitialLoad && !isLoading && isPortalCompletelyEmpty && matchingProviders.isEmpty {
                VStack {
                    Spacer()
                    emptyCatalogCapabilityView
                    Spacer()
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 20) {
                        daily30HeroCard

                        if !featuredCharts.isEmpty {
                            featuredChartsGrid
                        } else if isLoading {
                            loadingFeaturedPlaceholders
                        }

                        quickEntryPillsRow

                        if let errorMessage, isPortalCompletelyEmpty {
                            Text(errorMessage)
                                .font(.footnote)
                                .foregroundStyle(AppTheme.accentRose)
                                .padding(14)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .glassCard(cornerRadius: 16)
                        }

                        freshTracksSection

                        if !recommendSheets.isEmpty {
                            discoverPlaylistsSection
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
                    .padding(.bottom, env.playerService.currentTrack == nil ? 96 : 156)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .refreshable {
                    await loadPortalData(forceRefresh: true)
                }
            }
        }
        .background {
            portalBackground
        }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.hidden, for: .navigationBar)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button {
                    showInPlatformSearchSheet = true
                } label: {
                    Image(systemName: "magnifyingglass")
                        .font(.subheadline.weight(.semibold))
                }
                if let onOpenSourceConfig {
                    Button {
                        onOpenSourceConfig()
                    } label: {
                        Image(systemName: "slider.horizontal.3")
                            .font(.subheadline.weight(.semibold))
                    }
                }
            }
        }
        .task(id: [platform.code, preferredSourceId ?? ""] + matchingProviders.map(\.sourceId)) {
            await loadPortalData(forceRefresh: false)
        }
        .sheet(isPresented: $showAllChartsSheet) {
            allChartsSheet
                .environment(env)
                .preferredColorScheme(env.appearanceMode.colorScheme)
        }
        .sheet(item: $showAlbumsSheetMode) { mode in
            OfficialAlbumsSheet(
                platform: platform,
                platformTitle: title,
                modeTitle: mode.rawValue,
                albums: newAlbums,
                albumCharts: albumRelatedCharts,
                pluginProviders: matchingProviders
            )
            .environment(env)
            .preferredColorScheme(env.appearanceMode.colorScheme)
        }
        .sheet(isPresented: $showAllFreshTracksSheet) {
            allTracksListSheet(
                title: "今天，听点新鲜的",
                tracks: freshTracks.isEmpty ? dailyTracks : freshTracks
            )
            .environment(env)
            .preferredColorScheme(env.appearanceMode.colorScheme)
        }
        .sheet(isPresented: $showAllPlaylistsSheet) {
            allPlaylistsGridSheet
                .environment(env)
                .preferredColorScheme(env.appearanceMode.colorScheme)
        }
        .sheet(isPresented: $showInPlatformSearchSheet) {
            PlatformScopedSearchSheet(
                platform: platform,
                platformTitle: title,
                providers: matchingProviders
            )
            .environment(env)
            .preferredColorScheme(env.appearanceMode.colorScheme)
        }
        .sheet(item: $trackForPlaylist) { track in
            AddToPlaylistSheet(track: track)
                .environment(env)
                .preferredColorScheme(env.appearanceMode.colorScheme)
        }
    }

    // MARK: - Background

    private var portalBackground: some View {
        let isDark = colorScheme == .dark
        return ZStack {
            if isDark {
                Color(red: 0.035, green: 0.04, blue: 0.055)
                    .ignoresSafeArea()
            } else {
                PastelMeshBackground(
                    artworkURL: dailyTracks.first?.artworkURL ?? env.playerService.currentTrack?.artworkURL,
                    artworkOpacity: 0.12
                )
            }
        }
    }

    // MARK: - 1. Daily 30 Hero Banner (每日 30 首)

    private var daily30HeroCard: some View {
        let isDark = colorScheme == .dark
        let artworks = Array(dailyTracks.compactMap(\.artworkURL).prefix(3))

        return HStack(alignment: .center, spacing: 14) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 6) {
                    Text(todayBadgeText)
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(.white.opacity(0.92))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(Color.white.opacity(0.16), in: Capsule())

                    if let origin = primaryOrigin {
                        Text(origin.badgeText)
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(origin.isOfficial ? Color(red: 0.56, green: 0.94, blue: 0.74) : .white.opacity(0.78))
                            .lineLimit(1)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(Color.white.opacity(0.10), in: Capsule())
                    }
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text("每日 \(dailyTracks.isEmpty ? 30 : dailyTracks.count) 首")
                        .font(.system(size: 24, weight: .bold))
                        .foregroundStyle(.white)

                    Text(isLoading && dailyTracks.isEmpty ? "正在加载官方推荐曲目..." : dailySubtitleText)
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.72))
                        .lineLimit(1)
                }

                Spacer(minLength: 4)

                Button {
                    guard !dailyTracks.isEmpty else { return }
                    env.playerService.play(tracks: dailyTracks, startIndex: 0)
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "play.fill")
                            .font(.caption.weight(.bold))
                        Text("播放全部")
                            .font(.footnote.weight(.bold))
                    }
                    .foregroundStyle(Color(red: 0.05, green: 0.16, blue: 0.11))
                    .padding(.horizontal, 16)
                    .padding(.vertical, 9)
                    .background(
                        Color(red: 0.50, green: 0.84, blue: 0.66),
                        in: Capsule()
                    )
                }
                .buttonStyle(TactileScaleButtonStyle())
                .disabled(dailyTracks.isEmpty)
            }

            Spacer(minLength: 4)

            ZStack {
                ForEach([2, 1, 0], id: \.self) { layer in
                    let url = artworks.indices.contains(layer) ? artworks[layer] : artworks.first
                    ArtworkView(
                        url: url,
                        seed: "\(title)-daily-\(layer)",
                        cornerRadius: 16,
                        icon: "music.note",
                        iconSize: 24
                    )
                    .frame(
                        width: 98 - CGFloat(layer) * 8,
                        height: 98 - CGFloat(layer) * 8
                    )
                    .rotationEffect(.degrees(Double(layer) * 5.0))
                    .offset(x: CGFloat(layer) * 9, y: CGFloat(layer) * 2)
                    .opacity(1.0 - Double(layer) * 0.18)
                }
            }
            .frame(width: 118, height: 106)
        }
        .padding(18)
        .frame(maxWidth: .infinity, minHeight: 164)
        .background(
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: isDark
                            ? [Color(red: 0.09, green: 0.18, blue: 0.21), Color(red: 0.06, green: 0.11, blue: 0.14)]
                            : [Color(red: 0.13, green: 0.27, blue: 0.31), Color(red: 0.09, green: 0.18, blue: 0.23)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
        )
        .overlay(
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .strokeBorder(Color.white.opacity(0.14), lineWidth: 1)
        )
        .shadow(color: Color.black.opacity(isDark ? 0.35 : 0.16), radius: 14, y: 6)
    }

    // MARK: - 2. Featured 2-Column Top Charts Grid (TOP500 / 内地榜)

    private var featuredChartsGrid: some View {
        let columns = [
            GridItem(.flexible(), spacing: 12),
            GridItem(.flexible(), spacing: 12)
        ]

        return LazyVGrid(columns: columns, spacing: 12) {
            ForEach(Array(featuredCharts.enumerated()), id: \.element.id) { idx, featured in
                NavigationLink {
                    TopListDetailView(topList: featured.summary)
                } label: {
                    featuredChartCard(
                        chart: featured.summary,
                        index: idx,
                        previewTracks: featured.previewTracks
                    )
                }
                .buttonStyle(TactileScaleButtonStyle())
            }
        }
    }

    private func featuredChartCard(
        chart: TopListSummary,
        index: Int,
        previewTracks: [Track]
    ) -> some View {
        let gradientColors: [Color] = index == 0
            ? [Color(red: 0.48, green: 0.15, blue: 0.17), Color(red: 0.24, green: 0.09, blue: 0.11)]
            : [Color(red: 0.17, green: 0.19, blue: 0.43), Color(red: 0.11, green: 0.12, blue: 0.24)]
        let badgeGradient: [Color] = index == 0
            ? [Color(red: 1.0, green: 0.34, blue: 0.36), Color(red: 0.90, green: 0.20, blue: 0.26)]
            : [Color(red: 0.56, green: 0.22, blue: 0.98), Color(red: 0.38, green: 0.16, blue: 0.88)]

        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 8) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(chart.description ?? (index == 0 ? "每天" : "实时更新"))
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(.white.opacity(0.72))
                        .lineLimit(1)

                    Text(shortChartTitle(chart.title))
                        .font(.system(size: 19, weight: .bold))
                        .foregroundStyle(.white)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                }

                Spacer(minLength: 4)

                if let url = chart.artworkURL {
                    ArtworkView(url: url, seed: chart.title, cornerRadius: 12, icon: "chart.bar.fill", iconSize: 18)
                        .frame(width: 48, height: 48)
                } else {
                    ZStack {
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(
                                LinearGradient(
                                    colors: badgeGradient,
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                            )
                            .frame(width: 48, height: 48)
                        Text(String(shortChartTitle(chart.title).prefix(4)))
                            .font(.system(size: 10, weight: .heavy))
                            .foregroundStyle(.white)
                            .multilineTextAlignment(.center)
                            .padding(4)
                    }
                }
            }

            Spacer(minLength: 6)

            HStack(alignment: .bottom, spacing: 6) {
                VStack(alignment: .leading, spacing: 4) {
                    if previewTracks.isEmpty {
                        Text(isLoading ? "加载曲目..." : "点击查看完整榜单")
                            .font(.caption2)
                            .foregroundStyle(.white.opacity(0.68))
                            .lineLimit(1)
                    } else {
                        ForEach(Array(previewTracks.prefix(2).enumerated()), id: \.offset) { rank, track in
                            HStack(spacing: 4) {
                                Text("\(rank + 1)")
                                    .font(.caption2.weight(.bold).monospacedDigit())
                                    .foregroundStyle(.white.opacity(0.70))
                                Text(track.title)
                                    .font(.caption2.weight(.medium))
                                    .foregroundStyle(.white.opacity(0.92))
                                    .lineLimit(1)
                            }
                        }
                    }
                }

                Spacer(minLength: 2)

                Button {
                    if !previewTracks.isEmpty {
                        env.playerService.play(tracks: previewTracks, startIndex: 0)
                    }
                } label: {
                    ZStack {
                        Circle()
                            .fill(Color.white.opacity(0.22))
                            .frame(width: 34, height: 34)
                        Image(systemName: "play.fill")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(.white)
                            .offset(x: 1)
                    }
                }
                .buttonStyle(.plain)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, minHeight: 146, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: gradientColors,
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
        )
        .overlay(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(Color.white.opacity(0.14), lineWidth: 1)
        )
    }

    private var loadingFeaturedPlaceholders: some View {
        let columns = [
            GridItem(.flexible(), spacing: 12),
            GridItem(.flexible(), spacing: 12)
        ]
        return LazyVGrid(columns: columns, spacing: 12) {
            ForEach(0..<2, id: \.self) { _ in
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .fill(AppTheme.surfaceRow)
                    .frame(height: 146)
                    .overlay(ProgressView().tint(AppTheme.accentPrimary))
            }
        }
    }

    // MARK: - 3. Quick Category Pills Row (排行榜 / 专辑榜 / 新专速递 / 发现歌单)

    private var quickEntryPillsRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                quickPillButton(
                    title: "排行榜",
                    icon: "chart.bar.fill",
                    iconBg: Color(red: 0.96, green: 0.60, blue: 0.16)
                ) {
                    showAllChartsSheet = true
                }

                quickPillButton(
                    title: "专辑榜",
                    icon: "opticaldisc.fill",
                    iconBg: Color(red: 0.92, green: 0.30, blue: 0.40)
                ) {
                    if !newAlbums.isEmpty || !albumRelatedCharts.isEmpty {
                        showAlbumsSheetMode = .albumChart
                    } else {
                        showAllChartsSheet = true
                    }
                }

                quickPillButton(
                    title: "新专速递",
                    icon: "opticaldisc.fill",
                    iconBg: Color(red: 0.94, green: 0.35, blue: 0.48)
                ) {
                    if !newAlbums.isEmpty {
                        showAlbumsSheetMode = .newReleases
                    } else {
                        showAllFreshTracksSheet = true
                    }
                }

                quickPillButton(
                    title: "发现歌单",
                    icon: "music.note.list",
                    iconBg: Color(red: 0.18, green: 0.56, blue: 0.98)
                ) {
                    if !recommendSheets.isEmpty {
                        showAllPlaylistsSheet = true
                    } else {
                        showInPlatformSearchSheet = true
                    }
                }

                quickPillButton(
                    title: "搜\(title)",
                    icon: "magnifyingglass",
                    iconBg: Color(red: 0.22, green: 0.74, blue: 0.58)
                ) {
                    showInPlatformSearchSheet = true
                }
            }
            .padding(.vertical, 2)
        }
    }

    private func quickPillButton(
        title: String,
        icon: String,
        iconBg: Color,
        action: @escaping () -> Void
    ) -> some View {
        let isDark = colorScheme == .dark
        return Button(action: action) {
            HStack(spacing: 8) {
                ZStack {
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(iconBg)
                        .frame(width: 24, height: 24)
                    Image(systemName: icon)
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(.white)
                }
                Text(title)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(AppTheme.textPrimary)
            }
            .padding(.leading, 8)
            .padding(.trailing, 14)
            .padding(.vertical, 8)
            .background(
                isDark ? Color.white.opacity(0.08) : Color.white.opacity(0.84),
                in: Capsule()
            )
            .overlay(
                Capsule().strokeBorder(
                    isDark ? Color.white.opacity(0.10) : AppTheme.borderHairline,
                    lineWidth: 0.8
                )
            )
        }
        .buttonStyle(TactileScaleButtonStyle())
    }

    // MARK: - 4. Fresh Tracks Section (今天，听点新鲜的)

    @ViewBuilder
    private var freshTracksSection: some View {
        let displayTracks = Array((freshTracks.isEmpty ? dailyTracks : freshTracks).prefix(6))
        if !displayTracks.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                Button {
                    showAllFreshTracksSheet = true
                } label: {
                    HStack(spacing: 5) {
                        Text("今天，听点新鲜的")
                            .font(.title3.bold())
                            .foregroundStyle(AppTheme.textPrimary)
                        Image(systemName: "chevron.right")
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(AppTheme.textTertiary)
                        Spacer()
                    }
                }
                .buttonStyle(.plain)

                VStack(spacing: 12) {
                    ForEach(Array(displayTracks.enumerated()), id: \.offset) { idx, track in
                        portalTrackRow(track: track) {
                            let queue = freshTracks.isEmpty ? dailyTracks : freshTracks
                            env.playerService.play(tracks: queue, startIndex: idx)
                        }
                    }
                }
            }
        }
    }

    private func portalTrackRow(track: Track, onPlay: @escaping () -> Void) -> some View {
        let isFav = env.libraryStore.isFavorite(track)
        let isCurrent = env.playerService.currentTrack?.id == track.id
            && env.playerService.currentTrack?.sourceId == track.sourceId

        return HStack(spacing: 12) {
            Button(action: onPlay) {
                HStack(spacing: 12) {
                    ArtworkView(
                        url: track.artworkURL,
                        seed: "\(track.title)-\(track.artist)",
                        cornerRadius: 10,
                        iconSize: 18
                    )
                    .frame(width: 48, height: 48)

                    VStack(alignment: .leading, spacing: 4) {
                        Text(track.title)
                            .font(.body.weight(.semibold))
                            .foregroundStyle(isCurrent ? AppTheme.accentPrimary : AppTheme.textPrimary)
                            .lineLimit(1)
                        Text(track.artist)
                            .font(.footnote)
                            .foregroundStyle(AppTheme.textSecondary)
                            .lineLimit(1)
                    }

                    Spacer(minLength: 6)

                    if let dur = track.duration, dur > 0 {
                        Text(formatDuration(dur))
                            .font(.footnote.monospacedDigit())
                            .foregroundStyle(AppTheme.textTertiary)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Button {
                env.toggleFavorite(track)
            } label: {
                Image(systemName: isFav ? "heart.fill" : "heart")
                    .font(.system(size: 17, weight: .medium))
                    .foregroundStyle(isFav ? AppTheme.accentRose : AppTheme.textTertiary)
                    .frame(width: 32, height: 32)
            }
            .buttonStyle(.plain)
        }
        .contextMenu {
            Button {
                env.playerService.enqueueNext(track)
            } label: {
                Label("下一首播放", systemImage: "text.insert")
            }
            Button {
                trackForPlaylist = track
            } label: {
                Label("加入歌单", systemImage: "text.badge.plus")
            }
            Button {
                env.downloadManager.enqueue(track: track, preferredQuality: env.playerService.preferredQuality)
            } label: {
                Label("离线下载", systemImage: "arrow.down.circle")
            }
        }
    }

    // MARK: - 5. Discover Playlists Horizontal Carousel (发现歌单)

    private var discoverPlaylistsSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Button {
                showAllPlaylistsSheet = true
            } label: {
                HStack(spacing: 5) {
                    Text("发现歌单")
                        .font(.title3.bold())
                        .foregroundStyle(AppTheme.textPrimary)
                    Image(systemName: "chevron.right")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(AppTheme.textTertiary)
                    Spacer()
                }
            }
            .buttonStyle(.plain)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 14) {
                    ForEach(recommendSheets.prefix(12), id: \.self) { sheet in
                        NavigationLink {
                            RemotePlaylistDetailView(playlist: sheet)
                        } label: {
                            VStack(alignment: .leading, spacing: 8) {
                                ArtworkView(
                                    url: sheet.artworkURL,
                                    seed: sheet.title,
                                    cornerRadius: 16,
                                    icon: "music.note.list",
                                    iconSize: 28
                                )
                                .frame(width: 132, height: 132)

                                Text(sheet.title)
                                    .font(.footnote.weight(.semibold))
                                    .foregroundStyle(AppTheme.textPrimary)
                                    .lineLimit(2)
                                    .multilineTextAlignment(.leading)
                            }
                            .frame(width: 132, alignment: .leading)
                        }
                        .buttonStyle(TactileScaleButtonStyle())
                    }
                }
                .padding(.vertical, 2)
            }
        }
    }

    // MARK: - Empty Catalog Fallback

    private var emptyCatalogCapabilityView: some View {
        let isCustomPlatform: Bool = {
            if case .custom = platform { return true }
            return false
        }()
        return VStack(spacing: 16) {
            Image(systemName: "waveform.badge.magnifyingglass")
                .font(.system(size: 46))
                .foregroundStyle(AppTheme.primaryGradient)
            Text("暂未获取到 \(title) 目录数据")
                .font(.headline)
                .foregroundStyle(AppTheme.textPrimary)
            Text(
                isCustomPlatform
                    ? "该自定义平台暂无内置官方目录接口，需安装支持「\(title)」目录查询的 CR3 / MusicFree 插件后才能浏览榜单与歌单。"
                    : "\(title) 官方公开接口当前受限或网络不可达，且尚未安装支持 \(title) 目录查询的 CR3 / MusicFree 插件。导入对应目录插件后将自动回退展示。"
            )
                .font(.footnote)
                .foregroundStyle(AppTheme.textSecondary)
                .multilineTextAlignment(.center)
            HStack(spacing: 12) {
                Button {
                    Task { await loadPortalData(forceRefresh: true) }
                } label: {
                    Text("重试官方接口")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(AppTheme.accentInkForeground)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 9)
                        .background(AppTheme.accentInk, in: Capsule())
                }
                .buttonStyle(.plain)

                if let onOpenSourceConfig {
                    Button {
                        onOpenSourceConfig()
                    } label: {
                        Text("查看已接入脚本")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(AppTheme.textPrimary)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 9)
                            .background(AppTheme.surfaceSubtle, in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(28)
        .glassCard(cornerRadius: 24)
        .padding(.horizontal, 24)
    }

    // MARK: - Secondary Sheets (All Charts / All Fresh Tracks / All Playlists)

    private var allChartsSheet: some View {
        NavigationStack {
            ZStack {
                PastelMeshBackground()
                ScrollView {
                    if topListGroups.isEmpty {
                        ContentUnavailableView("暂无榜单", systemImage: "chart.bar.xaxis", description: Text("官方接口与当前平台脚本暂未返回榜单列表"))
                            .padding(.top, 48)
                    } else {
                        let columns = [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)]
                        VStack(alignment: .leading, spacing: 20) {
                            ForEach(topListGroups) { group in
                                VStack(alignment: .leading, spacing: 10) {
                                    Text(group.title)
                                        .font(.headline)
                                        .foregroundStyle(AppTheme.textPrimary)
                                    LazyVGrid(columns: columns, spacing: 12) {
                                        ForEach(group.lists) { item in
                                            NavigationLink {
                                                TopListDetailView(topList: item)
                                            } label: {
                                                VStack(alignment: .leading, spacing: 8) {
                                                    ArtworkView(url: item.artworkURL, seed: item.title, cornerRadius: 14, icon: "chart.bar.fill", iconSize: 24)
                                                        .aspectRatio(1, contentMode: .fit)
                                                    Text(item.title)
                                                        .font(.subheadline.weight(.semibold))
                                                        .foregroundStyle(AppTheme.textPrimary)
                                                        .lineLimit(1)
                                                }
                                                .padding(10)
                                                .glassCard(cornerRadius: 18)
                                            }
                                            .buttonStyle(.plain)
                                        }
                                    }
                                }
                            }
                        }
                        .padding(18)
                    }
                }
            }
            .navigationTitle("\(title)排行榜")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("关闭") { showAllChartsSheet = false }
                }
            }
        }
    }

    private func allTracksListSheet(title sheetTitle: String, tracks: [Track]) -> some View {
        NavigationStack {
            ZStack {
                PastelMeshBackground()
                List {
                    if !tracks.isEmpty {
                        Section {
                            Button {
                                env.playerService.play(tracks: tracks, startIndex: 0)
                                showAllFreshTracksSheet = false
                            } label: {
                                Label("播放全部（\(tracks.count) 首）", systemImage: "play.fill")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(AppTheme.accentPrimary)
                            }
                            .listRowBackground(AppTheme.surfaceRow)
                        }
                    }
                    Section {
                        ForEach(Array(tracks.enumerated()), id: \.offset) { idx, track in
                            Button {
                                env.playerService.play(tracks: tracks, startIndex: idx)
                            } label: {
                                TrackRowContent(
                                    track: track,
                                    isPlaying: env.playerService.currentTrack?.id == track.id
                                        && env.playerService.currentTrack?.sourceId == track.sourceId,
                                    isDownloaded: env.downloadManager.isDownloaded(track)
                                )
                            }
                            .buttonStyle(.plain)
                            .listRowBackground(AppTheme.surfaceRow)
                        }
                    }
                }
                .scrollContentBackground(.hidden)
            }
            .navigationTitle(sheetTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { showAllFreshTracksSheet = false }
                }
            }
        }
    }

    private var allPlaylistsGridSheet: some View {
        NavigationStack {
            ZStack {
                PastelMeshBackground()
                ScrollView {
                    let columns = [GridItem(.flexible(), spacing: 14), GridItem(.flexible(), spacing: 14)]
                    LazyVGrid(columns: columns, spacing: 14) {
                        ForEach(recommendSheets, id: \.self) { sheet in
                            NavigationLink {
                                RemotePlaylistDetailView(playlist: sheet)
                            } label: {
                                VStack(alignment: .leading, spacing: 8) {
                                    ArtworkView(url: sheet.artworkURL, seed: sheet.title, cornerRadius: 14, icon: "music.note.list", iconSize: 26)
                                        .aspectRatio(1, contentMode: .fit)
                                    Text(sheet.title)
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(AppTheme.textPrimary)
                                        .lineLimit(2)
                                }
                                .padding(10)
                                .glassCard(cornerRadius: 18)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(18)
                }
            }
            .navigationTitle("\(title) · 发现歌单")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("关闭") { showAllPlaylistsSheet = false }
                }
            }
        }
    }

    // MARK: - Official-First, Plugin-Fallback Data Loading

    private func loadPortalData(forceRefresh: Bool) async {
        loadGeneration &+= 1
        let gen = loadGeneration
        isLoading = true
        errorMessage = nil
        defer {
            if loadGeneration == gen {
                isLoading = false
                hasCompletedInitialLoad = true
            }
        }

        let providers = matchingProviders
        let snapshot = await OfficialCatalogService.shared.loadPortalSnapshot(
            platform: platform,
            pluginProviders: providers,
            forceRefresh: forceRefresh
        )
        guard !Task.isCancelled, loadGeneration == gen else { return }

        self.dailyTracks = snapshot.daily30Tracks
        self.featuredCharts = snapshot.featuredCharts
        self.topListGroups = snapshot.topListGroups
        self.freshTracks = snapshot.freshTracks
        self.newAlbums = snapshot.newAlbums
        self.recommendSheets = snapshot.recommendPlaylists
        self.primaryOrigin = snapshot.primaryOrigin

        if snapshot.isEmpty && !providers.isEmpty {
            self.errorMessage = "官方接口与已安装插件均未返回 \(title) 目录数据，请下拉重试。"
        }
    }

    private func shortChartTitle(_ raw: String) -> String {
        var cleaned = raw
        for prefix in ["酷狗", "酷我", "QQ音乐", "QQ", "网易云音乐", "网易云", "咪咕音乐", "咪咕", "汽水音乐", "汽水"] {
            if cleaned.hasPrefix(prefix) && cleaned.count > prefix.count + 1 {
                cleaned.removeFirst(prefix.count)
                break
            }
        }
        return cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func formatDuration(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds.rounded()))
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}

// MARK: - Official Albums & Album Detail Sheet (专辑榜 / 新专速递)

private struct OfficialAlbumsSheet: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.dismiss) private var dismiss

    let platform: PlatformCode
    let platformTitle: String
    let modeTitle: String
    let albums: [OfficialAlbumSummary]
    let albumCharts: [TopListSummary]
    let pluginProviders: [any MusicSourceProvider]

    var body: some View {
        NavigationStack {
            ZStack {
                PastelMeshBackground()
                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        if !albumCharts.isEmpty {
                            VStack(alignment: .leading, spacing: 10) {
                                Text("专辑相关榜单")
                                    .font(.headline)
                                    .foregroundStyle(AppTheme.textPrimary)
                                let chartCols = [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)]
                                LazyVGrid(columns: chartCols, spacing: 12) {
                                    ForEach(albumCharts) { chart in
                                        NavigationLink {
                                            TopListDetailView(topList: chart)
                                        } label: {
                                            HStack(spacing: 10) {
                                                ArtworkView(url: chart.artworkURL, seed: chart.title, cornerRadius: 10, icon: "opticaldisc.fill", iconSize: 18)
                                                    .frame(width: 46, height: 46)
                                                Text(chart.title)
                                                    .font(.subheadline.weight(.semibold))
                                                    .foregroundStyle(AppTheme.textPrimary)
                                                    .lineLimit(2)
                                                Spacer(minLength: 0)
                                            }
                                            .padding(10)
                                            .glassCard(cornerRadius: 16)
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                            }
                        }

                        if albums.isEmpty && albumCharts.isEmpty {
                            ContentUnavailableView(
                                "暂无专辑数据",
                                systemImage: "opticaldisc",
                                description: Text("当前平台暂未返回新上架专辑")
                            )
                            .padding(.top, 48)
                        } else if !albums.isEmpty {
                            let columns = [GridItem(.flexible(), spacing: 14), GridItem(.flexible(), spacing: 14)]
                            LazyVGrid(columns: columns, spacing: 14) {
                                ForEach(albums) { album in
                                    NavigationLink {
                                        OfficialAlbumDetailView(album: album, pluginProviders: pluginProviders)
                                    } label: {
                                        VStack(alignment: .leading, spacing: 8) {
                                            ArtworkView(
                                                url: album.artworkURL,
                                                seed: "\(album.title)-\(album.artist)",
                                                cornerRadius: 14,
                                                icon: "opticaldisc.fill",
                                                iconSize: 26
                                            )
                                            .aspectRatio(1, contentMode: .fit)

                                            Text(album.title)
                                                .font(.subheadline.weight(.semibold))
                                                .foregroundStyle(AppTheme.textPrimary)
                                                .lineLimit(1)

                                            Text(album.artist)
                                                .font(.caption)
                                                .foregroundStyle(AppTheme.textSecondary)
                                                .lineLimit(1)
                                        }
                                        .padding(10)
                                        .glassCard(cornerRadius: 18)
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }
                    .padding(18)
                }
            }
            .navigationTitle("\(platformTitle) · \(modeTitle)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("关闭") { dismiss() }
                }
            }
        }
    }
}

private struct OfficialAlbumDetailView: View {
    @Environment(AppEnvironment.self) private var env
    let album: OfficialAlbumSummary
    let pluginProviders: [any MusicSourceProvider]

    @State private var tracks: [Track] = []
    @State private var isLoading = false

    var body: some View {
        ZStack {
            PastelMeshBackground(artworkURL: album.artworkURL, artworkOpacity: 0.22)
            List {
                Section {
                    HStack(spacing: 14) {
                        ArtworkView(
                            url: album.artworkURL,
                            seed: album.title,
                            cornerRadius: 14,
                            icon: "opticaldisc.fill",
                            iconSize: 28
                        )
                        .frame(width: 78, height: 78)

                        VStack(alignment: .leading, spacing: 5) {
                            Text(album.title)
                                .font(.headline)
                                .foregroundStyle(AppTheme.textPrimary)
                                .lineLimit(2)
                            Text(album.artist)
                                .font(.caption)
                                .foregroundStyle(AppTheme.textSecondary)
                            if let releaseDate = album.releaseDate, !releaseDate.isEmpty {
                                Text(releaseDate)
                                    .font(.caption2)
                                    .foregroundStyle(AppTheme.textTertiary)
                            }
                        }
                    }

                    if !tracks.isEmpty {
                        Button {
                            env.playerService.play(tracks: tracks, startIndex: 0)
                        } label: {
                            Label("播放全部（\(tracks.count) 首）", systemImage: "play.fill")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(AppTheme.accentPrimary)
                        }
                    }
                }
                .listRowBackground(AppTheme.surfaceRow)

                Section("专辑曲目") {
                    if isLoading && tracks.isEmpty {
                        HStack {
                            Spacer()
                            ProgressView()
                            Spacer()
                        }
                        .listRowBackground(AppTheme.surfaceRow)
                    } else if tracks.isEmpty {
                        Text("未获取到专辑曲目")
                            .font(.footnote)
                            .foregroundStyle(AppTheme.textSecondary)
                            .listRowBackground(AppTheme.surfaceRow)
                    } else {
                        ForEach(Array(tracks.enumerated()), id: \.offset) { idx, track in
                            Button {
                                env.playerService.play(tracks: tracks, startIndex: idx)
                            } label: {
                                TrackRowContent(
                                    track: track,
                                    isPlaying: env.playerService.currentTrack?.id == track.id
                                        && env.playerService.currentTrack?.sourceId == track.sourceId,
                                    isDownloaded: env.downloadManager.isDownloaded(track)
                                )
                            }
                            .buttonStyle(.plain)
                            .listRowBackground(AppTheme.surfaceRow)
                        }
                    }
                }
            }
            .scrollContentBackground(.hidden)
        }
        .navigationTitle(album.title)
        .navigationBarTitleDisplayMode(.inline)
        .task {
            guard tracks.isEmpty else { return }
            isLoading = true
            tracks = await OfficialCatalogService.shared.fetchAlbumTracks(
                album: album,
                pluginProviders: pluginProviders
            )
            isLoading = false
        }
    }
}

// MARK: - Scoped In-Platform Search Sheet (Official First -> Plugin Fallback)

private struct PlatformScopedSearchSheet: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.dismiss) private var dismiss

    let platform: PlatformCode
    let platformTitle: String
    let providers: [any MusicSourceProvider]

    @State private var query = ""
    @State private var tracks: [Track] = []
    @State private var searchOrigin: CatalogDataOrigin?
    @State private var isSearching = false
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            ZStack {
                PastelMeshBackground()
                List {
                    if let errorMessage {
                        Text(errorMessage)
                            .font(.footnote)
                            .foregroundStyle(AppTheme.accentRose)
                            .listRowBackground(AppTheme.surfaceRow)
                    }

                    if let origin = searchOrigin, !tracks.isEmpty {
                        HStack {
                            Text("结果来源：\(origin.badgeText)")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(AppTheme.textSecondary)
                            Spacer()
                            Text("共 \(tracks.count) 首")
                                .font(.caption2)
                                .foregroundStyle(AppTheme.textTertiary)
                        }
                        .listRowBackground(Color.clear)
                    }

                    if isSearching && tracks.isEmpty {
                        HStack {
                            Spacer()
                            ProgressView()
                            Spacer()
                        }
                        .listRowBackground(Color.clear)
                    } else {
                        ForEach(Array(tracks.enumerated()), id: \.offset) { idx, track in
                            Button {
                                env.playerService.play(tracks: tracks, startIndex: idx)
                            } label: {
                                TrackRowContent(
                                    track: track,
                                    isPlaying: env.playerService.currentTrack?.id == track.id
                                        && env.playerService.currentTrack?.sourceId == track.sourceId,
                                    isDownloaded: env.downloadManager.isDownloaded(track)
                                )
                            }
                            .buttonStyle(.plain)
                            .listRowBackground(AppTheme.surfaceRow)
                        }
                    }
                }
                .scrollContentBackground(.hidden)
            }
            .navigationTitle("搜索\(platformTitle)")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $query, prompt: "在\(platformTitle)内搜索歌曲或歌手")
            .onSubmit(of: .search) {
                Task { await runSearch() }
            }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("关闭") { dismiss() }
                }
            }
        }
    }

    private func runSearch() async {
        let clean = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        isSearching = true
        errorMessage = nil
        defer { isSearching = false }

        if let result = await OfficialCatalogService.shared.search(
            platform: platform,
            query: clean,
            page: 1,
            pluginProviders: providers
        ) {
            tracks = result.value.tracks
            searchOrigin = result.origin
        } else {
            tracks = []
            searchOrigin = nil
            errorMessage = "官方接口与已启用插件均未搜索到相关曲目"
        }
    }
}
