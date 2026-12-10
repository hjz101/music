import MusicCore
import SwiftUI

struct LibraryView: View {
    @Environment(AppEnvironment.self) private var env
    @State private var showCreatePlaylist = false
    @State private var newPlaylistName = ""

    var body: some View {
        NavigationStack {
            List {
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
                        ForEach(Array(env.libraryStore.favorites.enumerated()), id: \.element.id) { idx, track in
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

                Section {
                    if env.libraryStore.playlists.isEmpty {
                        Text("点击右上角 + 创建歌单")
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
                } header: {
                    Text("自建歌单")
                }
            }
            .contentMargins(.bottom, env.playerService.currentTrack == nil ? 0 : 72, for: .scrollContent)
            .navigationTitle("曲库")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        newPlaylistName = ""
                        showCreatePlaylist = true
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
