import AVFoundation
import AVKit
import MusicCore
import SwiftUI

/// Official MV player sheet with resolution switching, related MV selector,
/// and automatic pause/resume coordination with the main audio player.
struct MusicVideoPlayerSheet: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.dismiss) private var dismiss

    let track: Track

    @State private var candidates: [MusicVideoCandidate] = []
    @State private var activeCandidate: MusicVideoCandidate?
    @State private var activeResolution: Int = 1080
    @State private var avPlayer: AVPlayer?
    @State private var isLoading = true
    @State private var isSwitchingMV = false
    @State private var errorMessage: String?
    @State private var wasAudioPlayingBeforeMV = false

    private let service = TrackCommentsAndMVService()

    var body: some View {
        NavigationStack {
            ZStack {
                PastelMeshBackground(artworkURL: track.artworkURL, artworkOpacity: 0.14)

                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 16) {
                        videoStage

                        if let activeCandidate {
                            VStack(alignment: .leading, spacing: 8) {
                                Text(activeCandidate.title)
                                    .font(.headline.weight(.bold))
                                    .foregroundStyle(AppTheme.textPrimary)
                                HStack(spacing: 8) {
                                    Text(activeCandidate.artist)
                                        .font(.subheadline)
                                        .foregroundStyle(AppTheme.textSecondary)
                                    if let plays = activeCandidate.playCount, plays > 0 {
                                        Text("· \(formatPlayCount(plays)) 播放")
                                            .font(.caption)
                                            .foregroundStyle(AppTheme.textTertiary)
                                    }
                                    Spacer()
                                    resolutionPicker(for: activeCandidate)
                                }
                            }
                            .padding(14)
                            .glassCard(cornerRadius: 18)
                        }

                        if candidates.count > 1 {
                            VStack(alignment: .leading, spacing: 10) {
                                Text("相关 MV（点击切换）")
                                    .font(.subheadline.weight(.bold))
                                    .foregroundStyle(AppTheme.textPrimary)
                                    .padding(.horizontal, 4)

                                ForEach(candidates) { cand in
                                    let isSelected = cand.id == activeCandidate?.id
                                    Button {
                                        Task { await selectCandidate(cand) }
                                    } label: {
                                        HStack(spacing: 12) {
                                            ArtworkView(
                                                url: cand.coverURL,
                                                seed: cand.title,
                                                cornerRadius: 10,
                                                icon: "play.rectangle.fill",
                                                iconSize: 18
                                            )
                                            .frame(width: 76, height: 46)

                                            VStack(alignment: .leading, spacing: 3) {
                                                Text(cand.title)
                                                    .font(.subheadline.weight(.semibold))
                                                    .foregroundStyle(isSelected ? AppTheme.accentPrimary : AppTheme.textPrimary)
                                                    .lineLimit(1)
                                                HStack(spacing: 6) {
                                                    Text(cand.artist)
                                                        .lineLimit(1)
                                                    if let dur = cand.durationSeconds, dur > 0 {
                                                        Text("· \(formatDuration(dur))")
                                                    }
                                                }
                                                .font(.caption)
                                                .foregroundStyle(AppTheme.textSecondary)
                                            }
                                            Spacer()
                                            if isSelected {
                                                Image(systemName: "play.circle.fill")
                                                    .foregroundStyle(AppTheme.accentPrimary)
                                            }
                                        }
                                        .padding(10)
                                        .glassCard(cornerRadius: 16, tint: isSelected ? AppTheme.accentPrimary : .clear)
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 10)
                    .padding(.bottom, 32)
                }
            }
            .navigationTitle("官方 MV")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                        .fontWeight(.semibold)
                }
            }
            .onAppear {
                wasAudioPlayingBeforeMV = (env.playerService.status == .playing)
                if wasAudioPlayingBeforeMV {
                    env.playerService.pause()
                }
            }
            .onDisappear {
                avPlayer?.pause()
                avPlayer = nil
                if wasAudioPlayingBeforeMV && env.playerService.status == .paused {
                    env.playerService.togglePlayPause()
                }
            }
            .task {
                await loadInitialMV()
            }
        }
    }

    private var videoStage: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(Color.black)
                .aspectRatio(16.0 / 9.0, contentMode: .fit)

            if let avPlayer {
                VideoPlayer(player: avPlayer)
                    .aspectRatio(16.0 / 9.0, contentMode: .fit)
                    .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
            } else if isLoading || isSwitchingMV {
                VStack(spacing: 10) {
                    ProgressView()
                        .tint(.white)
                    Text(isSwitchingMV ? "正在切换 MV..." : "正在匹配高清 MV...")
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.85))
                }
            } else {
                VStack(spacing: 8) {
                    Image(systemName: "video.slash")
                        .font(.title2)
                        .foregroundStyle(.white.opacity(0.7))
                    Text(errorMessage ?? "暂未找到可播放的官方 MV")
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.8))
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 20)
                }
            }
        }
        .shadow(color: Color.black.opacity(0.22), radius: 14, y: 6)
    }

    @ViewBuilder
    private func resolutionPicker(for candidate: MusicVideoCandidate) -> some View {
        let options = candidate.sortedResolutions
        if !options.isEmpty {
            Menu {
                ForEach(options, id: \.quality) { item in
                    Button {
                        playStream(url: item.url, quality: item.quality, preserveTimestamp: true)
                    } label: {
                        if item.quality == activeResolution {
                            Label("\(item.quality)P", systemImage: "checkmark")
                        } else {
                            Text("\(item.quality)P")
                        }
                    }
                }
            } label: {
                HStack(spacing: 4) {
                    Text("\(activeResolution)P")
                        .font(.caption.weight(.bold))
                    Image(systemName: "chevron.down")
                        .font(.system(size: 9, weight: .bold))
                }
                .foregroundStyle(AppTheme.accentPrimary)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(AppTheme.accentPrimary.opacity(0.14), in: Capsule())
            }
        }
    }

    private func loadInitialMV() async {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        do {
            let list = try await service.resolveMusicVideos(for: track)
            candidates = list
            guard let first = list.first else {
                errorMessage = "未搜索到「\(track.title)」对应的官方 MV"
                return
            }
            await selectCandidate(first)
        } catch {
            errorMessage = LogRedactor.redact(error.localizedDescription)
        }
    }

    private func selectCandidate(_ cand: MusicVideoCandidate) async {
        isSwitchingMV = true
        defer { isSwitchingMV = false }
        let hydrated: MusicVideoCandidate
        if cand.bestPlayableURL != nil {
            hydrated = cand
        } else if let fetched = try? await service.fetchNeteaseMVDetail(mvId: cand.id) {
            hydrated = fetched
            if let idx = candidates.firstIndex(where: { $0.id == cand.id }) {
                candidates[idx] = fetched
            }
        } else {
            errorMessage = "该 MV 暂无法获取播放地址，请尝试切换下方其他版本"
            return
        }
        activeCandidate = hydrated
        guard let best = hydrated.sortedResolutions.first else {
            errorMessage = "该 MV 暂无可用清晰度直链"
            return
        }
        errorMessage = nil
        playStream(url: best.url, quality: best.quality, preserveTimestamp: false)
    }

    private func playStream(url: URL, quality: Int, preserveTimestamp: Bool) {
        let resumeTime = preserveTimestamp ? (avPlayer?.currentTime() ?? .zero) : .zero
        avPlayer?.pause()
        let headers: [String: String] = [
            "Referer": "https://music.163.com/",
            "User-Agent": "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36"
        ]
        let asset = AVURLAsset(url: url, options: ["AVURLAssetHTTPHeaderFieldsKey": headers])
        let item = AVPlayerItem(asset: asset)
        let player = AVPlayer(playerItem: item)
        activeResolution = quality
        avPlayer = player
        if preserveTimestamp, resumeTime.seconds.isFinite, resumeTime.seconds > 0.5 {
            player.seek(to: resumeTime)
        }
        player.play()
    }

    private func formatPlayCount(_ count: Int) -> String {
        if count >= 10_000 {
            return String(format: "%.1f万", Double(count) / 10_000.0)
        }
        return "\(count)"
    }

    private func formatDuration(_ sec: TimeInterval) -> String {
        let total = max(0, Int(sec.rounded()))
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}
