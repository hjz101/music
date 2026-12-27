import MusicCore
import SwiftUI

struct QueueSheet: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.dismiss) private var dismiss
    @State private var editMode: EditMode = .inactive
    @State private var isSelecting = false
    @State private var selectedIds: Set<UUID> = []
    @State private var showBatchPlaylistSheet = false
    @State private var searchQuery = ""
    @State private var noticeMessage: String?
    @State private var showSavePlaylistAlert = false
    @State private var savePlaylistName = ""

    var body: some View {
        let player = env.playerService
        let allItems: [(id: UUID, index: Int, track: Track)] = player.queue.enumerated().map { idx, track in
            let entryId = player.queueEntryIds.indices.contains(idx) ? player.queueEntryIds[idx] : UUID()
            return (id: entryId, index: idx, track: track)
        }
        let trimmed = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        let isFiltering = !trimmed.isEmpty
        let visibleItems = isFiltering
            ? allItems.filter { entry in
                entry.track.title.localizedCaseInsensitiveContains(trimmed)
                    || entry.track.artist.localizedCaseInsensitiveContains(trimmed)
                    || (entry.track.album?.localizedCaseInsensitiveContains(trimmed) ?? false)
            }
            : allItems
        let visibleIds = isSelecting ? Set(visibleItems.map(\.id)) : []
        let allVisibleSelected = !visibleIds.isEmpty && visibleIds.isSubset(of: selectedIds)
        let selectedEntries = selectedIds.isEmpty ? [] : visibleItems.filter { selectedIds.contains($0.id) }
        let selectedTracks = selectedEntries.map(\.track)

        NavigationStack {
            ZStack {
                PastelMeshBackground(artworkURL: player.currentTrack?.artworkURL)
                if player.queue.isEmpty {
                    ContentUnavailableView(
                        "播放队列为空",
                        systemImage: "music.note.list",
                        description: Text("播放任意歌曲后可在此拖拽调整顺序")
                    )
                } else {
                    List {
                        if let noticeMessage {
                            Section {
                                HStack {
                                    Text(noticeMessage)
                                        .font(.caption.weight(.medium))
                                        .foregroundStyle(AppTheme.accentPrimary)
                                    Spacer()
                                    Button("知道了") { self.noticeMessage = nil }
                                        .font(.caption.weight(.semibold))
                                }
                                .listRowBackground(AppTheme.surfaceRowActive)
                            }
                        }

                        if isSelecting && !visibleItems.isEmpty {
                            Section {
                                ScrollView(.horizontal, showsIndicators: false) {
                                    HStack(spacing: 12) {
                                        Button(allVisibleSelected ? "取消全选" : "全选(\(visibleItems.count))") {
                                            if allVisibleSelected {
                                                selectedIds.subtract(visibleIds)
                                            } else {
                                                selectedIds.formUnion(visibleIds)
                                            }
                                        }
                                        .font(.caption.weight(.semibold))

                                        Button("收藏") {
                                            for track in selectedTracks where !env.libraryStore.isFavorite(track) {
                                                env.toggleFavorite(track)
                                            }
                                            noticeMessage = "已收藏所选 \(selectedTracks.count) 首歌曲"
                                            isSelecting = false
                                            selectedIds.removeAll()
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
                                            noticeMessage = "已加入下载队列（\(selectedTracks.count) 首）"
                                            isSelecting = false
                                            selectedIds.removeAll()
                                        }
                                        .font(.caption.weight(.semibold))
                                        .disabled(selectedTracks.allSatisfy { $0.sourceKind == .local })

                                        Button("移出队列", role: .destructive) {
                                            let indices = selectedEntries.map(\.index).sorted(by: >)
                                            for idx in indices {
                                                player.removeFromQueue(at: idx)
                                            }
                                            selectedIds.removeAll()
                                            isSelecting = false
                                        }
                                        .font(.caption.weight(.semibold))
                                        .disabled(selectedEntries.isEmpty)
                                    }
                                    .padding(.vertical, 2)
                                }
                                .listRowBackground(AppTheme.surfaceRowActive)
                            }
                        }

                        if visibleItems.isEmpty {
                            ContentUnavailableView(
                                "队列中无匹配歌曲",
                                systemImage: "magnifyingglass",
                                description: Text("请尝试其他歌名、歌手或专辑关键词")
                            )
                            .listRowBackground(Color.clear)
                        } else if isFiltering || isSelecting {
                            ForEach(visibleItems, id: \.id) { entry in
                                queueRow(entry: entry, player: player)
                                    .swipeActions {
                                        if !isSelecting {
                                            Button("移除", role: .destructive) {
                                                player.removeFromQueue(at: entry.index)
                                            }
                                        }
                                    }
                            }
                        } else {
                            ForEach(visibleItems, id: \.id) { entry in
                                queueRow(entry: entry, player: player)
                            }
                            .onMove { source, destination in
                                player.moveQueueItem(fromOffsets: source, toOffset: destination)
                            }
                            .onDelete { offsets in
                                for idx in offsets.sorted(by: >) {
                                    player.removeFromQueue(at: idx)
                                }
                            }
                        }
                    }
                    .scrollContentBackground(.hidden)
                    .environment(\.editMode, isFiltering ? .constant(.inactive) : $editMode)
                }
            }
            .libraryWriteFeedback(env.libraryStore)
            .navigationTitle("播放队列（\(player.queue.count)）")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $searchQuery, prompt: "搜索队列歌名、歌手或专辑")
            .onChange(of: isFiltering) { _, filtering in
                if filtering && editMode.isEditing {
                    editMode = .inactive
                }
            }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    if !player.queue.isEmpty {
                        HStack(spacing: 12) {
                            if !isFiltering && !isSelecting {
                                Button(editMode.isEditing ? "完成排序" : "排序") {
                                    withAnimation {
                                        editMode = editMode.isEditing ? .inactive : .active
                                    }
                                }
                            }
                            if !editMode.isEditing {
                                Button(isSelecting ? "取消多选" : "多选") {
                                    withAnimation {
                                        isSelecting.toggle()
                                        if !isSelecting { selectedIds.removeAll() }
                                    }
                                }
                            }
                        }
                    }
                }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    if !player.queue.isEmpty && !editMode.isEditing {
                        Menu {
                            Button {
                                savePlaylistName = defaultQueuePlaylistName()
                                showSavePlaylistAlert = true
                            } label: {
                                Label("存为新歌单", systemImage: "text.badge.plus")
                            }
                            if player.queue.count > 1 {
                                Button {
                                    let shuffled = player.shuffleRemainingQueue()
                                    noticeMessage = shuffled > 0 ? "已打乱后续 \(shuffled) 首待播歌曲" : "当前已是最后一首，无需打乱"
                                } label: {
                                    Label("打乱剩余队列", systemImage: "shuffle")
                                }
                                Button {
                                    let removed = player.deduplicateQueue { track in
                                        env.downloadManager.isDownloaded(track) ? 30 : 0
                                    }
                                    noticeMessage = removed > 0 ? "已智能去重，移除 \(removed) 首重复歌曲" : "队列中没有重复歌曲"
                                } label: {
                                    Label("智能去重（择优保留）", systemImage: "sparkles")
                                }
                            }
                            Button("清空队列", role: .destructive) {
                                player.clearQueue()
                            }
                        } label: {
                            Image(systemName: "ellipsis.circle")
                        }
                    }
                    Button("关闭") { dismiss() }
                }
            }
            .alert("当前队列存为歌单", isPresented: $showSavePlaylistAlert) {
                TextField("歌单名称", text: $savePlaylistName)
                Button("取消", role: .cancel) {}
                Button("保存") {
                    let tracks = player.queue
                    guard !tracks.isEmpty else { return }
                    let trimmedName = savePlaylistName.trimmingCharacters(in: .whitespacesAndNewlines)
                    let finalName = trimmedName.isEmpty ? defaultQueuePlaylistName() : trimmedName
                    guard let created = env.libraryStore.importPlaylist(name: finalName, tracks: tracks) else { return }
                    noticeMessage = "已保存为歌单「\(created.name)」（\(created.decodedTracks().count) 首）"
                }
            }
            .sheet(isPresented: $showBatchPlaylistSheet, onDismiss: {
                isSelecting = false
                selectedIds.removeAll()
            }) {
                BatchAddToPlaylistSheet(tracks: selectedTracks)
                    .environment(env)
                    .preferredColorScheme(env.appearanceMode.colorScheme)
            }
        }
    }

    private func defaultQueuePlaylistName() -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "MM-dd HH:mm"
        return "队列歌单 \(formatter.string(from: Date()))"
    }

    private func queueRow(entry: (id: UUID, index: Int, track: Track), player: AudioPlayerService) -> some View {
        let isSelected = selectedIds.contains(entry.id)
        return Button {
            if isSelecting {
                if isSelected {
                    selectedIds.remove(entry.id)
                } else {
                    selectedIds.insert(entry.id)
                }
            } else {
                player.playTrackAt(index: entry.index)
            }
        } label: {
            HStack(spacing: 10) {
                if isSelecting {
                    Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                        .font(.title3)
                        .foregroundStyle(isSelected ? AppTheme.accentPrimary : AppTheme.textTertiary)
                }
                TrackRowContent(
                    track: entry.track,
                    isPlaying: player.currentIndex == entry.index,
                    isDownloaded: env.downloadManager.isDownloaded(entry.track)
                )
            }
        }
        .buttonStyle(.plain)
        .listRowBackground(player.currentIndex == entry.index ? AppTheme.surfaceRowActive : AppTheme.surfaceRow)
    }
}
