import MusicCore
import SwiftUI

struct EntityDetailView: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.dismiss) private var dismiss

    let query: MusicEntityQuery
    var showsDoneButton: Bool = false

    @State private var rawOnlineTracks: [Track] = []
    @State private var isLoadingOnline = false
    @State private var isLoadingMoreOnline = false
    @State private var currentOnlinePage = 1
    @State private var hasMoreOnline = false
    @State private var loadedQueryId: String?
    @State private var searchGeneration: UInt64 = 0
    @State private var onlineError: String?

    private func computeLibraryTracks() -> [Track] {
        EntityDetailAggregator.matchLocalLibrary(
            query: query,
            favorites: env.libraryStore.favorites,
            localTracks: env.localLibraryManager.allTracks,
            playlists: env.libraryStore.playlists.map { $0.decodedTracks() },
            playHistory: env.libraryStore.playHistory
        )
    }

    var body: some View {
        // Compute library matches once per render pass and dynamically filter online duplicates
        // so favoriting an online track never duplicates it across both sections.
        let libraryTracks = computeLibraryTracks()
        let libraryKeys = Set(libraryTracks.map(Self.trackIdentity))
        let onlineTracks = rawOnlineTracks.filter { !libraryKeys.contains(Self.trackIdentity($0)) }
        let combinedTracks = libraryTracks + onlineTracks
        let heroArtworkURL = query.artworkURL
            ?? libraryTracks.first(where: { $0.artworkURL != nil })?.artworkURL
            ?? onlineTracks.first(where: { $0.artworkURL != nil })?.artworkURL
        let relatedAlbums: [MusicEntityQuery] = query.kind == .artist
            ? EntityDetailAggregator.extractAlbums(from: combinedTracks, artistName: query.name)
            : []

        ZStack {
            PastelMeshBackground(artworkURL: heroArtworkURL, artworkOpacity: 0.22)

            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 22) {
                    heroCard(
                        heroArtworkURL: heroArtworkURL,
                        libraryCount: libraryTracks.count,
                        onlineCount: onlineTracks.count,
                        combinedTracks: combinedTracks
                    )

                    if !relatedAlbums.isEmpty {
                        relatedAlbumsSection(relatedAlbums)
                    }

                    if !libraryTracks.isEmpty {
                        trackSection(
                            title: "我的曲库（\(libraryTracks.count)）",
                            subtitle: "收藏、本地音频与歌单中匹配的曲目",
                            tracks: libraryTracks
                        )
                    }

                    onlineSection(onlineTracks: onlineTracks, libraryKeys: libraryKeys)
                }
                .padding(.horizontal, 18)
                .padding(.top, 10)
                .padding(.bottom, env.playerService.currentTrack == nil ? 40 : 112)
            }
        }
        .navigationTitle(query.kind == .artist ? "歌手详情" : "专辑详情")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if showsDoneButton {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
        }
        .task(id: query.id) {
            if loadedQueryId != query.id {
                rawOnlineTracks = []
                onlineError = nil
                await loadOnlineTracks(force: true)
            }
        }
    }

    private func heroCard(
        heroArtworkURL: URL?,
        libraryCount: Int,
        onlineCount: Int,
        combinedTracks: [Track]
    ) -> some View {
        VStack(spacing: 16) {
            HStack(spacing: 16) {
                ArtworkView(
                    url: heroArtworkURL,
                    seed: "\(query.kind.rawValue)-\(query.name)",
                    cornerRadius: query.kind == .artist ? 42 : 20,
                    icon: query.kind == .artist ? "person.fill" : "opticaldisc.fill",
                    iconSize: 32,
                    ambientShadow: true
                )
                .frame(width: 84, height: 84)
                .clipShape(
                    query.kind == .artist
                        ? AnyShape(Circle())
                        : AnyShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                )

                VStack(alignment: .leading, spacing: 6) {
                    GlassBadge(
                        text: query.kind == .artist ? "歌手" : "专辑",
                        tint: query.kind == .artist ? AppTheme.accentPrimary : AppTheme.accentMint
                    )
                    Text(query.name)
                        .font(.title3.bold())
                        .foregroundStyle(AppTheme.textPrimary)
                        .lineLimit(2)
                    if let artist = query.secondaryArtist,
                       query.kind == .album,
                       EntityDetailAggregator.isMeaningfulName(artist) {
                        NavigationLink {
                            EntityDetailView(
                                query: MusicEntityQuery(kind: .artist, name: artist, artworkURL: heroArtworkURL),
                                showsDoneButton: showsDoneButton
                            )
                        } label: {
                            HStack(spacing: 4) {
                                Text(artist)
                                Image(systemName: "chevron.right")
                                    .font(.caption2.bold())
                            }
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(AppTheme.accentPrimary)
                        }
                        .buttonStyle(.plain)
                    }
                    Text("库内 \(libraryCount) 首 · 全网 \(onlineCount) 首")
                        .font(.caption)
                        .foregroundStyle(AppTheme.textSecondary)
                }
                Spacer(minLength: 0)
            }

            if !combinedTracks.isEmpty {
                HStack(spacing: 10) {
                    Button {
                        env.playerService.play(tracks: combinedTracks, startIndex: 0)
                    } label: {
                        Label("播放全部", systemImage: "play.fill")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(AppTheme.accentInkForeground)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                            .background(AppTheme.accentInk, in: Capsule())
                    }
                    .buttonStyle(TactileScaleButtonStyle())

                    Button {
                        env.playerService.playMode = .shuffle
                        let start = Int.random(in: 0..<combinedTracks.count)
                        env.playerService.play(tracks: combinedTracks, startIndex: start)
                    } label: {
                        Label("随机", systemImage: "shuffle")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(AppTheme.textPrimary)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 10)
                            .background(AppTheme.surfacePill, in: Capsule())
                            .overlay(Capsule().strokeBorder(AppTheme.borderHairline, lineWidth: 0.8))
                    }
                    .buttonStyle(TactileScaleButtonStyle())

                    Button {
                        env.playerService.enqueueNext(combinedTracks)
                    } label: {
                        Image(systemName: "text.insert")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(AppTheme.accentPrimary)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 10)
                            .background(AppTheme.surfacePill, in: Capsule())
                            .overlay(Capsule().strokeBorder(AppTheme.borderHairline, lineWidth: 0.8))
                    }
                    .buttonStyle(TactileScaleButtonStyle())
                    .accessibilityLabel("全部下一首播放")
                }
            }
        }
        .padding(16)
        .glassCard(cornerRadius: 24)
    }

    private func relatedAlbumsSection(_ relatedAlbums: [MusicEntityQuery]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            GlassSectionHeader(title: "相关专辑（\(relatedAlbums.count)）")
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 12) {
                    ForEach(relatedAlbums) { albumQuery in
                        NavigationLink {
                            EntityDetailView(query: albumQuery, showsDoneButton: showsDoneButton)
                        } label: {
                            VStack(alignment: .leading, spacing: 6) {
                                ArtworkView(
                                    url: albumQuery.artworkURL,
                                    seed: "album-\(albumQuery.name)",
                                    cornerRadius: 16,
                                    icon: "opticaldisc",
                                    iconSize: 28
                                )
                                .frame(width: 108, height: 108)
                                Text(albumQuery.name)
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(AppTheme.textPrimary)
                                    .lineLimit(1)
                                    .frame(width: 108, alignment: .leading)
                            }
                            .padding(8)
                            .glassCard(cornerRadius: 20)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.vertical, 2)
            }
        }
    }

    private func trackSection(title: String, subtitle: String?, tracks: [Track]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            GlassSectionHeader(
                title: title,
                subtitle: subtitle,
                actionTitle: "播放",
                action: {
                    env.playerService.play(tracks: tracks, startIndex: 0)
                }
            )
            VStack(spacing: 0) {
                ForEach(Array(tracks.enumerated()), id: \.element.entityRowIdentity) { idx, track in
                    trackRow(track: track, in: tracks, index: idx)
                    if idx < tracks.count - 1 {
                        Divider()
                            .overlay(AppTheme.surfaceSubtle)
                            .padding(.leading, 68)
                    }
                }
            }
            .glassCard(cornerRadius: 22)
        }
    }

    @ViewBuilder
    private func onlineSection(onlineTracks: [Track], libraryKeys: Set<String>) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            GlassSectionHeader(
                title: "全网音源聚合",
                subtitle: "聚合官方 6 大曲库与已启用搜索源",
                actionTitle: isLoadingOnline ? nil : "刷新",
                action: {
                    Task { await loadOnlineTracks(force: true) }
                }
            )

            if isLoadingOnline && onlineTracks.isEmpty {
                HStack(spacing: 10) {
                    ProgressView().tint(AppTheme.accentPrimary)
                    Text("正在检索全网音源...")
                        .font(.subheadline)
                        .foregroundStyle(AppTheme.textSecondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(16)
                .glassCard(cornerRadius: 20)
            } else if !onlineTracks.isEmpty {
                VStack(spacing: 0) {
                    ForEach(Array(onlineTracks.enumerated()), id: \.element.entityRowIdentity) { idx, track in
                        trackRow(track: track, in: onlineTracks, index: idx)
                        if idx < onlineTracks.count - 1 {
                            Divider()
                                .overlay(AppTheme.surfaceSubtle)
                                .padding(.leading, 68)
                        }
                    }
                }
                .glassCard(cornerRadius: 22)

                if hasMoreOnline {
                    Button {
                        Task { await loadMoreOnlineTracks() }
                    } label: {
                        HStack(spacing: 8) {
                            if isLoadingMoreOnline {
                                ProgressView()
                                    .scaleEffect(0.8)
                                    .tint(AppTheme.accentPrimary)
                                Text("正在加载更多歌曲...")
                            } else {
                                Image(systemName: "arrow.down.circle")
                                Text("加载更多歌曲")
                            }
                        }
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(AppTheme.accentPrimary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .glassCard(cornerRadius: 16)
                    }
                    .buttonStyle(.plain)
                    .disabled(isLoadingMoreOnline)
                }
            } else {
                Text(onlineError ?? "未在全网曲库中找到更多匹配曲目。")
                    .font(.footnote)
                    .foregroundStyle(AppTheme.textSecondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(14)
                    .glassCard(cornerRadius: 18, fillOpacity: 0.72)
            }
        }
    }

    private func trackRow(track: Track, in list: [Track], index: Int) -> some View {
        Button {
            env.playerService.play(tracks: list, startIndex: index)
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
                    env.libraryStore.isFavorite(track) ? "取消收藏" : "收藏歌曲",
                    systemImage: env.libraryStore.isFavorite(track) ? "heart.slash" : "heart"
                )
            }
            if track.sourceKind != .local {
                Button {
                    env.downloadManager.enqueue(track: track, preferredQuality: env.playerService.preferredQuality)
                } label: {
                    Label("离线下载", systemImage: "arrow.down.circle")
                }
            }
        }
    }

    private func loadOnlineTracks(force: Bool = false) async {
        if loadedQueryId == query.id && !force { return }
        guard EntityDetailAggregator.isMeaningfulName(query.name) else {
            loadedQueryId = query.id
            isLoadingOnline = false
            hasMoreOnline = false
            onlineError = "该条目名称无效，暂不支持在线检索。"
            return
        }

        let searchTerm = EntityDetailAggregator.onlineSearchQuery(for: query)
        guard !searchTerm.isEmpty else { return }

        searchGeneration &+= 1
        let generation = searchGeneration
        let currentQuery = query
        currentOnlinePage = 1
        hasMoreOnline = false
        isLoadingOnline = true
        onlineError = nil

        defer {
            if searchGeneration == generation {
                isLoadingOnline = false
            }
        }

        let (batch, anyMore) = await fetchOnlineBatch(searchTerm: searchTerm, page: 1)
        guard !Task.isCancelled, searchGeneration == generation else { return }

        rawOnlineTracks = EntityDetailAggregator.filterAndDeduplicateOnlineTracks(
            batch,
            for: currentQuery,
            excluding: []
        )
        hasMoreOnline = anyMore && !rawOnlineTracks.isEmpty
        loadedQueryId = currentQuery.id
    }

    private func loadMoreOnlineTracks() async {
        guard !isLoadingMoreOnline, hasMoreOnline else { return }
        let searchTerm = EntityDetailAggregator.onlineSearchQuery(for: query)
        guard !searchTerm.isEmpty else { return }

        let nextPage = currentOnlinePage + 1
        let generation = searchGeneration
        let currentQuery = query
        isLoadingMoreOnline = true
        defer { isLoadingMoreOnline = false }

        let (batch, anyMore) = await fetchOnlineBatch(searchTerm: searchTerm, page: nextPage)
        guard !Task.isCancelled, searchGeneration == generation else { return }

        let existingKeys = Set(rawOnlineTracks.map(Self.trackIdentity))
        let newlyMatched = EntityDetailAggregator.filterAndDeduplicateOnlineTracks(
            batch,
            for: currentQuery,
            excluding: existingKeys
        )
        currentOnlinePage = nextPage
        rawOnlineTracks.append(contentsOf: newlyMatched)
        hasMoreOnline = anyMore && !newlyMatched.isEmpty
    }

    private func fetchOnlineBatch(searchTerm: String, page: Int) async -> (tracks: [Track], hasMore: Bool) {
        let platforms: [PlatformCode] = [.kg, .tx, .wy, .kw, .mg, .qs]
        let pluginProvidersByPlatform: [PlatformCode: [any MusicSourceProvider]] = Dictionary(
            uniqueKeysWithValues: platforms.map { plat in
                (plat, env.pluginManager.catalogProviders(forPlatform: plat, preferredSourceId: nil))
            }
        )
        let extraProviders: [any MusicSourceProvider] = env.remoteLibraryManager.enabledSearchProviders()

        var aggregated: [Track] = []
        var anyHasMore = false

        await withTaskGroup(of: ([Track], Bool).self) { group in
            for platform in platforms {
                let fallback = pluginProvidersByPlatform[platform] ?? []
                group.addTask {
                    guard let res = await OfficialCatalogService.shared.search(
                        platform: platform,
                        query: searchTerm,
                        page: page,
                        pluginProviders: fallback
                    ) else {
                        return ([], false)
                    }
                    return (Array(res.value.tracks.prefix(30)), !res.value.isEnd)
                }
            }
            for provider in extraProviders.prefix(4) {
                group.addTask {
                    do {
                        let res = try await provider.search(query: searchTerm, page: page, type: .music)
                        return (Array(res.tracks.prefix(30)), !res.isEnd)
                    } catch {
                        return ([], false)
                    }
                }
            }
            for await (tracks, more) in group {
                if Task.isCancelled { break }
                aggregated.append(contentsOf: tracks)
                if more { anyHasMore = true }
            }
        }
        return (aggregated, anyHasMore)
    }

    private static func trackIdentity(_ track: Track) -> String {
        "\(track.sourceId)::\(track.id)"
    }
}

private extension Track {
    var entityRowIdentity: String {
        "\(sourceId)::\(id)"
    }
}
