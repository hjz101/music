import MusicCore
import SwiftUI

struct QueueSheet: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.dismiss) private var dismiss
    @State private var editMode: EditMode = .inactive

    var body: some View {
        let player = env.playerService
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
                        .onMove { source, destination in
                            player.moveQueueItem(fromOffsets: source, toOffset: destination)
                        }
                        .onDelete { offsets in
                            for idx in offsets.sorted(by: >) {
                                player.removeFromQueue(at: idx)
                            }
                        }
                    }
                    .scrollContentBackground(.hidden)
                    .environment(\.editMode, $editMode)
                }
            }
            .navigationTitle("播放队列（\(player.queue.count)）")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    if !player.queue.isEmpty {
                        Button(editMode.isEditing ? "完成排序" : "排序") {
                            withAnimation {
                                editMode = editMode.isEditing ? .inactive : .active
                            }
                        }
                    }
                }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    if !player.queue.isEmpty && !editMode.isEditing {
                        Button("清空", role: .destructive) {
                            player.clearQueue()
                        }
                    }
                    Button("关闭") { dismiss() }
                }
            }
        }
    }
}
