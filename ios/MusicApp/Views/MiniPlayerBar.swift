import MusicCore
import SwiftUI

struct MiniPlayerBar: View {
    @Environment(AppEnvironment.self) private var env
    let onTap: () -> Void

    private var progressRatio: Double {
        let dur = env.playerService.duration
        guard dur > 0 else { return 0 }
        return min(1, max(0, env.playerService.currentTime / dur))
    }

    var body: some View {
        if let track = env.playerService.currentTrack {
            VStack(spacing: 0) {
                HStack(spacing: 12) {
                    ArtworkView(
                        url: track.artworkURL,
                        seed: "\(track.title)-\(track.artist)",
                        cornerRadius: 11,
                        iconSize: 16
                    )
                    .frame(width: 44, height: 44)
                    .shadow(color: Color.black.opacity(0.32), radius: 6, y: 2)

                    VStack(alignment: .leading, spacing: 2) {
                        Text(track.title)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(AppTheme.textPrimary)
                            .lineLimit(1)

                        if case .failed(let msg) = env.playerService.status {
                            Text(msg)
                                .font(.caption2)
                                .foregroundStyle(AppTheme.accentRose)
                                .lineLimit(1)
                        } else {
                            HStack(spacing: 6) {
                                Text(track.artist)
                                    .font(.caption)
                                    .foregroundStyle(AppTheme.textSecondary)
                                    .lineLimit(1)
                                if let q = env.playerService.activeQuality {
                                    Text(q.rawValue.uppercased())
                                        .font(.system(size: 9, weight: .bold))
                                        .foregroundStyle(AppTheme.accentSecondary)
                                        .padding(.horizontal, 5)
                                        .padding(.vertical, 1)
                                        .background(AppTheme.accentSecondary.opacity(0.16), in: Capsule())
                                }
                            }
                        }
                    }

                    Spacer(minLength: 4)

                    if env.playerService.status == .loading {
                        ProgressView()
                            .tint(AppTheme.textPrimary)
                            .frame(width: 40, height: 40)
                    } else {
                        Button {
                            env.playerService.togglePlayPause()
                        } label: {
                            Image(systemName: env.playerService.status == .playing ? "pause.fill" : "play.fill")
                                .font(.system(size: 16, weight: .bold))
                                .foregroundStyle(Color.white)
                                .frame(width: 38, height: 38)
                                .background(AppTheme.primaryGradient, in: Circle())
                                .shadow(color: AppTheme.accentPrimary.opacity(0.42), radius: 8, y: 2)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(env.playerService.status == .playing ? "暂停" : "播放")
                    }

                    Button {
                        env.playerService.next()
                    } label: {
                        Image(systemName: "forward.fill")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(AppTheme.textPrimary.opacity(0.9))
                            .frame(width: 34, height: 38)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("下一首")
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 9)

                // Subtle bottom progress hairline
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Color.white.opacity(0.08)
                        AppTheme.primaryGradient
                            .frame(width: geo.size.width * progressRatio)
                    }
                }
                .frame(height: 2.5)
                .padding(.horizontal, 14)
                .padding(.bottom, 1)
            }
            .background {
                ZStack {
                    if let art = track.artworkURL {
                        AsyncImage(url: art) { phase in
                            if let img = phase.image {
                                img.resizable().scaledToFill().blur(radius: 36).opacity(0.32)
                            }
                        }
                    }
                    RoundedRectangle(cornerRadius: 22, style: .continuous)
                        .fill(.ultraThinMaterial)
                        .opacity(0.82)
                    RoundedRectangle(cornerRadius: 22, style: .continuous)
                        .fill(Color.black.opacity(0.28))
                }
                .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
            }
            .overlay {
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .strokeBorder(AppTheme.borderGradient, lineWidth: 0.8)
            }
            .shadow(color: Color.black.opacity(0.45), radius: 18, y: 8)
            .contentShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
            .onTapGesture(perform: onTap)
        }
    }
}
