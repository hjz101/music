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
            if let artwork = track?.artworkURL {
                AsyncImage(url: artwork) { phase in
                    if let image = phase.image {
                        image
                            .resizable()
                            .scaledToFill()
                            .blur(radius: 60)
                            .opacity(0.35)
                            .ignoresSafeArea()
                    }
                }
            }
            Color(.systemBackground)
                .opacity(0.65)
                .ignoresSafeArea()

            VStack(spacing: 20) {
                HStack {
                    Button { dismiss() } label: {
                        Image(systemName: "chevron.down")
                            .font(.title3.weight(.semibold))
                    }
                    Spacer()
                    let displayedQuality = player.activeQuality ?? player.preferredQuality
                    Menu {
                        ForEach(AudioQuality.allCases, id: \.self) { quality in
                            Button(quality.displayName) {
                                player.reloadCurrentWithQuality(quality)
                            }
                        }
                    } label: {
                        Text(displayedQuality.rawValue.uppercased())
                            .font(.caption2.bold())
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(.ultraThinMaterial, in: Capsule())
                    }
                }
                .padding(.horizontal)

                if showLyrics {
                    LyricsView(
                        document: player.lyrics,
                        currentTime: player.currentTime,
                        onSeek: { player.seek(to: $0) }
                    )
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .contentShape(Rectangle())
                    .onTapGesture { showLyrics = false }
                } else {
                    Spacer(minLength: 0)
                    AsyncImage(url: track?.artworkURL) { phase in
                        if let image = phase.image {
                            image.resizable().scaledToFill()
                        } else {
                            ZStack {
                                RoundedRectangle(cornerRadius: 20)
                                    .fill(Color.secondary.opacity(0.18))
                                Image(systemName: "music.note")
                                    .font(.system(size: 64))
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    .frame(width: 280, height: 280)
                    .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                    .shadow(radius: 16, y: 8)
                    .onTapGesture { showLyrics = true }
                    Spacer(minLength: 0)
                }

                VStack(spacing: 6) {
                    HStack {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(track?.title ?? "未播放")
                                .font(.title3.bold())
                                .lineLimit(1)
                            Text(track?.artist ?? "")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        Spacer()
                        if let track {
                            HStack(spacing: 16) {
                                if track.sourceKind != .local {
                                    downloadButton(for: track)
                                }
                                Button {
                                    env.libraryStore.toggleFavorite(track)
                                } label: {
                                    Image(systemName: env.libraryStore.isFavorite(track) ? "heart.fill" : "heart")
                                        .font(.title3)
                                        .foregroundStyle(env.libraryStore.isFavorite(track) ? .red : .primary)
                                }
                            }
                        }
                    }

                    if case .failed(let message) = player.status {
                        Text(message)
                            .font(.caption)
                            .foregroundStyle(.red)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    if let track, case .failed(let dlError) = env.downloadManager.taskStatus(for: track) {
                        Text("下载失败：\(dlError)")
                            .font(.caption)
                            .foregroundStyle(.orange)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .padding(.horizontal)

                VStack(spacing: 4) {
                    let maxDuration = max(player.duration, player.currentTime, 1)
                    Slider(
                        value: Binding(
                            get: { isScrubbing ? scrubValue : player.currentTime },
                            set: { scrubValue = $0 }
                        ),
                        in: 0...maxDuration,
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
                    .foregroundStyle(.secondary)
                }
                .padding(.horizontal)

                HStack(spacing: 32) {
                    Button {
                        player.cyclePlayMode()
                    } label: {
                        Image(systemName: player.playMode.systemImage)
                            .font(.title3)
                    }

                    Button {
                        player.previous()
                    } label: {
                        Image(systemName: "backward.fill")
                            .font(.title2)
                    }

                    Button {
                        player.togglePlayPause()
                    } label: {
                        Group {
                            if player.status == .loading {
                                ProgressView()
                            } else {
                                Image(systemName: player.status == .playing ? "pause.circle.fill" : "play.circle.fill")
                                    .font(.system(size: 56))
                            }
                        }
                        .frame(width: 60, height: 60)
                    }

                    Button {
                        player.next()
                    } label: {
                        Image(systemName: "forward.fill")
                            .font(.title2)
                    }

                    Button {
                        showQueue = true
                    } label: {
                        Image(systemName: "list.bullet")
                            .font(.title3)
                    }
                }
                .buttonStyle(.plain)

                HStack {
                    Button {
                        showLyrics.toggle()
                    } label: {
                        Label(showLyrics ? "封面" : "歌词", systemImage: showLyrics ? "photo" : "quote.bubble")
                            .font(.caption)
                    }
                    Spacer()
                    if let resolverId = player.activeResolverId {
                        let sourceLabel: String = {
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
                        }()
                        Text("音源：\(sourceLabel)")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.horizontal)
                .padding(.bottom, 8)
            }
            .padding(.top, 16)
        }
        .sheet(isPresented: $showQueue) {
            QueueSheet()
                .environment(env)
        }
    }

    private func formatTime(_ seconds: TimeInterval) -> String {
        guard seconds.isFinite && seconds >= 0 else { return "00:00" }
        let total = Int(seconds)
        return String(format: "%02d:%02d", total / 60, total % 60)
    }

    @ViewBuilder
    private func downloadButton(for track: Track) -> some View {
        let status = env.downloadManager.taskStatus(for: track)
        switch status {
        case .completed:
            Image(systemName: "arrow.down.circle.fill")
                .font(.title3)
                .foregroundStyle(.green)
        case .downloading, .queued:
            ProgressView()
                .controlSize(.small)
        case .failed:
            Button {
                env.downloadManager.enqueue(track: track, preferredQuality: env.playerService.preferredQuality)
            } label: {
                Image(systemName: "exclamationmark.arrow.trianglehead.2.clockwise.rotate.90")
                    .font(.title3)
                    .foregroundStyle(.orange)
            }
        case .paused, .none:
            Button {
                env.downloadManager.enqueue(track: track, preferredQuality: env.playerService.preferredQuality)
            } label: {
                Image(systemName: "arrow.down.circle")
                    .font(.title3)
                    .foregroundStyle(.primary)
            }
        }
    }
}
