import MusicCore
import SwiftUI

struct MiniPlayerBar: View {
    @Environment(AppEnvironment.self) private var env
    let onTap: () -> Void

    var body: some View {
        if let track = env.playerService.currentTrack {
            HStack(spacing: 12) {
                AsyncImage(url: track.artworkURL) { phase in
                    if let image = phase.image {
                        image.resizable().scaledToFill()
                    } else {
                        ZStack {
                            RoundedRectangle(cornerRadius: 8)
                                .fill(Color.secondary.opacity(0.2))
                            Image(systemName: "music.note")
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .frame(width: 40, height: 40)
                .clipShape(RoundedRectangle(cornerRadius: 8))

                VStack(alignment: .leading, spacing: 2) {
                    Text(track.title)
                        .font(.subheadline.weight(.medium))
                        .lineLimit(1)
                    if case .failed(let msg) = env.playerService.status {
                        Text(msg)
                            .font(.caption2)
                            .foregroundStyle(.red)
                            .lineLimit(1)
                    } else {
                        Text(track.artist)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }

                Spacer()

                if env.playerService.status == .loading {
                    ProgressView()
                        .padding(.horizontal, 6)
                } else {
                    Button {
                        env.playerService.togglePlayPause()
                    } label: {
                        Image(systemName: env.playerService.status == .playing ? "pause.fill" : "play.fill")
                            .font(.title3)
                            .frame(width: 34, height: 34)
                    }
                    .buttonStyle(.plain)
                }

                Button {
                    env.playerService.next()
                } label: {
                    Image(systemName: "forward.fill")
                        .font(.body)
                        .frame(width: 30, height: 34)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .shadow(color: .black.opacity(0.12), radius: 8, y: 3)
            .contentShape(Rectangle())
            .onTapGesture(perform: onTap)
        }
    }
}
