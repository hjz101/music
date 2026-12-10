import MusicCore
import SwiftUI

struct QueueSheet: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let player = env.playerService
        NavigationStack {
            List {
                ForEach(Array(player.queue.enumerated()), id: \.element.id) { idx, track in
                    Button {
                        player.playTrackAt(index: idx)
                    } label: {
                        HStack {
                            TrackRowContent(track: track)
                            if player.currentIndex == idx {
                                Image(systemName: "waveform")
                                    .foregroundStyle(.tint)
                            }
                        }
                    }
                    .buttonStyle(.plain)
                }
                .onDelete { offsets in
                    for idx in offsets.sorted(by: >) {
                        player.removeFromQueue(at: idx)
                    }
                }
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
