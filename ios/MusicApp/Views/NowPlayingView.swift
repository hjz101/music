import MusicCore
import SwiftUI

struct NowPlayingView: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.dismiss) private var dismiss

    @State private var showLyrics = false
    @State private var showQueue = false
    @State private var isScrubbing = false
    @State private var scrubValue: TimeInterval = 0

    var body: some View {
        let player = env.playerService
        let track = player.currentTrack

        ZStack {
            AuroraBackground(
                artworkURL: track?.artworkURL,
                artworkIntensity: 0.56
            )

            VStack(spacing: 18) {
                // Top bar
                HStack(spacing: 12) {
                    Button { dismiss() } label: {
                        Image(systemName: "chevron.down")
                            .font(.system(size: 16, weight: .bold))
                            .foregroundStyle(AppTheme.textPrimary)
                            .frame(width: 40, height: 40)
                            .background(Color.white.opacity(0.11), in: Circle())
                            .overlay(Circle().strokeBorder(Color.white.opacity(0.18), lineWidth: 0.6))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("收起播放页")

                    Spacer()

                    if let resolverId = player.activeResolverId {
                        Text(sourceLabel(for: resolverId))
                            .font(.caption.weight(.medium))
                            .foregroundStyle(AppTheme.textSecondary)
                            .lineLimit(1)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(Color.white.opacity(0.08), in: Capsule())
                    }

                    Spacer()

                    let displayedQuality = player.activeQuality ?? player.preferredQuality
                    Menu {
                        ForEach(AudioQuality.allCases, id: \.self) { quality in
                            Button {
                                player.reloadCurrentWithQuality(quality)
                            } label: {
                                if quality == displayedQuality {
                                    Label(quality.displayName, systemImage: "checkmark")
                                } else {
                                    Text(quality.displayName)
                                }
                            }
                        }
                    } label: {
                        Text(displayedQuality.rawValue.uppercased())
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(AppTheme.accentSecondary)
                            .padding(.horizontal, 11)
                            .padding(.vertical, 7)
                            .background(AppTheme.accentSecondary.opacity(0.16), in: Capsule())
                            .overlay(Capsule().strokeBorder(AppTheme.accentSecondary.opacity(0.38), lineWidth: 0.7))
                    }
                    .accessibilityLabel("切换音质")
                }
                .padding(.horizontal, 20)
                .padding(.top, 8)

                // Center stage: artwork or lyrics
                if showLyrics {
                    LyricsView(
                        document: player.lyrics,
                        currentTime: player.currentTime,
                        onSeek: { player.seek(to: $0) }
                    )
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .contentShape(Rectangle())
                    .onTapGesture {
                        withAnimation(.easeInOut(duration: 0.25)) {
                            showLyrics = false
                        }
                    }
                    .transition(.opacity)
                } else {
                    Spacer(minLength: 4)

                    ArtworkView(
                        url: track?.artworkURL,
                        seed: "\(track?.title ?? "music")-\(track?.artist ?? "")",
                        cornerRadius: 28,
                        icon: "music.note",
                        iconSize: 72
                    )
                    .frame(width: 312, height: 312)
                    .shadow(color: AppTheme.accentPrimary.opacity(0.28), radius: 34, y: 16)
                    .shadow(color: Color.black.opacity(0.55), radius: 26, y: 14)
                    .scaleEffect(player.status == .playing ? 1.0 : 0.92)
                    .animation(.spring(response: 0.42, dampingFraction: 0.78), value: player.status == .playing)
                    .onTapGesture {
                        withAnimation(.easeInOut(duration: 0.25)) {
                            showLyrics = true
                        }
                    }
                    .transition(.opacity)

                    Spacer(minLength: 4)
                }

                // Track title + favorite/download controls
                VStack(spacing: 8) {
                    HStack(alignment: .center, spacing: 12) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(track?.title ?? "未播放")
                                .font(.title2.bold())
                                .foregroundStyle(AppTheme.textPrimary)
                                .lineLimit(1)
                            Text(track?.artist ?? "选择歌曲开始聆听")
                                .font(.subheadline)
                                .foregroundStyle(AppTheme.textSecondary)
                                .lineLimit(1)
                        }

                        Spacer(minLength: 4)

                        if let track {
                            HStack(spacing: 10) {
                                if track.sourceKind != .local {
                                    downloadButton(for: track)
                                }
                                Button {
                                    env.libraryStore.toggleFavorite(track)
                                } label: {
                                    let isFav = env.libraryStore.isFavorite(track)
                                    Image(systemName: isFav ? "heart.fill" : "heart")
                                        .font(.system(size: 17, weight: .semibold))
                                        .foregroundStyle(isFav ? AppTheme.accentRose : AppTheme.textPrimary)
                                        .frame(width: 42, height: 42)
                                        .background(Color.white.opacity(0.1), in: Circle())
                                        .overlay(Circle().strokeBorder(Color.white.opacity(0.16), lineWidth: 0.6))
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel(env.libraryStore.isFavorite(track) ? "取消收藏" : "收藏")
                            }
                        }
                    }

                    if case .failed(let message) = player.status {
                        Text(message)
                            .font(.caption)
                            .foregroundStyle(AppTheme.accentRose)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    if let track, case .failed(let dlError) = env.downloadManager.taskStatus(for: track) {
                        Text("下载失败：\(dlError)")
                            .font(.caption)
                            .foregroundStyle(.orange)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .padding(.horizontal, 24)

                // Custom glowing scrubber
                VStack(spacing: 6) {
                    let maxDuration = max(player.duration, player.currentTime, 1)
                    GlassScrubber(
                        value: Binding(
                            get: { isScrubbing ? scrubValue : player.currentTime },
                            set: { scrubValue = $0 }
                        ),
                        range: 0...maxDuration,
                        onEditingChanged: { editing in
                            isScrubbing = editing
                            if !editing {
                                player.seek(to: scrubValue)
                            }
                        }
                    )
                    HStack {
                        Text(formatTime(isScrubbing ? scrubValue : player.currentTime))
                        Spacer()
                        Text(formatTime(player.duration))
                    }
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(AppTheme.textSecondary)
                }
                .padding(.horizontal, 24)

                // Transport controls
                HStack(spacing: 26) {
                    Button {
                        player.cyclePlayMode()
                    } label: {
                        Image(systemName: player.playMode.systemImage)
                            .font(.system(size: 19, weight: .medium))
                            .foregroundStyle(AppTheme.textSecondary)
                            .frame(width: 44, height: 44)
                    }
                    .accessibilityLabel(player.playMode.displayName)

                    Button {
                        player.previous()
                    } label: {
                        Image(systemName: "backward.fill")
                            .font(.system(size: 24, weight: .semibold))
                            .foregroundStyle(AppTheme.textPrimary)
                            .frame(width: 48, height: 48)
                    }
                    .accessibilityLabel("上一首")

                    Button {
                        player.togglePlayPause()
                    } label: {
                        ZStack {
                            Circle()
                                .fill(AppTheme.primaryGradient)
                                .frame(width: 70, height: 70)
                                .shadow(color: AppTheme.accentPrimary.opacity(0.5), radius: 18, y: 6)
                            if player.status == .loading {
                                ProgressView()
                                    .tint(.white)
                            } else {
                                Image(systemName: player.status == .playing ? "pause.fill" : "play.fill")
                                    .font(.system(size: 26, weight: .bold))
                                    .foregroundStyle(.white)
                                    .offset(x: player.status == .playing ? 0 : 2)
                            }
                        }
                    }
                    .accessibilityLabel(player.status == .playing ? "暂停" : "播放")

                    Button {
                        player.next()
                    } label: {
                        Image(systemName: "forward.fill")
                            .font(.system(size: 24, weight: .semibold))
                            .foregroundStyle(AppTheme.textPrimary)
                            .frame(width: 48, height: 48)
                    }
                    .accessibilityLabel("下一首")

                    Button {
                        showQueue = true
                    } label: {
                        Image(systemName: "list.bullet")
                            .font(.system(size: 19, weight: .medium))
                            .foregroundStyle(AppTheme.textSecondary)
                            .frame(width: 44, height: 44)
                    }
                    .accessibilityLabel("播放队列")
                }
                .buttonStyle(.plain)

                // Bottom utility bar
                HStack {
                    Button {
                        withAnimation(.easeInOut(duration: 0.25)) {
                            showLyrics.toggle()
                        }
                    } label: {
                        Label(showLyrics ? "查看封面" : "歌词", systemImage: showLyrics ? "photo" : "quote.bubble")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(showLyrics ? AppTheme.accentSecondary : AppTheme.textSecondary)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                            .background(Color.white.opacity(showLyrics ? 0.14 : 0.08), in: Capsule())
                    }
                    .buttonStyle(.plain)

                    Spacer()

                    Button {
                        showQueue = true
                    } label: {
                        Label("队列 \(player.queue.count)", systemImage: "music.note.list")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(AppTheme.textSecondary)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                            .background(Color.white.opacity(0.08), in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 24)
                .padding(.bottom, 12)
            }
        }
        .sheet(isPresented: $showQueue) {
            QueueSheet()
                .environment(env)
                .preferredColorScheme(.dark)
        }
    }

    private func sourceLabel(for resolverId: String) -> String {
        if resolverId == "local" { return "本地文件" }
        if resolverId == "offline" { return "本地离线" }
        if resolverId == "cache" { return "本地缓存" }
        if resolverId.hasPrefix("webdav.") {
            let id = String(resolverId.dropFirst("webdav.".count))
            return env.remoteLibraryManager.sources.first(where: { $0.sourceId == id })?.name ?? "WebDAV"
        }
        if resolverId.hasPrefix("opensubsonic.") {
            let id = String(resolverId.dropFirst("opensubsonic.".count))
            return env.remoteLibraryManager.sources.first(where: { $0.sourceId == id })?.name ?? "OpenSubsonic"
        }
        return env.pluginManager.installedPlugins.first(where: { $0.pluginId == resolverId })?.name ?? resolverId
    }

    private func formatTime(_ seconds: TimeInterval) -> String {
        guard seconds.isFinite && seconds >= 0 else { return "0:00" }
        let total = Int(seconds)
        return String(format: "%d:%02d", total / 60, total % 60)
    }

    @ViewBuilder
    private func downloadButton(for track: Track) -> some View {
        let key = DownloadManager.trackKey(track)
        if env.downloadManager.isDownloaded(track) {
            Image(systemName: "arrow.down.circle.fill")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(AppTheme.accentEmerald)
                .frame(width: 42, height: 42)
                .background(AppTheme.accentEmerald.opacity(0.14), in: Circle())
        } else if let status = env.downloadManager.taskStatus(for: track) {
            switch status {
            case .queued, .downloading:
                Button {
                    env.downloadManager.pause(trackKey: key)
                } label: {
                    ProgressView()
                        .tint(AppTheme.accentSecondary)
                        .frame(width: 42, height: 42)
                        .background(Color.white.opacity(0.1), in: Circle())
                }
                .buttonStyle(.plain)
            case .paused, .failed:
                Button {
                    env.downloadManager.resume(trackKey: key)
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(.orange)
                        .frame(width: 42, height: 42)
                        .background(Color.white.opacity(0.1), in: Circle())
                }
                .buttonStyle(.plain)
            case .completed:
                Image(systemName: "arrow.down.circle.fill")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(AppTheme.accentEmerald)
                    .frame(width: 42, height: 42)
                    .background(AppTheme.accentEmerald.opacity(0.14), in: Circle())
            }
        } else {
            Button {
                env.downloadManager.enqueue(
                    track: track,
                    preferredQuality: env.playerService.preferredQuality
                )
            } label: {
                Image(systemName: "arrow.down")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(AppTheme.textPrimary)
                    .frame(width: 42, height: 42)
                    .background(Color.white.opacity(0.1), in: Circle())
                    .overlay(Circle().strokeBorder(Color.white.opacity(0.16), lineWidth: 0.6))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("离线下载")
        }
    }
}
