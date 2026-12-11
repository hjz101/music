import MusicCore
import SwiftUI

struct QueueSheet: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let player = env.playerService
        NavigationStack {
            ZStack {
                PastelMeshBackground(artworkURL: player.currentTrack?.artworkURL)
                List {
                    ForEach(Array(player.queue.enumerated()), id: \.offset) { idx, track in
                        Button {
                            player.playTrackAt(index: idx)
                        } label: {
                            TrackRowContent(
                                track: track,
                                isPlaying: player.currentIndex == idx,
                                isDownloaded: env.downloadManager.isDownloaded(track)
                            )
                        }
                        .buttonStyle(.plain)
                        .listRowBackground(player.currentIndex == idx ? AppTheme.surfaceRowActive : AppTheme.surfaceRow)
                    }
                    .onDelete { offsets in
                        for idx in offsets.sorted(by: >) {
                            player.removeFromQueue(at: idx)
                        }
                    }
                }
                .scrollContentBackground(.hidden)
            }
            .navigationTitle("播放队列（\(player.queue.count)）")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
        }
    }
}
