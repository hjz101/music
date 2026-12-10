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
                AuroraBackground(
                    artworkURL: env.playerService.currentTrack?.artworkURL,
                    artworkIntensity: 0.28
                )

                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 24) {
                        // 2x2 Bento Quick Access Grid
                        bentoGridSection

                        // Active downloads card
                        if !env.downloadManager.activeTasks.isEmpty {
                            activeDownloadsSection
                        }

                        // Horizontal Large-Cover Playlist Wall
                        playlistsCarouselSection

                        // Remote Libraries Horizontal Cards
                        if !env.remoteLibraryManager.sources.isEmpty {
                            remoteLibrariesSection
                        }

                        // Quick Listen Glass Track List
                        quickListenSection
                    }
                    .padding(.horizontal, 16)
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
                    .preferredColorScheme(.dark)
            }
            .sheet(isPresented: $showAddRemoteSource) {
                AddRemoteSourceSheet()
                    .environment(env)
                    .preferredColorScheme(.dark)
            }
        }
    }

    // MARK: - Sections

    private var bentoGridSection: some View {
        let columns = [
            GridItem(.flexible(), spacing: 12),
            GridItem(.flexible(), spacing: 12)
        ]
        return LazyVGrid(columns: columns, spacing: 12) {
            NavigationLink {
                CollectionTracksView(
                    title: "我喜欢的音乐",
                    subtitle: "\(env.libraryStore.favorites.count) 首收藏",
                    tracks: env.libraryStore.favorites,
                    kind: .favorites
                )
            } label: {
                BentoLibraryCard(
                    title: "我喜欢",
                    subtitle: "\(env.libraryStore.favorites.count) 首歌曲",
                    icon: "heart.fill",
                    gradient: AppTheme.roseGradient,
                    canQuickPlay: !env.libraryStore.favorites.isEmpty,
                    onQuickPlay: {
                        env.playerService.play(tracks: env.libraryStore.favorites, startIndex: 0)
                    }
                )
            }
            .buttonStyle(.plain)

            NavigationLink {
                CollectionTracksView(
                    title: "离线已下载",
                    subtitle: "\(downloadedTracks.count) 首离线",
                    tracks: downloadedTracks,
                    kind: .downloads
                )
            } label: {
                BentoLibraryCard(
                    title: "离线下载",
                    subtitle: "\(downloadedTracks.count) 首歌曲",
                    icon: "arrow.down.circle.fill",
                    gradient: AppTheme.emeraldGradient,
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
                BentoLibraryCard(
                    title: "本地音乐",
                    subtitle: "\(totalLocalTrackCount) 首 · \(env.localLibraryManager.folders.count) 目录",
                    icon: "folder.fill",
                    gradient: AppTheme.primaryGradient,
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
                    BentoLibraryCard(
                        title: onlySource.name,
                        subtitle: onlySource.kind.displayName,
                        icon: onlySource.kind == .webdav ? "externaldrive.connected.to.line.below" : "server.rack",
                        gradient: LinearGradient(
                            colors: [Color(red: 0.45, green: 0.34, blue: 0.96), Color(red: 0.85, green: 0.32, blue: 0.68)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        canQuickPlay: false,
                        onQuickPlay: {}
                    )
                }
                .buttonStyle(.plain)
            } else if env.remoteLibraryManager.sources.isEmpty {
                Button {
                    showAddRemoteSource = true
                } label: {
                    BentoLibraryCard(
                        title: "远端曲库",
                        subtitle: "连接 NAS / Subsonic",
                        icon: "server.rack",
                        gradient: LinearGradient(
                            colors: [Color(red: 0.45, green: 0.34, blue: 0.96), Color(red: 0.85, green: 0.32, blue: 0.68)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        canQuickPlay: false,
                        onQuickPlay: {}
                    )
                }
                .buttonStyle(.plain)
            } else {
                NavigationLink {
                    RemoteSourcesListView()
                } label: {
                    BentoLibraryCard(
                        title: "远端曲库",
                        subtitle: "\(env.remoteLibraryManager.sources.count) 个已连接",
                        icon: "server.rack",
                        gradient: LinearGradient(
                            colors: [Color(red: 0.45, green: 0.34, blue: 0.96), Color(red: 0.85, green: 0.32, blue: 0.68)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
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
                                    .foregroundStyle(AppTheme.textPrimary)
                                    .frame(width: 32, height: 32)
                                    .background(Color.white.opacity(0.1), in: Circle())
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
                                    .background(Color.white.opacity(0.1), in: Circle())
                            }
                            .buttonStyle(.plain)
                        case .completed:
                            Image(systemName: "checkmark.circle.fill")
                                .foregroundStyle(AppTheme.accentEmerald)
                        }
                        Button {
                            env.downloadManager.cancel(trackKey: item.id)
                        } label: {
                            Image(systemName: "xmark")
                                .font(.caption.bold())
                                .foregroundStyle(AppTheme.textSecondary)
                                .frame(width: 32, height: 32)
                                .background(Color.white.opacity(0.08), in: Circle())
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
        VStack(alignment: .leading, spacing: 12) {
            GlassSectionHeader(
                title: "我的歌单",
                subtitle: env.libraryStore.playlists.isEmpty ? "支持自建或从链接一键导入" : "\(env.libraryStore.playlists.count) 个歌单",
                actionTitle: "导入链接",
                action: { showImportPlaylist = true }
            )

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 14) {
                    ForEach(env.libraryStore.playlists, id: \.playlistId) { playlist in
                        let tracks = playlist.decodedTracks()
                        NavigationLink {
                            PlaylistDetailView(playlistId: playlist.playlistId)
                        } label: {
                            VStack(alignment: .leading, spacing: 8) {
                                ZStack(alignment: .bottomTrailing) {
                                    ArtworkView(
                                        url: tracks.first?.artworkURL,
                                        seed: playlist.name,
                                        cornerRadius: 18,
                                        icon: "music.note.list",
                                        iconSize: 34
                                    )
                                    .frame(width: 148, height: 148)
                                    .shadow(color: Color.black.opacity(0.32), radius: 10, y: 5)

                                    Text("\(tracks.count) 首")
                                        .font(.caption2.bold())
                                        .foregroundStyle(Color.white)
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 3)
                                        .background(.ultraThinMaterial, in: Capsule())
                                        .padding(8)
                                }

                                Text(playlist.name)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(AppTheme.textPrimary)
                                    .lineLimit(1)
                                    .frame(width: 148, alignment: .leading)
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

                    // Create playlist cover tile
                    Button {
                        newPlaylistName = ""
                        showCreatePlaylist = true
                    } label: {
                        VStack(alignment: .leading, spacing: 8) {
                            VStack(spacing: 10) {
                                Image(systemName: "plus")
                                    .font(.title2.weight(.semibold))
                                    .foregroundStyle(AppTheme.accentSecondary)
                                    .frame(width: 44, height: 44)
                                    .background(AppTheme.accentSecondary.opacity(0.16), in: Circle())
                                Text("新建歌单")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(AppTheme.textPrimary)
                            }
                            .frame(width: 148, height: 148)
                            .glassCard(cornerRadius: 18, fillOpacity: 0.06)

                            Text("自由整理曲目")
                                .font(.caption)
                                .foregroundStyle(AppTheme.textTertiary)
                                .frame(width: 148, alignment: .leading)
                        }
                    }
                    .buttonStyle(.plain)

                    // Import playlist cover tile
                    Button {
                        showImportPlaylist = true
                    } label: {
                        VStack(alignment: .leading, spacing: 8) {
                            VStack(spacing: 10) {
                                Image(systemName: "link.badge.plus")
                                    .font(.title2.weight(.semibold))
                                    .foregroundStyle(AppTheme.accentPrimary)
                                    .frame(width: 44, height: 44)
                                    .background(AppTheme.accentPrimary.opacity(0.18), in: Circle())
                                Text("链接导入")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(AppTheme.textPrimary)
                            }
                            .frame(width: 148, height: 148)
                            .glassCard(cornerRadius: 18, fillOpacity: 0.06)

                            Text("粘贴公开歌单")
                                .font(.caption)
                                .foregroundStyle(AppTheme.textTertiary)
                                .frame(width: 148, alignment: .leading)
                        }
                    }
                    .buttonStyle(.plain)
                }
                .padding(.vertical, 2)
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
                                    .foregroundStyle(.white)
                                    .frame(width: 42, height: 42)
                                    .background(
                                        source.kind == .webdav ? AppTheme.emeraldGradient : AppTheme.roseGradient,
                                        in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    )
                                VStack(alignment: .leading, spacing: 3) {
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
                        .font(.title2)
                        .foregroundStyle(AppTheme.accentSecondary)
                        .frame(width: 48, height: 48)
                        .background(AppTheme.accentSecondary.opacity(0.15), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    VStack(alignment: .leading, spacing: 4) {
                        Text("开始建立你的曲库")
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
                .glassCard(cornerRadius: 20)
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
                                .overlay(Color.white.opacity(0.08))
                                .padding(.leading, 74)
                        }
                    }
                }
                .glassCard(cornerRadius: 20)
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
                .foregroundStyle(AppTheme.accentEmerald)
        case .failed(let msg):
            Text(msg)
                .font(.caption2)
                .foregroundStyle(AppTheme.accentRose)
                .lineLimit(2)
        }
    }
}

private struct BentoLibraryCard: View {
    let title: String
    let subtitle: String
    let icon: String
    let gradient: LinearGradient
    let canQuickPlay: Bool
    let onQuickPlay: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Image(systemName: icon)
                    .font(.system(size: 18, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 40, height: 40)
                    .background(gradient, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                    .shadow(color: Color.black.opacity(0.28), radius: 8, y: 3)

                Spacer()

                if canQuickPlay {
                    Button(action: onQuickPlay) {
                        Image(systemName: "play.fill")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 28, height: 28)
                            .background(Color.white.opacity(0.14), in: Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("播放\(title)")
                } else {
                    Image(systemName: "chevron.right")
                        .font(.caption2.bold())
                        .foregroundStyle(AppTheme.textTertiary)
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
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard(cornerRadius: 22)
    }
}

private enum CollectionKind {
    case favorites
    case downloads
}

private struct CollectionTracksView: View {
    @Environment(AppEnvironment.self) private var env
    let title: String
    let subtitle: String
    let tracks: [Track]
    let kind: CollectionKind

    var body: some View {
        ZStack {
            AuroraBackground(artworkURL: tracks.first?.artworkURL, artworkIntensity: 0.30)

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
                            .background(AppTheme.primaryGradient, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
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
                            .listRowBackground(Color.white.opacity(0.06))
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
            AuroraBackground()
            List {
                ForEach(env.remoteLibraryManager.sources, id: \.sourceId) { source in
                    NavigationLink {
                        RemoteLibraryBrowserView(sourceId: source.sourceId, title: source.name, path: nil)
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: source.kind == .webdav ? "externaldrive.connected.to.line.below" : "server.rack")
                                .foregroundStyle(AppTheme.accentSecondary)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(source.name)
                                    .foregroundStyle(AppTheme.textPrimary)
                                Text(source.kind.displayName)
                                    .font(.caption)
                                    .foregroundStyle(AppTheme.textSecondary)
                            }
                        }
                    }
                    .listRowBackground(Color.white.opacity(0.06))
                }
            }
            .scrollContentBackground(.hidden)
        }
        .navigationTitle("远端曲库")
    }
}
