import MusicCore
import SwiftUI
import UIKit

/// Tab 0: Home Discover feed combining a sticky 6-platform switcher + search bar
/// with a rich flowing layout (Featured Charts, Quick Pills, Daily 30 & Roam Radio,
/// 3-Row Paged Fresh Picks, Tag-Filtered 2-Row Discover Playlists, Deduplicated Top Charts,
/// Album Charts, Hot Artists, Trending Search Chips, and Smart Playlists).
struct DiscoverHomeFeedView: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.colorScheme) private var colorScheme
    private let experienceModes = AppExperienceModesStore.shared

    @AppStorage("com.hjz101.music.discoverHomePlatform") private var selectedPlatformCode: String = PlatformCode.kg.code

    @State private var topListGroups: [TopListGroup] = []
    @State private var featuredCharts: [FeaturedChartPreview] = []
    @State private var extraChartPreviews: [FeaturedChartPreview] = []
    @State private var dailyTracks: [Track] = []
    @State private var freshTracks: [Track] = []
    @State private var newAlbums: [OfficialAlbumSummary] = []
    @State private var recommendSheets: [RemotePlaylist] = []
    @State private var selectedPlaylistTag: String = "推荐"
    @State private var taggedSheetsCache: [String: [RemotePlaylist]] = [:]
    @State private var isLoadingTaggedSheets = false
    @State private var freshBatchOffset: Int = 0
    @State private var roamToastMessage: String?
    @State private var isLoading = false
    @State private var hasCompletedInitialLoad = false
    @State private var errorMessage: String?
    @State private var loadGeneration: UInt64 = 0

    @State private var showAllChartsSheet = false
    @State private var showAlbumsSheetMode: AlbumSheetMode?
    @State private var trackListSheetMode: TrackListSheetMode?
    @State private var showAllPlaylistsSheet = false
    @State private var showPlatformAccountsSheet = false
    @State private var showSongRecognitionSheet = false
    @State private var showSmartPromptSheet = false
    @State private var trackForPlaylist: Track?

    private enum AlbumSheetMode: String, Identifiable {
        case albumChart = "专辑榜"
        case newReleases = "新专速递"
        var id: String { rawValue }
    }

    private enum TrackListSheetMode: String, Identifiable {
        case freshTracks = "今天听点新鲜的"
        case daily30 = "每日 30 首"
        var id: String { rawValue }
    }

    private static let playlistTags: [String] = [
        "推荐", "华语", "欧美", "流行", "民谣", "轻音乐", "治愈", "运动", "摇滚", "国风"
    ]

    private static let playlistTagSynonyms: [String: [String]] = [
        "华语": ["华语", "国语", "中文", "粤语", "港台"],
        "欧美": ["欧美", "英文", "english", "pop", "欧美流行"],
        "流行": ["流行", "热歌", "热门", "金曲", "爆款", "抖音"],
        "民谣": ["民谣", "吉他", "校园", "青春", "怀旧"],
        "轻音乐": ["轻音乐", "纯音乐", "钢琴", "学习", "助眠", "白噪音"],
        "治愈": ["治愈", "温柔", "伤感", "emo", "晚安", "舒缓", "深夜"],
        "运动": ["运动", "跑步", "健身", "车载", "dj", "电音", "燃"],
        "摇滚": ["摇滚", "rock", "乐队", "朋克", "金属"],
        "国风": ["国风", "古风", "戏腔", "中国风", "武侠"]
    ]

    private static let platformChoices: [DiscoverPlatformChoice] = DiscoverPlatformChoice.all

    private struct HotArtistEntry: Identifiable, Hashable {
        let name: String
        let artworkURL: URL?
        let seed: String
        let hitCount: Int
        var id: String { name }
    }

    private var activePlatformChoice: DiscoverPlatformChoice {
        Self.platformChoices.first(where: { $0.code.code == selectedPlatformCode }) ?? Self.platformChoices[0]
    }

    private var activePlatform: PlatformCode {
        activePlatformChoice.code
    }

    private var matchingProviders: [any MusicSourceProvider] {
        env.pluginManager.catalogProviders(forPlatform: activePlatform, preferredSourceId: nil)
    }

    private var allCharts: [TopListSummary] {
        topListGroups.flatMap(\.lists)
    }

    private var albumRelatedCharts: [TopListSummary] {
        let keywords = ["专辑", "新碟", "畅销", "数字专辑", "热销"]
        return allCharts.filter { item in
            keywords.contains { item.title.localizedCaseInsensitiveContains($0) }
        }
    }

    private var rankedHorizontalCharts: [FeaturedChartPreview] {
        // Avoid repeating the top 2 featured cards when additional charts are loaded.
        if !extraChartPreviews.isEmpty {
            return extraChartPreviews
        }
        return featuredCharts
    }

    private var freshTrackPool: [Track] {
        freshTracks.isEmpty ? dailyTracks : freshTracks
    }

    private var rotatedFreshTracks: [Track] {
        let pool = freshTrackPool
        guard !pool.isEmpty else { return [] }
        let start = freshBatchOffset % pool.count
        if start == 0 {
            return Array(pool.prefix(15))
        }
        let rotated = Array(pool[start...]) + Array(pool[..<start])
        return Array(rotated.prefix(15))
    }

    private var freshTrackPages: [[Track]] {
        let items = rotatedFreshTracks
        guard !items.isEmpty else { return [] }
        return stride(from: 0, to: items.count, by: 3).map { start in
            Array(items[start..<min(start + 3, items.count)])
        }
    }

    private var displayedPlaylists: [RemotePlaylist] {
        if selectedPlaylistTag == "推荐" {
            return recommendSheets
        }
        let key = "\(activePlatform.code)::\(selectedPlaylistTag)"
        return taggedSheetsCache[key] ?? []
    }

    private var trendingSearchTerms: [String] {
        var result: [String] = []
        var seen = Set<String>()

        func appendTerm(_ raw: String) {
            let cleaned = raw
                .replacingOccurrences(of: #"\s*[\(（\[【].*?[\)）\]】]"#, with: "", options: .regularExpression)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard cleaned.count >= 2, cleaned.count <= 14 else { return }
            let lower = cleaned.lowercased()
            if seen.insert(lower).inserted {
                result.append(cleaned)
            }
        }

        for chart in featuredCharts {
            for track in chart.previewTracks.prefix(2) {
                appendTerm(track.title)
            }
        }
        for artist in hotArtists.prefix(5) {
            appendTerm(artist.name)
        }
        for track in freshTrackPool.prefix(4) {
            appendTerm(track.title)
        }
        for fallback in ["周杰伦", "陈奕迅", "林俊杰", "王菲", "邓紫棋", "告五人", "毛不易", "薛之谦"] {
            appendTerm(fallback)
        }
        return Array(result.prefix(12))
    }

    private var hotArtists: [HotArtistEntry] {
        var counts: [String: Int] = [:]
        var artworkByArtist: [String: URL] = [:]
        var order: [String] = []

        func ingest(name rawName: String, artwork: URL?) {
            let primary = EntityDetailAggregator.primaryArtistName(from: rawName)
            guard EntityDetailAggregator.isMeaningfulName(primary) else { return }
            if counts[primary] == nil {
                order.append(primary)
            }
            counts[primary, default: 0] += 1
            if artworkByArtist[primary] == nil, let artwork {
                artworkByArtist[primary] = artwork
            }
        }

        for track in freshTracks + dailyTracks {
            ingest(name: track.artist, artwork: track.artworkURL)
        }
        for chart in rankedHorizontalCharts {
            for track in chart.previewTracks {
                ingest(name: track.artist, artwork: track.artworkURL)
            }
        }
        for album in newAlbums {
            ingest(name: album.artist, artwork: album.artworkURL)
        }

        return order
            .map { name in
                HotArtistEntry(
                    name: name,
                    artworkURL: artworkByArtist[name],
                    seed: "artist-\(name)",
                    hitCount: counts[name] ?? 1
                )
            }
            .sorted { lhs, rhs in
                if lhs.hitCount != rhs.hitCount { return lhs.hitCount > rhs.hitCount }
                return (lhs.artworkURL != nil) && (rhs.artworkURL == nil)
            }
            .prefix(12)
            .map { $0 }
    }

    private var isFeedCompletelyEmpty: Bool {
        featuredCharts.isEmpty && allCharts.isEmpty && freshTracks.isEmpty && dailyTracks.isEmpty && recommendSheets.isEmpty && newAlbums.isEmpty
    }

    private var offlineLocalTracks: [Track] {
        env.localLibraryManager.allTracks
    }

    private var offlineDownloadedTracks: [Track] {
        env.downloadManager.downloadedRecords.compactMap { $0.decodedTrack() }
    }

    private var offlineFavoriteTracks: [Track] {
        env.libraryStore.favorites.filter { track in
            track.sourceKind == .local || env.downloadManager.isDownloaded(track)
        }
    }

    private var offlineAvailableTracks: [Track] {
        var seen = Set<String>()
        var result: [Track] = []
        for track in offlineLocalTracks + offlineDownloadedTracks {
            let key = "\(track.sourceId)::\(track.id)"
            if seen.insert(key).inserted {
                result.append(track)
            }
        }
        return result
    }

    private var backgroundArtworkURL: URL? {
        guard let url = env.playerService.currentTrack?.artworkURL else { return nil }
        if experienceModes.pureOfflineModeEnabled && !url.isFileURL {
            return nil
        }
        return url
    }

    var body: some View {
        NavigationStack {
            ZStack {
                PastelMeshBackground(
                    artworkURL: backgroundArtworkURL,
                    artworkOpacity: 0.18
                )

                if experienceModes.pureOfflineModeEnabled {
                    offlineDirectHomeView
                } else {
                    VStack(spacing: 0) {
                        stickyPlatformSearchHeader

                        ScrollView(.vertical, showsIndicators: false) {
                            VStack(alignment: .leading, spacing: 24) {
                                ForEach(env.uiLayoutStore.visibleDiscoverSections) { section in
                                    discoverSectionView(for: section)
                                }

                                if let roamToastMessage {
                                    HStack(spacing: 8) {
                                        Image(systemName: "radio.fill")
                                            .font(.caption.weight(.semibold))
                                            .foregroundStyle(AppTheme.accentMint)
                                        Text(roamToastMessage)
                                            .font(.caption.weight(.medium))
                                            .foregroundStyle(AppTheme.textPrimary)
                                            .lineLimit(2)
                                        Spacer(minLength: 4)
                                    }
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 9)
                                    .glassCard(cornerRadius: 14, tint: AppTheme.accentMint)
                                    .transition(.opacity.combined(with: .move(edge: .top)))
                                }

                                if let errorMessage, isFeedCompletelyEmpty {
                                    Text(errorMessage)
                                        .font(.footnote)
                                        .foregroundStyle(AppTheme.accentRose)
                                        .padding(14)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        .glassCard(cornerRadius: 16)
                                } else if hasCompletedInitialLoad && !isLoading && isFeedCompletelyEmpty {
                                    emptyStateCard
                                }
                            }
                            .padding(.horizontal, 16)
                            .padding(.top, 10)
                            .padding(.bottom, env.playerService.currentTrack == nil ? 96 : 156)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .refreshable {
                            await loadFeed(forceRefresh: true)
                        }
                    }
                }
            }
            .toolbar(.hidden, for: .navigationBar)
            .task(id: "\(selectedPlatformCode)|\(matchingProviders.map(\.sourceId).joined(separator: ","))") {
                await loadFeed(forceRefresh: false)
            }
            .task(id: activePlatform.code) {
                await hydrateActiveAccountAvatarIfNeeded()
            }
            .onChange(of: experienceModes.pureOfflineModeEnabled) { _, isOffline in
                if !isOffline && isFeedCompletelyEmpty {
                    Task {
                        await loadFeed(forceRefresh: false)
                        await hydrateActiveAccountAvatarIfNeeded()
                    }
                }
            }
            .sheet(isPresented: $showPlatformAccountsSheet) {
                PlatformAccountsView()
                    .environment(env)
                    .preferredColorScheme(env.appearanceMode.colorScheme)
            }
            .sheet(isPresented: $showSongRecognitionSheet) {
                SongRecognitionSheet()
                    .environment(env)
                    .presentationDetents([.medium, .large])
                    .presentationDragIndicator(.visible)
                    .preferredColorScheme(env.appearanceMode.colorScheme)
            }
            .sheet(isPresented: $showSmartPromptSheet) {
                SmartPromptPlaylistSheet()
                    .environment(env)
                    .presentationDetents([.medium, .large])
                    .presentationDragIndicator(.visible)
                    .preferredColorScheme(env.appearanceMode.colorScheme)
            }
            .sheet(isPresented: $showAllChartsSheet) {
                allChartsSheet
                    .environment(env)
                    .preferredColorScheme(env.appearanceMode.colorScheme)
            }
            .sheet(item: $showAlbumsSheetMode) { mode in
                OfficialAlbumsSheet(
                    platform: activePlatform,
                    platformTitle: activePlatformChoice.title,
                    modeTitle: mode.rawValue,
                    albums: newAlbums,
                    albumCharts: albumRelatedCharts,
                    pluginProviders: matchingProviders
                )
                .environment(env)
                .preferredColorScheme(env.appearanceMode.colorScheme)
            }
            .sheet(item: $trackListSheetMode) { mode in
                let tracks = mode == .daily30 ? dailyTracks : freshTrackPool
                allTracksSheet(
                    title: "\(activePlatformChoice.title) · \(mode.rawValue)",
                    tracks: tracks
                )
                .environment(env)
                .preferredColorScheme(env.appearanceMode.colorScheme)
            }
            .sheet(isPresented: $showAllPlaylistsSheet) {
                allPlaylistsSheet
                    .environment(env)
                    .preferredColorScheme(env.appearanceMode.colorScheme)
            }
            .sheet(item: $trackForPlaylist) { track in
                AddToPlaylistSheet(track: track)
                    .environment(env)
                    .preferredColorScheme(env.appearanceMode.colorScheme)
            }
        }
    }

    // MARK: - Pure Offline Direct Home

    private var offlineDirectHomeView: some View {
        let localTracks = offlineLocalTracks
        let downloadedTracks = offlineDownloadedTracks
        let favoriteTracks = offlineFavoriteTracks
        let availableTracks = offlineAvailableTracks
        let columns = [
            GridItem(.flexible(), spacing: 12),
            GridItem(.flexible(), spacing: 12)
        ]

        return VStack(spacing: 0) {
            HStack(spacing: 10) {
                Button {
                    env.openSearchTab()
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(AppTheme.textSecondary)
                        Text("搜索本地曲库与已下载歌曲...")
                            .font(.subheadline)
                            .foregroundStyle(AppTheme.textSecondary)
                            .lineLimit(1)
                        Spacer()
                        Text("纯离线")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(AppTheme.accentMint)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(AppTheme.accentMint.opacity(0.16), in: Capsule())
                    }
                    .padding(.horizontal, 14)
                    .frame(height: 40)
                    .background(AppTheme.surfacePill, in: Capsule())
                    .overlay(Capsule().strokeBorder(AppTheme.borderHairline, lineWidth: 0.8))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("打开纯离线本地搜索")
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, 6)

            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 18) {
                    // Top status banner
                    HStack(spacing: 12) {
                        ZStack {
                            Circle()
                                .fill(AppTheme.accentMint.opacity(0.18))
                                .frame(width: 40, height: 40)
                            Image(systemName: "airplane.circle.fill")
                                .font(.system(size: 22, weight: .semibold))
                                .foregroundStyle(AppTheme.accentMint)
                        }

                        VStack(alignment: .leading, spacing: 3) {
                            Text("纯享离线模式 · 零网络请求")
                                .font(.subheadline.weight(.bold))
                                .foregroundStyle(AppTheme.textPrimary)
                            Text("仅展示本地音乐与已下载缓存，共 \(availableTracks.count) 首可直连播放")
                                .font(.caption)
                                .foregroundStyle(AppTheme.textSecondary)
                                .lineLimit(2)
                        }

                        Spacer(minLength: 6)

                        Button {
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            experienceModes.pureOfflineModeEnabled = false
                        } label: {
                            Text("退出离线模式")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(AppTheme.accentInkForeground)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 7)
                                .background(AppTheme.accentInk, in: Capsule())
                        }
                        .buttonStyle(TactileScaleButtonStyle())
                    }
                    .padding(14)
                    .glassCard(cornerRadius: 20, tint: AppTheme.accentMint)

                    // Quick Action Cards
                    LazyVGrid(columns: columns, spacing: 12) {
                        offlineActionCard(
                            title: "播放全部本地音乐（\(localTracks.count) 首）",
                            subtitle: localTracks.isEmpty ? "前往本地曲库导入" : "立即播放本地曲库",
                            icon: "folder.fill",
                            tint: AppTheme.accentLavender,
                            disabled: localTracks.isEmpty
                        ) {
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            env.playerService.play(tracks: localTracks, startIndex: 0)
                        }

                        offlineActionCard(
                            title: "播放已下载歌曲（\(downloadedTracks.count) 首）",
                            subtitle: downloadedTracks.isEmpty ? "暂无离线下载" : "零流量畅听缓存",
                            icon: "arrow.down.circle.fill",
                            tint: AppTheme.accentMint,
                            disabled: downloadedTracks.isEmpty
                        ) {
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            env.playerService.play(tracks: downloadedTracks, startIndex: 0)
                        }

                        offlineActionCard(
                            title: "离线红心收藏（\(favoriteTracks.count) 首）",
                            subtitle: favoriteTracks.isEmpty ? "暂无离线可播收藏" : "播放离线红心歌曲",
                            icon: "heart.fill",
                            tint: AppTheme.accentRose,
                            disabled: favoriteTracks.isEmpty
                        ) {
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            env.playerService.play(tracks: favoriteTracks, startIndex: 0)
                        }

                        NavigationLink {
                            LocalLibraryView()
                        } label: {
                            offlineActionCardContent(
                                title: "打开本地曲库",
                                subtitle: "管理文件夹与导入无损音源",
                                icon: "internaldrive.fill",
                                tint: AppTheme.accentPrimary,
                                disabled: false
                            )
                        }
                        .buttonStyle(TactileScaleButtonStyle())
                    }

                    // Ready-to-play offline tracks section
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text("离线可播曲目")
                                .font(.title3.bold())
                                .foregroundStyle(AppTheme.textPrimary)
                            Text("\(availableTracks.count) 首")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(AppTheme.textSecondary)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(AppTheme.surfacePill, in: Capsule())
                            Spacer()
                            if !availableTracks.isEmpty {
                                Button {
                                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                    env.playerService.play(tracks: availableTracks.shuffled(), startIndex: 0)
                                } label: {
                                    Label("随机播放", systemImage: "shuffle")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(AppTheme.accentPrimary)
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 6)
                                        .background(AppTheme.surfacePill, in: Capsule())
                                        .overlay(Capsule().strokeBorder(AppTheme.borderHairline, lineWidth: 0.7))
                                }
                                .buttonStyle(.plain)
                            }
                        }

                        if availableTracks.isEmpty {
                            VStack(spacing: 12) {
                                Image(systemName: "music.note.house.fill")
                                    .font(.system(size: 36))
                                    .foregroundStyle(AppTheme.accentMint)
                                Text("暂无离线可播曲目")
                                    .font(.headline)
                                    .foregroundStyle(AppTheme.textPrimary)
                                Text("在本地曲库导入音频文件或文件夹，或退出离线模式下载歌曲后即可在此直接播放。")
                                    .font(.caption)
                                    .foregroundStyle(AppTheme.textSecondary)
                                    .multilineTextAlignment(.center)
                                NavigationLink {
                                    LocalLibraryView()
                                } label: {
                                    Label("前往本地曲库", systemImage: "folder.badge.plus")
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(AppTheme.accentInkForeground)
                                        .padding(.horizontal, 16)
                                        .padding(.vertical, 9)
                                        .background(AppTheme.accentInk, in: Capsule())
                                }
                                .buttonStyle(TactileScaleButtonStyle())
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 28)
                            .padding(.horizontal, 20)
                            .glassCard(cornerRadius: 22)
                        } else {
                            LazyVStack(spacing: 0) {
                                ForEach(Array(availableTracks.enumerated()), id: \.offset) { idx, track in
                                    Button {
                                        env.playerService.play(tracks: availableTracks, startIndex: idx)
                                    } label: {
                                        TrackRowContent(
                                            track: track,
                                            isPlaying: env.playerService.currentTrack?.id == track.id
                                                && env.playerService.currentTrack?.sourceId == track.sourceId,
                                            isDownloaded: env.downloadManager.isDownloaded(track)
                                        )
                                        .padding(.horizontal, 14)
                                        .padding(.vertical, 10)
                                    }
                                    .buttonStyle(.plain)
                                    .contextMenu {
                                        Button {
                                            env.playerService.enqueueNext(track)
                                        } label: {
                                            Label("下一首播放", systemImage: "text.insert")
                                        }
                                        Button {
                                            env.toggleFavorite(track)
                                        } label: {
                                            Label(
                                                env.libraryStore.isFavorite(track) ? "取消收藏" : "收藏",
                                                systemImage: env.libraryStore.isFavorite(track) ? "heart.slash" : "heart"
                                            )
                                        }
                                        Button {
                                            trackForPlaylist = track
                                        } label: {
                                            Label("加入歌单", systemImage: "text.badge.plus")
                                        }
                                    }

                                    if idx < availableTracks.count - 1 {
                                        Divider()
                                            .overlay(AppTheme.surfaceSubtle)
                                            .padding(.leading, 74)
                                    }
                                }
                            }
                            .glassCard(cornerRadius: 22)
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 10)
                .padding(.bottom, env.playerService.currentTrack == nil ? 96 : 156)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private func offlineActionCard(
        title: String,
        subtitle: String,
        icon: String,
        tint: Color,
        disabled: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            offlineActionCardContent(
                title: title,
                subtitle: subtitle,
                icon: icon,
                tint: tint,
                disabled: disabled
            )
        }
        .buttonStyle(TactileScaleButtonStyle())
        .disabled(disabled)
    }

    private func offlineActionCardContent(
        title: String,
        subtitle: String,
        icon: String,
        tint: Color,
        disabled: Bool
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Image(systemName: icon)
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(disabled ? AppTheme.textTertiary : tint)
                    .frame(width: 34, height: 34)
                    .background((disabled ? AppTheme.surfaceSubtle : tint.opacity(0.16)), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(AppTheme.textTertiary)
            }

            Text(title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(disabled ? AppTheme.textSecondary : AppTheme.textPrimary)
                .lineLimit(2)
                .multilineTextAlignment(.leading)

            Text(subtitle)
                .font(.caption2)
                .foregroundStyle(AppTheme.textSecondary)
                .lineLimit(1)
        }
        .padding(14)
        .frame(maxWidth: .infinity, minHeight: 112, alignment: .topLeading)
        .glassCard(cornerRadius: 18, tint: disabled ? .clear : tint)
        .opacity(disabled ? 0.65 : 1.0)
    }

    // MARK: - Sticky Top Bar (Platform Switcher + Search Pill + Quick Platform Strip)

    private var stickyPlatformSearchHeader: some View {
        let activeSession = env.platformAccountStore.session(for: activePlatform)
        let resolvedAvatarURL: URL? = activeSession?.avatarURL
            ?? (activePlatform == .tx ? OfficialAccountService.qqFallbackAvatarURL(uin: activeSession?.userId) : nil)

        return VStack(spacing: 8) {
            HStack(spacing: 10) {
                Menu {
                    Section("平台账号") {
                        Button {
                            showPlatformAccountsSheet = true
                        } label: {
                            if let activeSession {
                                Label("已登录：\(activeSession.nickname)（管理账号）", systemImage: "person.crop.circle.badge.checkmark")
                            } else {
                                Label("登录 \(activePlatformChoice.title) / 管理平台账号", systemImage: "person.crop.circle.badge.plus")
                            }
                        }
                    }

                    Section("切换发现平台") {
                        ForEach(Self.platformChoices) { choice in
                            let choiceLoggedIn = env.platformAccountStore.session(for: choice.code) != nil
                            let rowTitle = choiceLoggedIn ? "\(choice.title) · 已登录" : choice.title
                            Button {
                                guard selectedPlatformCode != choice.code.code else { return }
                                UISelectionFeedbackGenerator().selectionChanged()
                                selectedPlatformCode = choice.code.code
                            } label: {
                                if choice.code.code == selectedPlatformCode {
                                    Label(rowTitle, systemImage: "checkmark")
                                } else {
                                    Text(rowTitle)
                                }
                            }
                        }
                    }
                } label: {
                    ZStack(alignment: .bottomTrailing) {
                        if let resolvedAvatarURL {
                            ArtworkView(
                                url: resolvedAvatarURL,
                                seed: activeSession?.nickname ?? activePlatformChoice.shortMark,
                                cornerRadius: 20,
                                icon: "person.fill",
                                iconSize: 18
                            )
                            .frame(width: 40, height: 40)
                            .clipShape(Circle())
                            .overlay(
                                Circle()
                                    .strokeBorder(
                                        LinearGradient(
                                            colors: activePlatformChoice.gradient,
                                            startPoint: .topLeading,
                                            endPoint: .bottomTrailing
                                        ),
                                        lineWidth: 1.8
                                    )
                            )
                            .shadow(color: activePlatformChoice.gradient[0].opacity(0.32), radius: 7, y: 2.5)

                            // Small platform mark badge at bottom-right so active platform stays clear
                            ZStack {
                                Circle()
                                    .fill(
                                        LinearGradient(
                                            colors: activePlatformChoice.gradient,
                                            startPoint: .topLeading,
                                            endPoint: .bottomTrailing
                                        )
                                    )
                                    .frame(width: 15, height: 15)
                                    .overlay(Circle().strokeBorder(Color.white, lineWidth: 1.2))
                                Text(activePlatformChoice.shortMark)
                                    .font(.system(size: 8.5, weight: .black, design: .rounded))
                                    .foregroundStyle(.white)
                            }
                            .offset(x: 2, y: 2)
                        } else {
                            ZStack {
                                Circle()
                                    .fill(
                                        LinearGradient(
                                            colors: activePlatformChoice.gradient,
                                            startPoint: .topLeading,
                                            endPoint: .bottomTrailing
                                        )
                                    )
                                    .frame(width: 40, height: 40)
                                    .overlay(Circle().strokeBorder(Color.white.opacity(0.32), lineWidth: 1))
                                    .shadow(color: activePlatformChoice.gradient[0].opacity(0.38), radius: 8, y: 3)

                                Text(activePlatformChoice.shortMark)
                                    .font(.system(size: 16, weight: .black, design: .rounded))
                                    .foregroundStyle(.white)
                            }

                            if activeSession != nil {
                                Circle()
                                    .fill(AppTheme.accentMint)
                                    .frame(width: 11, height: 11)
                                    .overlay(Circle().strokeBorder(Color.white, lineWidth: 1.5))
                                    .offset(x: 1, y: 1)
                            }
                        }
                    }
                    .frame(width: 40, height: 40)
                }
                .accessibilityLabel(
                    activeSession.map { "\(activePlatformChoice.title) 已登录账号 \($0.nickname)，点击切换平台或管理账号" }
                        ?? "切换发现平台（当前：\(activePlatformChoice.title)）"
                )

                Button {
                    env.openSearchTab()
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(AppTheme.textSecondary)
                        Text("搜索歌曲、歌手、歌单...")
                            .font(.subheadline)
                            .foregroundStyle(AppTheme.textSecondary)
                            .lineLimit(1)
                        Spacer()
                        if isLoading {
                            ProgressView()
                                .scaleEffect(0.72)
                                .tint(AppTheme.accentPrimary)
                        } else {
                            Text(activePlatformChoice.shortTitle)
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(AppTheme.textTertiary)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(AppTheme.surfaceSubtle, in: Capsule())
                        }
                    }
                    .padding(.horizontal, 14)
                    .frame(height: 40)
                    .background(AppTheme.surfacePill, in: Capsule())
                    .overlay(Capsule().strokeBorder(AppTheme.borderHairline, lineWidth: 0.8))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("打开搜索")

                Button {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    showSmartPromptSheet = true
                } label: {
                    Image(systemName: "wand.and.stars")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(AppTheme.accentPrimary)
                        .frame(width: 40, height: 40)
                        .background(AppTheme.surfacePill, in: Circle())
                        .overlay(Circle().strokeBorder(AppTheme.borderHairline, lineWidth: 0.8))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("AI 场景智能歌单")

                Button {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    showSongRecognitionSheet = true
                } label: {
                    Image(systemName: "shazam.logo.fill")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(AppTheme.accentPrimary)
                        .frame(width: 40, height: 40)
                        .background(AppTheme.surfacePill, in: Circle())
                        .overlay(Circle().strokeBorder(AppTheme.borderHairline, lineWidth: 0.8))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("听歌识曲")
            }
            .padding(.horizontal, 16)

            DiscoverPlatformQuickStrip(
                choices: Self.platformChoices,
                selectedCode: selectedPlatformCode
            ) { code in
                selectedPlatformCode = code.code
            }
        }
        .padding(.top, 8)
        .padding(.bottom, 6)
    }

    // MARK: - 1. Dual Featured Top Charts Grid

    private var featuredChartsGrid: some View {
        let columns = [
            GridItem(.flexible(), spacing: 12),
            GridItem(.flexible(), spacing: 12)
        ]

        return LazyVGrid(columns: columns, spacing: 12) {
            ForEach(Array(featuredCharts.prefix(2).enumerated()), id: \.element.id) { idx, featured in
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

    private func featuredChartCard(chart: TopListSummary, index: Int, previewTracks: [Track]) -> some View {
        let isDark = colorScheme == .dark
        let bgColors: [Color] = index == 0
            ? (isDark
                ? [Color(red: 0.34, green: 0.11, blue: 0.18), Color(red: 0.14, green: 0.08, blue: 0.12)]
                : [Color(red: 0.62, green: 0.22, blue: 0.32), Color(red: 0.42, green: 0.14, blue: 0.24)])
            : (isDark
                ? [Color(red: 0.08, green: 0.28, blue: 0.26), Color(red: 0.07, green: 0.13, blue: 0.15)]
                : [Color(red: 0.14, green: 0.48, blue: 0.44), Color(red: 0.10, green: 0.32, blue: 0.34)])
        let glowColor: Color = index == 0
            ? Color(red: 0.94, green: 0.32, blue: 0.46)
            : Color(red: 0.22, green: 0.86, blue: 0.72)

        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 8) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(index == 0 ? "每天" : "工作日")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(.white.opacity(0.70))
                    Text(shortChartTitle(chart.title))
                        .font(.headline.bold())
                        .foregroundStyle(.white)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                }
                Spacer(minLength: 4)
                ArtworkView(
                    url: chart.artworkURL ?? previewTracks.first?.artworkURL,
                    seed: chart.title,
                    cornerRadius: 10,
                    icon: "chart.bar.fill",
                    iconSize: 18
                )
                .frame(width: 44, height: 44)
                .shadow(color: Color.black.opacity(0.28), radius: 6, y: 3)
            }

            Spacer(minLength: 4)

            HStack(alignment: .bottom, spacing: 6) {
                VStack(alignment: .leading, spacing: 4) {
                    if previewTracks.isEmpty {
                        Text(chart.description ?? "精选热歌实时更新")
                            .font(.caption2)
                            .foregroundStyle(.white.opacity(0.66))
                            .lineLimit(2)
                    } else {
                        ForEach(Array(previewTracks.prefix(2).enumerated()), id: \.offset) { rank, track in
                            HStack(spacing: 4) {
                                Text("\(rank + 1)")
                                    .font(.caption2.weight(.bold).monospacedDigit())
                                    .foregroundStyle(.white.opacity(0.58))
                                Text(track.title)
                                    .font(.caption2.weight(.medium))
                                    .foregroundStyle(.white.opacity(0.92))
                                    .lineLimit(1)
                            }
                        }
                    }
                }

                Spacer(minLength: 4)

                Button {
                    if !previewTracks.isEmpty {
                        env.playerService.play(tracks: previewTracks, startIndex: 0)
                    } else {
                        Task { await playTopListDirectly(chart) }
                    }
                } label: {
                    Image(systemName: "play.fill")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 28, height: 28)
                        .background(Color.white.opacity(0.22), in: Circle())
                        .overlay(Circle().strokeBorder(Color.white.opacity(0.26), lineWidth: 0.7))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("播放 \(chart.title)")
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, minHeight: 144, alignment: .topLeading)
        .background {
            ZStack {
                LinearGradient(colors: bgColors, startPoint: .topLeading, endPoint: .bottomTrailing)
                Circle()
                    .fill(glowColor.opacity(0.26))
                    .frame(width: 110, height: 110)
                    .blur(radius: 28)
                    .offset(x: 24, y: 12)
            }
            .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        }
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(Color.white.opacity(0.14), lineWidth: 0.9)
        )
        .shadow(color: Color.black.opacity(isDark ? 0.30 : 0.12), radius: 12, y: 5)
    }

    private var featuredLoadingPlaceholders: some View {
        HStack(spacing: 12) {
            ForEach(0..<2, id: \.self) { _ in
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .fill(AppTheme.surfaceRow)
                    .frame(height: 144)
                    .overlay(ProgressView().tint(AppTheme.textSecondary))
            }
        }
    }

    // MARK: - 2. Quick Entry Glass Pills

    private var quickEntryPillsRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                quickPill(
                    title: "排行榜",
                    icon: "chart.bar.fill",
                    colors: [Color(red: 0.96, green: 0.68, blue: 0.22), Color(red: 0.88, green: 0.44, blue: 0.18)]
                ) {
                    showAllChartsSheet = true
                }
                quickPill(
                    title: "专辑榜",
                    icon: "opticaldisc.fill",
                    colors: [Color(red: 0.94, green: 0.34, blue: 0.56), Color(red: 0.76, green: 0.22, blue: 0.54)]
                ) {
                    showAlbumsSheetMode = .albumChart
                }
                quickPill(
                    title: "新专速递",
                    icon: "sparkles",
                    colors: [Color(red: 0.96, green: 0.38, blue: 0.42), Color(red: 0.86, green: 0.24, blue: 0.44)]
                ) {
                    showAlbumsSheetMode = .newReleases
                }
                quickPill(
                    title: "发现歌单",
                    icon: "music.note.list",
                    colors: [Color(red: 0.24, green: 0.56, blue: 0.96), Color(red: 0.36, green: 0.38, blue: 0.92)]
                ) {
                    showAllPlaylistsSheet = true
                }
            }
            .padding(.vertical, 2)
        }
    }

    private func quickPill(title: String, icon: String, colors: [Color], action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                ZStack {
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing))
                        .frame(width: 22, height: 22)
                    Image(systemName: icon)
                        .font(.system(size: 10.5, weight: .bold))
                        .foregroundStyle(.white)
                }
                Text(title)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(AppTheme.textPrimary)
                    .lineLimit(1)
            }
            .padding(.leading, 8)
            .padding(.trailing, 13)
            .padding(.vertical, 7)
            .background(AppTheme.surfacePill, in: Capsule())
            .overlay(Capsule().strokeBorder(AppTheme.borderHairline, lineWidth: 0.8))
        }
        .buttonStyle(TactileScaleButtonStyle())
    }

    // MARK: - 3. Fresh Picks Today (今天，听点新鲜的 · 3-Row Paged + Shuffle)

    @ViewBuilder
    private func discoverSectionView(for section: DiscoverSectionKind) -> some View {
        switch section {
        case .featuredCharts:
            if !featuredCharts.isEmpty {
                featuredChartsGrid
            } else if isLoading {
                featuredLoadingPlaceholders
            }
        case .quickPills:
            quickEntryPillsRow
        case .dailyRoam:
            if !dailyTracks.isEmpty || !freshTracks.isEmpty || !env.libraryStore.favorites.isEmpty {
                DiscoverDailyRoamRow(
                    dailyTracks: dailyTracks,
                    platformShortTitle: activePlatformChoice.shortTitle,
                    hasPersonalLibrary: !env.libraryStore.favorites.isEmpty || !env.allCuratableTracks.isEmpty,
                    onOpenDaily30: {
                        if !dailyTracks.isEmpty {
                            trackListSheetMode = .daily30
                        }
                    },
                    onPlayDaily30: {
                        guard !dailyTracks.isEmpty else { return }
                        env.playerService.play(tracks: dailyTracks, startIndex: 0)
                    },
                    onStartRoam: {
                        startDiscoverRoamRadio()
                    }
                )
            }
        case .freshTracks:
            if !freshTrackPages.isEmpty {
                freshTracksSection
            }
        case .discoverPlaylists:
            if !recommendSheets.isEmpty || selectedPlaylistTag != "推荐" {
                discoverPlaylistsSection
            }
        case .horizontalCharts:
            if !rankedHorizontalCharts.isEmpty {
                horizontalTopChartsSection
            }
        case .newAlbums:
            if !newAlbums.isEmpty {
                albumChartsSection
            }
        case .hotArtists:
            if !hotArtists.isEmpty {
                hotArtistsSection
            }
        case .hotSearch:
            if !trendingSearchTerms.isEmpty {
                DiscoverHotSearchSection(terms: trendingSearchTerms) { term in
                    env.pendingSearchQuery = term
                    env.openSearchTab()
                }
            }
        case .smartPlaylists:
            SmartPlaylistsSection()
        }
    }

    private var freshTracksSection: some View {
        let queue = rotatedFreshTracks
        let canShuffle = freshTrackPool.count > 3

        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Button {
                    trackListSheetMode = .freshTracks
                } label: {
                    HStack(spacing: 4) {
                        Text("今天，听点新鲜的")
                            .font(.title3.bold())
                            .foregroundStyle(AppTheme.textPrimary)
                        Image(systemName: "chevron.right")
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(AppTheme.textTertiary)
                    }
                }
                .buttonStyle(.plain)

                Spacer()

                if canShuffle {
                    Button {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        withAnimation(.snappy(duration: 0.25)) {
                            freshBatchOffset = (freshBatchOffset + 6) % max(1, freshTrackPool.count)
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "arrow.trianglehead.2.clockwise")
                                .font(.system(size: 11, weight: .semibold))
                            Text("换一批")
                                .font(.caption.weight(.semibold))
                        }
                        .foregroundStyle(AppTheme.textSecondary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(AppTheme.surfacePill, in: Capsule())
                        .overlay(Capsule().strokeBorder(AppTheme.borderHairline, lineWidth: 0.7))
                    }
                    .buttonStyle(.plain)
                }
            }

            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 12) {
                    ForEach(Array(freshTrackPages.enumerated()), id: \.offset) { pageIdx, pageTracks in
                        VStack(spacing: 10) {
                            ForEach(Array(pageTracks.enumerated()), id: \.offset) { rowIdx, track in
                                let flatIndex = pageIdx * 3 + rowIdx
                                freshTrackRow(track: track) {
                                    env.playerService.play(tracks: queue, startIndex: min(flatIndex, max(0, queue.count - 1)))
                                }
                            }
                            if pageTracks.count < 3 {
                                Spacer(minLength: 0)
                            }
                        }
                        .padding(12)
                        .frame(width: 314, alignment: .topLeading)
                        .glassCard(cornerRadius: 20)
                    }
                }
                .padding(.vertical, 2)
            }
        }
    }

    private func freshTrackRow(track: Track, onPlay: @escaping () -> Void) -> some View {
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

                    VStack(alignment: .leading, spacing: 3) {
                        Text(track.title)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(isCurrent ? AppTheme.accentPrimary : AppTheme.textPrimary)
                            .lineLimit(1)
                        Text(track.artist)
                            .font(.caption)
                            .foregroundStyle(AppTheme.textSecondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 4)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if let dur = track.duration, dur > 0 {
                Text(formatDuration(dur))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(AppTheme.textTertiary)
            }

            Button {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                env.toggleFavorite(track)
            } label: {
                Image(systemName: isFav ? "heart.fill" : "heart")
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(isFav ? AppTheme.accentRose : AppTheme.textTertiary)
                    .frame(width: 30, height: 30)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(isFav ? "取消收藏" : "收藏")
        }
        .contextMenu {
            Button { env.playerService.enqueueNext(track) } label: {
                Label("下一首播放", systemImage: "text.insert")
            }
            Button { trackForPlaylist = track } label: {
                Label("添加到歌单", systemImage: "text.badge.plus")
            }
            Button {
                env.downloadManager.enqueue(track: track, preferredQuality: env.playerService.preferredQuality)
            } label: {
                Label("离线下载", systemImage: "arrow.down.circle")
            }
        }
    }

    // MARK: - 4. Discover Playlists (Tag Filter + 2-Row Horizontal Grid)

    private var discoverPlaylistsSection: some View {
        let sheets = Array(displayedPlaylists.prefix(20))
        let useTwoRows = sheets.count >= 6
        let twoRowLayout = [
            GridItem(.fixed(176), spacing: 12),
            GridItem(.fixed(176), spacing: 12)
        ]

        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                sectionLinkHeader("发现歌单") {
                    showAllPlaylistsSheet = true
                }
                if isLoadingTaggedSheets {
                    ProgressView()
                        .scaleEffect(0.75)
                        .tint(AppTheme.accentPrimary)
                }
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(Self.playlistTags, id: \.self) { tag in
                        let isSelected = selectedPlaylistTag == tag
                        Button {
                            guard selectedPlaylistTag != tag else { return }
                            UISelectionFeedbackGenerator().selectionChanged()
                            selectedPlaylistTag = tag
                            if tag != "推荐" {
                                Task { await loadPlaylists(forTag: tag) }
                            }
                        } label: {
                            Text(tag)
                                .font(.caption.weight(isSelected ? .bold : .medium))
                                .foregroundStyle(isSelected ? AppTheme.accentInkForeground : AppTheme.textSecondary)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 6)
                                .background(
                                    isSelected ? AppTheme.accentInk : AppTheme.surfacePill,
                                    in: Capsule()
                                )
                                .overlay(
                                    Capsule().strokeBorder(
                                        isSelected ? Color.clear : AppTheme.borderHairline,
                                        lineWidth: 0.7
                                    )
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.vertical, 1)
            }

            if sheets.isEmpty && isLoadingTaggedSheets {
                HStack(spacing: 10) {
                    ProgressView().tint(AppTheme.accentPrimary)
                    Text("正在加载「\(selectedPlaylistTag)」歌单...")
                        .font(.caption)
                        .foregroundStyle(AppTheme.textSecondary)
                }
                .frame(maxWidth: .infinity, minHeight: 110)
                .glassCard(cornerRadius: 18)
            } else if sheets.isEmpty {
                Text("当前分类暂无歌单，可切换其他场景标签")
                    .font(.caption)
                    .foregroundStyle(AppTheme.textSecondary)
                    .frame(maxWidth: .infinity, minHeight: 84)
                    .glassCard(cornerRadius: 16)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    if useTwoRows {
                        LazyHGrid(rows: twoRowLayout, alignment: .top, spacing: 12) {
                            ForEach(sheets, id: \.self) { sheet in
                                discoverPlaylistCard(sheet)
                            }
                        }
                        .padding(.vertical, 2)
                    } else {
                        LazyHStack(alignment: .top, spacing: 12) {
                            ForEach(sheets, id: \.self) { sheet in
                                discoverPlaylistCard(sheet)
                            }
                        }
                        .padding(.vertical, 2)
                    }
                }
            }
        }
    }

    private func discoverPlaylistCard(_ sheet: RemotePlaylist) -> some View {
        NavigationLink {
            RemotePlaylistDetailView(playlist: sheet)
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                ArtworkView(
                    url: sheet.artworkURL,
                    seed: sheet.title,
                    cornerRadius: 14,
                    icon: "music.note.list",
                    iconSize: 26
                )
                .frame(width: 120, height: 120)

                Text(sheet.title)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(AppTheme.textPrimary)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)

                if let creator = sheet.artist, !creator.isEmpty {
                    Text(creator)
                        .font(.caption2)
                        .foregroundStyle(AppTheme.textTertiary)
                        .lineLimit(1)
                }
            }
            .frame(width: 120, alignment: .leading)
        }
        .buttonStyle(TactileScaleButtonStyle())
    }

    // MARK: - 5. Horizontal Ranked Top Charts Cards (排行榜 >)

    private var horizontalTopChartsSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionLinkHeader("排行榜") {
                showAllChartsSheet = true
            }

            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 12) {
                    ForEach(rankedHorizontalCharts) { chart in
                        NavigationLink {
                            TopListDetailView(topList: chart.summary)
                        } label: {
                            HStack(spacing: 12) {
                                ArtworkView(
                                    url: chart.summary.artworkURL ?? chart.previewTracks.first?.artworkURL,
                                    seed: chart.summary.title,
                                    cornerRadius: 12,
                                    icon: "chart.bar.fill",
                                    iconSize: 22
                                )
                                .frame(width: 82, height: 82)

                                VStack(alignment: .leading, spacing: 5) {
                                    HStack(spacing: 6) {
                                        Text(chart.summary.title)
                                            .font(.subheadline.weight(.bold))
                                            .foregroundStyle(AppTheme.textPrimary)
                                            .lineLimit(1)
                                        Spacer(minLength: 4)
                                        Text("今日更新")
                                            .font(.system(size: 10, weight: .medium))
                                            .foregroundStyle(AppTheme.textTertiary)
                                    }

                                    ForEach(Array(chart.previewTracks.prefix(3).enumerated()), id: \.offset) { idx, track in
                                        HStack(spacing: 5) {
                                            Text("\(idx + 1)")
                                                .font(.caption2.weight(.bold).monospacedDigit())
                                                .foregroundStyle(idx == 0 ? AppTheme.accentPrimary : AppTheme.textTertiary)
                                            Text(track.title)
                                                .font(.caption.weight(.medium))
                                                .foregroundStyle(AppTheme.textPrimary)
                                                .lineLimit(1)
                                            Text("· \(track.artist)")
                                                .font(.caption2)
                                                .foregroundStyle(AppTheme.textTertiary)
                                                .lineLimit(1)
                                        }
                                    }
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .padding(12)
                            .frame(width: 304, alignment: .leading)
                            .glassCard(cornerRadius: 18)
                        }
                        .buttonStyle(TactileScaleButtonStyle())
                    }
                }
                .padding(.vertical, 2)
            }
        }
    }

    // MARK: - 6. Inline Album Charts Section (专辑榜 >)

    private var albumChartsSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionLinkHeader("专辑榜") {
                showAlbumsSheetMode = .albumChart
            }

            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 12) {
                    ForEach(newAlbums.prefix(12)) { album in
                        NavigationLink {
                            OfficialAlbumDetailView(
                                album: album,
                                pluginProviders: matchingProviders
                            )
                        } label: {
                            VStack(alignment: .leading, spacing: 6) {
                                ArtworkView(
                                    url: album.artworkURL,
                                    seed: "\(album.title)-\(album.artist)",
                                    cornerRadius: 14,
                                    icon: "opticaldisc.fill",
                                    iconSize: 26
                                )
                                .frame(width: 120, height: 120)

                                Text(album.title)
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(AppTheme.textPrimary)
                                    .lineLimit(1)

                                Text(album.artist)
                                    .font(.caption2)
                                    .foregroundStyle(AppTheme.textSecondary)
                                    .lineLimit(1)
                            }
                            .frame(width: 120, alignment: .leading)
                        }
                        .buttonStyle(TactileScaleButtonStyle())
                    }
                }
                .padding(.vertical, 2)
            }
        }
    }

    // MARK: - 7. Hot Artists Section (热门艺人 >)

    private var hotArtistsSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 4) {
                Text("热门艺人")
                    .font(.title3.bold())
                    .foregroundStyle(AppTheme.textPrimary)
                Spacer()
            }

            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 14) {
                    ForEach(hotArtists) { artist in
                        NavigationLink {
                            EntityDetailView(
                                query: MusicEntityQuery(
                                    kind: .artist,
                                    name: artist.name,
                                    artworkURL: artist.artworkURL
                                )
                            )
                        } label: {
                            VStack(spacing: 7) {
                                ArtworkView(
                                    url: artist.artworkURL,
                                    seed: artist.seed,
                                    cornerRadius: 36,
                                    icon: "person.fill",
                                    iconSize: 24
                                )
                                .frame(width: 72, height: 72)
                                .clipShape(Circle())
                                .overlay(Circle().strokeBorder(AppTheme.borderHairline, lineWidth: 0.8))

                                Text(artist.name)
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(AppTheme.textPrimary)
                                    .lineLimit(1)
                            }
                            .frame(width: 76)
                        }
                        .buttonStyle(TactileScaleButtonStyle())
                    }
                }
                .padding(.vertical, 2)
            }
        }
    }

    // MARK: - Helpers & Secondary Sheets

    private func sectionLinkHeader(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Text(title)
                    .font(.title3.bold())
                    .foregroundStyle(AppTheme.textPrimary)
                Image(systemName: "chevron.right")
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(AppTheme.textTertiary)
                Spacer()
            }
        }
        .buttonStyle(.plain)
    }

    private var emptyStateCard: some View {
        VStack(spacing: 12) {
            Image(systemName: "waveform.badge.magnifyingglass")
                .font(.system(size: 38))
                .foregroundStyle(AppTheme.primaryGradient)
            Text("暂未获取到「\(activePlatformChoice.title)」发现数据")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(AppTheme.textPrimary)
            Text("可点左上角图标切换其他平台，或在「音源」页导入目录插件后下拉刷新。")
                .font(.caption)
                .foregroundStyle(AppTheme.textSecondary)
                .multilineTextAlignment(.center)
            Button {
                Task { await loadFeed(forceRefresh: true) }
            } label: {
                Text("重新加载")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(AppTheme.accentInkForeground)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                    .background(AppTheme.accentInk, in: Capsule())
            }
            .buttonStyle(.plain)
        }
        .padding(24)
        .frame(maxWidth: .infinity)
        .glassCard(cornerRadius: 22)
    }

    private var allChartsSheet: some View {
        NavigationStack {
            ZStack {
                PastelMeshBackground()
                ScrollView {
                    if topListGroups.isEmpty {
                        ContentUnavailableView("暂无榜单", systemImage: "chart.bar.xaxis")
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
            .navigationTitle("\(activePlatformChoice.title)排行榜")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("关闭") { showAllChartsSheet = false }
                }
            }
        }
    }

    private func allTracksSheet(title: String, tracks: [Track]) -> some View {
        NavigationStack {
            ZStack {
                PastelMeshBackground()
                List {
                    if !tracks.isEmpty {
                        Section {
                            Button {
                                env.playerService.play(tracks: tracks, startIndex: 0)
                                trackListSheetMode = nil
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
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("关闭") { trackListSheetMode = nil }
                }
            }
        }
    }

    private var allPlaylistsSheet: some View {
        let sheets = displayedPlaylists
        let titleSuffix = selectedPlaylistTag == "推荐" ? "发现歌单" : "歌单 · \(selectedPlaylistTag)"

        return NavigationStack {
            ZStack {
                PastelMeshBackground()
                ScrollView {
                    let columns = [GridItem(.flexible(), spacing: 14), GridItem(.flexible(), spacing: 14)]
                    LazyVGrid(columns: columns, spacing: 16) {
                        ForEach(sheets, id: \.self) { sheet in
                            NavigationLink {
                                RemotePlaylistDetailView(playlist: sheet)
                            } label: {
                                VStack(alignment: .leading, spacing: 8) {
                                    ArtworkView(url: sheet.artworkURL, seed: sheet.title, cornerRadius: 16, icon: "music.note.list", iconSize: 28)
                                        .aspectRatio(1, contentMode: .fit)
                                    Text(sheet.title)
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(AppTheme.textPrimary)
                                        .lineLimit(2)
                                }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(18)
                }
            }
            .navigationTitle("\(activePlatformChoice.title) · \(titleSuffix)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("关闭") { showAllPlaylistsSheet = false }
                }
            }
        }
    }

    // MARK: - Data Loading

    private func loadFeed(forceRefresh: Bool) async {
        guard !experienceModes.pureOfflineModeEnabled else {
            isLoading = false
            return
        }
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
            platform: activePlatform,
            pluginProviders: providers,
            forceRefresh: forceRefresh
        )
        guard !Task.isCancelled, loadGeneration == gen else { return }

        dailyTracks = snapshot.daily30Tracks
        featuredCharts = snapshot.featuredCharts
        topListGroups = snapshot.topListGroups
        freshTracks = snapshot.freshTracks
        newAlbums = snapshot.newAlbums
        recommendSheets = snapshot.recommendPlaylists
        selectedPlaylistTag = "推荐"
        freshBatchOffset = 0
        extraChartPreviews = []
        isLoading = false
        hasCompletedInitialLoad = true

        if snapshot.isEmpty && !providers.isEmpty {
            errorMessage = "暂未返回「\(activePlatformChoice.title)」目录数据，请下拉重试。"
        }

        // Preload up to 6 distinct non-featured charts for the deduplicated "排行榜 >" row.
        let alreadyLoadedIds = Set(snapshot.featuredCharts.map(\.summary.id))
        let candidates = Array(snapshot.topListGroups.flatMap(\.lists).filter { !alreadyLoadedIds.contains($0.id) }.prefix(6))
        if !candidates.isEmpty {
            let platform = activePlatform
            var loaded: [FeaturedChartPreview] = []
            await withTaskGroup(of: FeaturedChartPreview?.self) { group in
                for chart in candidates {
                    group.addTask {
                        let fetched = await OfficialCatalogService.shared.fetchTopListDetail(
                            platform: platform,
                            list: chart,
                            page: 1,
                            pluginProviders: providers
                        )
                        guard let fetched, !fetched.value.tracks.isEmpty else { return nil }
                        return FeaturedChartPreview(
                            summary: chart,
                            previewTracks: Array(fetched.value.tracks.prefix(3)),
                            origin: fetched.origin
                        )
                    }
                }
                for await item in group {
                    if let item { loaded.append(item) }
                }
            }
            guard !Task.isCancelled, loadGeneration == gen else { return }
            let order = Dictionary(uniqueKeysWithValues: candidates.enumerated().map { ($1.id, $0) })
            extraChartPreviews = loaded.sorted { (order[$0.summary.id] ?? 99) < (order[$1.summary.id] ?? 99) }
        }
    }

    private func loadPlaylists(forTag tag: String) async {
        guard !experienceModes.pureOfflineModeEnabled else { return }
        let platform = activePlatform
        let cacheKey = "\(platform.code)::\(tag)"
        if let cached = taggedSheetsCache[cacheKey], !cached.isEmpty {
            return
        }
        isLoadingTaggedSheets = true
        defer { isLoadingTaggedSheets = false }

        let providers = matchingProviders
        var collected: [RemotePlaylist] = []
        var seenIds = Set<String>()

        func appendUnique(_ list: [RemotePlaylist]) {
            for sheet in list {
                let key = "\(sheet.sourceId)::\(sheet.id)"
                if seenIds.insert(key).inserted {
                    collected.append(sheet)
                }
            }
        }

        if platform == .wy {
            if let res = await OfficialCatalogService.shared.fetchRecommendSheets(
                platform: .wy,
                tag: tag,
                page: 1,
                pluginProviders: providers
            ) {
                appendUnique(res.value.playlists)
            }
        } else if platform == .tx {
            if let res = try? await OfficialCatalogProvider(platform: .tx).searchSheets(query: tag, page: 1) {
                appendUnique(res.playlists)
            }
        } else {
            let keywords = Self.playlistTagSynonyms[tag] ?? [tag]
            let localMatches = recommendSheets.filter { sheet in
                let haystack = "\(sheet.title) \(sheet.description ?? "")".lowercased()
                return keywords.contains { haystack.contains($0.lowercased()) }
            }
            appendUnique(localMatches)

            for provider in providers {
                if let res = try? await provider.searchSheets(query: tag, page: 1), !res.playlists.isEmpty {
                    appendUnique(res.playlists)
                    if collected.count >= 12 { break }
                }
            }
        }

        // Supplement sparse tag results with NetEase official tagged playlists (playable cross-platform).
        if collected.count < 8 {
            if let res = try? await OfficialCatalogProvider(platform: .wy).fetchRecommendSheets(tag: tag, page: 1) {
                appendUnique(res.playlists)
            }
        }

        guard !Task.isCancelled else { return }
        taggedSheetsCache[cacheKey] = collected
    }

    private func startDiscoverRoamRadio() {
        let meta = env.libraryStore.fetchPlayHistoryMetadata()
        let fallbackDiscovery = Array((dailyTracks + freshTracks).prefix(40))
        let pool = env.allCuratableTracks.isEmpty ? fallbackDiscovery : (env.allCuratableTracks + fallbackDiscovery)
        let result = RoamRadioBuilder.buildMix(
            favorites: env.libraryStore.favorites,
            discoveryPool: pool,
            lastPlayedByKey: meta.lastPlayedByKey,
            playCountByKey: meta.playCountByKey,
            excludedPredicate: { env.curationStore.isExcludedFromShuffle($0) }
        )
        let tracksToPlay = result.tracks.isEmpty ? fallbackDiscovery.shuffled() : result.tracks
        guard !tracksToPlay.isEmpty else {
            showRoamToast("暂未加载到可漫游歌曲，请稍后重试")
            return
        }
        env.playerService.play(tracks: tracksToPlay, startIndex: 0)
        if !result.tracks.isEmpty {
            showRoamToast("已开启私人漫游 · 共 \(result.tracks.count) 首（常听 \(result.topFavoriteCount) / 尘封 \(result.forgottenFavoriteCount) / 发现 \(result.discoveryCount)）")
        } else {
            showRoamToast("已开启\(activePlatformChoice.shortTitle)随心漫游 · 共 \(tracksToPlay.count) 首")
        }
    }

    private func showRoamToast(_ message: String) {
        withAnimation(.easeInOut(duration: 0.2)) {
            roamToastMessage = message
        }
        Task {
            try? await Task.sleep(for: .seconds(2.6))
            await MainActor.run {
                if roamToastMessage == message {
                    withAnimation(.easeInOut(duration: 0.25)) {
                        roamToastMessage = nil
                    }
                }
            }
        }
    }

    private func playTopListDirectly(_ chart: TopListSummary) async {
        guard !experienceModes.pureOfflineModeEnabled else { return }
        let fetched = await OfficialCatalogService.shared.fetchTopListDetail(
            platform: activePlatform,
            list: chart,
            page: 1,
            pluginProviders: matchingProviders
        )
        if let tracks = fetched?.value.tracks, !tracks.isEmpty {
            env.playerService.play(tracks: tracks, startIndex: 0)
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

    /// Backfills avatar URL for previously saved sessions whose profile image was not yet fetched.
    private func hydrateActiveAccountAvatarIfNeeded() async {
        guard !experienceModes.pureOfflineModeEnabled else { return }
        let platform = activePlatform
        guard let session = env.platformAccountStore.session(for: platform),
              session.avatarURL == nil,
              let cookie = env.platformAccountStore.cookieHeader(for: platform),
              !cookie.isEmpty else {
            return
        }
        let refreshed = await OfficialAccountService().verifySession(platform: platform, cookieHeader: cookie)
        if refreshed.avatarURL != nil || refreshed.nickname != session.nickname {
            try? env.platformAccountStore.saveAccount(session: refreshed, cookieHeader: cookie)
        }
    }
}
