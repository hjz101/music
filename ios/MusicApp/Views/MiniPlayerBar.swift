import MusicCore
import SwiftUI

struct MiniPlayerBar: View {
    @Environment(AppEnvironment.self) private var env
    let onTap: () -> Void

    var body: some View {
        if let track = env.playerService.currentTrack {
            VStack(spacing: 0) {
                HStack(spacing: 12) {
                    ArtworkView(
                        url: track.artworkURL,
                        seed: "\(track.title)-\(track.artist)",
                        cornerRadius: 10,
                        iconSize: 15
                    )
                    .frame(width: 42, height: 42)
                    .shadow(color: AppTheme.softShadow, radius: 6, y: 2)

                    VStack(alignment: .leading, spacing: 2) {
                        Text(track.title)
                            .appFont(size: 15, weight: .semibold)
                            .foregroundStyle(AppTheme.textPrimary)
                            .lineLimit(1)

                        if case .failed(let msg) = env.playerService.status {
                            Text(msg)
                                .appFont(size: 11, weight: .regular)
                                .foregroundStyle(AppTheme.accentRose)
                                .lineLimit(1)
                        } else {
                            Text(track.artist)
                                .appFont(size: 12, weight: .regular)
                                .foregroundStyle(AppTheme.textSecondary)
                                .lineLimit(1)
                        }
                    }

                    Spacer(minLength: 4)

                    if env.playerService.status == .loading {
                        ProgressView()
                            .tint(AppTheme.accentInk)
                            .frame(width: 36, height: 36)
                    } else {
                        Button {
                            env.playerService.togglePlayPause()
                        } label: {
                            Image(systemName: env.playerService.status == .playing ? "pause.fill" : "play.fill")
                                .font(.system(size: 18, weight: .semibold))
                                .foregroundStyle(AppTheme.accentInk)
                                .frame(width: 38, height: 38)
                        }
                        .buttonStyle(TactileScaleButtonStyle(pressedScale: 0.88))
                        .accessibilityLabel(env.playerService.status == .playing ? "暂停" : "播放")
                    }

                    Button {
                        env.playerService.next()
                    } label: {
                        Image(systemName: "forward.fill")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(AppTheme.accentInk.opacity(0.85))
                            .frame(width: 34, height: 38)
                    }
                    .buttonStyle(TactileScaleButtonStyle(pressedScale: 0.88))
                    .accessibilityLabel("下一首")
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)

                // Hairline progress bar isolated so currentTime ticks never re-render the capsule or artwork.
                MiniPlayerProgressBar(player: env.playerService)
                    .frame(height: 2)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 1)
            }
            .background {
                Capsule()
                    .fill(.ultraThinMaterial)
                    .overlay(Capsule().fill(AppTheme.surfacePill))
            }
            .overlay {
                Capsule()
                    .strokeBorder(AppTheme.cardBorderGradient, lineWidth: 1.0)
            }
            .shadow(color: AppTheme.softShadow, radius: 18, y: 8)
            .contentShape(Capsule())
            .onTapGesture(perform: onTap)
        }
    }
}

private struct MiniPlayerProgressBar: View {
    let player: AudioPlayerService

    private var progressRatio: Double {
        let dur = player.duration
        let cur = player.currentTime
        guard dur.isFinite, dur > 0, cur.isFinite else { return 0 }
        return min(1, max(0, cur / dur))
    }

    var body: some View {
        GeometryReader { geo in
            let barWidth = geo.size.width.isFinite ? max(0, geo.size.width * progressRatio) : 0
            ZStack(alignment: .leading) {
                AppTheme.surfaceSubtle
                AppTheme.accentInk.opacity(0.42)
                    .frame(width: barWidth)
            }
        }
    }
}
