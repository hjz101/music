import MusicCore
import SwiftUI
import UIKit

/// Tab 0: Home Discover feed combining a sticky 6-platform switcher + search bar
/// with a 7-section flowing layout (Featured Charts, Quick Pills, Fresh Picks,
/// Discover Playlists, Top Charts horizontal cards, Album Charts, Hot Artists).
struct DiscoverHomeFeedView: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.colorScheme) private var colorScheme

    @AppStorage("com.hjz101.music.discoverHomePlatform") private var selectedPlatformCode: String = PlatformCode.kg.code

    @State private var topListGroups: [TopListGroup] = []
    @State private var featuredCharts: [FeaturedChartPreview] = []
    @State private var extraChartPreviews: [FeaturedChartPreview] = []
    @State private var dailyTracks: [Track] = []
    @State private var freshTracks: [Track] = []
    @State private var newAlbums: [OfficialAlbumSummary] = []
    @State private var recommendSheets: [RemotePlaylist] = []
    @State private var isLoading = false
    @State private var hasCompletedInitialLoad = false
    @State private var errorMessage: String?
    @State private var loadGeneration: UInt64 = 0

    @State private var showAllChartsSheet = false
    @State private var showAlbumsSheetMode: AlbumSheetMode?
    @State private var showAllFreshTracksSheet = false
    @State private var showAllPlaylistsSheet = false
    @State private var trackForPlaylist: Track?

    private enum AlbumSheetMode: String, Identifiable {
        case albumChart = "专辑榜"
        case newReleases = "新专速递"
        var id: String { rawValue }
    }

    private struct DiscoverPlatformChoice: Identifiable {
        let code: PlatformCode
        let title: String
        let shortMark: String
        let gradient: [Color]
        var id: String { code.code }
    }

    private static let platformChoices: [DiscoverPlatformChoice] = [
        DiscoverPlatformChoice(
            code: .kg,
            title: "酷狗音乐",
            shortMark: "K",
            gradient: [Color(red: 0.16, green: 0.56, blue: 0.98), Color(red: 0.12, green: 0.36, blue: 0.86)]
        ),
        DiscoverPlatformChoice(
            code: .kw,
            title: "酷我音乐",
            shortMark: "音",
            gradient: [Color(red: 0.98, green: 0.64, blue: 0.16), Color(red: 0.90, green: 0.42, blue: 0.14)]
        ),
        DiscoverPlatformChoice(
            code: .tx,
            title: "QQ 音乐",
            shortMark: "Q",
            gradient: [Color(red: 0.18, green: 0.80, blue: 0.52), Color(red: 0.10, green: 0.62, blue: 0.46)]
        ),
        DiscoverPlatformChoice(
            code: .wy,
            title: "网易云音乐",
            shortMark: "云",
            gradient: [Color(red: 0.92, green: 0.24, blue: 0.28), Color(red: 0.74, green: 0.14, blue: 0.24)]
        ),
        DiscoverPlatformChoice(
            code: .mg,
            title: "咪咕音乐",
            shortMark: "M",
            gradient: [Color(red: 0.88, green: 0.22, blue: 0.56), Color(red: 0.62, green: 0.16, blue: 0.54)]
        ),
        DiscoverPlatformChoice(
            code: .qs,
            title: "汽水音乐",
            shortMark: "汽",
            gradient: [Color(red: 0.18, green: 0.84, blue: 0.76), Color(red: 0.24, green: 0.56, blue: 0.94)]
        )
    ]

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
        var seen = Set<String>()
        var combined: [FeaturedChartPreview] = []
        for item in (featuredCharts + extraChartPreviews) {
            if seen.insert(item.summary.id).inserted {
                combined.append(item)
            }
        }
        return combined
    }

    private var displayFreshTracks: [Track] {
        let pool = freshTracks.isEmpty ? dailyTracks : freshTracks
        return Array(pool.prefix(4))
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

    var body: some View {
        NavigationStack {
            ZStack {
                PastelMeshBackground(
                    artworkURL: env.playerService.currentTrack?.artworkURL,
                    artworkOpacity: 0.18
                )

                VStack(spacing: 0) {
                    stickyPlatformSearchHeader

                    ScrollView(.vertical, showsIndicators: false) {
                        VStack(alignment: .leading, spacing: 24) {
                            if !featuredCharts.isEmpty {
                                featuredChartsGrid
                            } else if isLoading {
                                featuredLoadingPlaceholders
                            }

                            quickEntryPillsRow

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

                            if !displayFreshTracks.isEmpty {
                                freshTracksSection
                            }

                            if !recommendSheets.isEmpty {
                                discoverPlaylistsSection
                            }

                            if !rankedHorizontalCharts.isEmpty {
                                horizontalTopChartsSection
                            }

                            if !newAlbums.isEmpty {
                                albumChartsSection
                            }

                            if !hotArtists.isEmpty {
                                hotArtistsSection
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
            .toolbar(.hidden, for: .navigationBar)
            .task(id: "\(selectedPlatformCode)|\(matchingProviders.map(\.sourceId).joined(separator: ","))") {
                await loadFeed(forceRefresh: false)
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
            .sheet(isPresented: $showAllFreshTracksSheet) {
                allTracksSheet(
                    title: "\(activePlatformChoice.title) · 今天听点新鲜的",
                    tracks: freshTracks.isEmpty ? dailyTracks : freshTracks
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

    // MARK: - Sticky Top Bar (Platform Switcher + Search Pill)

    private var stickyPlatformSearchHeader: some View {
        HStack(spacing: 10) {
            Menu {
                ForEach(Self.platformChoices) { choice in
                    Button {
                        guard selectedPlatformCode != choice.code.code else { return }
                        UISelectionFeedbackGenerator().selectionChanged()
                        selectedPlatformCode = choice.code.code
                    } label: {
                        if choice.code.code == selectedPlatformCode {
                            Label(choice.title, systemImage: "checkmark")
                        } else {
                            Text(choice.title)
                        }
                    }
                }
            } label: {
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
            }
            .accessibilityLabel("切换发现平台（当前：\(activePlatformChoice.title)）")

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
                        Text(activePlatformChoice.title.replacingOccurrences(of: "音乐", with: ""))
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
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
        .padding(.bottom, 8)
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

    // MARK: - 3. Fresh Picks Today (今天，听点新鲜的)

    private var freshTracksSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionLinkHeader("今天，听点新鲜的") {
                showAllFreshTracksSheet = true
            }

            VStack(spacing: 12) {
                let queue = freshTracks.isEmpty ? dailyTracks : freshTracks
                ForEach(Array(displayFreshTracks.enumerated()), id: \.offset) { idx, track in
                    freshTrackRow(track: track) {
                        env.playerService.play(tracks: queue, startIndex: idx)
                    }
                }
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

    // MARK: - 4. Discover Playlists Horizontal Cards

    private var discoverPlaylistsSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionLinkHeader("发现歌单") {
                showAllPlaylistsSheet = true
            }

            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 12) {
                    ForEach(recommendSheets.prefix(12), id: \.self) { sheet in
                        NavigationLink {
                            RemotePlaylistDetailView(playlist: sheet)
                        } label: {
                            VStack(alignment: .leading, spacing: 7) {
                                ArtworkView(
                                    url: sheet.artworkURL,
                                    seed: sheet.title,
                                    cornerRadius: 14,
                                    icon: "music.note.list",
                                    iconSize: 26
                                )
                                .frame(width: 128, height: 128)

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
                            .frame(width: 128, alignment: .leading)
                        }
                        .buttonStyle(TactileScaleButtonStyle())
                    }
                }
                .padding(.vertical, 2)
            }
        }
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
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("关闭") { showAllFreshTracksSheet = false }
                }
            }
        }
    }

    private var allPlaylistsSheet: some View {
        NavigationStack {
            ZStack {
                PastelMeshBackground()
                ScrollView {
                    let columns = [GridItem(.flexible(), spacing: 14), GridItem(.flexible(), spacing: 14)]
                    LazyVGrid(columns: columns, spacing: 16) {
                        ForEach(recommendSheets, id: \.self) { sheet in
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
            .navigationTitle("\(activePlatformChoice.title) · 发现歌单")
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
        extraChartPreviews = []
        isLoading = false
        hasCompletedInitialLoad = true

        if snapshot.isEmpty && !providers.isEmpty {
            errorMessage = "暂未返回「\(activePlatformChoice.title)」目录数据，请下拉重试。"
        }

        // Preload up to 3 additional chart Top-3 previews for the horizontal "排行榜 >" row.
        let alreadyLoadedIds = Set(snapshot.featuredCharts.map(\.summary.id))
        let candidates = Array(snapshot.topListGroups.flatMap(\.lists).filter { !alreadyLoadedIds.contains($0.id) }.prefix(3))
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

    private func playTopListDirectly(_ chart: TopListSummary) async {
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
}
