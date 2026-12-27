import MusicCore
import PhotosUI
import SwiftUI

struct PlaylistDetailView: View {
    @Environment(AppEnvironment.self) private var env
    let playlistId: String

    @State private var showRenameAlert = false
    @State private var renameText = ""
    @State private var sortOption: TrackSortOption = .defaultOrder
    @State private var filterQuery = ""
    @State private var isSelecting = false
    @State private var reorderMode: EditMode = .inactive
    @State private var selectedKeys: Set<String> = []
    @State private var showBatchPlaylistSheet = false
    @State private var selectedPhotoItem: PhotosPickerItem?
    @State private var showPhotoPicker = false
    @State private var noticeMessage: String?
    @State private var exportedM3UURL: URL?
    @State private var showHealthMigration = false
    @State private var showOfflineBundleExport = false
    @State private var isSyncingOpenSubsonic = false

    private var playlist: UserPlaylistRecord? {
        env.libraryStore.playlists.first { $0.playlistId == playlistId }
    }

    private func trackKey(_ track: Track) -> String {
        "\(track.sourceId)::\(track.id)"
    }

    var body: some View {
        let rawTracks = playlist?.decodedTracks() ?? []
        let tracks = sortOption.apply(to: rawTracks, query: filterQuery)
        let canDragReorder = sortOption == .defaultOrder && filterQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !isSelecting
        let visibleKeys = isSelecting ? Set(tracks.map(trackKey)) : []
        let allVisibleSelected = !visibleKeys.isEmpty && visibleKeys.isSubset(of: selectedKeys)
        let selectedTracks = selectedKeys.isEmpty ? [] : tracks.filter { selectedKeys.contains(trackKey($0)) }
        let customCoverURL = env.playlistCoverStore.coverURL(for: playlistId)
        let coverURL = customCoverURL ?? rawTracks.first?.artworkURL

        ZStack {
            PastelMeshBackground(artworkURL: coverURL, artworkOpacity: 0.22)
            List {
                Section {
                    HStack(spacing: 14) {
                        ArtworkView(
                            url: coverURL,
                            seed: playlist?.name ?? playlistId,
                            cornerRadius: 18,
                            icon: "music.note.list",
                            iconSize: 30,
                            ambientShadow: true
                        )
                        .frame(width: 74, height: 74)

                        VStack(alignment: .leading, spacing: 6) {
                            Text(playlist?.name ?? "歌单")
                                .font(.headline)
                                .foregroundStyle(AppTheme.textPrimary)
                                .lineLimit(1)
                            Text("\(rawTracks.count) 首歌曲")
                                .font(.caption)
                                .foregroundStyle(AppTheme.textSecondary)

                            if !tracks.isEmpty && !isSelecting {
                                Button {
                                    env.playerService.play(tracks: tracks, startIndex: 0)
                                } label: {
                                    Label("播放全部", systemImage: "play.fill")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(AppTheme.accentInkForeground)
                                        .padding(.horizontal, 14)
                                        .padding(.vertical, 7)
                                        .background(AppTheme.accentInk, in: Capsule())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        Spacer()
                    }
                    .padding(.vertical, 4)
                    .listRowBackground(AppTheme.surfaceRow)
                }

                if let exportedM3UURL {
                    Section {
                        ShareLink(item: exportedM3UURL) {
                            Label("分享 / 保存 M3U8（\(exportedM3UURL.lastPathComponent)）", systemImage: "square.and.arrow.up")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(AppTheme.accentPrimary)
                        }
                        .listRowBackground(AppTheme.surfaceRowActive)
                    }
                }

                if let noticeMessage {
                    Section {
                        HStack {
                            Text(noticeMessage)
                                .font(.footnote)
                                .foregroundStyle(AppTheme.accentPrimary)
                            Spacer()
                            Button("知道了") { self.noticeMessage = nil }
                                .font(.caption.weight(.semibold))
                        }
                        .listRowBackground(AppTheme.surfaceRowActive)
                    }
                }

                if isSelecting && !tracks.isEmpty {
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
                                    noticeMessage = "已将 \(selectedTracks.count) 首加入下一首播放"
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

                                Button("移除", role: .destructive) {
                                    let keysToRemove = Set(selectedTracks.map(trackKey))
                                    guard env.libraryStore.removeTracks(keys: keysToRemove, fromPlaylist: playlistId) else { return }
                                    selectedKeys.subtract(keysToRemove)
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

                if tracks.isEmpty {
                    ContentUnavailableView(
                        rawTracks.isEmpty ? "歌单为空" : "无匹配歌曲",
                        systemImage: "music.note.list",
                        description: Text(rawTracks.isEmpty ? "在搜索页可将歌曲加入此歌单" : "请尝试调整筛选关键词")
                    )
                    .listRowBackground(Color.clear)
                } else {
                    ForEach(tracks.enumerated(), id: \.offset) { idx, track in
                        let key = trackKey(track)
                        Button {
                            if isSelecting {
                                if selectedKeys.contains(key) {
                                    selectedKeys.remove(key)
                                } else {
                                    selectedKeys.insert(key)
                                }
                            } else {
                                env.playerService.play(tracks: tracks, startIndex: idx)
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
                            if !isSelecting && !reorderMode.isEditing {
                                Button {
                                    env.playerService.enqueueNext(track)
                                    noticeMessage = "已插播「\(track.title)」到下一首"
                                } label: {
                                    Label("下一首", systemImage: "text.insert")
                                }
                                .tint(AppTheme.accentPrimary)
                            }
                        }
                        .swipeActions {
                            Button("移除", role: .destructive) {
                                if canDragReorder {
                                    env.libraryStore.removeTrack(at: idx, fromPlaylist: playlistId)
                                } else {
                                    env.libraryStore.removeTracks(keys: [key], fromPlaylist: playlistId)
                                }
                            }
                        }
                        .contextMenu {
                            Button {
                                env.playerService.enqueueNext(track)
                            } label: {
                                Label("下一首播放", systemImage: "text.insert")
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
                    .onMove { source, destination in
                        guard canDragReorder else { return }
                        env.libraryStore.moveTracks(fromOffsets: source, toOffset: destination, inPlaylist: playlistId)
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .environment(\.editMode, canDragReorder ? $reorderMode : .constant(.inactive))
            .contentMargins(.bottom, env.playerService.currentTrack == nil ? 24 : 92, for: .scrollContent)
        }
        .onChange(of: canDragReorder) { _, allowed in
            if !allowed && reorderMode.isEditing {
                reorderMode = .inactive
            }
        }
        .onChange(of: rawTracks.count) { _, count in
            if count <= 1 && reorderMode.isEditing {
                reorderMode = .inactive
            }
        }
        .libraryWriteFeedback(env.libraryStore)
        .navigationTitle(playlist?.name ?? "歌单")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $filterQuery, prompt: "筛选歌名、歌手或专辑")
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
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

                if reorderMode.isEditing {
                    Button("完成排序") {
                        withAnimation { reorderMode = .inactive }
                    }
                } else if !rawTracks.isEmpty {
                    Button(isSelecting ? "完成" : "管理") {
                        isSelecting.toggle()
                        if !isSelecting { selectedKeys.removeAll() }
                    }
                }

                Menu {
                    if rawTracks.count > 1 {
                        Button {
                            sortOption = .defaultOrder
                            filterQuery = ""
                            isSelecting = false
                            selectedKeys.removeAll()
                            withAnimation { reorderMode = .active }
                        } label: {
                            Label("拖拽排序", systemImage: "arrow.up.arrow.down.circle")
                        }
                    }
                    if rawTracks.contains(where: { $0.sourceKind != .local }) {
                        Button {
                            let remote = rawTracks.filter { $0.sourceKind != .local }
                            for t in remote {
                                env.downloadManager.enqueue(track: t, preferredQuality: env.playerService.preferredQuality)
                            }
                            noticeMessage = "已将 \(remote.count) 首曲目加入离线下载队列"
                        } label: {
                            Label("批量下载全部", systemImage: "arrow.down.circle")
                        }
                    }
                    Button {
                        showPhotoPicker = true
                    } label: {
                        Label("自定义封面", systemImage: "photo")
                    }
                    if customCoverURL != nil {
                        Button("恢复默认封面", role: .destructive) {
                            env.playlistCoverStore.removeCover(for: playlistId)
                            noticeMessage = "已恢复默认封面"
                        }
                    }
                    if rawTracks.count > 1 {
                        Button {
                            let removed = env.libraryStore.deduplicatePlaylist(id: playlistId)
                            guard env.libraryStore.lastWriteError == nil else { return }
                            noticeMessage = removed > 0 ? "已一键去重，移除 \(removed) 首重复曲目" : "未发现重复曲目"
                        } label: {
                            Label("一键去重", systemImage: "sparkles")
                        }
                    }
                    if !rawTracks.isEmpty {
                        let openSubsonicSourceIds = Array(Set(rawTracks.filter { $0.sourceKind == .opensubsonic }.map(\.sourceId)))
                        if let playlist, !openSubsonicSourceIds.isEmpty {
                            Button {
                                guard !isSyncingOpenSubsonic else { return }
                                isSyncingOpenSubsonic = true
                                Task {
                                    defer { isSyncingOpenSubsonic = false }
                                    var totalSynced = 0
                                    var errors: [String] = []
                                    for sid in openSubsonicSourceIds {
                                        do {
                                            totalSynced += try await env.pushPlaylistToOpenSubsonic(playlist, sourceId: sid)
                                        } catch {
                                            errors.append(LogRedactor.redact(error.localizedDescription))
                                        }
                                    }
                                    if errors.isEmpty {
                                        noticeMessage = totalSynced > 0
                                            ? "已同步 \(totalSynced) 首曲目到 OpenSubsonic 歌单「\(playlist.name)」"
                                            : "OpenSubsonic 歌单「\(playlist.name)」已是最新"
                                    } else if totalSynced > 0 {
                                        noticeMessage = "已同步 \(totalSynced) 首，部分服务器失败：\(errors.joined(separator: "；"))"
                                    } else {
                                        noticeMessage = "同步到 OpenSubsonic 失败：\(errors.joined(separator: "；"))"
                                    }
                                }
                            } label: {
                                Label(
                                    isSyncingOpenSubsonic ? "正在同步 OpenSubsonic..." : "同步到 OpenSubsonic 歌单",
                                    systemImage: "icloud.and.arrow.up"
                                )
                            }
                            .disabled(isSyncingOpenSubsonic)
                        }
                        let autoOffline = env.playlistOfflineSyncStore.isAutoOfflineEnabled(for: playlistId)
                        Button {
                            let next = !autoOffline
                            env.playlistOfflineSyncStore.setAutoOffline(next, for: playlistId)
                            let count = env.syncAutoOfflinePlaylists()
                            if next {
                                noticeMessage = count > 0
                                    ? "已开启 Wi-Fi 自动离线保活，正在缓存 \(count) 首缺失曲目"
                                    : (!env.networkMonitor.isUnmeteredWiFi ? "已开启，回到前台并连接非计费 Wi-Fi 后自动缓存" : "已开启 Wi-Fi 自动离线，暂无新增下载任务")
                            } else {
                                noticeMessage = "已关闭此歌单的 Wi-Fi 自动离线保活"
                            }
                        } label: {
                            Label(
                                autoOffline ? "关闭 Wi-Fi 自动离线保活" : "开启 Wi-Fi 自动离线保活",
                                systemImage: autoOffline ? "checkmark.icloud.fill" : "icloud.and.arrow.down"
                            )
                        }
                        Button {
                            showHealthMigration = true
                        } label: {
                            Label("检测失效并跨源换源", systemImage: "arrow.triangle.2.circlepath")
                        }
                        Button {
                            exportM3U8(name: playlist?.name ?? "歌单", tracks: rawTracks)
                        } label: {
                            Label("导出 M3U8 歌单", systemImage: "square.and.arrow.up")
                        }
                        Button {
                            showOfflineBundleExport = true
                        } label: {
                            Label("导出离线 ZIP 音乐包", systemImage: "shippingbox")
                        }
                    }
                    Button {
                        renameText = playlist?.name ?? ""
                        showRenameAlert = true
                    } label: {
                        Label("重命名歌单", systemImage: "pencil")
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
            }
        }
        .photosPicker(isPresented: $showPhotoPicker, selection: $selectedPhotoItem, matching: .images)
        .sheet(isPresented: $showHealthMigration) {
            PlaylistHealthMigrationSheet(playlistId: playlistId)
                .environment(env)
                .preferredColorScheme(env.appearanceMode.colorScheme)
        }
        .sheet(isPresented: $showOfflineBundleExport) {
            OfflineBundleExportSheet(playlistName: playlist?.name ?? "歌单", tracks: rawTracks)
                .environment(env)
                .preferredColorScheme(env.appearanceMode.colorScheme)
        }
        .onAppear {
            env.syncAutoOfflinePlaylists()
        }
        .onChange(of: selectedPhotoItem) { _, item in
            guard let item else { return }
            Task {
                do {
                    guard let data = try await item.loadTransferable(type: Data.self) else {
                        noticeMessage = "无法读取所选图片"
                        selectedPhotoItem = nil
                        return
                    }
                    _ = try env.playlistCoverStore.saveCover(imageData: data, for: playlistId)
                    noticeMessage = "已更新歌单封面"
                } catch {
                    noticeMessage = "保存封面失败：\(LogRedactor.redact(error.localizedDescription))"
                }
                selectedPhotoItem = nil
            }
        }
        .alert("重命名歌单", isPresented: $showRenameAlert) {
            TextField("新名称", text: $renameText)
            Button("取消", role: .cancel) {}
            Button("保存") {
                env.libraryStore.renamePlaylist(id: playlistId, to: renameText)
            }
        }
        .sheet(isPresented: $showBatchPlaylistSheet) {
            BatchAddToPlaylistSheet(tracks: selectedTracks)
                .environment(env)
                .preferredColorScheme(env.appearanceMode.colorScheme)
        }
    }

    private func exportM3U8(name: String, tracks: [Track]) {
        let content = M3UPlaylistCodec.export(name: name, tracks: tracks)
        let safe = name.replacingOccurrences(of: "/", with: "_").trimmingCharacters(in: .whitespacesAndNewlines)
        let fileName = (safe.isEmpty ? "playlist" : safe) + ".m3u8"
        let dest = FileManager.default.temporaryDirectory.appendingPathComponent(fileName)
        do {
            try content.write(to: dest, atomically: true, encoding: .utf8)
            exportedM3UURL = dest
            noticeMessage = "已生成 M3U8 文件，点击上方链接保存或分享。"
        } catch {
            noticeMessage = "导出 M3U8 失败：\(LogRedactor.redact(error.localizedDescription))"
        }
    }
}
