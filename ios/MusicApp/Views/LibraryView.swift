import MusicCore
import SwiftUI

struct LibraryView: View {
    @Environment(AppEnvironment.self) private var env
    @State private var showCreatePlaylist = false
    @State private var showImportPlaylist = false
    @State private var showAddRemoteSource = false
    @State private var newPlaylistName = ""

    private var downloadedTracks: [Track] {
        env.downloadManager.downloadedRecords.compactMap { $0.decodedTrack() }
    }

    private var totalLocalTrackCount: Int {
        let folderCount = env.localLibraryManager.folderTracksById.values.reduce(0) { $0 + $1.count }
        return env.localLibraryManager.singleTracks.count + folderCount
    }

    private var quickListenTracks: [Track] {
        if !env.libraryStore.favorites.isEmpty { return env.libraryStore.favorites }
        if !downloadedTracks.isEmpty { return downloadedTracks }
        return env.localLibraryManager.singleTracks
    }

    private var quickListenTitle: String {
        if !env.libraryStore.favorites.isEmpty { return "最近收藏" }
        if !downloadedTracks.isEmpty { return "离线曲目" }
        if !env.localLibraryManager.singleTracks.isEmpty { return "本地音频" }
        return "快速开始"
    }

    var body: some View {
        NavigationStack {
            ZStack {
                PastelMeshBackground(
                    artworkURL: env.playerService.currentTrack?.artworkURL,
                    artworkOpacity: 0.16
                )

                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 24) {
                        bentoGridSection

                        if !env.downloadManager.activeTasks.isEmpty {
                            activeDownloadsSection
                        }

                        playlistsCarouselSection

                        if !env.remoteLibraryManager.sources.isEmpty {
                            remoteLibrariesSection
                        }

                        quickListenSection
                    }
                    .padding(.horizontal, 18)
                    .padding(.top, 8)
                    .padding(.bottom, env.playerService.currentTrack == nil ? 96 : 156)
                }
            }
            .navigationTitle("曲库")
            .toolbarBackground(.hidden, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button {
                            newPlaylistName = ""
                            showCreatePlaylist = true
                        } label: {
                            Label("新建空歌单", systemImage: "plus")
                        }
                        Button {
                            showImportPlaylist = true
                        } label: {
                            Label("从链接导入歌单", systemImage: "link.badge.plus")
                        }
                        Button {
                            showAddRemoteSource = true
                        } label: {
                            Label("添加 WebDAV / OpenSubsonic", systemImage: "server.rack")
                        }
                    } label: {
                        Image(systemName: "plus")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(AppTheme.textPrimary)
                    }
                }
            }
            .alert("新建歌单", isPresented: $showCreatePlaylist) {
                TextField("歌单名称", text: $newPlaylistName)
                Button("取消", role: .cancel) {}
                Button("创建") {
                    env.libraryStore.createPlaylist(name: newPlaylistName)
                }
            }
            .sheet(isPresented: $showImportPlaylist) {
                ImportPlaylistSheet()
                    .environment(env)
                    .preferredColorScheme(.light)
            }
            .sheet(isPresented: $showAddRemoteSource) {
                AddRemoteSourceSheet()
                    .environment(env)
                    .preferredColorScheme(.light)
            }
        }
    }

    // MARK: - Sections

    private var bentoGridSection: some View {
        let columns = [
            GridItem(.flexible(), spacing: 14),
            GridItem(.flexible(), spacing: 14)
        ]
        return LazyVGrid(columns: columns, spacing: 14) {
            NavigationLink {
                CollectionTracksView(
                    title: "我喜欢",
                    tracks: env.libraryStore.favorites,
                    kind: .favorites
                )
            } label: {
                ConceptCBentoCard(
                    title: "我喜欢",
                    subtitle: "\(env.libraryStore.favorites.count) 首歌曲",
                    icon: "heart.fill",
                    iconGradient: AppTheme.roseGradient,
                    canQuickPlay: !env.libraryStore.favorites.isEmpty,
                    onQuickPlay: {
                        env.playerService.play(tracks: env.libraryStore.favorites, startIndex: 0)
                    }
                )
            }
            .buttonStyle(.plain)

            NavigationLink {
                CollectionTracksView(
                    title: "离线歌曲",
                    tracks: downloadedTracks,
                    kind: .downloads
                )
            } label: {
                ConceptCBentoCard(
                    title: "离线歌曲",
                    subtitle: "\(downloadedTracks.count) 首已下载",
                    icon: "arrow.down.to.line",
                    iconGradient: AppTheme.skyGradient,
                    canQuickPlay: !downloadedTracks.isEmpty,
                    onQuickPlay: {
                        env.playerService.play(tracks: downloadedTracks, startIndex: 0)
                    }
                )
            }
            .buttonStyle(.plain)

            NavigationLink {
                LocalLibraryView()
            } label: {
                ConceptCBentoCard(
                    title: "本地音乐",
                    subtitle: "\(totalLocalTrackCount) 首 · \(env.localLibraryManager.folders.count) 目录",
                    icon: "music.note",
                    iconGradient: AppTheme.lavenderGradient,
                    canQuickPlay: !env.localLibraryManager.singleTracks.isEmpty,
                    onQuickPlay: {
                        env.playerService.play(tracks: env.localLibraryManager.singleTracks, startIndex: 0)
                    }
                )
            }
            .buttonStyle(.plain)

            if env.remoteLibraryManager.sources.count == 1,
               let onlySource = env.remoteLibraryManager.sources.first {
                NavigationLink {
                    RemoteLibraryBrowserView(
                        sourceId: onlySource.sourceId,
                        title: onlySource.name,
                        path: nil
                    )
                } label: {
                    ConceptCBentoCard(
                        title: onlySource.name,
                        subtitle: onlySource.kind.displayName,
                        icon: onlySource.kind == .webdav ? "folder.fill" : "server.rack",
                        iconGradient: AppTheme.mintGradient,
                        canQuickPlay: false,
                        onQuickPlay: {}
                    )
                }
                .buttonStyle(.plain)
            } else if env.remoteLibraryManager.sources.isEmpty {
                Button {
                    showAddRemoteSource = true
                } label: {
                    ConceptCBentoCard(
                        title: "WebDAV",
                        subtitle: "连接 NAS / Subsonic",
                        icon: "folder.fill",
                        iconGradient: AppTheme.mintGradient,
                        canQuickPlay: false,
                        onQuickPlay: {}
                    )
                }
                .buttonStyle(.plain)
            } else {
                NavigationLink {
                    RemoteSourcesListView()
                } label: {
                    ConceptCBentoCard(
                        title: "远端曲库",
                        subtitle: "\(env.remoteLibraryManager.sources.count) 个已连接",
                        icon: "folder.fill",
                        iconGradient: AppTheme.mintGradient,
                        canQuickPlay: false,
                        onQuickPlay: {}
                    )
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var activeDownloadsSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            GlassSectionHeader(title: "正在下载", subtitle: "\(env.downloadManager.activeTasks.count) 个进行中任务")
            VStack(spacing: 12) {
                ForEach(env.downloadManager.activeTasks) { item in
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 5) {
                            Text(item.track.title)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(AppTheme.textPrimary)
                                .lineLimit(1)
                            downloadStatusView(item.status)
                        }
                        Spacer()
                        switch item.status {
                        case .downloading, .queued:
                            Button {
                                env.downloadManager.pause(trackKey: item.id)
                            } label: {
                                Image(systemName: "pause.fill")
                                    .font(.caption.bold())
                                    .foregroundStyle(AppTheme.accentInk)
                                    .frame(width: 32, height: 32)
                                    .background(Color.black.opacity(0.06), in: Circle())
                            }
                            .buttonStyle(.plain)
                        case .paused, .failed:
                            Button {
                                env.downloadManager.resume(trackKey: item.id)
                            } label: {
                                Image(systemName: "play.fill")
                                    .font(.caption.bold())
                                    .foregroundStyle(AppTheme.accentSecondary)
                                    .frame(width: 32, height: 32)
                                    .background(AppTheme.accentSecondary.opacity(0.12), in: Circle())
                            }
                            .buttonStyle(.plain)
                        case .completed:
                            Image(systemName: "checkmark.circle.fill")
                                .foregroundStyle(AppTheme.accentMint)
                        }
                        Button {
                            env.downloadManager.cancel(trackKey: item.id)
                        } label: {
                            Image(systemName: "xmark")
                                .font(.caption.bold())
                                .foregroundStyle(AppTheme.textSecondary)
                                .frame(width: 32, height: 32)
                                .background(Color.black.opacity(0.05), in: Circle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding(14)
            .glassCard(cornerRadius: 20)
        }
    }

    private var playlistsCarouselSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            GlassSectionHeader(
                title: "我的歌单",
                subtitle: env.libraryStore.playlists.isEmpty ? "支持自建或粘贴链接导入" : "\(env.libraryStore.playlists.count) 个歌单",
                actionTitle: "导入链接",
                action: { showImportPlaylist = true }
            )

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 16) {
                    ForEach(env.libraryStore.playlists, id: \.playlistId) { playlist in
                        let tracks = playlist.decodedTracks()
                        NavigationLink {
                            PlaylistDetailView(playlistId: playlist.playlistId)
                        } label: {
                            VStack(alignment: .leading, spacing: 10) {
                                ZStack(alignment: .bottomTrailing) {
                                    ArtworkView(
                                        url: tracks.first?.artworkURL,
                                        seed: playlist.name,
                                        cornerRadius: 20,
                                        icon: "music.note.list",
                                        iconSize: 34,
                                        ambientShadow: true
                                    )
                                    .frame(width: 144, height: 144)

                                    Text("\(tracks.count) 首")
                                        .font(.caption2.weight(.semibold))
                                        .foregroundStyle(AppTheme.textPrimary)
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 3)
                                        .background(Color.white.opacity(0.84), in: Capsule())
                                        .padding(8)
                                }

                                Text(playlist.name)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(AppTheme.textPrimary)
                                    .lineLimit(1)
                                    .frame(width: 144, alignment: .leading)
                            }
                        }
                        .buttonStyle(.plain)
                        .contextMenu {
                            if !tracks.isEmpty {
                                Button {
                                    env.playerService.play(tracks: tracks, startIndex: 0)
                                } label: {
                                    Label("播放全部", systemImage: "play.fill")
                                }
                            }
                            Button(role: .destructive) {
                                env.libraryStore.deletePlaylist(id: playlist.playlistId)
                            } label: {
                                Label("删除歌单", systemImage: "trash")
                            }
                        }
                    }

                    // Concept C airy frosted pastel cover tiles
                    Button {
                        newPlaylistName = ""
                        showCreatePlaylist = true
                    } label: {
                        VStack(alignment: .leading, spacing: 10) {
                            VStack(spacing: 10) {
                                Image(systemName: "plus")
                                    .font(.title2.weight(.semibold))
                                    .foregroundStyle(AppTheme.accentPrimary)
                                    .frame(width: 46, height: 46)
                                    .background(AppTheme.accentPrimary.opacity(0.12), in: Circle())
                                Text("新建歌单")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(AppTheme.textPrimary)
                            }
                            .frame(width: 144, height: 144)
                            .glassCard(cornerRadius: 20, fillOpacity: 0.78)

                            Text("自由整理曲目")
                                .font(.caption)
                                .foregroundStyle(AppTheme.textTertiary)
                                .frame(width: 144, alignment: .leading)
                        }
                    }
                    .buttonStyle(.plain)

                    Button {
                        showImportPlaylist = true
                    } label: {
                        VStack(alignment: .leading, spacing: 10) {
                            VStack(spacing: 10) {
                                Image(systemName: "link.badge.plus")
                                    .font(.title2.weight(.semibold))
                                    .foregroundStyle(AppTheme.accentSecondary)
                                    .frame(width: 46, height: 46)
                                    .background(AppTheme.accentSecondary.opacity(0.12), in: Circle())
                                Text("链接导入")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(AppTheme.textPrimary)
                            }
                            .frame(width: 144, height: 144)
                            .glassCard(cornerRadius: 20, fillOpacity: 0.78)

                            Text("导入公开歌单")
                                .font(.caption)
                                .foregroundStyle(AppTheme.textTertiary)
                                .frame(width: 144, alignment: .leading)
                        }
                    }
                    .buttonStyle(.plain)
                }
                .padding(.vertical, 6)
            }
        }
    }

    private var remoteLibrariesSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            GlassSectionHeader(
                title: "已连接曲库",
                subtitle: "WebDAV 与 OpenSubsonic",
                actionTitle: "添加",
                action: { showAddRemoteSource = true }
            )

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 12) {
                    ForEach(env.remoteLibraryManager.sources, id: \.sourceId) { source in
                        NavigationLink {
                            RemoteLibraryBrowserView(
                                sourceId: source.sourceId,
                                title: source.name,
                                path: nil
                            )
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: source.kind == .webdav ? "externaldrive.connected.to.line.below" : "server.rack")
                                    .font(.title3.weight(.semibold))
                                    .foregroundStyle(source.kind == .webdav ? AppTheme.mintGradient : AppTheme.roseGradient)
                                    .frame(width: 36, height: 36)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(source.name)
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(AppTheme.textPrimary)
                                        .lineLimit(1)
                                    Text(source.kind.displayName)
                                        .font(.caption2)
                                        .foregroundStyle(AppTheme.textSecondary)
                                }
                                Image(systemName: "chevron.right")
                                    .font(.caption2.bold())
                                    .foregroundStyle(AppTheme.textTertiary)
                            }
                            .padding(.horizontal, 14)
                            .padding(.vertical, 12)
                            .glassCard(cornerRadius: 18)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    private var quickListenSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            GlassSectionHeader(
                title: quickListenTitle,
                subtitle: quickListenTracks.isEmpty ? nil : "共 \(quickListenTracks.count) 首",
                actionTitle: quickListenTracks.isEmpty ? nil : "播放全部",
                action: quickListenTracks.isEmpty ? nil : {
                    env.playerService.play(tracks: quickListenTracks, startIndex: 0)
                }
            )

            if quickListenTracks.isEmpty {
                HStack(spacing: 14) {
                    Image(systemName: "sparkles")
                        .font(.title2.weight(.semibold))
                        .foregroundStyle(AppTheme.primaryGradient)
                        .frame(width: 44, height: 44)
                        .background(AppTheme.accentPrimary.opacity(0.10), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    VStack(alignment: .leading, spacing: 4) {
                        Text("轻盈开启你的无损曲库")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(AppTheme.textPrimary)
                        Text("导入本地无损音频、连接 NAS / Navidrome，或在「源管理」添加音源插件即可搜索畅听")
                            .font(.caption)
                            .foregroundStyle(AppTheme.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .glassCard(cornerRadius: 22)
            } else {
                let previewTracks = Array(quickListenTracks.prefix(8))
                VStack(spacing: 0) {
                    ForEach(Array(previewTracks.enumerated()), id: \.offset) { idx, track in
                        Button {
                            env.playerService.play(tracks: quickListenTracks, startIndex: idx)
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

                        if idx < previewTracks.count - 1 {
                            Divider()
                                .overlay(Color.black.opacity(0.05))
                                .padding(.leading, 74)
                        }
                    }
                }
                .glassCard(cornerRadius: 22)
            }
        }
    }

    @ViewBuilder
    private func downloadStatusView(_ status: DownloadTaskStatus) -> some View {
        switch status {
        case .queued:
            Text("排队中...")
                .font(.caption2)
                .foregroundStyle(AppTheme.textSecondary)
        case .downloading(let progress):
            ProgressView(value: progress)
                .tint(AppTheme.accentSecondary)
        case .paused:
            Text("已暂停")
                .font(.caption2)
                .foregroundStyle(.orange)
        case .completed:
            Text("已完成")
                .font(.caption2)
                .foregroundStyle(AppTheme.accentMint)
        case .failed(let msg):
            Text(msg)
                .font(.caption2)
                .foregroundStyle(AppTheme.accentRose)
                .lineLimit(2)
        }
    }
}

/// Pure frosted white card with floating minimalist gradient SF Symbol matching Concept C left screen.
private struct ConceptCBentoCard: View {
    let title: String
    let subtitle: String
    let icon: String
    let iconGradient: LinearGradient
    let canQuickPlay: Bool
    let onQuickPlay: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top) {
                Image(systemName: icon)
                    .font(.system(size: 26, weight: .semibold))
                    .foregroundStyle(iconGradient)
                    .frame(width: 34, height: 34, alignment: .leading)

                Spacer()

                if canQuickPlay {
                    Button(action: onQuickPlay) {
                        Image(systemName: "play.fill")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(AppTheme.accentInk)
                            .frame(width: 28, height: 28)
                            .background(Color.black.opacity(0.06), in: Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("播放\(title)")
                }
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.headline)
                    .foregroundStyle(AppTheme.textPrimary)
                    .lineLimit(1)
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(AppTheme.textSecondary)
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard(cornerRadius: 22, fillOpacity: 0.78)
    }
}

private enum CollectionKind {
    case favorites
    case downloads
}

private struct CollectionTracksView: View {
    @Environment(AppEnvironment.self) private var env
    let title: String
    let tracks: [Track]
    let kind: CollectionKind

    var body: some View {
        ZStack {
            PastelMeshBackground(artworkURL: tracks.first?.artworkURL, artworkOpacity: 0.22)

            List {
                if !tracks.isEmpty {
                    Section {
                        Button {
                            env.playerService.play(tracks: tracks, startIndex: 0)
                        } label: {
                            HStack {
                                Image(systemName: "play.fill")
                                Text("播放全部（\(tracks.count) 首）")
                                    .font(.subheadline.weight(.semibold))
                            }
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                            .background(AppTheme.accentInk, in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .listRowBackground(Color.clear)
                        .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16))
                    }
                }

                if tracks.isEmpty {
                    ContentUnavailableView(
                        kind == .favorites ? "暂无收藏歌曲" : "暂无离线歌曲",
                        systemImage: kind == .favorites ? "heart" : "arrow.down.circle",
                        description: Text(kind == .favorites ? "在搜索或播放页点亮红心即可收藏" : "在搜索页长按或播放页点击下载")
                    )
                    .listRowBackground(Color.clear)
                } else {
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
                            .listRowBackground(Color.white.opacity(0.75))
                            .swipeActions {
                                Button(kind == .favorites ? "取消收藏" : "删除离线", role: .destructive) {
                                    if kind == .favorites {
                                        env.libraryStore.toggleFavorite(track)
                                    } else {
                                        try? env.downloadManager.deleteDownload(trackKey: DownloadManager.trackKey(track))
                                    }
                                }
                            }
                        }
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .contentMargins(.bottom, env.playerService.currentTrack == nil ? 24 : 92, for: .scrollContent)
        }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.large)
    }
}

private struct RemoteSourcesListView: View {
    @Environment(AppEnvironment.self) private var env

    var body: some View {
        ZStack {
            PastelMeshBackground()
            List {
                ForEach(env.remoteLibraryManager.sources, id: \.sourceId) { source in
                    NavigationLink {
                        RemoteLibraryBrowserView(sourceId: source.sourceId, title: source.name, path: nil)
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: source.kind == .webdav ? "externaldrive.connected.to.line.below" : "server.rack")
                                .foregroundStyle(AppTheme.accentMint)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(source.name)
                                    .foregroundStyle(AppTheme.textPrimary)
                                Text(source.kind.displayName)
                                    .font(.caption)
                                    .foregroundStyle(AppTheme.textSecondary)
                            }
                        }
                    }
                    .listRowBackground(Color.white.opacity(0.75))
                }
            }
            .scrollContentBackground(.hidden)
        }
        .navigationTitle("远端曲库")
    }
}
