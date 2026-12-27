import MusicCore
import SwiftUI
import UIKit

struct LibraryView: View {
    @Environment(AppEnvironment.self) private var env
    @AppStorage("com.hjz101.music.meFullScreenCrateMode") private var useCrateMode = false
    @State private var showCreatePlaylist = false
    @State private var showImportPlaylist = false
    @State private var showAddRemoteSource = false
    @State private var showPlaylistSetOps = false
    @State private var showDeduplicateSheet = false
    @State private var showSmartRulePlaylistsSheet = false
    @State private var showOfflineBundleExportSheet = false
    @State private var showCreativeVisualHubSheet = false
    @State private var showPlaylistFoldersSheet = false
    @State private var showSettingsSheet = false
    @State private var newPlaylistName = ""
    @State private var importNotice: String?
    @State private var crateDestination: VinylCrateItem.Destination?

    private var downloadedTracks: [Track] {
        env.downloadManager.downloadedRecords.compactMap { $0.decodedTrack() }
    }

    private var totalLocalTrackCount: Int {
        let folderCount = env.localLibraryManager.folderTracksById.values.reduce(0) { $0 + $1.count }
        return env.localLibraryManager.singleTracks.count + folderCount
    }

    private var vinylCrateItems: [VinylCrateItem] {
        let downloads = downloadedTracks
        let localTracks = env.localLibraryManager.allTracks
        var list: [VinylCrateItem] = []
        let curatable = env.allCuratableTracks
        if !curatable.isEmpty {
            list.append(
                VinylCrateItem(
                    id: "crate::roam-radio",
                    title: "遗珠漫游电台",
                    subtitle: "常听 + 尘封收藏智能混播",
                    trackCount: min(30, curatable.count),
                    artworkURL: env.libraryStore.favorites.first?.artworkURL ?? curatable.first?.artworkURL,
                    seed: "roam-radio-crate",
                    icon: "radio",
                    accentColor: AppTheme.accentPrimary,
                    tracks: curatable,
                    destination: .roamRadio
                )
            )
        }
        list.append(contentsOf: [
            VinylCrateItem(
                id: "crate::favorites",
                title: "我喜欢",
                subtitle: "\(env.libraryStore.favorites.count) 首红心收藏",
                trackCount: env.libraryStore.favorites.count,
                artworkURL: env.libraryStore.favorites.first?.artworkURL,
                seed: "favorites-crate",
                icon: "heart.fill",
                accentColor: AppTheme.accentRose,
                tracks: env.libraryStore.favorites,
                destination: .favorites
            ),
            VinylCrateItem(
                id: "crate::downloads",
                title: "离线歌曲",
                subtitle: "\(downloads.count) 首已缓存",
                trackCount: downloads.count,
                artworkURL: downloads.first?.artworkURL,
                seed: "downloads-crate",
                icon: "arrow.down.to.line",
                accentColor: AppTheme.accentSecondary,
                tracks: downloads,
                destination: .downloads
            ),
            VinylCrateItem(
                id: "crate::local",
                title: "本地音乐",
                subtitle: "\(localTracks.count) 首 · \(env.localLibraryManager.folders.count) 目录",
                trackCount: localTracks.count,
                artworkURL: localTracks.first?.artworkURL,
                seed: "local-crate",
                icon: "music.note",
                accentColor: AppTheme.accentLavender,
                tracks: localTracks,
                destination: .local
            )
        ])

        if !env.libraryStore.playHistory.isEmpty {
            list.append(
                VinylCrateItem(
                    id: "crate::history",
                    title: "听歌日记",
                    subtitle: "最近播放 \(env.libraryStore.playHistory.count) 首",
                    trackCount: env.libraryStore.playHistory.count,
                    artworkURL: env.libraryStore.playHistory.first?.artworkURL,
                    seed: "history-crate",
                    icon: "film",
                    accentColor: AppTheme.accentMint,
                    tracks: env.libraryStore.playHistory,
                    destination: .history
                )
            )
        }

        for playlist in env.libraryStore.playlists {
            let tracks = playlist.decodedTracks()
            let customCover = env.playlistCoverStore.coverURL(for: playlist.playlistId)
            list.append(
                VinylCrateItem(
                    id: "crate::pl::\(playlist.playlistId)",
                    title: playlist.name,
                    subtitle: "自建歌单 · \(tracks.count) 首",
                    trackCount: tracks.count,
                    artworkURL: customCover ?? tracks.first?.artworkURL,
                    seed: playlist.name,
                    icon: "music.note.list",
                    accentColor: AppTheme.accentPrimary,
                    tracks: tracks,
                    destination: .playlist(playlist.playlistId)
                )
            )
        }
        return list
    }

    private func quickListen(downloads: [Track]) -> (title: String, tracks: [Track]) {
        let history = env.libraryStore.playHistory
        if !history.isEmpty { return ("最近播放", history) }
        let favorites = env.libraryStore.favorites
        if !favorites.isEmpty { return ("最近收藏", favorites) }
        if !downloads.isEmpty { return ("离线曲目", downloads) }
        let local = env.localLibraryManager.singleTracks
        return (local.isEmpty ? "快速开始" : "本地音频", local)
    }

    var body: some View {
        NavigationStack {
            ZStack {
                PastelMeshBackground(
                    artworkURL: env.playerService.currentTrack?.artworkURL,
                    artworkOpacity: 0.16
                )

                if useCrateMode {
                    VinylCrateStackView(
                        items: vinylCrateItems,
                        onPlay: { item in
                            if item.destination == .roamRadio {
                                startRoamRadio()
                                return
                            }
                            guard !item.tracks.isEmpty else { return }
                            env.playerService.play(tracks: item.tracks, startIndex: 0)
                        },
                        onOpen: { item in
                            if item.destination == .roamRadio {
                                startRoamRadio()
                                return
                            }
                            crateDestination = item.destination
                        }
                    )
                    .padding(.bottom, env.playerService.currentTrack == nil ? 96 : 156)
                } else {
                    ScrollView(showsIndicators: false) {
                        VStack(alignment: .leading, spacing: 22) {
                            if let importNotice {
                                HStack(spacing: 10) {
                                    Image(systemName: "info.circle.fill")
                                        .foregroundStyle(AppTheme.accentPrimary)
                                    Text(importNotice)
                                        .font(.footnote)
                                        .foregroundStyle(AppTheme.textPrimary)
                                    Spacer()
                                    Button {
                                        self.importNotice = nil
                                    } label: {
                                        Image(systemName: "xmark")
                                            .font(.caption.bold())
                                            .foregroundStyle(AppTheme.textSecondary)
                                    }
                                    .buttonStyle(.plain)
                                }
                                .padding(14)
                                .glassCard(cornerRadius: 18)
                            }

                            let downloads = downloadedTracks
                            let shelfEntries = vinylCrateItems.map { item in
                                MeVinylShelfEntry(
                                    id: item.id,
                                    title: item.title,
                                    subtitle: item.subtitle,
                                    trackCount: item.trackCount,
                                    artworkURL: item.artworkURL,
                                    seed: item.seed,
                                    icon: item.icon,
                                    accentColor: item.accentColor,
                                    tracks: item.tracks,
                                    destination: mapShelfDestination(item.destination)
                                )
                            }

                            // 1. Embedded 3D Horizontal Vinyl Shelf (Option C)
                            EmbeddedVinylShelfSection(
                                entries: shelfEntries,
                                onPlay: { entry in
                                    if entry.destination == .roamRadio {
                                        startRoamRadio()
                                        return
                                    }
                                    if entry.tracks.isEmpty {
                                        crateDestination = mapCrateDestination(entry.destination)
                                    } else {
                                        env.playerService.play(tracks: entry.tracks, startIndex: 0)
                                    }
                                },
                                onOpen: { entry in
                                    if entry.destination == .roamRadio {
                                        startRoamRadio()
                                        return
                                    }
                                    crateDestination = mapCrateDestination(entry.destination)
                                }
                            )

                            // 2. Asymmetric Bento Core: Favorites + Local/Folders + Offline Cache (Option B)
                            AsymmetricLibraryBentoSection(
                                downloadedTracks: downloads,
                                localTrackCount: totalLocalTrackCount,
                                folderCount: env.localLibraryManager.folders.count
                            )

                            if !env.downloadManager.activeTasks.isEmpty {
                                activeDownloadsSection
                            }

                            // 3. Jump Back In — Recent Playback Carousel (Option B)
                            JumpBackInSection(
                                fallbackTracks: env.libraryStore.favorites.isEmpty
                                    ? (downloads.isEmpty ? env.localLibraryManager.allTracks : downloads)
                                    : env.libraryStore.favorites
                            )

                            // 4. User Playlists 2-Column 2x2 Mosaic Grid (Option B)
                            MyPlaylistsGridSection(
                                onCreatePlaylist: {
                                    newPlaylistName = ""
                                    showCreatePlaylist = true
                                },
                                onImportLink: {
                                    showImportPlaylist = true
                                },
                                onImportM3U: {
                                    DocumentPickerPresenter.shared.present(mode: .m3uFiles) { urls in
                                        if let url = urls.first {
                                            importM3UFile(url: url)
                                        }
                                    }
                                }
                            )

                            // 5. 365-Day Listening Heatmap Card (Option A)
                            CompactListeningHeatmapCard()

                            libraryToolsStripSection

                            SmartPlaylistsSection()

                            if !env.remoteLibraryManager.sources.isEmpty {
                                remoteLibrariesSection
                            }
                        }
                        .padding(.horizontal, 18)
                        .padding(.top, 4)
                        .padding(.bottom, env.playerService.currentTrack == nil ? 96 : 156)
                    }
                }
            }
            .navigationTitle("我的")
            .toolbarBackground(.hidden, for: .navigationBar)
            .toolbar {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
                            useCrateMode.toggle()
                        }
                    } label: {
                        Image(systemName: useCrateMode ? "square.grid.2x2" : "opticaldisc")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(AppTheme.textPrimary)
                    }
                    .accessibilityLabel(useCrateMode ? "切换到我的主页" : "切换到全屏黑胶唱片箱")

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
                            DocumentPickerPresenter.shared.present(mode: .m3uFiles) { urls in
                                if let url = urls.first {
                                    importM3UFile(url: url)
                                }
                            }
                        } label: {
                            Label("导入 M3U / M3U8 歌单", systemImage: "doc.text")
                        }
                        Button {
                            showAddRemoteSource = true
                        } label: {
                            Label("添加 WebDAV / OpenSubsonic", systemImage: "server.rack")
                        }
                        Divider()
                        Button {
                            showSmartRulePlaylistsSheet = true
                        } label: {
                            Label("标签与规则智能歌单", systemImage: "tag.circle")
                        }
                        Button {
                            showDeduplicateSheet = true
                        } label: {
                            Label("智能重复歌曲清理", systemImage: "sparkles.rectangle.stack")
                        }
                        Button {
                            showOfflineBundleExportSheet = true
                        } label: {
                            Label("导出离线 ZIP 音乐包", systemImage: "shippingbox")
                        }
                    } label: {
                        Image(systemName: "plus")
                            .font(.system(size: 15.5, weight: .semibold))
                            .foregroundStyle(AppTheme.textPrimary)
                    }

                    Button {
                        showSettingsSheet = true
                    } label: {
                        Image(systemName: "gearshape")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(AppTheme.textPrimary)
                    }
                    .accessibilityLabel("打开控制与设置")
                }
            }
            .navigationDestination(item: $crateDestination) { dest in
                switch dest {
                case .roamRadio:
                    CollectionTracksView(title: "我喜欢", kind: .favorites)
                case .favorites:
                    CollectionTracksView(title: "我喜欢", kind: .favorites)
                case .downloads:
                    CollectionTracksView(title: "离线歌曲", kind: .downloads)
                case .local:
                    LocalLibraryView()
                case .history:
                    CollectionTracksView(title: "最近播放", kind: .history)
                case .playlist(let playlistId):
                    PlaylistDetailView(playlistId: playlistId)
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
                    .preferredColorScheme(env.appearanceMode.colorScheme)
            }
            .sheet(isPresented: $showAddRemoteSource) {
                AddRemoteSourceSheet()
                    .environment(env)
                    .preferredColorScheme(env.appearanceMode.colorScheme)
            }
            .sheet(isPresented: $showPlaylistSetOps) {
                PlaylistSetOpsSheet()
                    .environment(env)
                    .preferredColorScheme(env.appearanceMode.colorScheme)
            }
            .sheet(isPresented: $showSmartRulePlaylistsSheet) {
                SmartRulePlaylistsSheet(store: env.smartRuleStore)
                    .environment(env)
                    .preferredColorScheme(env.appearanceMode.colorScheme)
            }
            .sheet(isPresented: $showDeduplicateSheet) {
                LibraryDeduplicateSheet()
                    .environment(env)
                    .preferredColorScheme(env.appearanceMode.colorScheme)
            }
            .sheet(isPresented: $showOfflineBundleExportSheet) {
                OfflineBundleExportSheet()
                    .environment(env)
                    .preferredColorScheme(env.appearanceMode.colorScheme)
            }
            .sheet(isPresented: $showCreativeVisualHubSheet) {
                CreativeVisualHubView(initialTab: .moodCompass)
                    .environment(env)
                    .preferredColorScheme(env.appearanceMode.colorScheme)
            }
            .sheet(isPresented: $showPlaylistFoldersSheet) {
                PlaylistFoldersSheet(folderStore: .shared)
                    .environment(env)
                    .preferredColorScheme(env.appearanceMode.colorScheme)
            }
            .sheet(isPresented: $showSettingsSheet) {
                SourcesView(showsDismissButton: true)
                    .environment(env)
                    .preferredColorScheme(env.appearanceMode.colorScheme)
                    .tint(AppTheme.accentInk)
            }
        }
    }

    private func mapShelfDestination(_ dest: VinylCrateItem.Destination) -> MeVinylShelfEntry.Destination {
        switch dest {
        case .roamRadio: return .roamRadio
        case .favorites: return .favorites
        case .downloads: return .downloads
        case .local: return .local
        case .history: return .history
        case .playlist(let id): return .playlist(id)
        }
    }

    private func mapCrateDestination(_ dest: MeVinylShelfEntry.Destination) -> VinylCrateItem.Destination {
        switch dest {
        case .roamRadio: return .roamRadio
        case .favorites: return .favorites
        case .downloads: return .downloads
        case .local: return .local
        case .history: return .history
        case .playlist(let id): return .playlist(id)
        }
    }

    private func importM3UFile(url: URL) {
        let accessed = url.startAccessingSecurityScopedResource()
        defer {
            if accessed { url.stopAccessingSecurityScopedResource() }
            DocumentPickerPresenter.cleanupTemporaryCopyIfNeeded(url)
        }
        do {
            if let fileSize = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize,
               fileSize > 5 * 1024 * 1024 {
                importNotice = "M3U 文件过大（上限 5 MB）"
                return
            }
            let data = try Data(contentsOf: url)
            guard data.count <= 5 * 1024 * 1024 else {
                importNotice = "M3U 文件过大（上限 5 MB）"
                return
            }
            guard let text = LyricOverrideStore.decodeText(from: data) else {
                importNotice = "无法识别 M3U 文件编码"
                return
            }
            let parsed = M3UPlaylistCodec.parse(text)
            let candidates: [Track] = env.localLibraryManager.singleTracks
                + env.localLibraryManager.folderTracksById.values.flatMap { $0 }
                + env.libraryStore.favorites
                + downloadedTracks
                + env.libraryStore.playlists.flatMap { $0.decodedTracks() }
            let matched = M3UPlaylistCodec.resolveEntries(parsed.entries, matching: candidates)
            guard !matched.isEmpty else {
                importNotice = "M3U 共解析 \(parsed.entries.count) 条，但未在当前本地/曲库中匹配到歌曲"
                return
            }
            let title = parsed.name ?? url.deletingPathExtension().lastPathComponent
            guard env.libraryStore.importPlaylist(name: title, tracks: matched) != nil else { return }
            importNotice = "已导入歌单「\(title)」，匹配 \(matched.count)/\(parsed.entries.count) 首歌曲"
        } catch {
            importNotice = "导入 M3U 失败：\(LogRedactor.redact(error.localizedDescription))"
        }
    }

    // MARK: - Sections

    private func bentoGridSection(downloadedTracks: [Track]) -> some View {
        let columns = [
            GridItem(.flexible(), spacing: 14),
            GridItem(.flexible(), spacing: 14)
        ]
        return LazyVGrid(columns: columns, spacing: 14) {
            NavigationLink {
                CollectionTracksView(
                    title: "我喜欢",
                    kind: .favorites
                )
            } label: {
                ConceptCBentoCard(
                    title: "我喜欢",
                    subtitle: "\(env.libraryStore.favorites.count) 首歌曲",
                    icon: "heart.fill",
                    iconGradient: AppTheme.roseGradient,
                    cardTint: AppTheme.accentRose,
                    canQuickPlay: !env.libraryStore.favorites.isEmpty,
                    onQuickPlay: {
                        env.playerService.play(tracks: env.libraryStore.favorites, startIndex: 0)
                    }
                )
            }
            .buttonStyle(TactileScaleButtonStyle())

            NavigationLink {
                CollectionTracksView(
                    title: "离线歌曲",
                    kind: .downloads
                )
            } label: {
                ConceptCBentoCard(
                    title: "离线歌曲",
                    subtitle: "\(downloadedTracks.count) 首已下载",
                    icon: "arrow.down.to.line",
                    iconGradient: AppTheme.skyGradient,
                    cardTint: AppTheme.accentSecondary,
                    canQuickPlay: !downloadedTracks.isEmpty,
                    onQuickPlay: {
                        env.playerService.play(tracks: downloadedTracks, startIndex: 0)
                    }
                )
            }
            .buttonStyle(TactileScaleButtonStyle())

            NavigationLink {
                LocalLibraryView()
            } label: {
                ConceptCBentoCard(
                    title: "本地音乐",
                    subtitle: "\(totalLocalTrackCount) 首 · \(env.localLibraryManager.folders.count) 目录",
                    icon: "music.note",
                    iconGradient: AppTheme.lavenderGradient,
                    cardTint: AppTheme.accentLavender,
                    canQuickPlay: !env.localLibraryManager.singleTracks.isEmpty,
                    onQuickPlay: {
                        env.playerService.play(tracks: env.localLibraryManager.singleTracks, startIndex: 0)
                    }
                )
            }
            .buttonStyle(TactileScaleButtonStyle())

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
                        cardTint: AppTheme.accentMint,
                        canQuickPlay: false,
                        onQuickPlay: {}
                    )
                }
                .buttonStyle(TactileScaleButtonStyle())
            } else if env.remoteLibraryManager.sources.isEmpty {
                Button {
                    showAddRemoteSource = true
                } label: {
                    ConceptCBentoCard(
                        title: "WebDAV",
                        subtitle: "连接 NAS / Subsonic",
                        icon: "folder.fill",
                        iconGradient: AppTheme.mintGradient,
                        cardTint: AppTheme.accentMint,
                        canQuickPlay: false,
                        onQuickPlay: {}
                    )
                }
                .buttonStyle(TactileScaleButtonStyle())
            } else {
                NavigationLink {
                    RemoteSourcesListView()
                } label: {
                    ConceptCBentoCard(
                        title: "远端曲库",
                        subtitle: "\(env.remoteLibraryManager.sources.count) 个已连接",
                        icon: "folder.fill",
                        iconGradient: AppTheme.mintGradient,
                        cardTint: AppTheme.accentMint,
                        canQuickPlay: false,
                        onQuickPlay: {}
                    )
                }
                .buttonStyle(TactileScaleButtonStyle())
            }
        }
    }

    private func startRoamRadio() {
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        let meta = env.libraryStore.fetchPlayHistoryMetadata()
        let result = RoamRadioBuilder.buildMix(
            favorites: env.libraryStore.favorites,
            discoveryPool: env.allCuratableTracks,
            lastPlayedByKey: meta.lastPlayedByKey,
            playCountByKey: meta.playCountByKey,
            excludedPredicate: { env.curationStore.isExcludedFromShuffle($0) }
        )
        guard !result.tracks.isEmpty else {
            importNotice = "曲库暂无可用于漫游电台的歌曲，请先收藏或导入本地音乐"
            return
        }
        env.playerService.play(tracks: result.tracks, startIndex: 0)
        importNotice = "已开启遗珠漫游电台 · 共 \(result.tracks.count) 首（常听 \(result.topFavoriteCount) / 尘封 \(result.forgottenFavoriteCount) / 发现 \(result.discoveryCount)）"
    }

    private var libraryToolsStripSection: some View {
        let _ = env.curationStore.revision
        let tagCount = env.curationStore.allTagSummaries.count
        let ratedCount = env.curationStore.ratingsByTrackKey.count
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                NavigationLink {
                    SystemMusicLibraryView()
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "music.note.house.fill")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(AppTheme.accentRose)
                        VStack(alignment: .leading, spacing: 1) {
                            Text("系统音乐库")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(AppTheme.textPrimary)
                            Text("Finder 同步曲目")
                                .font(.caption2)
                                .foregroundStyle(AppTheme.textSecondary)
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .glassCard(cornerRadius: 16, tint: AppTheme.accentRose)
                }
                .buttonStyle(TactileScaleButtonStyle())

                Button {
                    showPlaylistFoldersSheet = true
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "folder.fill.badge.plus")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(AppTheme.accentMint)
                        VStack(alignment: .leading, spacing: 1) {
                            Text("歌单文件夹")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(AppTheme.textPrimary)
                            Text("\(PlaylistFolderStore.shared.folders.count) 个分组")
                                .font(.caption2)
                                .foregroundStyle(AppTheme.textSecondary)
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .glassCard(cornerRadius: 16, tint: AppTheme.accentMint)
                }
                .buttonStyle(TactileScaleButtonStyle())

                Button {
                    showCreativeVisualHubSheet = true
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "safari.fill")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(AppTheme.accentLavender)
                        VStack(alignment: .leading, spacing: 1) {
                            Text("创意视觉馆")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(AppTheme.textPrimary)
                            Text("罗盘·黑胶·星图")
                                .font(.caption2)
                                .foregroundStyle(AppTheme.textSecondary)
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .glassCard(cornerRadius: 16, tint: AppTheme.accentLavender)
                }
                .buttonStyle(TactileScaleButtonStyle())

                Button {
                    startRoamRadio()
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "radio")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(AppTheme.primaryGradient)
                        VStack(alignment: .leading, spacing: 1) {
                            Text("遗珠漫游电台")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(AppTheme.textPrimary)
                            Text("常听+尘封混播")
                                .font(.caption2)
                                .foregroundStyle(AppTheme.textSecondary)
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .glassCard(cornerRadius: 16, tint: AppTheme.accentPrimary)
                }
                .buttonStyle(TactileScaleButtonStyle())

                NavigationLink {
                    TagFilterLibraryView()
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "tag.fill")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(AppTheme.accentPrimary)
                        VStack(alignment: .leading, spacing: 1) {
                            Text("标签与评分")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(AppTheme.textPrimary)
                            Text("\(tagCount) 标签 · \(ratedCount) 评分")
                                .font(.caption2)
                                .foregroundStyle(AppTheme.textSecondary)
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .glassCard(cornerRadius: 16)
                }
                .buttonStyle(TactileScaleButtonStyle())

                NavigationLink {
                    DuplicateScannerView()
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "square.stack.3d.up.slash")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(AppTheme.accentSecondary)
                        VStack(alignment: .leading, spacing: 1) {
                            Text("重复扫描")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(AppTheme.textPrimary)
                            Text("全库查重合并")
                                .font(.caption2)
                                .foregroundStyle(AppTheme.textSecondary)
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .glassCard(cornerRadius: 16)
                }
                .buttonStyle(TactileScaleButtonStyle())

                Button {
                    showPlaylistSetOps = true
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "circle.grid.2x1.left.filled")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(AppTheme.accentLavender)
                        VStack(alignment: .leading, spacing: 1) {
                            Text("歌单运算")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(AppTheme.textPrimary)
                            Text("合并/交集/差集")
                                .font(.caption2)
                                .foregroundStyle(AppTheme.textSecondary)
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .glassCard(cornerRadius: 16)
                }
                .buttonStyle(TactileScaleButtonStyle())

                NavigationLink {
                    FocusPomodoroView()
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "timer")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(AppTheme.accentRose)
                        VStack(alignment: .leading, spacing: 1) {
                            Text("专注番茄钟")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(AppTheme.textPrimary)
                            Text(env.pomodoroManager.isRunning ? env.pomodoroManager.phase.displayName : "今日 \(env.pomodoroManager.completedFocusCyclesToday) 轮")
                                .font(.caption2)
                                .foregroundStyle(env.pomodoroManager.isRunning ? AppTheme.accentRose : AppTheme.textSecondary)
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .glassCard(cornerRadius: 16)
                }
                .buttonStyle(TactileScaleButtonStyle())

                NavigationLink {
                    WiFiTransferView()
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "wifi")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(AppTheme.accentMint)
                        VStack(alignment: .leading, spacing: 1) {
                            Text("Wi-Fi 传歌")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(AppTheme.textPrimary)
                            Text(env.wifiTransferServer.isRunning ? "运行中" : "局域网互传")
                                .font(.caption2)
                                .foregroundStyle(env.wifiTransferServer.isRunning ? AppTheme.accentPrimary : AppTheme.textSecondary)
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .glassCard(cornerRadius: 16)
                }
                .buttonStyle(TactileScaleButtonStyle())
            }
            .padding(.vertical, 2)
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
                                    .background(AppTheme.surfaceSubtle, in: Circle())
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
                                .background(AppTheme.surfaceSubtle, in: Circle())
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
                subtitle: env.libraryStore.playlists.isEmpty ? "支持自建或粘贴公开歌单链接" : "\(env.libraryStore.playlists.count) 个歌单",
                actionTitle: env.libraryStore.playlists.isEmpty ? nil : "导入链接",
                action: env.libraryStore.playlists.isEmpty ? nil : { showImportPlaylist = true }
            )

            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 16) {
                    ForEach(env.libraryStore.playlists, id: \.playlistId) { playlist in
                        let tracks = playlist.decodedTracks()
                        NavigationLink {
                            PlaylistDetailView(playlistId: playlist.playlistId)
                        } label: {
                            VStack(alignment: .leading, spacing: 10) {
                                ZStack(alignment: .bottomTrailing) {
                                    let customCover = env.playlistCoverStore.coverURL(for: playlist.playlistId)
                                    ArtworkView(
                                        url: customCover ?? tracks.first?.artworkURL,
                                        seed: playlist.name,
                                        cornerRadius: 20,
                                        icon: "music.note.list",
                                        iconSize: 34,
                                        ambientShadow: true
                                    )
                                    .id("\(playlist.playlistId)-\(env.playlistCoverStore.revision)")
                                    .frame(width: 144, height: 144)

                                    Text("\(tracks.count) 首")
                                        .font(.caption2.weight(.semibold))
                                        .foregroundStyle(AppTheme.textPrimary)
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 3)
                                        .background(AppTheme.surfacePill, in: Capsule())
                                        .padding(8)
                                }

                                Text(playlist.name)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(AppTheme.textPrimary)
                                    .lineLimit(1)
                                    .frame(width: 144, alignment: .leading)
                            }
                        }
                        .buttonStyle(TactileScaleButtonStyle())
                        .contextMenu {
                            if !tracks.isEmpty {
                                Button {
                                    env.playerService.play(tracks: tracks, startIndex: 0)
                                } label: {
                                    Label("播放全部", systemImage: "play.fill")
                                }
                            }
                            Button(role: .destructive) {
                                let id = playlist.playlistId
                                guard env.libraryStore.deletePlaylist(id: id) else { return }
                                env.playlistCoverStore.removeCover(for: id)
                            } label: {
                                Label("删除歌单", systemImage: "trash")
                            }
                        }
                    }

                    // Concept C pastel-wash cover action tiles
                    Button {
                        newPlaylistName = ""
                        showCreatePlaylist = true
                    } label: {
                        VStack(alignment: .leading, spacing: 9) {
                            ZStack {
                                LinearGradient(
                                    colors: [
                                        Color(red: 0.87, green: 0.84, blue: 1.0),
                                        Color(red: 0.99, green: 0.88, blue: 0.90)
                                    ],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                                VStack(spacing: 9) {
                                    Image(systemName: "plus")
                                        .font(.title3.weight(.bold))
                                        .foregroundStyle(AppTheme.accentPrimary)
                                        .frame(width: 44, height: 44)
                                        .background(Color.white.opacity(0.76), in: Circle())
                                        .shadow(color: AppTheme.accentPrimary.opacity(0.18), radius: 8, y: 3)
                                    Text("新建歌单")
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(Color(red: 0.14, green: 0.15, blue: 0.22))
                                }
                            }
                            .frame(width: 144, height: 144)
                            .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 20, style: .continuous)
                                    .strokeBorder(Color.white.opacity(0.82), lineWidth: 1)
                            )
                            .shadow(color: AppTheme.accentPrimary.opacity(0.18), radius: 14, y: 8)

                            Text("自由整理曲目")
                                .font(.caption)
                                .foregroundStyle(AppTheme.textSecondary)
                                .frame(width: 144, alignment: .leading)
                        }
                    }
                    .buttonStyle(TactileScaleButtonStyle())

                    Button {
                        showImportPlaylist = true
                    } label: {
                        VStack(alignment: .leading, spacing: 9) {
                            ZStack {
                                LinearGradient(
                                    colors: [
                                        Color(red: 0.78, green: 0.91, blue: 1.0),
                                        Color(red: 0.82, green: 0.96, blue: 0.93)
                                    ],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                                VStack(spacing: 9) {
                                    Image(systemName: "link.badge.plus")
                                        .font(.title3.weight(.bold))
                                        .foregroundStyle(AppTheme.accentSecondary)
                                        .frame(width: 44, height: 44)
                                        .background(Color.white.opacity(0.76), in: Circle())
                                        .shadow(color: AppTheme.accentSecondary.opacity(0.18), radius: 8, y: 3)
                                    Text("链接导入")
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(Color(red: 0.14, green: 0.15, blue: 0.22))
                                }
                            }
                            .frame(width: 144, height: 144)
                            .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 20, style: .continuous)
                                    .strokeBorder(Color.white.opacity(0.82), lineWidth: 1)
                            )
                            .shadow(color: AppTheme.accentSecondary.opacity(0.18), radius: 14, y: 8)

                            Text("导入公开歌单")
                                .font(.caption)
                                .foregroundStyle(AppTheme.textSecondary)
                                .frame(width: 144, alignment: .leading)
                        }
                    }
                    .buttonStyle(TactileScaleButtonStyle())
                }
                .padding(.vertical, 8)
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

    private func quickListenSection(downloads: [Track]) -> some View {
        let (quickListenTitle, quickListenTracks) = quickListen(downloads: downloads)
        return VStack(alignment: .leading, spacing: 12) {
            GlassSectionHeader(
                title: quickListenTitle,
                subtitle: quickListenTracks.isEmpty ? nil : "共 \(quickListenTracks.count) 首",
                actionTitle: quickListenTracks.isEmpty ? nil : "播放全部",
                action: quickListenTracks.isEmpty ? nil : {
                    env.playerService.play(tracks: quickListenTracks, startIndex: 0)
                }
            )

            if quickListenTracks.isEmpty {
                VStack(alignment: .leading, spacing: 12) {
                    Text("导入本地无损音频，或前往「源管理」添加音源插件与 NAS 曲库即可开始聆听")
                        .font(.caption)
                        .foregroundStyle(AppTheme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)

                    HStack(spacing: 10) {
                        NavigationLink {
                            LocalLibraryView()
                        } label: {
                            Label("导入本地音乐", systemImage: "folder.badge.plus")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(AppTheme.accentInkForeground)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 9)
                                .background(AppTheme.accentInk, in: Capsule())
                        }
                        .buttonStyle(TactileScaleButtonStyle())

                        Button {
                            showAddRemoteSource = true
                        } label: {
                            Label("连接 NAS / Subsonic", systemImage: "server.rack")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(AppTheme.textPrimary)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 9)
                                .background(AppTheme.surfacePill, in: Capsule())
                                .overlay(Capsule().strokeBorder(AppTheme.borderHairline, lineWidth: 0.8))
                        }
                        .buttonStyle(TactileScaleButtonStyle())
                    }
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .glassCard(cornerRadius: 22)
            } else {
                let previewTracks = quickListenTracks.prefix(8)
                VStack(spacing: 0) {
                    ForEach(previewTracks.enumerated(), id: \.offset) { idx, track in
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
                                .overlay(AppTheme.surfaceSubtle)
                                .padding(.leading, 74)
                        }
                    }
                }
                .glassCard(cornerRadius: 22)
            }
        }
    }

    private var recentHistoryEntryCard: some View {
        NavigationLink {
            CollectionTracksView(
                title: "最近播放",
                kind: .history
            )
        } label: {
            HStack(spacing: 10) {
                Image(systemName: "clock.arrow.circlepath")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(AppTheme.primaryGradient)
                    .frame(width: 34, height: 34)
                    .background(AppTheme.surfaceSubtle, in: Circle())

                VStack(alignment: .leading, spacing: 2) {
                    Text("最近播放")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(AppTheme.textPrimary)
                    Text("\(env.libraryStore.playHistory.count) 首记录")
                        .font(.caption)
                        .foregroundStyle(AppTheme.textSecondary)
                        .lineLimit(1)
                }

                Spacer(minLength: 2)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(13)
            .glassCard(cornerRadius: 20, tint: AppTheme.accentPrimary)
        }
        .buttonStyle(TactileScaleButtonStyle())
    }

    private var listeningStatsEntryCard: some View {
        NavigationLink {
            ListeningStatsView()
        } label: {
            HStack(spacing: 10) {
                Image(systemName: "chart.bar.fill")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(AppTheme.roseGradient)
                    .frame(width: 34, height: 34)
                    .background(AppTheme.surfaceSubtle, in: Circle())

                VStack(alignment: .leading, spacing: 2) {
                    Text("听歌统计")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(AppTheme.textPrimary)
                    Text("时长与排行")
                        .font(.caption)
                        .foregroundStyle(AppTheme.textSecondary)
                        .lineLimit(1)
                }

                Spacer(minLength: 2)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(13)
            .glassCard(cornerRadius: 20, tint: AppTheme.accentRose)
        }
        .buttonStyle(TactileScaleButtonStyle())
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
            Text(env.downloadManager.isBlockedByNetworkPolicy ? "等待 Wi-Fi" : "已暂停")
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
    let cardTint: Color
    let canQuickPlay: Bool
    let onQuickPlay: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top) {
                Image(systemName: icon)
                    .font(.system(size: 25, weight: .semibold))
                    .foregroundStyle(iconGradient)
                    .shadow(color: cardTint.opacity(0.28), radius: 8, y: 3)
                    .frame(width: 32, height: 32, alignment: .leading)

                Spacer()

                if canQuickPlay {
                    Button(action: onQuickPlay) {
                        Image(systemName: "play.fill")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(AppTheme.accentInk)
                            .frame(width: 28, height: 28)
                            .background(AppTheme.surfaceSubtle, in: Circle())
                    }
                    .buttonStyle(TactileScaleButtonStyle(pressedScale: 0.9))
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
        .padding(.vertical, 15)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard(cornerRadius: 22, fillOpacity: 0.58, tint: cardTint)
    }
}

enum CollectionKind {
    case favorites
    case downloads
    case history
}

struct CollectionTracksView: View {
    @Environment(AppEnvironment.self) private var env
    let title: String
    let kind: CollectionKind

    @AppStorage("com.hjz101.music.historyFilmstripMode") private var useFilmstrip = true
    @State private var sortOption: TrackSortOption = .defaultOrder
    @State private var filterQuery = ""
    @State private var isSelecting = false
    @State private var selectedKeys: Set<String> = []
    @State private var showBatchPlaylistSheet = false

    private var tracks: [Track] {
        switch kind {
        case .favorites:
            return env.libraryStore.favorites
        case .downloads:
            return env.downloadManager.downloadedRecords.compactMap { $0.decodedTrack() }
        case .history:
            return env.libraryStore.playHistory
        }
    }

    private func trackKey(_ track: Track) -> String {
        "\(track.sourceId)::\(track.id)"
    }

    var body: some View {
        let currentTracks = tracks
        let displayedTracks = sortOption.apply(to: currentTracks, query: filterQuery)
        let visibleKeys = isSelecting ? Set(displayedTracks.map(trackKey)) : []
        let allVisibleSelected = !visibleKeys.isEmpty && visibleKeys.isSubset(of: selectedKeys)
        let selectedTracks = selectedKeys.isEmpty ? [] : displayedTracks.filter { selectedKeys.contains(trackKey($0)) }

        ZStack {
            PastelMeshBackground(artworkURL: currentTracks.first?.artworkURL, artworkOpacity: 0.22)

            if kind == .history && useFilmstrip && !isSelecting && !displayedTracks.isEmpty {
                SoundFilmstripTimelineView(tracks: displayedTracks) { idx in
                    env.playerService.play(tracks: displayedTracks, startIndex: idx)
                }
            } else {
                List {
                    if !displayedTracks.isEmpty && !isSelecting {
                        Section {
                            Button {
                                env.playerService.play(tracks: displayedTracks, startIndex: 0)
                            } label: {
                                HStack {
                                    Image(systemName: "play.fill")
                                    Text("播放全部（\(displayedTracks.count) 首）")
                                        .font(.subheadline.weight(.semibold))
                                }
                                .foregroundStyle(AppTheme.accentInkForeground)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 12)
                                .background(AppTheme.accentInk, in: Capsule())
                            }
                            .buttonStyle(.plain)
                            .listRowBackground(Color.clear)
                            .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16))
                        }
                    }

                    if isSelecting && !displayedTracks.isEmpty {
                        Section {
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 12) {
                                    Button(allVisibleSelected ? "取消全选" : "全选") {
                                        if allVisibleSelected {
                                            selectedKeys.subtract(visibleKeys)
                                        } else {
                                            selectedKeys.formUnion(visibleKeys)
                                        }
                                    }
                                    .font(.caption.weight(.semibold))

                                    Button("下一首") {
                                        env.playerService.enqueueNext(selectedTracks)
                                        isSelecting = false
                                        selectedKeys.removeAll()
                                    }
                                    .font(.caption.weight(.semibold))
                                    .disabled(selectedTracks.isEmpty)

                                    Button("加入歌单") {
                                        showBatchPlaylistSheet = true
                                    }
                                    .font(.caption.weight(.semibold))
                                    .disabled(selectedTracks.isEmpty)

                                    if kind != .downloads {
                                        Button("下载") {
                                            for track in selectedTracks where track.sourceKind != .local {
                                                env.downloadManager.enqueue(
                                                    track: track,
                                                    preferredQuality: env.playerService.preferredQuality
                                                )
                                            }
                                            isSelecting = false
                                            selectedKeys.removeAll()
                                        }
                                        .font(.caption.weight(.semibold))
                                        .disabled(selectedTracks.allSatisfy { $0.sourceKind == .local })
                                    }

                                    Button(swipeActionTitle, role: .destructive) {
                                        for track in selectedTracks {
                                            removeSingle(track)
                                        }
                                        selectedKeys.subtract(Set(selectedTracks.map(trackKey)))
                                        isSelecting = false
                                    }
                                    .font(.caption.weight(.semibold))
                                    .disabled(selectedTracks.isEmpty)
                                }
                                .padding(.vertical, 2)
                            }
                            .listRowBackground(AppTheme.surfaceRowActive)
                        }
                    }

                    if displayedTracks.isEmpty {
                        ContentUnavailableView(
                            currentTracks.isEmpty ? emptyTitle : "无匹配歌曲",
                            systemImage: emptyIcon,
                            description: Text(currentTracks.isEmpty ? emptyDescription : "请尝试调整筛选关键词")
                        )
                        .listRowBackground(Color.clear)
                    } else {
                        Section {
                            ForEach(displayedTracks.enumerated(), id: \.offset) { idx, track in
                                let key = trackKey(track)
                                Button {
                                    if isSelecting {
                                        if selectedKeys.contains(key) {
                                            selectedKeys.remove(key)
                                        } else {
                                            selectedKeys.insert(key)
                                        }
                                    } else {
                                        env.playerService.play(tracks: displayedTracks, startIndex: idx)
                                    }
                                } label: {
                                    HStack(spacing: 10) {
                                        if isSelecting {
                                            Image(systemName: selectedKeys.contains(key) ? "checkmark.circle.fill" : "circle")
                                                .foregroundStyle(selectedKeys.contains(key) ? AppTheme.accentPrimary : AppTheme.textTertiary)
                                        }
                                        TrackRowContent(
                                            track: track,
                                            isPlaying: env.playerService.currentTrack?.id == track.id
                                                && env.playerService.currentTrack?.sourceId == track.sourceId,
                                            isDownloaded: env.downloadManager.isDownloaded(track)
                                        )
                                    }
                                }
                                .buttonStyle(.plain)
                                .listRowBackground(AppTheme.surfaceRow)
                                .swipeActions(edge: .leading, allowsFullSwipe: true) {
                                    if !isSelecting {
                                        Button {
                                            env.playerService.enqueueNext(track)
                                        } label: {
                                            Label("下一首", systemImage: "text.insert")
                                        }
                                        .tint(AppTheme.accentPrimary)
                                    }
                                }
                                .swipeActions {
                                    Button(swipeActionTitle, role: .destructive) {
                                        removeSingle(track)
                                    }
                                }
                                .contextMenu {
                                    Button {
                                        env.playerService.enqueueNext(track)
                                    } label: {
                                        Label("下一首播放", systemImage: "text.insert")
                                    }
                                    if kind != .downloads && track.sourceKind != .local {
                                        Button {
                                            env.downloadManager.enqueue(track: track, preferredQuality: env.playerService.preferredQuality)
                                        } label: {
                                            Label("离线下载", systemImage: "arrow.down.circle")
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
        }
        .navigationTitle(kind == .history && useFilmstrip ? "听歌日记" : title)
        .navigationBarTitleDisplayMode(.large)
        .searchable(text: $filterQuery, prompt: "筛选歌名、歌手或专辑")
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                if kind == .history && !currentTracks.isEmpty && !isSelecting {
                    Button {
                        withAnimation(.spring(response: 0.32, dampingFraction: 0.85)) {
                            useFilmstrip.toggle()
                        }
                    } label: {
                        Image(systemName: useFilmstrip ? "list.bullet" : "film")
                    }
                    .accessibilityLabel(useFilmstrip ? "切换列表视图" : "切换胶片时间轴")
                }

                Menu {
                    ForEach(TrackSortOption.allCases) { option in
                        Button {
                            sortOption = option
                        } label: {
                            if sortOption == option {
                                Label(option.displayName, systemImage: "checkmark")
                            } else {
                                Text(option.displayName)
                            }
                        }
                    }
                } label: {
                    Image(systemName: "arrow.up.arrow.down")
                }

                if !currentTracks.isEmpty {
                    Button(isSelecting ? "完成" : "管理") {
                        isSelecting.toggle()
                        if !isSelecting { selectedKeys.removeAll() }
                    }
                }

                if kind == .history && !currentTracks.isEmpty && !isSelecting {
                    Button("清空", role: .destructive) {
                        env.libraryStore.clearPlayHistory()
                    }
                }
            }
        }
        .sheet(isPresented: $showBatchPlaylistSheet) {
            BatchAddToPlaylistSheet(tracks: selectedTracks)
                .environment(env)
                .preferredColorScheme(env.appearanceMode.colorScheme)
        }
    }

    private func removeSingle(_ track: Track) {
        switch kind {
        case .favorites:
            if env.libraryStore.isFavorite(track) {
                env.toggleFavorite(track)
            }
        case .downloads:
            try? env.downloadManager.deleteDownload(trackKey: DownloadManager.trackKey(track))
        case .history:
            env.libraryStore.removeFromPlayHistory(track)
        }
    }

    private var emptyTitle: String {
        switch kind {
        case .favorites: return "暂无收藏歌曲"
        case .downloads: return "暂无离线歌曲"
        case .history: return "暂无播放历史"
        }
    }

    private var emptyIcon: String {
        switch kind {
        case .favorites: return "heart"
        case .downloads: return "arrow.down.circle"
        case .history: return "clock.arrow.circlepath"
        }
    }

    private var emptyDescription: String {
        switch kind {
        case .favorites: return "在搜索或播放页点亮红心即可收藏"
        case .downloads: return "在搜索页长按或播放页点击下载"
        case .history: return "播放任意歌曲后会自动记录到这里"
        }
    }

    private var swipeActionTitle: String {
        switch kind {
        case .favorites: return "取消收藏"
        case .downloads: return "删除离线"
        case .history: return "移除记录"
        }
    }
}

// MARK: - 1. 3D Vinyl Crate Digging Stack (黑胶唱片箱)

private struct VinylCrateItem: Identifiable {
    enum Destination: Hashable {
        case roamRadio
        case favorites
        case downloads
        case local
        case history
        case playlist(String)
    }

    let id: String
    let title: String
    let subtitle: String
    let trackCount: Int
    let artworkURL: URL?
    let seed: String
    let icon: String
    let accentColor: Color
    let tracks: [Track]
    let destination: Destination
}

private struct VinylCrateStackView: View {
    let items: [VinylCrateItem]
    let onPlay: (VinylCrateItem) -> Void
    let onOpen: (VinylCrateItem) -> Void

    @State private var activeIndex: Int = 0
    @State private var dragOffsetY: CGFloat = 0

    var body: some View {
        let safeIndex = min(max(activeIndex, 0), max(items.count - 1, 0))
        let dragProgress = dragOffsetY / 130.0
        let virtualIndex = CGFloat(safeIndex) - dragProgress

        return VStack(spacing: 14) {
            Spacer(minLength: 4)

            GeometryReader { geo in
                let centerX = geo.size.width * 0.5
                let centerY = geo.size.height * 0.52
                let cardSize = max(0, min(geo.size.width - 118, 232.0))

                ZStack {
                    Color.clear.contentShape(Rectangle())

                    // The 3D stack only draws cards within 4.2 positions of the current drag.
                    let start = max(0, Int(virtualIndex) - 5)
                    let visibleItems = items.enumerated().dropFirst(start).prefix(11)
                    ForEach(visibleItems, id: \.element.id) { idx, item in
                        let delta = CGFloat(idx) - virtualIndex
                        if abs(delta) <= 4.2 {
                            let isFront = abs(delta) < 0.45
                            let clampedDepth = abs(delta)
                            let yOffset: CGFloat = delta < 0
                                ? delta * 52.0 - 18.0
                                : delta * 46.0 + 18.0
                            let scale = max(0.72, 1.0 - clampedDepth * 0.085)
                            let rotationX: Double = delta < 0 ? Double(-min(24, clampedDepth * 14)) : Double(min(18, clampedDepth * 10))
                            let cardOpacity = max(0.28, 1.0 - clampedDepth * 0.22)
                            let zOrder = 100.0 - Double(clampedDepth * 20.0)

                            VinylCrateCardView(
                                item: item,
                                cardSize: cardSize,
                                vinylReveal: max(0, 1.0 - clampedDepth * 1.4),
                                isFront: isFront,
                                onPlay: { onPlay(item) },
                                onOpen: { onOpen(item) }
                            )
                            .scaleEffect(scale)
                            .opacity(cardOpacity)
                            .rotation3DEffect(
                                .degrees(rotationX),
                                axis: (x: 1, y: 0, z: 0),
                                perspective: 0.45
                            )
                            .position(x: centerX - (isFront ? 18 : 0), y: centerY + yOffset)
                            .zIndex(zOrder)
                            .onTapGesture {
                                if isFront {
                                    onOpen(item)
                                } else {
                                    UISelectionFeedbackGenerator().selectionChanged()
                                    withAnimation(.spring(response: 0.42, dampingFraction: 0.82)) {
                                        activeIndex = idx
                                    }
                                }
                            }
                        }
                    }
                }
                .frame(width: geo.size.width, height: geo.size.height)
                .gesture(
                    DragGesture(minimumDistance: 8)
                        .onChanged { value in
                            dragOffsetY = value.translation.height
                        }
                        .onEnded { value in
                            let predicted = value.predictedEndTranslation.height
                            let stepShift: Int
                            if predicted < -70 {
                                stepShift = 1
                            } else if predicted > 70 {
                                stepShift = -1
                            } else {
                                stepShift = 0
                            }
                            let nextIndex = min(max(safeIndex + stepShift, 0), max(items.count - 1, 0))
                            if nextIndex != safeIndex {
                                UISelectionFeedbackGenerator().selectionChanged()
                            }
                            withAnimation(.spring(response: 0.42, dampingFraction: 0.84)) {
                                activeIndex = nextIndex
                                dragOffsetY = 0
                            }
                        }
                )
            }

            if items.indices.contains(safeIndex) {
                let current = items[safeIndex]
                HStack(spacing: 12) {
                    Button {
                        onOpen(current)
                    } label: {
                        Label("打开列表", systemImage: "list.bullet")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(AppTheme.textPrimary)
                            .padding(.horizontal, 18)
                            .padding(.vertical, 10)
                            .background(AppTheme.surfacePill, in: Capsule())
                            .overlay(Capsule().strokeBorder(AppTheme.borderHairline, lineWidth: 0.8))
                    }
                    .buttonStyle(TactileScaleButtonStyle())

                    if !current.tracks.isEmpty {
                        Button {
                            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                            onPlay(current)
                        } label: {
                            Label("立即播放", systemImage: "play.fill")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(AppTheme.accentInkForeground)
                                .padding(.horizontal, 20)
                                .padding(.vertical, 10)
                                .background(AppTheme.accentInk, in: Capsule())
                                .shadow(color: current.accentColor.opacity(0.28), radius: 12, y: 5)
                        }
                        .buttonStyle(TactileScaleButtonStyle())
                    }
                }

                Text("\(safeIndex + 1) / \(items.count) · 上下滑动翻找唱片")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(AppTheme.textTertiary)
            }
        }
        .onChange(of: items.count) { _, newCount in
            if activeIndex >= newCount {
                activeIndex = max(0, newCount - 1)
            }
        }
    }
}

private struct VinylCrateCardView: View {
    let item: VinylCrateItem
    let cardSize: CGFloat
    let vinylReveal: CGFloat
    let isFront: Bool
    let onPlay: () -> Void
    let onOpen: () -> Void

    var body: some View {
        ZStack(alignment: .leading) {
            // Glossy peeking vinyl disc sliding out on the right
            ZStack {
                Circle()
                    .fill(
                        RadialGradient(
                            colors: [
                                Color(white: 0.16),
                                Color(white: 0.06),
                                Color(white: 0.14),
                                Color(white: 0.04)
                            ],
                            center: .center,
                            startRadius: 16,
                            endRadius: cardSize * 0.48
                        )
                    )
                    .overlay(
                        Circle()
                            .strokeBorder(Color.white.opacity(0.14), lineWidth: 0.8)
                    )
                    .overlay(
                        Circle()
                            .strokeBorder(Color.white.opacity(0.08), lineWidth: 1)
                            .padding(18)
                    )
                    .overlay(
                        Circle()
                            .strokeBorder(Color.white.opacity(0.06), lineWidth: 1)
                            .padding(34)
                    )

                Circle()
                    .fill(item.accentColor.opacity(0.88))
                    .frame(width: cardSize * 0.34, height: cardSize * 0.34)
                    .overlay(
                        Circle()
                            .fill(Color.black.opacity(0.72))
                            .frame(width: 10, height: 10)
                    )
            }
            .frame(width: cardSize * 0.92, height: cardSize * 0.92)
            .offset(x: cardSize * (0.14 + 0.34 * vinylReveal))
            .opacity(Double(0.25 + 0.75 * vinylReveal))
            .shadow(color: Color.black.opacity(0.28), radius: 14, y: 6)

            // Main record sleeve cover
            ZStack(alignment: .bottomLeading) {
                ArtworkView(
                    url: item.artworkURL,
                    seed: item.seed,
                    cornerRadius: 20,
                    icon: item.icon,
                    iconSize: 42,
                    ambientShadow: false
                )
                .frame(width: cardSize, height: cardSize)

                LinearGradient(
                    colors: [Color.clear, Color.black.opacity(0.18), Color.black.opacity(0.76)],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .frame(height: cardSize * 0.52)
                .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))

                HStack(alignment: .bottom) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.title)
                            .font(.headline)
                            .foregroundStyle(Color.white)
                            .lineLimit(1)
                        Text(item.subtitle)
                            .font(.caption)
                            .foregroundStyle(Color.white.opacity(0.82))
                            .lineLimit(1)
                    }

                    Spacer(minLength: 6)

                    if isFront && !item.tracks.isEmpty {
                        Button(action: onPlay) {
                            HStack(spacing: 4) {
                                Image(systemName: "play.fill")
                                    .font(.system(size: 10, weight: .bold))
                                Text("播放")
                                    .font(.caption2.weight(.semibold))
                            }
                            .foregroundStyle(Color.white)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(.ultraThinMaterial, in: Capsule())
                            .overlay(Capsule().strokeBorder(Color.white.opacity(0.35), lineWidth: 0.7))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(14)
            }
            .frame(width: cardSize, height: cardSize)
            .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .strokeBorder(Color.white.opacity(isFront ? 0.55 : 0.24), lineWidth: isFront ? 1.1 : 0.7)
            )
            .shadow(color: Color.black.opacity(isFront ? 0.24 : 0.14), radius: isFront ? 20 : 10, y: isFront ? 12 : 5)
        }
    }
}

// MARK: - 5. Sound Filmstrip Timeline (声音胶片时间轴)

struct SoundFilmstripTimelineView: View {
    @Environment(AppEnvironment.self) private var env
    let tracks: [Track]
    let onPlayTrack: (Int) -> Void

    private struct FilmstripEntry: Identifiable {
        let id: String
        let index: Int
        let track: Track
        let timeLabel: String
        let moodPeriodLabel: String
        let playCount: Int
    }

    private var entries: [FilmstripEntry] {
        let meta = env.libraryStore.fetchPlayHistoryMetadata()
        let cal = Calendar.current
        let timeFormatter = DateFormatter()
        timeFormatter.dateFormat = "HH:mm"
        let dateFormatter = DateFormatter()
        dateFormatter.dateFormat = "MM/dd"

        return tracks.enumerated().map { idx, track in
            let key = "\(track.sourceId)::\(track.id)"
            let date = meta.lastPlayedByKey[key]
            let count = max(1, meta.playCountByKey[key] ?? 1)
            let dayText: String
            let detailText: String
            if let date {
                let hour = cal.component(.hour, from: date)
                let period: String
                switch hour {
                case 0..<5: period = "深夜"
                case 5..<9: period = "清晨"
                case 9..<12: period = "上午"
                case 12..<14: period = "午间"
                case 14..<18: period = "午后"
                case 18..<22: period = "傍晚"
                default: period = "夜色"
                }
                if cal.isDateInToday(date) {
                    dayText = "今天"
                    detailText = "\(timeFormatter.string(from: date)) · \(period)"
                } else if cal.isDateInYesterday(date) {
                    dayText = "昨天"
                    detailText = "\(timeFormatter.string(from: date)) · \(period)"
                } else {
                    dayText = dateFormatter.string(from: date)
                    detailText = period
                }
            } else {
                dayText = "#\(idx + 1)"
                detailText = "近期聆听"
            }

            return FilmstripEntry(
                id: "\(key)-\(idx)",
                index: idx,
                track: track,
                timeLabel: dayText,
                moodPeriodLabel: detailText,
                playCount: count
            )
        }
    }

    var body: some View {
        ScrollView(showsIndicators: false) {
            LazyVStack(spacing: 22) {
                ForEach(entries) { entry in
                    let isPlaying = env.playerService.currentTrack?.id == entry.track.id
                        && env.playerService.currentTrack?.sourceId == entry.track.sourceId
                    let tiltAngle: Double = entry.index.isMultiple(of: 2) ? -3.0 : 2.8

                    HStack(alignment: .center, spacing: 14) {
                        // Left frosted timestamp rail
                        VStack(alignment: .trailing, spacing: 3) {
                            Text(entry.timeLabel)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(isPlaying ? AppTheme.accentPrimary : AppTheme.textPrimary)
                            Text(entry.moodPeriodLabel)
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(AppTheme.textSecondary)
                        }
                        .frame(width: 78, alignment: .trailing)

                        // Timeline node & vertical stem
                        ZStack {
                            Rectangle()
                                .fill(AppTheme.borderHairline.opacity(0.85))
                                .frame(width: 1.5, height: 158)
                            Circle()
                                .fill(isPlaying ? AppTheme.accentPrimary : AppTheme.surfaceRowActive)
                                .frame(width: isPlaying ? 12 : 9, height: isPlaying ? 12 : 9)
                                .overlay(
                                    Circle().strokeBorder(
                                        isPlaying ? Color.white : AppTheme.accentPrimary.opacity(0.5),
                                        lineWidth: 1.5
                                    )
                                )
                                .shadow(color: AppTheme.accentPrimary.opacity(isPlaying ? 0.5 : 0.15), radius: 6)
                        }
                        .frame(width: 16)

                        // Tilted filmstrip artwork card with sprocket holes
                        Button {
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            onPlayTrack(entry.index)
                        } label: {
                            FilmstripTrackCard(
                                track: entry.track,
                                playCount: entry.playCount,
                                isPlaying: isPlaying
                            )
                            .rotationEffect(.degrees(tiltAngle))
                        }
                        .buttonStyle(TactileScaleButtonStyle(pressedScale: 0.96))
                    }
                    .padding(.horizontal, 16)
                }
            }
            .padding(.top, 12)
            .padding(.bottom, env.playerService.currentTrack == nil ? 44 : 112)
        }
    }
}

private struct FilmstripTrackCard: View {
    let track: Track
    let playCount: Int
    let isPlaying: Bool

    var body: some View {
        let glowColor = AppTheme.deterministicShadowColor(seed: "\(track.title)-\(track.artist)")

        HStack(spacing: 8) {
            sprocketColumn

            ZStack(alignment: .bottomLeading) {
                ArtworkView(
                    url: track.artworkURL,
                    seed: "\(track.title)-\(track.artist)",
                    cornerRadius: 12,
                    iconSize: 28,
                    ambientShadow: false
                )
                .frame(height: 124)

                LinearGradient(
                    colors: [Color.clear, Color.black.opacity(0.18), Color.black.opacity(0.76)],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .frame(height: 66)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))

                VStack(alignment: .leading, spacing: 2) {
                    Text("\(track.title) · \(track.artist)")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Color.white)
                        .lineLimit(1)
                    HStack(spacing: 6) {
                        Text(playCount > 1 ? "播放 \(playCount) 次" : "近期播放")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(Color.white.opacity(0.82))
                        if isPlaying {
                            Image(systemName: "waveform")
                                .font(.caption2.bold())
                                .foregroundStyle(Color.white)
                                .symbolEffect(.variableColor.iterative)
                        }
                    }
                }
                .padding(.horizontal, 10)
                .padding(.bottom, 8)
            }
            .frame(maxWidth: .infinity)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))

            sprocketColumn
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 9)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .background(AppTheme.surfaceRow.opacity(0.65), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(isPlaying ? AppTheme.accentPrimary : AppTheme.borderHairline, lineWidth: isPlaying ? 1.5 : 0.8)
        )
        .shadow(color: glowColor.opacity(0.28), radius: 16, y: 8)
    }

    private var sprocketColumn: some View {
        VStack(spacing: 11) {
            ForEach(0..<5, id: \.self) { _ in
                RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                    .fill(AppTheme.surfaceSubtle.opacity(0.9))
                    .overlay(
                        RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                            .strokeBorder(AppTheme.borderHairline.opacity(0.6), lineWidth: 0.5)
                    )
                    .frame(width: 9, height: 12)
            }
        }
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
                    .listRowBackground(AppTheme.surfaceRow)
                }
            }
            .scrollContentBackground(.hidden)
        }
        .navigationTitle("远端曲库")
    }
}


extension View {
    func libraryWriteFeedback(_ store: LibraryStore) -> some View {
        safeAreaInset(edge: .top) {
            if let message = store.lastWriteError {
                HStack {
                    Label(message, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red)
                    Spacer()
                    Button("关闭") { store.dismissWriteError() }
                }
                .font(.footnote).padding().background(.regularMaterial)
            }
        }
    }
}
