import MusicCore
import SwiftUI

struct PlaylistDetailView: View {
    @Environment(AppEnvironment.self) private var env
    let playlistId: String

    @State private var showRenameAlert = false
    @State private var renameText = ""
    @State private var sortOption: TrackSortOption = .defaultOrder
    @State private var filterQuery = ""
    @State private var isSelecting = false
    @State private var selectedKeys: Set<String> = []
    @State private var showBatchPlaylistSheet = false

    private var playlist: UserPlaylistRecord? {
        env.libraryStore.playlists.first { $0.playlistId == playlistId }
    }

    private func trackKey(_ track: Track) -> String {
        "\(track.sourceId)::\(track.id)"
    }

    var body: some View {
        let rawTracks = playlist?.decodedTracks() ?? []
        let tracks = sortOption.apply(to: rawTracks, query: filterQuery)
        let visibleKeys = Set(tracks.map(trackKey))
        let allVisibleSelected = !visibleKeys.isEmpty && visibleKeys.isSubset(of: selectedKeys)
        let selectedTracks = tracks.filter { selectedKeys.contains(trackKey($0)) }

        ZStack {
            PastelMeshBackground(artworkURL: rawTracks.first?.artworkURL, artworkOpacity: 0.22)
            List {
                if !tracks.isEmpty && !isSelecting {
                    Button {
                        env.playerService.play(tracks: tracks, startIndex: 0)
                    } label: {
                        HStack {
                            Image(systemName: "play.fill")
                            Text("播放全部（\(tracks.count) 首）")
                                .font(.subheadline.weight(.semibold))
                        }
                        .foregroundStyle(AppTheme.accentInkForeground)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .background(AppTheme.accentInk, in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .listRowBackground(Color.clear)
                }

                if isSelecting && !tracks.isEmpty {
                    Section {
                        HStack(spacing: 10) {
                            Button(allVisibleSelected ? "取消全选" : "全选") {
                                if allVisibleSelected {
                                    selectedKeys.subtract(visibleKeys)
                                } else {
                                    selectedKeys.formUnion(visibleKeys)
                                }
                            }
                            .font(.caption.weight(.semibold))

                            Spacer()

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
                                env.libraryStore.removeTracks(keys: keysToRemove, fromPlaylist: playlistId)
                                selectedKeys.subtract(keysToRemove)
                                isSelecting = false
                            }
                            .font(.caption.weight(.semibold))
                            .disabled(selectedTracks.isEmpty)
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
                    ForEach(tracks, id: \.self) { track in
                        let key = trackKey(track)
                        Button {
                            if isSelecting {
                                if selectedKeys.contains(key) {
                                    selectedKeys.remove(key)
                                } else {
                                    selectedKeys.insert(key)
                                }
                            } else if let idx = tracks.firstIndex(where: { trackKey($0) == key }) {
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
                        .swipeActions {
                            Button("移除", role: .destructive) {
                                env.libraryStore.removeTracks(keys: [key], fromPlaylist: playlistId)
                            }
                        }
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .contentMargins(.bottom, env.playerService.currentTrack == nil ? 24 : 92, for: .scrollContent)
        }
        .navigationTitle(playlist?.name ?? "歌单")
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

                if !rawTracks.isEmpty {
                    Button(isSelecting ? "完成" : "管理") {
                        isSelecting.toggle()
                        if !isSelecting { selectedKeys.removeAll() }
                    }
                }

                Button("重命名") {
                    renameText = playlist?.name ?? ""
                    showRenameAlert = true
                }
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
}
