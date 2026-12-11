import MusicCore
import SwiftUI

struct EntityDetailView: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.dismiss) private var dismiss

    let query: MusicEntityQuery
    var showsDoneButton: Bool = false

    @State private var onlineTracks: [Track] = []
    @State private var isLoadingOnline = false
    @State private var didLoadOnline = false
    @State private var onlineError: String?
    @State private var activeSearchTask: Task<Void, Never>?

    private var libraryTracks: [Track] {
        EntityDetailAggregator.matchLocalLibrary(
            query: query,
            favorites: env.libraryStore.favorites,
            localTracks: env.localLibraryManager.allTracks,
            playlists: env.libraryStore.playlists.map { $0.decodedTracks() },
            playHistory: env.libraryStore.playHistory
        )
    }

    private var combinedTracks: [Track] {
        libraryTracks + onlineTracks
    }

    private var heroArtworkURL: URL? {
        query.artworkURL ?? libraryTracks.first(where: { $0.artworkURL != nil })?.artworkURL
            ?? onlineTracks.first(where: { $0.artworkURL != nil })?.artworkURL
    }

    private var relatedAlbums: [MusicEntityQuery] {
        guard query.kind == .artist else { return [] }
        return EntityDetailAggregator.extractAlbums(from: combinedTracks, artistName: query.name)
    }

    var body: some View {
        ZStack {
            PastelMeshBackground(artworkURL: heroArtworkURL, artworkOpacity: 0.22)

            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 22) {
                    heroCard

                    if !relatedAlbums.isEmpty {
                        relatedAlbumsSection
                    }

                    if !libraryTracks.isEmpty {
                        trackSection(
                            title: "我的曲库（\(libraryTracks.count)）",
                            subtitle: "收藏、本地音频与歌单中匹配的曲目",
                            tracks: libraryTracks
                        )
                    }

                    onlineSection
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
            await loadOnlineTracks()
        }
        .onDisappear {
            activeSearchTask?.cancel()
            activeSearchTask = nil
        }
    }

    private var heroCard: some View {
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
                    if let artist = query.secondaryArtist, query.kind == .album {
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
                    Text("库内 \(libraryTracks.count) 首 · 全网 \(onlineTracks.count) 首")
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

    private var relatedAlbumsSection: some View {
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
                ForEach(Array(tracks.enumerated()), id: \.offset) { idx, track in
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
    private var onlineSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            GlassSectionHeader(
                title: "全网音源聚合",
                subtitle: "并行检索已启用的搜索插件与 OpenSubsonic 曲库",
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
                    ForEach(Array(onlineTracks.enumerated()), id: \.offset) { idx, track in
                        trackRow(track: track, in: onlineTracks, index: idx)
                        if idx < onlineTracks.count - 1 {
                            Divider()
                                .overlay(AppTheme.surfaceSubtle)
                                .padding(.leading, 68)
                        }
                    }
                }
                .glassCard(cornerRadius: 22)
            } else {
                Text(onlineError ?? "未在已启用的在线插件中找到更多匹配曲目。")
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
                env.libraryStore.toggleFavorite(track)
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
        if didLoadOnline && !force { return }
        activeSearchTask?.cancel()

        let providers: [any MusicSourceProvider] = env.pluginManager.enabledCatalogProviders()
            .filter { $0.capabilities.contains(.search) }
            + env.remoteLibraryManager.enabledSearchProviders()
        guard !providers.isEmpty else {
            didLoadOnline = true
            onlineError = "暂未启用在线搜索插件或 OpenSubsonic 曲库。"
            return
        }

        let searchTerm = EntityDetailAggregator.onlineSearchQuery(for: query)
        guard !searchTerm.isEmpty else { return }

        isLoadingOnline = true
        onlineError = nil

        let existingKeys = Set(libraryTracks.map { "\($0.sourceId)::\($0.id)" })
        let currentQuery = query

        let task = Task {
            var aggregated: [Track] = []
            await withTaskGroup(of: [Track].self) { group in
                for provider in providers.prefix(6) {
                    group.addTask {
                        do {
                            let page = try await provider.search(query: searchTerm, page: 1, type: .music)
                            return Array(page.tracks.prefix(20))
                        } catch {
                            return []
                        }
                    }
                }
                for await batch in group {
                    if Task.isCancelled { break }
                    aggregated.append(contentsOf: batch)
                }
            }
            guard !Task.isCancelled else { return }
            let filtered = EntityDetailAggregator.filterAndDeduplicateOnlineTracks(
                aggregated,
                for: currentQuery,
                excluding: existingKeys
            )
            await MainActor.run {
                onlineTracks = filtered
                isLoadingOnline = false
                didLoadOnline = true
            }
        }
        activeSearchTask = task
        await task.value
    }
}
