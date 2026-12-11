import MusicCore
import SwiftUI
import UIKit

struct DrivingModeView: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.dismiss) private var dismiss
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @AppStorage("com.hjz101.music.lyricDisplayMode") private var lyricDisplayModeRaw: String = LyricDisplayMode.bilingual.rawValue

    @State private var swipeOffsetX: CGFloat = 0
    @State private var keepAwakeInDriving = true

    var body: some View {
        let player = env.playerService
        let track = player.currentTrack
        let isLandscape = verticalSizeClass == .compact

        ZStack {
            Color(red: 0.04, green: 0.05, blue: 0.09)
                .ignoresSafeArea()

            if let artURL = track?.artworkURL {
                ArtworkView(
                    url: artURL,
                    seed: track?.title ?? "driving",
                    cornerRadius: 0,
                    icon: "music.note",
                    iconSize: 0
                )
                .blur(radius: 70)
                .opacity(0.24)
                .ignoresSafeArea()
            }

            VStack(spacing: isLandscape ? 12 : 22) {
                topBar(player: player)

                if isLandscape {
                    landscapeContent(player: player, track: track)
                } else {
                    portraitContent(player: player, track: track)
                }
            }
            .padding(.horizontal, isLandscape ? 28 : 22)
            .padding(.vertical, isLandscape ? 14 : 16)
            .offset(x: swipeOffsetX * 0.25)
        }
        .preferredColorScheme(.dark)
        .gesture(
            DragGesture(minimumDistance: 36)
                .onChanged { value in
                    guard abs(value.translation.width) > abs(value.translation.height) else { return }
                    swipeOffsetX = value.translation.width
                }
                .onEnded { value in
                    let dx = value.translation.width
                    let dy = value.translation.height
                    withAnimation(.spring(response: 0.25, dampingFraction: 0.85)) {
                        swipeOffsetX = 0
                    }
                    guard abs(dx) > abs(dy), abs(dx) > 90 else { return }
                    let generator = UIImpactFeedbackGenerator(style: .medium)
                    generator.impactOccurred()
                    if dx < 0 {
                        player.next()
                    } else {
                        player.previous()
                    }
                }
        )
        .onAppear {
            env.setDrivingModeActive(keepAwakeInDriving)
        }
        .onChange(of: keepAwakeInDriving) { _, active in
            env.setDrivingModeActive(active)
        }
        .onDisappear {
            env.setDrivingModeActive(false)
        }
    }

    private func topBar(player: AudioPlayerService) -> some View {
        HStack(spacing: 12) {
            Button {
                dismiss()
            } label: {
                Label("退出驾驶模式", systemImage: "xmark")
                    .font(.subheadline.bold())
                    .foregroundStyle(.white)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .background(Color.white.opacity(0.14), in: Capsule())
            }
            .buttonStyle(.plain)

            Spacer()

            Button {
                keepAwakeInDriving.toggle()
            } label: {
                Label(keepAwakeInDriving ? "常亮中" : "自动息屏", systemImage: keepAwakeInDriving ? "sun.max.fill" : "moon.fill")
                    .font(.caption.bold())
                    .foregroundStyle(keepAwakeInDriving ? Color.yellow : Color.white.opacity(0.75))
                    .padding(.horizontal, 13)
                    .padding(.vertical, 9)
                    .background(Color.white.opacity(0.12), in: Capsule())
            }
            .buttonStyle(.plain)

            Button {
                player.cyclePlayMode()
            } label: {
                Image(systemName: player.playMode.systemImage)
                    .font(.system(size: 17, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 42, height: 42)
                    .background(Color.white.opacity(0.12), in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(player.playMode.displayName)
        }
    }

    private func portraitContent(player: AudioPlayerService, track: Track?) -> some View {
        GeometryReader { geo in
            let compactPortrait = geo.size.height < 620
            let artSize = min(176, max(108, geo.size.height * 0.24))
            VStack(spacing: compactPortrait ? 14 : 22) {
                Spacer(minLength: 2)

                ArtworkView(
                    url: track?.artworkURL,
                    seed: "\(track?.title ?? "drive")-\(track?.artist ?? "")",
                    cornerRadius: 22,
                    icon: "car.fill",
                    iconSize: compactPortrait ? 38 : 54,
                    ambientShadow: true
                )
                .frame(width: artSize, height: artSize)

                trackMetaBlock(player: player, track: track, alignment: .center)

                progressBar(player: player)

                transportControls(player: player, track: track, compact: compactPortrait)

                Text("左右滑动切歌 · 大热区防误触")
                    .font(.caption)
                    .foregroundStyle(Color.white.opacity(0.42))

                Spacer(minLength: 2)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func landscapeContent(player: AudioPlayerService, track: Track?) -> some View {
        HStack(spacing: 28) {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 16) {
                    ArtworkView(
                        url: track?.artworkURL,
                        seed: "\(track?.title ?? "drive")-\(track?.artist ?? "")",
                        cornerRadius: 20,
                        icon: "car.fill",
                        iconSize: 42,
                        ambientShadow: true
                    )
                    .frame(width: 112, height: 112)

                    trackMetaBlock(player: player, track: track, alignment: .leading)
                }

                progressBar(player: player)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            transportControls(player: player, track: track, compact: true)
                .frame(maxWidth: 320)
        }
        .frame(maxHeight: .infinity)
    }

    private func trackMetaBlock(player: AudioPlayerService, track: Track?, alignment: HorizontalAlignment) -> some View {
        let textAlignment: TextAlignment = alignment == .center ? .center : .leading
        return VStack(alignment: alignment, spacing: 8) {
            Text(track?.title ?? "未在播放")
                .font(.system(size: 28, weight: .bold))
                .foregroundStyle(.white)
                .multilineTextAlignment(textAlignment)
                .lineLimit(2)

            Text(track?.artist ?? "请先选择曲目")
                .font(.title3.weight(.medium))
                .foregroundStyle(Color.white.opacity(0.72))
                .lineLimit(1)

            if let lyric = currentLyricLine(player: player) {
                Text(lyric)
                    .font(.headline.weight(.semibold))
                    .foregroundStyle(Color(red: 0.65, green: 0.72, blue: 1.0))
                    .multilineTextAlignment(textAlignment)
                    .lineLimit(2)
                    .padding(.top, 4)
            }

            if env.spectrumVisualizerEnabled {
                AudioSpectrumView(
                    player: player,
                    isActive: player.status == .playing && env.isSceneActive,
                    barCount: 24,
                    height: 24,
                    luminous: true
                )
                .frame(maxWidth: alignment == .center ? 280 : 320)
                .padding(.top, 6)
            }
        }
    }

    private func progressBar(player: AudioPlayerService) -> some View {
        let ratio = player.duration > 0 ? min(1, max(0, player.currentTime / player.duration)) : 0
        return VStack(spacing: 6) {
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(Color.white.opacity(0.16))
                    Capsule()
                        .fill(Color(red: 0.48, green: 0.52, blue: 1.0))
                        .frame(width: max(6, geo.size.width * ratio))
                }
            }
            .frame(height: 8)

            HStack {
                Text(formatTime(player.currentTime))
                Spacer()
                Text(formatTime(player.duration))
            }
            .font(.caption.monospacedDigit().weight(.semibold))
            .foregroundStyle(Color.white.opacity(0.55))
        }
    }

    private func transportControls(player: AudioPlayerService, track: Track?, compact: Bool) -> some View {
        VStack(spacing: compact ? 16 : 22) {
            HStack(spacing: compact ? 18 : 26) {
                Button {
                    triggerHaptic()
                    player.previous()
                } label: {
                    Image(systemName: "backward.fill")
                        .font(.system(size: compact ? 28 : 32, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: compact ? 74 : 84, height: compact ? 74 : 84)
                        .background(Color.white.opacity(0.14), in: Circle())
                }
                .accessibilityLabel("上一首")

                Button {
                    triggerHaptic()
                    player.togglePlayPause()
                } label: {
                    ZStack {
                        Circle()
                            .fill(Color.white)
                            .frame(width: compact ? 92 : 104, height: compact ? 92 : 104)
                        if player.status == .loading {
                            ProgressView().tint(.black)
                        } else {
                            Image(systemName: player.status == .playing ? "pause.fill" : "play.fill")
                                .font(.system(size: compact ? 36 : 42, weight: .black))
                                .foregroundStyle(.black)
                                .offset(x: player.status == .playing ? 0 : 3)
                        }
                    }
                }
                .accessibilityLabel(player.status == .playing ? "暂停" : "播放")

                Button {
                    triggerHaptic()
                    player.next()
                } label: {
                    Image(systemName: "forward.fill")
                        .font(.system(size: compact ? 28 : 32, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: compact ? 74 : 84, height: compact ? 74 : 84)
                        .background(Color.white.opacity(0.14), in: Circle())
                }
                .accessibilityLabel("下一首")
            }
            .buttonStyle(TactileScaleButtonStyle(pressedScale: 0.90))

            if let track {
                let isFav = env.libraryStore.isFavorite(track)
                Button {
                    triggerHaptic()
                    env.libraryStore.toggleFavorite(track)
                } label: {
                    Label(isFav ? "已喜欢" : "喜欢这首歌", systemImage: isFav ? "heart.fill" : "heart")
                        .font(.headline.bold())
                        .foregroundStyle(isFav ? Color.white : Color.white.opacity(0.9))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 15)
                        .background(
                            isFav ? AppTheme.accentRose : Color.white.opacity(0.14),
                            in: Capsule()
                        )
                }
                .buttonStyle(TactileScaleButtonStyle(pressedScale: 0.96))
            }
        }
    }

    private func currentLyricLine(player: AudioPlayerService) -> String? {
        guard let doc = player.lyrics, !doc.lines.isEmpty else { return nil }
        let idx = doc.activeLineIndex(at: player.currentTime) ?? 0
        let mode = LyricDisplayMode(rawValue: lyricDisplayModeRaw) ?? .bilingual
        let formatted = mode.formattedLines(for: doc.lines[idx])
        if let secondary = formatted.secondary, !secondary.isEmpty {
            return "\(formatted.primary)\n\(secondary)"
        }
        return formatted.primary
    }

    private func formatTime(_ seconds: TimeInterval) -> String {
        guard seconds.isFinite && seconds >= 0 else { return "0:00" }
        let total = Int(seconds)
        return String(format: "%d:%02d", total / 60, total % 60)
    }

    private func triggerHaptic() {
        let generator = UIImpactFeedbackGenerator(style: .medium)
        generator.impactOccurred()
    }
}
