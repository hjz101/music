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
        ZStack {
            AuroraBackground(artworkURL: tracks.first?.artworkURL, artworkIntensity: 0.30)
            List {
                if !tracks.isEmpty {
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
                }

                if tracks.isEmpty {
                    ContentUnavailableView(
                        "歌单为空",
                        systemImage: "music.note.list",
                        description: Text("在搜索页可将歌曲加入此歌单")
                    )
                    .listRowBackground(Color.clear)
                } else {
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
                    }
                    .onDelete { offsets in
                        for idx in offsets.sorted(by: >) {
                            env.libraryStore.removeTrack(at: idx, fromPlaylist: playlistId)
                        }
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .contentMargins(.bottom, env.playerService.currentTrack == nil ? 24 : 92, for: .scrollContent)
        }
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
