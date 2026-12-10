import MusicCore
import SwiftUI

struct LibraryView: View {
    @Environment(AppEnvironment.self) private var env
    @State private var showCreatePlaylist = false
    @State private var showImportPlaylist = false
    @State private var newPlaylistName = ""

    private var downloadedTracks: [Track] {
        env.downloadManager.downloadedRecords.compactMap { $0.decodedTrack() }
    }

    var body: some View {
        NavigationStack {
            List {
                Section("本地与远端曲库") {
                    NavigationLink {
                        LocalLibraryView()
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "folder.fill.badge.plus")
                                .foregroundStyle(.tint)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("本地音乐")
                                    .font(.body)
                                let folderTrackCount = env.localLibraryManager.folderTracksById.values.reduce(0) { $0 + $1.count }
                                let totalLocal = env.localLibraryManager.singleTracks.count + folderTrackCount
                                Text("\(totalLocal) 首音频 · \(env.localLibraryManager.folders.count) 个文件夹")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }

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
                                    .foregroundStyle(.tint)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(source.name)
                                        .font(.body)
                                    Text(source.kind.displayName)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                }

                if !env.downloadManager.activeTasks.isEmpty {
                    Section("正在下载") {
                        ForEach(env.downloadManager.activeTasks) { item in
                            HStack(spacing: 10) {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(item.track.title)
                                        .font(.subheadline)
                                        .lineLimit(1)
                                    downloadStatusView(item.status)
                                }
                                Spacer()
                                switch item.status {
                                case .downloading, .queued:
                                    Button {
                                        env.downloadManager.pause(trackKey: item.id)
                                    } label: {
                                        Image(systemName: "pause.circle")
                                    }
                                    .buttonStyle(.borderless)
                                case .paused, .failed:
                                    Button {
                                        env.downloadManager.resume(trackKey: item.id)
                                    } label: {
                                        Image(systemName: "play.circle")
                                    }
                                    .buttonStyle(.borderless)
                                case .completed:
                                    Image(systemName: "checkmark.circle.fill")
                                        .foregroundStyle(.green)
                                }
                                Button(role: .destructive) {
                                    env.downloadManager.cancel(trackKey: item.id)
                                } label: {
                                    Image(systemName: "xmark.circle")
                                }
                                .buttonStyle(.borderless)
                            }
                        }
                    }
                }

                Section("已下载（离线）") {
                    if downloadedTracks.isEmpty {
                        Text("暂无离线歌曲（在搜索页长按或播放页点下载）")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    } else {
                        Button {
                            env.playerService.play(tracks: downloadedTracks, startIndex: 0)
                        } label: {
                            Label("播放全部离线（\(downloadedTracks.count) 首）", systemImage: "arrow.down.circle.fill")
                        }
                        ForEach(Array(downloadedTracks.enumerated()), id: \.offset) { idx, track in
                            Button {
                                env.playerService.play(tracks: downloadedTracks, startIndex: idx)
                            } label: {
                                TrackRowContent(track: track)
                            }
                            .buttonStyle(.plain)
                            .swipeActions {
                                Button("删除离线", role: .destructive) {
                                    try? env.downloadManager.deleteDownload(trackKey: DownloadManager.trackKey(track))
                                }
                            }
                        }
                    }
                }

                Section("收藏") {
                    if env.libraryStore.favorites.isEmpty {
                        ContentUnavailableView(
                            "暂无收藏歌曲",
                            systemImage: "heart",
                            description: Text("在搜索结果或播放页点亮红心即可收藏")
                        )
                        .listRowBackground(Color.clear)
                    } else {
                        Button {
                            env.playerService.play(tracks: env.libraryStore.favorites, startIndex: 0)
                        } label: {
                            Label("播放全部收藏（\(env.libraryStore.favorites.count) 首）", systemImage: "play.fill")
                        }
                        ForEach(Array(env.libraryStore.favorites.enumerated()), id: \.offset) { idx, track in
                            Button {
                                env.playerService.play(tracks: env.libraryStore.favorites, startIndex: idx)
                            } label: {
                                TrackRowContent(track: track)
                            }
                            .buttonStyle(.plain)
                            .swipeActions {
                                Button("取消收藏", role: .destructive) {
                                    env.libraryStore.toggleFavorite(track)
                                }
                            }
                        }
                    }
                }

                Section("自建与导入歌单") {
                    if env.libraryStore.playlists.isEmpty {
                        Text("点击右上角 + 创建或从链接导入歌单")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(env.libraryStore.playlists, id: \.playlistId) { playlist in
                            NavigationLink {
                                PlaylistDetailView(playlistId: playlist.playlistId)
                            } label: {
                                HStack {
                                    Image(systemName: "music.note.list")
                                        .foregroundStyle(.tint)
                                    VStack(alignment: .leading) {
                                        Text(playlist.name)
                                            .font(.body)
                                        Text("\(playlist.decodedTracks().count) 首")
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                }
                            }
                        }
                        .onDelete { offsets in
                            for idx in offsets {
                                let playlist = env.libraryStore.playlists[idx]
                                env.libraryStore.deletePlaylist(id: playlist.playlistId)
                            }
                        }
                    }
                }
            }
            .contentMargins(.bottom, env.playerService.currentTrack == nil ? 0 : 72, for: .scrollContent)
            .navigationTitle("曲库")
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
                    } label: {
                        Image(systemName: "plus")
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
            }
        }
    }

    @ViewBuilder
    private func downloadStatusView(_ status: DownloadTaskStatus) -> some View {
        switch status {
        case .queued:
            Text("排队中...")
                .font(.caption2)
                .foregroundStyle(.secondary)
        case .downloading(let progress):
            ProgressView(value: progress)
                .progressViewStyle(.linear)
        case .paused:
            Text("已暂停")
                .font(.caption2)
                .foregroundStyle(.orange)
        case .completed:
            Text("已完成")
                .font(.caption2)
                .foregroundStyle(.green)
        case .failed(let msg):
            Text(msg)
                .font(.caption2)
                .foregroundStyle(.red)
                .lineLimit(2)
        }
    }
}

struct TrackRowContent: View {
    let track: Track

    var body: some View {
        HStack(spacing: 12) {
            AsyncImage(url: track.artworkURL) { phase in
                if let image = phase.image {
                    image.resizable().scaledToFill()
                } else {
                    ZStack {
                        RoundedRectangle(cornerRadius: 8)
                            .fill(Color.secondary.opacity(0.15))
                        Image(systemName: "music.note")
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .frame(width: 44, height: 44)
            .clipShape(RoundedRectangle(cornerRadius: 8))

            VStack(alignment: .leading, spacing: 2) {
                Text(track.title)
                    .font(.body)
                    .lineLimit(1)
                HStack(spacing: 6) {
                    if let platform = track.platformCode {
                        Text(platform.code.uppercased())
                            .font(.caption2.bold())
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(Color.accentColor.opacity(0.15))
                            .clipShape(Capsule())
                    }
                    Text(track.album.map { "\(track.artist) · \($0)" } ?? track.artist)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 0)
        }
        .contentShape(Rectangle())
    }
}
