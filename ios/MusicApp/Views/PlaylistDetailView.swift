import MusicCore
import SwiftUI

struct PlaylistDetailView: View {
    @Environment(AppEnvironment.self) private var env
    let playlistId: String

    @State private var showRenameAlert = false
    @State private var renameText = ""

    private var playlist: UserPlaylistRecord? {
        env.libraryStore.playlists.first { $0.playlistId == playlistId }
    }

    var body: some View {
        let tracks = playlist?.decodedTracks() ?? []
        List {
            if !tracks.isEmpty {
                Button {
                    env.playerService.play(tracks: tracks, startIndex: 0)
                } label: {
                    Label("播放全部（\(tracks.count) 首）", systemImage: "play.fill")
                }
            }

            if tracks.isEmpty {
                ContentUnavailableView(
                    "歌单为空",
                    systemImage: "music.note.list",
                    description: Text("在搜索页可将歌曲加入此歌单")
                )
                .listRowBackground(Color.clear)
            } else {
                ForEach(Array(tracks.enumerated()), id: \.element.id) { idx, track in
                    Button {
                        env.playerService.play(tracks: tracks, startIndex: idx)
                    } label: {
                        TrackRowContent(track: track)
                    }
                    .buttonStyle(.plain)
                }
                .onDelete { offsets in
                    for idx in offsets.sorted(by: >) {
                        env.libraryStore.removeTrack(at: idx, fromPlaylist: playlistId)
                    }
                }
            }
        }
        .contentMargins(.bottom, env.playerService.currentTrack == nil ? 0 : 72, for: .scrollContent)
        .navigationTitle(playlist?.name ?? "歌单")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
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
    }
}
