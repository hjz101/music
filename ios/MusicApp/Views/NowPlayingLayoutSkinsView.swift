import AVFoundation
import MediaPlayer
import MusicCore
import SwiftUI
import UIKit

// MARK: - Skin Context & Router

/// Shared state & action contract passed from `NowPlayingView` into any architectural skin.
@MainActor
struct NowPlayingSkinContext {
    let track: Track?
    let player: AudioPlayerService
    let accentPrimary: Color
    let accentSecondary: Color
    let isFavorite: Bool
    let lyricOffsetSeconds: Double
    let formattedQualityBadge: String

    let onTogglePlayPause: () -> Void
    let onNext: () -> Void
    let onPrevious: () -> Void
    let onToggleFavorite: () -> Void
    let onOpenQueue: () -> Void
    let onOpenLyrics: () -> Void
    let onOpenMoreTools: () -> Void
    let onOpenEqualizer: () -> Void
    let onSeek: (TimeInterval) -> Void
    let onCyclePlayMode: () -> Void
    let onTapArtist: () -> Void
    let onDownload: () -> Void

    var onDismiss: (() -> Void)? = nil
    var onOpenArchitecturePicker: (() -> Void)? = nil

    var isPlaying: Bool {
        player.status == .playing
    }

    var isLoading: Bool {
        player.status == .loading
    }

    var trackTitle: String {
        let trimmed = track?.title.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? "未播放" : trimmed
    }

    var trackArtist: String {
        let trimmed = track?.artist.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? "选择歌曲开始聆听" : trimmed
    }

    var trackAlbum: String? {
        guard let album = track?.album?.trimmingCharacters(in: .whitespacesAndNewlines),
              !album.isEmpty else { return nil }
        return album
    }

    var artworkSeed: String {
        track?.id ?? trackTitle
    }

    var canDownloadOnline: Bool {
        guard let track else { return false }
        return track.sourceKind != .local
    }

    /// Computes live 2-line synced lyric preview (active line + upcoming line or translation).
    func liveLyricPair() -> (primary: String, secondary: String?) {
        guard let doc = player.lyrics, !doc.lines.isEmpty else {
            return ("轻点进入沉浸歌词", nil)
        }
        if doc.isSynced {
            if let idx = doc.activeLineIndex(at: player.currentTime, extraOffsetSeconds: lyricOffsetSeconds) {
                let current = doc.lines[idx]
                let mainText = current.text.trimmingCharacters(in: .whitespacesAndNewlines)
                let translation = current.translation?.trimmingCharacters(in: .whitespacesAndNewlines)
                let nextLine: String? = {
                    if let translation, !translation.isEmpty {
                        return translation
                    }
                    if idx + 1 < doc.lines.count {
                        let next = doc.lines[idx + 1].text.trimmingCharacters(in: .whitespacesAndNewlines)
                        return next.isEmpty ? nil : next
                    }
                    return nil
                }()
                return (mainText.isEmpty ? "♪  ♪  ♪" : mainText, nextLine)
            } else {
                let first = doc.lines.first?.text.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                let second = doc.lines.dropFirst().first?.text.trimmingCharacters(in: .whitespacesAndNewlines)
                return (first.isEmpty ? "♪  前奏  ♪" : first, second?.isEmpty == false ? second : nil)
            }
        } else {
            let nonEmpty = doc.lines
                .map { $0.text.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
            return (nonEmpty.first ?? "轻点进入沉浸歌词", nonEmpty.dropFirst().first)
        }
    }
}

/// Convenience router for rendering any non-classic NowPlaying architecture skin.
struct NowPlayingArchitectureSkinView: View {
    let layout: NowPlayingArchitectureLayout
    let context: NowPlayingSkinContext

    var body: some View {
        switch layout {
        case .appleMusicFluid:
            AppleMusicFluidSkinView(context: context)
        case .classicVinylDeck:
            ClassicVinylDeckSkinView(context: context)
        case .retroTTPlayer:
            RetroTTPlayerSkinView(context: context)
        case .editorialMagazine:
            EditorialMagazineSkinView(context: context)
        case .xinranClassic:
            AppleMusicFluidSkinView(context: context)
        }
    }
}

// MARK: - 1. Apple Music Fluid Full-Screen Skin

struct AppleMusicFluidSkinView: View {
    let context: NowPlayingSkinContext

    @State private var isScrubbing = false
    @State private var scrubValue: TimeInterval = 0
    @State private var systemVolume: Float = AVAudioSession.sharedInstance().outputVolume

    var body: some View {
        GeometryReader { geo in
            let isCompact = geo.size.height < 700
            let coverMax = min(geo.size.width - 52, isCompact ? 252 : 336)

            ZStack {
                fluidBackground
                    .ignoresSafeArea()

                VStack(spacing: isCompact ? 12 : 18) {
                    topBar

                    Spacer(minLength: 2)

                    // Floating luminous cover with Apple-Music pause shrink physics
                    ArtworkView(
                        url: context.track?.artworkURL,
                        seed: context.artworkSeed,
                        cornerRadius: 16,
                        icon: "music.note",
                        iconSize: 48,
                        ambientShadow: true,
                        maxPixelSize: 800
                    )
                    .frame(width: coverMax, height: coverMax)
                    .scaleEffect(context.isPlaying ? 1.0 : 0.86)
                    .shadow(color: Color.black.opacity(context.isPlaying ? 0.42 : 0.24), radius: context.isPlaying ? 28 : 14, y: context.isPlaying ? 16 : 8)
                    .animation(.spring(response: 0.48, dampingFraction: 0.72), value: context.isPlaying)
                    .onTapGesture {
                        context.onOpenLyrics()
                    }

                    Spacer(minLength: 2)

                    // Bold left-aligned title + subtitle + favorite/more pills
                    HStack(alignment: .center, spacing: 12) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(context.trackTitle)
                                .font(.system(size: isCompact ? 20 : 23, weight: .bold, design: .rounded))
                                .foregroundStyle(.white)
                                .lineLimit(1)

                            Button {
                                context.onTapArtist()
                            } label: {
                                HStack(spacing: 5) {
                                    Text(context.trackArtist)
                                        .lineLimit(1)
                                    if let album = context.trackAlbum {
                                        Text("— \(album)")
                                            .lineLimit(1)
                                            .foregroundStyle(.white.opacity(0.54))
                                    }
                                }
                                .font(.system(size: isCompact ? 14 : 16, weight: .medium))
                                .foregroundStyle(.white.opacity(0.76))
                            }
                            .buttonStyle(.plain)
                        }

                        Spacer(minLength: 8)

                        HStack(spacing: 8) {
                            Button {
                                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                context.onToggleFavorite()
                            } label: {
                                Image(systemName: context.isFavorite ? "star.fill" : "star")
                                    .font(.system(size: 14, weight: .bold))
                                    .foregroundStyle(context.isFavorite ? Color(red: 1.0, green: 0.82, blue: 0.34) : .white.opacity(0.88))
                                    .frame(width: 34, height: 34)
                                    .background(Color.white.opacity(0.16), in: Circle())
                            }
                            .buttonStyle(TactileScaleButtonStyle(pressedScale: 0.90))
                            .accessibilityLabel(context.isFavorite ? "取消收藏" : "收藏")

                            Button {
                                context.onOpenMoreTools()
                            } label: {
                                Image(systemName: "ellipsis")
                                    .font(.system(size: 14, weight: .bold))
                                    .foregroundStyle(.white.opacity(0.9))
                                    .frame(width: 34, height: 34)
                                    .background(Color.white.opacity(0.16), in: Circle())
                            }
                            .buttonStyle(TactileScaleButtonStyle(pressedScale: 0.90))
                            .accessibilityLabel("更多工具")
                        }
                    }

                    // Live 2-line synced lyric snippet preview (tap to jump to full lyrics)
                    liveLyricPreviewCard

                    // Thick Apple-Music expanding capsule scrubber
                    appleMusicScrubber

                    // Centered large transport controls
                    HStack(spacing: isCompact ? 34 : 44) {
                        Button {
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            context.onPrevious()
                        } label: {
                            Image(systemName: "backward.fill")
                                .font(.system(size: isCompact ? 28 : 32, weight: .bold))
                                .foregroundStyle(.white)
                                .frame(width: 52, height: 52)
                        }
                        .buttonStyle(TactileScaleButtonStyle(pressedScale: 0.88))
                        .accessibilityLabel("上一首")

                        Button {
                            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                            context.onTogglePlayPause()
                        } label: {
                            Group {
                                if context.isLoading {
                                    ProgressView()
                                        .tint(.white)
                                        .scaleEffect(1.3)
                                } else {
                                    Image(systemName: context.isPlaying ? "pause.fill" : "play.fill")
                                        .font(.system(size: isCompact ? 40 : 46, weight: .bold))
                                        .foregroundStyle(.white)
                                        .offset(x: context.isPlaying ? 0 : 2)
                                }
                            }
                            .frame(width: 68, height: 64)
                        }
                        .buttonStyle(TactileScaleButtonStyle(pressedScale: 0.86))
                        .accessibilityLabel(context.isPlaying ? "暂停" : "播放")

                        Button {
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            context.onNext()
                        } label: {
                            Image(systemName: "forward.fill")
                                .font(.system(size: isCompact ? 28 : 32, weight: .bold))
                                .foregroundStyle(.white)
                                .frame(width: 52, height: 52)
                        }
                        .buttonStyle(TactileScaleButtonStyle(pressedScale: 0.88))
                        .accessibilityLabel("下一首")
                    }
                    .padding(.vertical, isCompact ? 2 : 6)

                    // Apple-Music style capsule volume slider
                    SkinVolumeCapsuleBar(volume: $systemVolume)

                    // Bottom Lyrics / AirPlay / EQ / Mode / Queue bar
                    HStack {
                        bottomIconButton(systemName: "quote.bubble", label: "歌词", active: context.player.lyrics != nil) {
                            context.onOpenLyrics()
                        }
                        Spacer()
                        AirPlayRoutePickerView(
                            tintColor: UIColor.white.withAlphaComponent(0.72),
                            activeTintColor: UIColor(context.accentPrimary)
                        )
                        .frame(width: 36, height: 36)
                        .accessibilityLabel("隔空播放")
                        Spacer()
                        bottomIconButton(systemName: "slider.horizontal.3", label: "均衡器", active: context.player.equalizerSettings.isEnabled) {
                            context.onOpenEqualizer()
                        }
                        Spacer()
                        bottomIconButton(systemName: context.player.playMode.systemImage, label: context.player.playMode.displayName, active: false) {
                            context.onCyclePlayMode()
                        }
                        Spacer()
                        bottomIconButton(systemName: "list.bullet", label: "播放队列", active: false) {
                            context.onOpenQueue()
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.bottom, 6)
                }
                .padding(.horizontal, 26)
                .padding(.top, 10)
            }
        }
    }

    private var fluidBackground: some View {
        ZStack {
            Color(red: 0.06, green: 0.06, blue: 0.09)

            ArtworkView(
                url: context.track?.artworkURL,
                seed: context.artworkSeed,
                cornerRadius: 0,
                icon: "music.note",
                iconSize: 40,
                ambientShadow: false,
                maxPixelSize: 180
            )
            .blur(radius: 68, opaque: true)
            .scaleEffect(1.32)
            .opacity(0.68)

            LinearGradient(
                colors: [
                    context.accentPrimary.opacity(0.36),
                    context.accentSecondary.opacity(0.24),
                    Color.black.opacity(0.62)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )

            LinearGradient(
                colors: [
                    Color.black.opacity(0.22),
                    Color.clear,
                    Color.black.opacity(0.56)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
        }
    }

    private var topBar: some View {
        HStack {
            if let onDismiss = context.onDismiss {
                Button(action: onDismiss) {
                    Image(systemName: "chevron.down")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(.white.opacity(0.84))
                        .frame(width: 34, height: 34)
                        .background(Color.white.opacity(0.14), in: Circle())
                }
                .buttonStyle(.plain)
            } else {
                Spacer().frame(width: 34)
            }

            Spacer()

            Capsule()
                .fill(Color.white.opacity(0.34))
                .frame(width: 38, height: 5)

            Spacer()

            if let openPicker = context.onOpenArchitecturePicker {
                Button(action: openPicker) {
                    Image(systemName: "square.grid.2x2")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.86))
                        .frame(width: 34, height: 34)
                        .background(Color.white.opacity(0.14), in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("切换播放器架构皮肤")
            } else if context.canDownloadOnline {
                Button(action: context.onDownload) {
                    Image(systemName: "arrow.down.circle")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.84))
                        .frame(width: 34, height: 34)
                        .background(Color.white.opacity(0.14), in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("下载歌曲")
            } else {
                Spacer().frame(width: 34)
            }
        }
    }

    private var liveLyricPreviewCard: some View {
        let pair = context.liveLyricPair()
        return Button {
            context.onOpenLyrics()
        } label: {
            VStack(alignment: .leading, spacing: 3) {
                Text(pair.primary)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.95))
                    .lineLimit(1)
                    .contentTransition(.opacity)
                if let secondary = pair.secondary {
                    Text(secondary)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(.white.opacity(0.50))
                        .lineLimit(1)
                        .contentTransition(.opacity)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(Color.white.opacity(0.10), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.14), lineWidth: 0.7)
            )
            .animation(.easeInOut(duration: 0.22), value: pair.primary)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("打开完整歌词")
    }

    private var appleMusicScrubber: some View {
        let maxDuration = max(context.player.duration, context.player.currentTime, 1)
        let displayedTime = isScrubbing ? scrubValue : context.player.currentTime
        let remaining = max(0, maxDuration - displayedTime)

        return VStack(spacing: 8) {
            SkinInteractiveBar(
                progress: displayedTime / maxDuration,
                restHeight: 7,
                activeHeight: 12,
                trackColor: Color.white.opacity(0.24),
                fillStyle: AnyShapeStyle(
                    LinearGradient(
                        colors: [.white, .white.opacity(0.86)],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                ),
                isDragging: $isScrubbing,
                onScrubChanged: { ratio in
                    scrubValue = ratio * maxDuration
                },
                onScrubEnded: { ratio in
                    let target = ratio * maxDuration
                    scrubValue = target
                    context.onSeek(target)
                }
            )

            HStack {
                Text(skinFormatTime(displayedTime))
                    .font(.system(size: 11, weight: .semibold).monospacedDigit())
                    .foregroundStyle(.white.opacity(isScrubbing ? 0.95 : 0.62))

                Spacer()

                HStack(spacing: 4) {
                    Image(systemName: "waveform")
                        .font(.system(size: 9, weight: .bold))
                    Text(context.formattedQualityBadge)
                        .font(.system(size: 10, weight: .bold, design: .rounded))
                }
                .foregroundStyle(.white.opacity(0.86))
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(Color.white.opacity(0.15), in: Capsule())

                Spacer()

                Text("-\(skinFormatTime(remaining))")
                    .font(.system(size: 11, weight: .semibold).monospacedDigit())
                    .foregroundStyle(.white.opacity(isScrubbing ? 0.95 : 0.62))
            }
        }
    }

    private func bottomIconButton(
        systemName: String,
        label: String,
        active: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            action()
        } label: {
            Image(systemName: systemName)
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(active ? .white : .white.opacity(0.68))
                .frame(width: 38, height: 38)
                .background(active ? Color.white.opacity(0.16) : Color.clear, in: Circle())
        }
        .buttonStyle(TactileScaleButtonStyle(pressedScale: 0.90))
        .accessibilityLabel(label)
    }
}

// MARK: - 2. Classic Vinyl Deck Skin

@MainActor
private final class VinylSpinClock {
    private var accumulatedDegrees: Double = 0
    private var lastTick: Date?
    private let degreesPerSecond: Double = 42.0

    func angle(at date: Date, isPlaying: Bool) -> Double {
        defer { lastTick = date }
        guard isPlaying, let lastTick else { return accumulatedDegrees }
        let dt = min(0.15, max(0, date.timeIntervalSince(lastTick)))
        accumulatedDegrees = (accumulatedDegrees + dt * degreesPerSecond).truncatingRemainder(dividingBy: 360)
        return accumulatedDegrees
    }
}

struct ClassicVinylDeckSkinView: View {
    let context: NowPlayingSkinContext

    @State private var spinClock = VinylSpinClock()
    @State private var isScrubbing = false
    @State private var scrubValue: TimeInterval = 0

    private let warmAmber = Color(red: 1.0, green: 0.72, blue: 0.28)
    private let brassGold = Color(red: 0.85, green: 0.72, blue: 0.46)
    private let ivoryText = Color(red: 0.96, green: 0.94, blue: 0.89)

    var body: some View {
        GeometryReader { geo in
            let isCompact = geo.size.height < 700
            let platterDiameter = min(geo.size.width - 54, isCompact ? 242 : 302)

            ZStack {
                turntablePlinthBackground
                    .ignoresSafeArea()

                VStack(spacing: isCompact ? 12 : 16) {
                    // Audiophile hardware top bezel
                    HStack(spacing: 10) {
                        if let onDismiss = context.onDismiss {
                            Button(action: onDismiss) {
                                Image(systemName: "chevron.down")
                                    .font(.system(size: 13, weight: .bold))
                                    .foregroundStyle(ivoryText.opacity(0.85))
                                    .frame(width: 32, height: 32)
                                    .background(Color.white.opacity(0.08), in: Circle())
                            }
                            .buttonStyle(.plain)
                        }

                        // 33⅓ RPM warm amber LED indicator
                        HStack(spacing: 6) {
                            Circle()
                                .fill(context.isPlaying ? warmAmber : warmAmber.opacity(0.25))
                                .frame(width: 8, height: 8)
                                .shadow(color: context.isPlaying ? warmAmber.opacity(0.95) : .clear, radius: 6)
                            Text("33⅓ RPM")
                                .font(.system(size: 11, weight: .bold, design: .monospaced))
                                .foregroundStyle(context.isPlaying ? warmAmber : ivoryText.opacity(0.55))
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(Color.black.opacity(0.45), in: Capsule())
                        .overlay(Capsule().strokeBorder(brassGold.opacity(0.32), lineWidth: 0.8))

                        Spacer()

                        Text(context.formattedQualityBadge)
                            .font(.system(size: 10, weight: .semibold, design: .monospaced))
                            .foregroundStyle(brassGold)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 5)
                            .background(Color.black.opacity(0.38), in: Capsule())
                            .overlay(Capsule().strokeBorder(brassGold.opacity(0.35), lineWidth: 0.7))

                        Button(action: context.onOpenMoreTools) {
                            Image(systemName: "ellipsis")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(ivoryText.opacity(0.85))
                                .frame(width: 32, height: 32)
                                .background(Color.white.opacity(0.08), in: Circle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("更多工具")
                    }

                    Spacer(minLength: 2)

                    // Turntable platter + grooved vinyl + articulating tonearm
                    ZStack(alignment: .topTrailing) {
                        vinylPlatterStage(diameter: platterDiameter)
                            .frame(width: platterDiameter, height: platterDiameter)
                            .onTapGesture {
                                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                                context.onTogglePlayPause()
                            }

                        // Articulating mechanical tonearm: 22° playing, 0° parked
                        MechanicalTonearmView(isEngaged: context.isPlaying)
                            .frame(width: platterDiameter * 0.42, height: platterDiameter * 0.72)
                            .offset(x: platterDiameter * 0.08, y: -platterDiameter * 0.04)
                            .onTapGesture {
                                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                                context.onTogglePlayPause()
                            }
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 4)

                    Spacer(minLength: 2)

                    // Track metadata + favorite/download
                    HStack(alignment: .center, spacing: 12) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(context.trackTitle)
                                .font(.system(size: isCompact ? 19 : 22, weight: .bold, design: .serif))
                                .foregroundStyle(ivoryText)
                                .lineLimit(1)

                            Button(action: context.onTapArtist) {
                                HStack(spacing: 5) {
                                    Text(context.trackArtist)
                                        .lineLimit(1)
                                    if let album = context.trackAlbum {
                                        Text("· \(album)")
                                            .lineLimit(1)
                                            .foregroundStyle(brassGold.opacity(0.75))
                                    }
                                }
                                .font(.system(size: 13.5, weight: .medium))
                                .foregroundStyle(ivoryText.opacity(0.72))
                            }
                            .buttonStyle(.plain)
                        }

                        Spacer(minLength: 6)

                        if context.canDownloadOnline {
                            Button(action: context.onDownload) {
                                Image(systemName: "arrow.down.to.line")
                                    .font(.system(size: 14, weight: .semibold))
                                    .foregroundStyle(brassGold)
                                    .frame(width: 34, height: 34)
                                    .background(Color.black.opacity(0.35), in: Circle())
                                    .overlay(Circle().strokeBorder(brassGold.opacity(0.35), lineWidth: 0.8))
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("下载歌曲")
                        }

                        Button {
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            context.onToggleFavorite()
                        } label: {
                            Image(systemName: context.isFavorite ? "heart.fill" : "heart")
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(context.isFavorite ? Color(red: 0.96, green: 0.36, blue: 0.44) : brassGold)
                                .frame(width: 34, height: 34)
                                .background(Color.black.opacity(0.35), in: Circle())
                                .overlay(Circle().strokeBorder(brassGold.opacity(0.35), lineWidth: 0.8))
                        }
                        .buttonStyle(TactileScaleButtonStyle(pressedScale: 0.90))
                        .accessibilityLabel(context.isFavorite ? "取消收藏" : "收藏")
                    }

                    // Brass progress bar
                    vinylScrubber

                    // Vintage tactile aluminum/gunmetal hardware control deck
                    vintageControlDeck(isCompact: isCompact)
                }
                .padding(.horizontal, 24)
                .padding(.vertical, 12)
            }
        }
    }

    private var turntablePlinthBackground: some View {
        ZStack {
            LinearGradient(
                colors: [
                    Color(red: 0.14, green: 0.11, blue: 0.09),
                    Color(red: 0.09, green: 0.075, blue: 0.065),
                    Color(red: 0.06, green: 0.05, blue: 0.045)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )

            RadialGradient(
                colors: [
                    context.accentPrimary.opacity(0.22),
                    warmAmber.opacity(0.08),
                    Color.clear
                ],
                center: .center,
                startRadius: 30,
                endRadius: 340
            )
        }
    }

    private func vinylPlatterStage(diameter: CGFloat) -> some View {
        TimelineView(.animation(paused: !context.isPlaying)) { timeline in
            let angle = spinClock.angle(at: timeline.date, isPlaying: context.isPlaying)
            let vinylDiameter = diameter * 0.88
            let labelDiameter = vinylDiameter * 0.37

            ZStack {
                // Brushed aluminum outer platter with perimeter strobe dots
                Circle()
                    .fill(
                        AngularGradient(
                            colors: [
                                Color(white: 0.56),
                                Color(white: 0.78),
                                Color(white: 0.42),
                                Color(white: 0.74),
                                Color(white: 0.52),
                                Color(white: 0.56)
                            ],
                            center: .center
                        )
                    )
                    .shadow(color: .black.opacity(0.65), radius: 22, y: 12)

                // Strobe dots around brushed platter bevel (rotates with platter)
                Canvas { ctx, size in
                    let center = CGPoint(x: size.width / 2, y: size.height / 2)
                    let outerR = size.width * 0.478
                    let innerR = size.width * 0.456
                    let dotCount = 72
                    for i in 0..<dotCount {
                        let theta = (Double(i) / Double(dotCount)) * .pi * 2.0
                        let p1 = CGPoint(x: center.x + cos(theta) * outerR, y: center.y + sin(theta) * outerR)
                        let r1: CGFloat = i.isMultiple(of: 2) ? 1.8 : 1.15
                        ctx.fill(
                            Path(ellipseIn: CGRect(x: p1.x - r1, y: p1.y - r1, width: r1 * 2, height: r1 * 2)),
                            with: .color(Color.black.opacity(0.58))
                        )
                        if i.isMultiple(of: 3) {
                            let p2 = CGPoint(x: center.x + cos(theta) * innerR, y: center.y + sin(theta) * innerR)
                            ctx.fill(
                                Path(ellipseIn: CGRect(x: p2.x - 1.1, y: p2.y - 1.1, width: 2.2, height: 2.2)),
                                with: .color(Color.white.opacity(0.32))
                            )
                        }
                    }
                }
                .rotationEffect(.degrees(angle))

                // Black grooved vinyl LP record
                ZStack {
                    Circle()
                        .fill(
                            RadialGradient(
                                colors: [Color(white: 0.14), Color(white: 0.05), Color(white: 0.09)],
                                center: .center,
                                startRadius: labelDiameter * 0.45,
                                endRadius: vinylDiameter * 0.5
                            )
                        )

                    // Concentric radial micro-grooves
                    Canvas { ctx, size in
                        let center = CGPoint(x: size.width / 2, y: size.height / 2)
                        let minR = size.width * 0.21
                        let maxR = size.width * 0.485
                        let grooveCount = 26
                        for idx in 0..<grooveCount {
                            let t = CGFloat(idx) / CGFloat(grooveCount - 1)
                            let r = minR + (maxR - minR) * t
                            let rect = CGRect(x: center.x - r, y: center.y - r, width: r * 2, height: r * 2)
                            let alpha: Double = idx.isMultiple(of: 5) ? 0.17 : 0.08
                            ctx.stroke(Path(ellipseIn: rect), with: .color(Color.white.opacity(alpha)), lineWidth: 0.65)
                        }
                    }

                    // Anisotropic specular reflections (stationary light cone)
                    Circle()
                        .fill(
                            AngularGradient(
                                colors: [
                                    .clear,
                                    Color.white.opacity(0.16),
                                    .clear,
                                    .clear,
                                    Color.white.opacity(0.13),
                                    .clear
                                ],
                                center: .center
                            )
                        )
                        .allowsHitTesting(false)

                    // Rotating center paper artwork label
                    ArtworkView(
                        url: context.track?.artworkURL,
                        seed: context.artworkSeed,
                        cornerRadius: labelDiameter / 2,
                        icon: "opticaldisc",
                        iconSize: 28,
                        ambientShadow: false,
                        maxPixelSize: 360
                    )
                    .frame(width: labelDiameter, height: labelDiameter)
                    .clipShape(Circle())
                    .overlay(Circle().strokeBorder(brassGold.opacity(0.75), lineWidth: 1.8))
                    .rotationEffect(.degrees(angle))

                    // Machined brass center spindle pin
                    Circle()
                        .fill(
                            RadialGradient(
                                colors: [Color(white: 0.94), brassGold, Color(white: 0.28)],
                                center: .topLeading,
                                startRadius: 1,
                                endRadius: 9
                            )
                        )
                        .frame(width: 14, height: 14)
                        .overlay(Circle().strokeBorder(Color.black.opacity(0.65), lineWidth: 1))
                }
                .frame(width: vinylDiameter, height: vinylDiameter)
                .overlay(Circle().strokeBorder(Color.black.opacity(0.75), lineWidth: 1.5))

                // Warm amber strobe lamp glow at 7-o'clock platter edge
                Circle()
                    .fill(context.isPlaying ? warmAmber.opacity(0.45) : Color.clear)
                    .frame(width: 24, height: 24)
                    .blur(radius: 8)
                    .offset(x: -diameter * 0.44, y: diameter * 0.24)
            }
        }
    }

    private var vinylScrubber: some View {
        let maxDuration = max(context.player.duration, context.player.currentTime, 1)
        let displayedTime = isScrubbing ? scrubValue : context.player.currentTime

        return VStack(spacing: 6) {
            SkinInteractiveBar(
                progress: displayedTime / maxDuration,
                restHeight: 5,
                activeHeight: 9,
                trackColor: Color.white.opacity(0.15),
                fillStyle: AnyShapeStyle(
                    LinearGradient(
                        colors: [brassGold, warmAmber],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                ),
                isDragging: $isScrubbing,
                onScrubChanged: { scrubValue = $0 * maxDuration },
                onScrubEnded: { ratio in
                    let target = ratio * maxDuration
                    scrubValue = target
                    context.onSeek(target)
                }
            )

            HStack {
                Text(skinFormatTime(displayedTime))
                Spacer()
                Button(action: context.onOpenLyrics) {
                    Text(context.liveLyricPair().primary)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(brassGold.opacity(0.85))
                        .lineLimit(1)
                }
                .buttonStyle(.plain)
                Spacer()
                Text(skinFormatTime(maxDuration))
            }
            .font(.system(size: 11, weight: .medium, design: .monospaced))
            .foregroundStyle(ivoryText.opacity(0.55))
        }
    }

    private func vintageControlDeck(isCompact: Bool) -> some View {
        VStack(spacing: 12) {
            HStack(spacing: isCompact ? 14 : 20) {
                tactileDeckKey(systemName: context.player.playMode.systemImage, label: context.player.playMode.displayName, size: 42) {
                    context.onCyclePlayMode()
                }
                tactileDeckKey(systemName: "backward.fill", label: "上一首", size: 48) {
                    context.onPrevious()
                }

                // Embossed START / STOP mechanical turntable switch
                Button {
                    UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                    context.onTogglePlayPause()
                } label: {
                    VStack(spacing: 3) {
                        if context.isLoading {
                            ProgressView().tint(warmAmber)
                        } else {
                            Image(systemName: context.isPlaying ? "pause.fill" : "play.fill")
                                .font(.system(size: 20, weight: .bold))
                                .foregroundStyle(ivoryText)
                        }
                        Text(context.isPlaying ? "STOP" : "START")
                            .font(.system(size: 8.5, weight: .bold, design: .monospaced))
                            .foregroundStyle(context.isPlaying ? warmAmber : brassGold.opacity(0.75))
                    }
                    .frame(width: 72, height: 54)
                    .background(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(
                                LinearGradient(
                                    colors: [Color(white: 0.28), Color(white: 0.14)],
                                    startPoint: .top,
                                    endPoint: .bottom
                                )
                            )
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(context.isPlaying ? warmAmber.opacity(0.8) : brassGold.opacity(0.45), lineWidth: 1.2)
                    )
                    .shadow(color: .black.opacity(0.55), radius: 8, y: 4)
                }
                .buttonStyle(TactileScaleButtonStyle(pressedScale: 0.92))
                .accessibilityLabel(context.isPlaying ? "暂停" : "播放")

                tactileDeckKey(systemName: "forward.fill", label: "下一首", size: 48) {
                    context.onNext()
                }
                tactileDeckKey(systemName: "list.bullet", label: "播放队列", size: 42) {
                    context.onOpenQueue()
                }
            }

            HStack(spacing: 14) {
                vintageMiniPill(title: "LYRICS", icon: "quote.bubble", action: context.onOpenLyrics)
                vintageMiniPill(title: "EQ", icon: "slider.horizontal.3", action: context.onOpenEqualizer)
                if let openPicker = context.onOpenArchitecturePicker {
                    vintageMiniPill(title: "SKIN", icon: "square.grid.2x2", action: openPicker)
                }
            }
        }
        .padding(.vertical, 12)
        .padding(.horizontal, 14)
        .background(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(Color.black.opacity(0.36))
                .overlay(
                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .strokeBorder(brassGold.opacity(0.24), lineWidth: 0.9)
                )
        )
    }

    private func tactileDeckKey(systemName: String, label: String, size: CGFloat, action: @escaping () -> Void) -> some View {
        Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            action()
        } label: {
            Image(systemName: systemName)
                .font(.system(size: size > 44 ? 17 : 15, weight: .semibold))
                .foregroundStyle(ivoryText.opacity(0.9))
                .frame(width: size, height: size)
                .background(
                    Circle()
                        .fill(
                            LinearGradient(
                                colors: [Color(white: 0.24), Color(white: 0.12)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                )
                .overlay(Circle().strokeBorder(Color.white.opacity(0.16), lineWidth: 0.9))
        }
        .buttonStyle(TactileScaleButtonStyle(pressedScale: 0.91))
        .accessibilityLabel(label)
    }

    private func vintageMiniPill(title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.system(size: 11, weight: .semibold))
                Text(title)
                    .font(.system(size: 10, weight: .bold, design: .monospaced))
            }
            .foregroundStyle(brassGold)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(Color.white.opacity(0.06), in: Capsule())
            .overlay(Capsule().strokeBorder(brassGold.opacity(0.30), lineWidth: 0.7))
        }
        .buttonStyle(TactileScaleButtonStyle(pressedScale: 0.94))
    }
}

/// Mechanical S-shaped tonearm pivoting cleanly from `0°` (parked) to `22°` (tracking groove).
private struct MechanicalTonearmView: View {
    let isEngaged: Bool

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height
            let pivotX = w * 0.68
            let pivotY = h * 0.16

            ZStack {
                // Gimbal base plate (stationary)
                Circle()
                    .fill(
                        RadialGradient(
                            colors: [Color(white: 0.78), Color(white: 0.34), Color(white: 0.16)],
                            center: .topLeading,
                            startRadius: 2,
                            endRadius: 28
                        )
                    )
                    .frame(width: 46, height: 46)
                    .overlay(Circle().strokeBorder(Color.white.opacity(0.35), lineWidth: 1))
                    .shadow(color: .black.opacity(0.55), radius: 8, y: 4)
                    .position(x: pivotX, y: pivotY)

                // Pivoting arm assembly: rotates 22° onto the groove when playing, 0° when parked
                ZStack {
                    // Counterweight cylinder behind pivot
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [Color(white: 0.72), Color(white: 0.25)],
                                startPoint: .leading,
                                endPoint: .trailing
                            )
                        )
                        .frame(width: 14, height: 22)
                        .position(x: pivotX, y: pivotY - 22)

                    // S-curved chrome tonearm tube
                    Path { path in
                        path.move(to: CGPoint(x: pivotX, y: pivotY))
                        path.addCurve(
                            to: CGPoint(x: w * 0.44, y: h * 0.78),
                            control1: CGPoint(x: pivotX + 4, y: h * 0.46),
                            control2: CGPoint(x: w * 0.56, y: h * 0.64)
                        )
                    }
                    .stroke(
                        LinearGradient(
                            colors: [Color(white: 0.92), Color(white: 0.56), Color(white: 0.88)],
                            startPoint: .leading,
                            endPoint: .trailing
                        ),
                        style: StrokeStyle(lineWidth: 5, lineCap: .round)
                    )
                    .shadow(color: .black.opacity(0.55), radius: 4, x: 2, y: 4)

                    // Angled headshell & cartridge stylus
                    RoundedRectangle(cornerRadius: 3, style: .continuous)
                        .fill(Color(white: 0.14))
                        .frame(width: 16, height: 28)
                        .overlay(
                            RoundedRectangle(cornerRadius: 3, style: .continuous)
                                .strokeBorder(Color(red: 0.85, green: 0.72, blue: 0.46).opacity(0.75), lineWidth: 1)
                        )
                        .overlay(alignment: .bottom) {
                            Circle()
                                .fill(Color(red: 1.0, green: 0.72, blue: 0.28))
                                .frame(width: 4, height: 4)
                                .offset(y: -3)
                        }
                        .rotationEffect(.degrees(26))
                        .position(x: w * 0.37, y: h * 0.85)

                    // Pivot center screw cap
                    Circle()
                        .fill(Color(white: 0.86))
                        .frame(width: 16, height: 16)
                        .overlay(Circle().strokeBorder(Color.black.opacity(0.5), lineWidth: 1))
                        .position(x: pivotX, y: pivotY)
                }
                .rotationEffect(
                    .degrees(isEngaged ? 22 : 0),
                    anchor: UnitPoint(x: pivotX / max(1, w), y: pivotY / max(1, h))
                )
                .animation(.spring(response: 0.72, dampingFraction: 0.78), value: isEngaged)
            }
        }
        .accessibilityLabel(isEngaged ? "唱臂已落针播放" : "唱臂已归位暂停")
    }
}

// MARK: - 3. Retro TTPlayer / Winamp Hardware Deck Skin

@MainActor
private final class RetroSpectrumPeakTracker {
    private(set) var levels: [Double] = Array(repeating: 0, count: 20)
    private(set) var peaks: [Double] = Array(repeating: 0, count: 20)
    private var peakHoldTicks: [Int] = Array(repeating: 0, count: 20)

    func update(rawBands: [Float], isPlaying: Bool) {
        let count = 20
        for i in 0..<count {
            let target: Double
            if isPlaying, !rawBands.isEmpty {
                let srcIdx = min(rawBands.count - 1, Int(Double(i) / Double(count) * Double(rawBands.count)))
                target = min(1.0, max(0.0, Double(rawBands[srcIdx])))
            } else {
                target = 0
            }

            // Snappy rise, natural decay
            if target >= levels[i] {
                levels[i] = levels[i] * 0.35 + target * 0.65
            } else {
                levels[i] = max(0, levels[i] - 0.065)
            }

            // Peak-hold cap with brief hang before gravity fall
            if levels[i] >= peaks[i] {
                peaks[i] = levels[i]
                peakHoldTicks[i] = 10
            } else if peakHoldTicks[i] > 0 {
                peakHoldTicks[i] -= 1
            } else {
                peaks[i] = max(levels[i], peaks[i] - 0.032)
            }
        }
    }
}

struct RetroTTPlayerSkinView: View {
    let context: NowPlayingSkinContext

    @State private var peakTracker = RetroSpectrumPeakTracker()
    @State private var isScrubbing = false
    @State private var scrubValue: TimeInterval = 0

    private let chassisTop = Color(red: 0.14, green: 0.17, blue: 0.21)
    private let chassisBottom = Color(red: 0.08, green: 0.10, blue: 0.13)
    private let lcdBackground = Color(red: 0.03, green: 0.08, blue: 0.06)
    private let phosphorGreen = Color(red: 0.22, green: 0.98, blue: 0.56)
    private let phosphorDim = Color(red: 0.11, green: 0.34, blue: 0.22)
    private let phosphorAmber = Color(red: 1.0, green: 0.74, blue: 0.20)
    private let phosphorRed = Color(red: 1.0, green: 0.25, blue: 0.32)

    var body: some View {
        ZStack {
            LinearGradient(colors: [chassisTop, chassisBottom], startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea()

            // Subtle horizontal machined scanlines
            Canvas { ctx, size in
                var y: CGFloat = 0
                while y < size.height {
                    ctx.fill(
                        Path(CGRect(x: 0, y: y, width: size.width, height: 1)),
                        with: .color(Color.white.opacity(0.025))
                    )
                    y += 4
                }
            }
            .ignoresSafeArea()
            .allowsHitTesting(false)

            ScrollView(showsIndicators: false) {
                VStack(spacing: 14) {
                    // Classic TTPlayer metallic title bar
                    retroWindowTitleBar

                    // Recessed dark-phosphor LCD Display Module
                    retroLCDModule

                    // Compact cover + synced 2-line phosphor lyric strip
                    retroCoverAndLyricRow

                    // Recessed bevel progress bar
                    retroSeekBar

                    // Tactile square bevel hardware transport deck
                    retroHardwareButtonsDeck
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            }
        }
    }

    private var retroWindowTitleBar: some View {
        HStack(spacing: 8) {
            if let onDismiss = context.onDismiss {
                retroBevelChip("×", active: false, action: onDismiss)
            }

            HStack(spacing: 6) {
                Circle()
                    .fill(context.isPlaying ? phosphorGreen : phosphorAmber)
                    .frame(width: 7, height: 7)
                    .shadow(color: context.isPlaying ? phosphorGreen : phosphorAmber, radius: 4)
                Text("TTPLAYER · 千千静听 XINRAN DECK")
                    .font(.system(size: 11, weight: .bold, design: .monospaced))
                    .foregroundStyle(Color(white: 0.82))
                    .lineLimit(1)
            }

            Spacer()

            if let openPicker = context.onOpenArchitecturePicker {
                retroBevelChip("SKIN", active: true, action: openPicker)
            }
            retroBevelChip("...", active: false, action: context.onOpenMoreTools)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(
            LinearGradient(
                colors: [Color(red: 0.22, green: 0.27, blue: 0.34), Color(red: 0.13, green: 0.16, blue: 0.21)],
                startPoint: .top,
                endPoint: .bottom
            )
        )
        .overlay(bevelBorder(cornerRadius: 6))
        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
    }

    private var retroLCDModule: some View {
        let codecInfo = retroAudioCodecReadout
        let displayedTime = isScrubbing ? scrubValue : context.player.currentTime
        let totalTime = max(context.player.duration, context.player.currentTime, 0)

        return VStack(spacing: 10) {
            // Glowing LED dot-matrix scrolling marquee title
            RetroDotMatrixMarquee(
                text: "\(context.trackTitle)  -  \(context.trackArtist)\(context.trackAlbum.map { "  [\($0)]" } ?? "")   ***   ",
                isActive: context.isPlaying,
                phosphorColor: phosphorGreen
            )
            .frame(height: 26)
            .padding(.horizontal, 8)
            .background(Color.black.opacity(0.45), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .strokeBorder(phosphorDim.opacity(0.6), lineWidth: 0.7)
            )

            // Monospace LCD Readout: TIME / FORMAT / KBPS / STEREO
            HStack(alignment: .center, spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("TIME")
                        .font(.system(size: 8.5, weight: .bold, design: .monospaced))
                        .foregroundStyle(phosphorDim)
                    Text(skinFormatTime(displayedTime))
                        .font(.system(size: 30, weight: .bold, design: .monospaced))
                        .foregroundStyle(phosphorGreen)
                        .shadow(color: phosphorGreen.opacity(0.55), radius: 6)
                        .monospacedDigit()
                    Text("/ \(skinFormatTime(totalTime))")
                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                        .foregroundStyle(phosphorGreen.opacity(0.55))
                        .monospacedDigit()
                }

                Spacer()

                VStack(alignment: .trailing, spacing: 6) {
                    HStack(spacing: 6) {
                        lcdTag(codecInfo.codec, lit: true)
                        lcdTag("\(codecInfo.kbps) KBPS", lit: true)
                    }
                    HStack(spacing: 6) {
                        lcdTag(codecInfo.sampleRate, lit: true)
                        lcdTag("STEREO", lit: true)
                        lcdTag("MONO", lit: false)
                    }
                    HStack(spacing: 6) {
                        Text(context.isPlaying ? "▶ PLAYING" : (context.isLoading ? "◌ BUFFER" : "❚❚ PAUSED"))
                            .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                            .foregroundStyle(context.isPlaying ? phosphorGreen : phosphorAmber)
                    }
                }
            }

            // Live 20-bar segmented Green-Amber-Red peak-hold FFT spectrum analyzer
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("20-BAND FFT SPECTRUM")
                        .font(.system(size: 8.5, weight: .bold, design: .monospaced))
                        .foregroundStyle(phosphorDim)
                    Spacer()
                    Text("PEAK HOLD")
                        .font(.system(size: 8.5, weight: .bold, design: .monospaced))
                        .foregroundStyle(phosphorAmber.opacity(0.75))
                }

                TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { _ in
                    let rawBands = context.player.currentSpectrumBands(count: 24)
                    let _ = peakTracker.update(rawBands: rawBands, isPlaying: context.isPlaying)
                    let levels = peakTracker.levels
                    let peaks = peakTracker.peaks

                    Canvas { ctx, size in
                        let barCount = 20
                        let segments = 12
                        let hGap: CGFloat = 3
                        let vGap: CGFloat = 2
                        let barWidth = (size.width - CGFloat(barCount - 1) * hGap) / CGFloat(barCount)
                        let segHeight = (size.height - CGFloat(segments - 1) * vGap) / CGFloat(segments)

                        for bar in 0..<barCount {
                            let level = levels[bar]
                            let peak = peaks[bar]
                            let litSegments = Int((level * Double(segments)).rounded(.up))
                            let peakSegment = min(segments - 1, max(0, Int((peak * Double(segments)).rounded(.down))))
                            let x = CGFloat(bar) * (barWidth + hGap)

                            for seg in 0..<segments {
                                let y = size.height - CGFloat(seg + 1) * segHeight - CGFloat(seg) * vGap
                                let rect = CGRect(x: x, y: y, width: barWidth, height: segHeight)
                                let segColor: Color = {
                                    if seg >= 10 { return phosphorRed }
                                    if seg >= 7 { return phosphorAmber }
                                    return phosphorGreen
                                }()

                                if seg < litSegments {
                                    ctx.fill(Path(roundedRect: rect, cornerRadius: 1), with: .color(segColor))
                                } else if peak > 0.04 && seg == peakSegment {
                                    ctx.fill(Path(roundedRect: rect, cornerRadius: 1), with: .color(Color.white.opacity(0.92)))
                                } else {
                                    ctx.fill(Path(roundedRect: rect, cornerRadius: 1), with: .color(phosphorDim.opacity(0.24)))
                                }
                            }
                        }
                    }
                    .frame(height: 92)
                }
            }
            .padding(8)
            .background(Color.black.opacity(0.52), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .strokeBorder(phosphorDim.opacity(0.5), lineWidth: 0.7)
            )
        }
        .padding(12)
        .background(lcdBackground)
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(Color(white: 0.32), lineWidth: 1.5)
        )
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .shadow(color: .black.opacity(0.65), radius: 10, y: 4)
    }

    private var retroCoverAndLyricRow: some View {
        let pair = context.liveLyricPair()
        return HStack(spacing: 12) {
            ArtworkView(
                url: context.track?.artworkURL,
                seed: context.artworkSeed,
                cornerRadius: 6,
                icon: "music.note",
                iconSize: 22,
                ambientShadow: false,
                maxPixelSize: 220
            )
            .frame(width: 64, height: 64)
            .overlay(bevelBorder(cornerRadius: 6))

            Button(action: context.onOpenLyrics) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(pair.primary)
                        .font(.system(size: 12.5, weight: .semibold, design: .monospaced))
                        .foregroundStyle(phosphorGreen)
                        .lineLimit(1)
                    Text(pair.secondary ?? context.trackArtist)
                        .font(.system(size: 11, weight: .medium, design: .monospaced))
                        .foregroundStyle(phosphorGreen.opacity(0.55))
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 10)
                .padding(.vertical, 10)
                .background(lcdBackground, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .strokeBorder(Color(white: 0.28), lineWidth: 1)
                )
            }
            .buttonStyle(.plain)

            VStack(spacing: 6) {
                retroBevelChip(context.isFavorite ? "♥" : "♡", active: context.isFavorite) {
                    context.onToggleFavorite()
                }
                if context.canDownloadOnline {
                    retroBevelChip("DL", active: false, action: context.onDownload)
                } else {
                    retroBevelChip("ART", active: false, action: context.onTapArtist)
                }
            }
        }
    }

    private var retroSeekBar: some View {
        let maxDuration = max(context.player.duration, context.player.currentTime, 1)
        let displayedTime = isScrubbing ? scrubValue : context.player.currentTime

        return VStack(spacing: 6) {
            SkinInteractiveBar(
                progress: displayedTime / maxDuration,
                restHeight: 10,
                activeHeight: 12,
                trackColor: lcdBackground,
                fillStyle: AnyShapeStyle(
                    LinearGradient(
                        colors: [phosphorDim, phosphorGreen],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                ),
                cornerRadius: 3,
                showSquareThumb: true,
                isDragging: $isScrubbing,
                onScrubChanged: { scrubValue = $0 * maxDuration },
                onScrubEnded: { ratio in
                    let target = ratio * maxDuration
                    scrubValue = target
                    context.onSeek(target)
                }
            )
            .overlay(
                RoundedRectangle(cornerRadius: 3, style: .continuous)
                    .strokeBorder(Color(white: 0.34), lineWidth: 0.9)
                    .allowsHitTesting(false)
            )
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(Color(red: 0.11, green: 0.14, blue: 0.18), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        .overlay(bevelBorder(cornerRadius: 6))
    }

    private var retroHardwareButtonsDeck: some View {
        VStack(spacing: 10) {
            // Primary square bevel hardware transport keys: |<  |>  ||  >|
            HStack(spacing: 8) {
                retroSquareKey("|<", subtitle: "PREV", active: false) {
                    context.onPrevious()
                }
                retroSquareKey("|>", subtitle: "PLAY", active: context.isPlaying) {
                    if !context.isPlaying {
                        context.onTogglePlayPause()
                    }
                }
                retroSquareKey("||", subtitle: "PAUSE", active: !context.isPlaying && context.track != nil) {
                    if context.isPlaying {
                        context.onTogglePlayPause()
                    } else {
                        context.onTogglePlayPause()
                    }
                }
                retroSquareKey(">|", subtitle: "NEXT", active: false) {
                    context.onNext()
                }
            }

            // Secondary hardware toggle keys: EQ  PL  LRC  MODE
            HStack(spacing: 8) {
                retroSquareKey("EQ", subtitle: "TONE", active: context.player.equalizerSettings.isEnabled) {
                    context.onOpenEqualizer()
                }
                retroSquareKey("PL", subtitle: "QUEUE", active: false) {
                    context.onOpenQueue()
                }
                retroSquareKey("LRC", subtitle: "LYRIC", active: context.player.lyrics != nil) {
                    context.onOpenLyrics()
                }
                retroSquareKey(retroPlayModeToken, subtitle: "MODE", active: true) {
                    context.onCyclePlayMode()
                }
            }
        }
        .padding(10)
        .background(Color(red: 0.11, green: 0.14, blue: 0.18), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(bevelBorder(cornerRadius: 8))
    }

    private var retroPlayModeToken: String {
        switch context.player.playMode {
        case .sequential: return "SEQ"
        case .loopAll: return "ALL"
        case .loopOne: return "ONE"
        case .shuffle: return "SHF"
        }
    }

    private var retroAudioCodecReadout: (codec: String, kbps: String, sampleRate: String) {
        let quality = context.player.activeQuality ?? context.player.preferredQuality
        switch quality {
        case .q128k: return ("MP3", "128", "44.1 kHz")
        case .q320k: return ("MP3", "320", "44.1 kHz")
        case .flac: return ("FLAC", "1024", "44.1 kHz")
        case .flac24bit: return ("FLAC24", "1720", "48.0 kHz")
        case .hires: return ("HI-RES", "2304", "96.0 kHz")
        case .atmos, .atmosPlus: return ("ATMOS", "768", "48.0 kHz")
        case .master: return ("MASTER", "4608", "192 kHz")
        }
    }

    private func lcdTag(_ text: String, lit: Bool) -> some View {
        Text(text)
            .font(.system(size: 9.5, weight: .bold, design: .monospaced))
            .foregroundStyle(lit ? phosphorGreen : phosphorDim.opacity(0.45))
            .padding(.horizontal, 6)
            .padding(.vertical, 3)
            .background(lit ? phosphorGreen.opacity(0.14) : Color.black.opacity(0.25), in: RoundedRectangle(cornerRadius: 3, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 3, style: .continuous)
                    .strokeBorder(lit ? phosphorGreen.opacity(0.48) : phosphorDim.opacity(0.25), lineWidth: 0.6)
            )
    }

    private func retroSquareKey(_ glyph: String, subtitle: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button {
            UIImpactFeedbackGenerator(style: .rigid).impactOccurred()
            action()
        } label: {
            VStack(spacing: 3) {
                Text(glyph)
                    .font(.system(size: 16, weight: .heavy, design: .monospaced))
                    .foregroundStyle(active ? phosphorGreen : Color(white: 0.88))
                    .shadow(color: active ? phosphorGreen.opacity(0.75) : .clear, radius: 4)
                Text(subtitle)
                    .font(.system(size: 8, weight: .bold, design: .monospaced))
                    .foregroundStyle(active ? phosphorGreen.opacity(0.85) : Color(white: 0.56))
            }
            .frame(maxWidth: .infinity)
            .frame(height: 48)
            .background(
                LinearGradient(
                    colors: active
                        ? [Color(red: 0.14, green: 0.22, blue: 0.20), Color(red: 0.09, green: 0.14, blue: 0.14)]
                        : [Color(red: 0.25, green: 0.29, blue: 0.35), Color(red: 0.14, green: 0.17, blue: 0.22)],
                    startPoint: .top,
                    endPoint: .bottom
                )
            )
            .overlay(bevelBorder(cornerRadius: 5, highlight: active ? phosphorGreen.opacity(0.65) : nil))
            .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
        }
        .buttonStyle(TactileScaleButtonStyle(pressedScale: 0.93))
    }

    private func retroBevelChip(_ title: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            action()
        } label: {
            Text(title)
                .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                .foregroundStyle(active ? phosphorGreen : Color(white: 0.85))
                .frame(minWidth: 30, minHeight: 26)
                .padding(.horizontal, 6)
                .background(Color(red: 0.20, green: 0.24, blue: 0.30))
                .overlay(bevelBorder(cornerRadius: 4, highlight: active ? phosphorGreen.opacity(0.6) : nil))
                .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
        }
        .buttonStyle(TactileScaleButtonStyle(pressedScale: 0.92))
    }

    private func bevelBorder(cornerRadius: CGFloat, highlight: Color? = nil) -> some View {
        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            .strokeBorder(
                LinearGradient(
                    colors: [highlight ?? Color.white.opacity(0.32), Color.black.opacity(0.72)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                ),
                lineWidth: 1.1
            )
    }
}

/// LED dot-matrix scrolling marquee for RetroTTPlayerSkinView.
private struct RetroDotMatrixMarquee: View {
    let text: String
    let isActive: Bool
    let phosphorColor: Color

    var body: some View {
        GeometryReader { geo in
            TimelineView(.animation(paused: !isActive)) { timeline in
                let cycleWidth = max(geo.size.width, CGFloat(text.count) * 9.5)
                let speed: CGFloat = 34
                let offset = isActive
                    ? -CGFloat((timeline.date.timeIntervalSinceReferenceDate * Double(speed)).truncatingRemainder(dividingBy: Double(cycleWidth)))
                    : 0

                ZStack(alignment: .leading) {
                    HStack(spacing: 0) {
                        marqueeLabel(width: cycleWidth)
                        marqueeLabel(width: cycleWidth)
                    }
                    .offset(x: offset)

                    // Subtle LED dot-matrix grid overlay
                    Canvas { ctx, size in
                        var x: CGFloat = 0
                        while x < size.width {
                            ctx.fill(Path(CGRect(x: x, y: 0, width: 0.7, height: size.height)), with: .color(.black.opacity(0.28)))
                            x += 3
                        }
                        var y: CGFloat = 0
                        while y < size.height {
                            ctx.fill(Path(CGRect(x: 0, y: y, width: size.width, height: 0.7)), with: .color(.black.opacity(0.28)))
                            y += 3
                        }
                    }
                    .allowsHitTesting(false)
                }
                .frame(width: geo.size.width, height: geo.size.height, alignment: .leading)
                .clipped()
            }
        }
    }

    private func marqueeLabel(width: CGFloat) -> some View {
        Text(text)
            .font(.system(size: 13.5, weight: .bold, design: .monospaced))
            .foregroundStyle(phosphorColor)
            .shadow(color: phosphorColor.opacity(0.7), radius: 4)
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
            .frame(minWidth: width, alignment: .leading)
    }
}

// MARK: - 4. Editorial Magazine Poster Skin

struct EditorialMagazineSkinView: View {
    let context: NowPlayingSkinContext

    @State private var isScrubbing = false
    @State private var scrubValue: TimeInterval = 0

    private let inkCanvas = Color(red: 0.05, green: 0.05, blue: 0.07)
    private let paperWhite = Color(red: 0.97, green: 0.96, blue: 0.94)

    var body: some View {
        GeometryReader { geo in
            let posterHeight = geo.size.height * 0.60

            ZStack(alignment: .top) {
                inkCanvas
                    .ignoresSafeArea()

                // Edge-to-edge full-bleed poster artwork occupying top ~60% with smooth bottom dissolve
                ZStack(alignment: .bottom) {
                    ArtworkView(
                        url: context.track?.artworkURL,
                        seed: context.artworkSeed,
                        cornerRadius: 0,
                        icon: "music.note",
                        iconSize: 56,
                        ambientShadow: false,
                        maxPixelSize: 1080
                    )
                    .frame(width: geo.size.width, height: posterHeight)
                    .clipped()

                    LinearGradient(
                        stops: [
                            .init(color: .clear, location: 0.0),
                            .init(color: inkCanvas.opacity(0.18), location: 0.52),
                            .init(color: inkCanvas.opacity(0.76), location: 0.82),
                            .init(color: inkCanvas, location: 1.0)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                    .frame(height: posterHeight * 0.62)
                }
                .frame(height: posterHeight)
                .ignoresSafeArea(edges: .top)

                // Editorial foreground content
                VStack(spacing: 0) {
                    // Minimal top editorial masthead bar
                    HStack {
                        if let onDismiss = context.onDismiss {
                            Button(action: onDismiss) {
                                Image(systemName: "chevron.down")
                                    .font(.system(size: 14, weight: .semibold))
                                    .foregroundStyle(paperWhite)
                                    .frame(width: 34, height: 34)
                                    .background(Color.black.opacity(0.36), in: Circle())
                            }
                            .buttonStyle(.plain)
                        }

                        Text("ISSUE · \(context.formattedQualityBadge.uppercased())")
                            .font(.system(size: 10, weight: .semibold))
                            .tracking(2.2)
                            .foregroundStyle(paperWhite.opacity(0.92))
                            .padding(.horizontal, 11)
                            .padding(.vertical, 6)
                            .background(Color.black.opacity(0.36), in: Capsule())

                        Spacer()

                        if let openPicker = context.onOpenArchitecturePicker {
                            Button(action: openPicker) {
                                Image(systemName: "square.grid.2x2")
                                    .font(.system(size: 13.5, weight: .semibold))
                                    .foregroundStyle(paperWhite)
                                    .frame(width: 34, height: 34)
                                    .background(Color.black.opacity(0.36), in: Circle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("切换播放器架构皮肤")
                        }

                        Button(action: context.onOpenMoreTools) {
                            Image(systemName: "ellipsis")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(paperWhite)
                                .frame(width: 34, height: 34)
                                .background(Color.black.opacity(0.36), in: Circle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("更多工具")
                    }
                    .padding(.horizontal, 22)
                    .padding(.top, 10)

                    Spacer()

                    // Typography & minimalist control deck over bottom dissolve
                    VStack(alignment: .leading, spacing: 14) {
                        // Uppercase tracked artist / album issue line
                        Button(action: context.onTapArtist) {
                            HStack(spacing: 6) {
                                Text(editorialArtistLine)
                                    .font(.system(size: 11.5, weight: .semibold))
                                    .tracking(2.4)
                                    .foregroundStyle(paperWhite.opacity(0.68))
                                    .lineLimit(1)
                                Image(systemName: "arrow.up.right")
                                    .font(.system(size: 9.5, weight: .bold))
                                    .foregroundStyle(context.accentPrimary)
                            }
                        }
                        .buttonStyle(.plain)

                        // Oversized refined serif display title
                        Text(context.trackTitle)
                            .font(.system(size: 33, weight: .bold, design: .serif))
                            .foregroundStyle(paperWhite)
                            .lineLimit(2)
                            .minimumScaleFactor(0.75)

                        // Editorial pull-quote current lyric line
                        Button(action: context.onOpenLyrics) {
                            Text("“\(context.liveLyricPair().primary)”")
                                .font(.system(size: 13.5, weight: .regular, design: .serif).italic())
                                .foregroundStyle(paperWhite.opacity(0.62))
                                .lineLimit(1)
                        }
                        .buttonStyle(.plain)

                        // Hairline scrubber
                        editorialHairlineScrubber

                        // Floating minimalist transport controls
                        HStack {
                            Button(action: context.onCyclePlayMode) {
                                Image(systemName: context.player.playMode.systemImage)
                                    .font(.system(size: 16, weight: .regular))
                                    .foregroundStyle(paperWhite.opacity(0.62))
                                    .frame(width: 38, height: 38)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(context.player.playMode.displayName)

                            Spacer()

                            Button {
                                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                context.onPrevious()
                            } label: {
                                Image(systemName: "backward.end.fill")
                                    .font(.system(size: 20, weight: .medium))
                                    .foregroundStyle(paperWhite.opacity(0.92))
                                    .frame(width: 44, height: 44)
                            }
                            .buttonStyle(TactileScaleButtonStyle(pressedScale: 0.90))
                            .accessibilityLabel("上一首")

                            Spacer()

                            Button {
                                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                                context.onTogglePlayPause()
                            } label: {
                                ZStack {
                                    Circle()
                                        .fill(paperWhite)
                                        .frame(width: 60, height: 60)
                                        .shadow(color: paperWhite.opacity(0.18), radius: 14, y: 4)
                                    if context.isLoading {
                                        ProgressView().tint(inkCanvas)
                                    } else {
                                        Image(systemName: context.isPlaying ? "pause.fill" : "play.fill")
                                            .font(.system(size: 22, weight: .bold))
                                            .foregroundStyle(inkCanvas)
                                            .offset(x: context.isPlaying ? 0 : 1.5)
                                    }
                                }
                            }
                            .buttonStyle(TactileScaleButtonStyle(pressedScale: 0.90))
                            .accessibilityLabel(context.isPlaying ? "暂停" : "播放")

                            Spacer()

                            Button {
                                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                context.onNext()
                            } label: {
                                Image(systemName: "forward.end.fill")
                                    .font(.system(size: 20, weight: .medium))
                                    .foregroundStyle(paperWhite.opacity(0.92))
                                    .frame(width: 44, height: 44)
                            }
                            .buttonStyle(TactileScaleButtonStyle(pressedScale: 0.90))
                            .accessibilityLabel("下一首")

                            Spacer()

                            Button(action: context.onOpenQueue) {
                                Image(systemName: "list.bullet")
                                    .font(.system(size: 16, weight: .regular))
                                    .foregroundStyle(paperWhite.opacity(0.62))
                                    .frame(width: 38, height: 38)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("播放队列")
                        }
                        .padding(.top, 2)

                        // Understated editorial micro-actions bar
                        HStack(spacing: 18) {
                            editorialMicroAction(title: context.isFavorite ? "LIKED" : "LIKE", icon: context.isFavorite ? "heart.fill" : "heart", tint: context.isFavorite ? Color(red: 0.96, green: 0.36, blue: 0.46) : paperWhite.opacity(0.65), action: context.onToggleFavorite)
                            editorialMicroAction(title: "LYRICS", icon: "quote.bubble", tint: paperWhite.opacity(0.65), action: context.onOpenLyrics)
                            editorialMicroAction(title: "EQ", icon: "slider.horizontal.3", tint: paperWhite.opacity(0.65), action: context.onOpenEqualizer)
                            if context.canDownloadOnline {
                                editorialMicroAction(title: "SAVE", icon: "arrow.down", tint: paperWhite.opacity(0.65), action: context.onDownload)
                            }
                            Spacer()
                        }
                    }
                    .padding(.horizontal, 26)
                    .padding(.bottom, 16)
                }
            }
        }
    }

    private var editorialArtistLine: String {
        if let album = context.trackAlbum {
            return "\(context.trackArtist) · \(album)".uppercased()
        }
        return context.trackArtist.uppercased()
    }

    private var editorialHairlineScrubber: some View {
        let maxDuration = max(context.player.duration, context.player.currentTime, 1)
        let displayedTime = isScrubbing ? scrubValue : context.player.currentTime

        return VStack(spacing: 6) {
            SkinInteractiveBar(
                progress: displayedTime / maxDuration,
                restHeight: 2,
                activeHeight: 5,
                trackColor: paperWhite.opacity(0.22),
                fillStyle: AnyShapeStyle(paperWhite),
                cornerRadius: 1,
                isDragging: $isScrubbing,
                onScrubChanged: { scrubValue = $0 * maxDuration },
                onScrubEnded: { ratio in
                    let target = ratio * maxDuration
                    scrubValue = target
                    context.onSeek(target)
                }
            )

            HStack {
                Text(skinFormatTime(displayedTime))
                Spacer()
                Text(skinFormatTime(maxDuration))
            }
            .font(.system(size: 10.5, weight: .medium).monospacedDigit())
            .foregroundStyle(paperWhite.opacity(0.48))
        }
    }

    private func editorialMicroAction(title: String, icon: String, tint: Color, action: @escaping () -> Void) -> some View {
        Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            action()
        } label: {
            HStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.system(size: 11, weight: .semibold))
                Text(title)
                    .font(.system(size: 10, weight: .semibold))
                    .tracking(1.4)
            }
            .foregroundStyle(tint)
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Shared Interactive Primitives

private struct SkinInteractiveBar: View {
    let progress: Double
    let restHeight: CGFloat
    let activeHeight: CGFloat
    let trackColor: Color
    let fillStyle: AnyShapeStyle
    var cornerRadius: CGFloat? = nil
    var showSquareThumb: Bool = false
    @Binding var isDragging: Bool
    let onScrubChanged: (Double) -> Void
    let onScrubEnded: (Double) -> Void

    var body: some View {
        GeometryReader { geo in
            let width = max(1, geo.size.width)
            let clamped = min(1, max(0, progress.isFinite ? progress : 0))
            let barHeight = isDragging ? activeHeight : restHeight
            let radius = cornerRadius ?? (barHeight / 2)

            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .fill(trackColor)
                    .frame(height: barHeight)

                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .fill(fillStyle)
                    .frame(width: max(barHeight, width * clamped), height: barHeight)

                if showSquareThumb {
                    RoundedRectangle(cornerRadius: 2, style: .continuous)
                        .fill(Color(white: 0.88))
                        .frame(width: 12, height: barHeight + 4)
                        .overlay(
                            RoundedRectangle(cornerRadius: 2, style: .continuous)
                                .strokeBorder(Color.black.opacity(0.5), lineWidth: 0.8)
                        )
                        .offset(x: max(0, min(width - 12, width * clamped - 6)))
                }
            }
            .frame(height: 24)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        if !isDragging {
                            isDragging = true
                            UIImpactFeedbackGenerator(style: .soft).impactOccurred()
                        }
                        let ratio = min(1, max(0, Double(value.location.x / width)))
                        onScrubChanged(ratio)
                    }
                    .onEnded { value in
                        let ratio = min(1, max(0, Double(value.location.x / width)))
                        onScrubEnded(ratio)
                        isDragging = false
                    }
            )
            .animation(.spring(response: 0.24, dampingFraction: 0.82), value: isDragging)
        }
        .frame(height: 24)
    }
}

private struct SkinVolumeCapsuleBar: View {
    @Binding var volume: Float
    @State private var isDragging = false

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "speaker.fill")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.white.opacity(0.62))

            SkinInteractiveBar(
                progress: Double(volume),
                restHeight: 6,
                activeHeight: 10,
                trackColor: Color.white.opacity(0.22),
                fillStyle: AnyShapeStyle(Color.white.opacity(0.88)),
                isDragging: $isDragging,
                onScrubChanged: { ratio in
                    volume = Float(ratio)
                },
                onScrubEnded: { ratio in
                    volume = Float(ratio)
                }
            )

            Image(systemName: "speaker.wave.3.fill")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.white.opacity(0.62))
        }
        .background(
            HiddenSystemVolumeBridge(volume: $volume)
                .frame(width: 1, height: 1)
                .opacity(0.01)
                .allowsHitTesting(false)
        )
    }
}

/// Bridges the custom Apple-Music-style capsule slider to iOS system output volume via `MPVolumeView`.
private struct HiddenSystemVolumeBridge: UIViewRepresentable {
    @Binding var volume: Float

    func makeCoordinator() -> Coordinator {
        Coordinator(volume: $volume)
    }

    func makeUIView(context: Context) -> MPVolumeView {
        let view = MPVolumeView(frame: CGRect(x: 0, y: 0, width: 1, height: 1))
        view.showsVolumeSlider = true
        if let slider = view.subviews.compactMap({ $0 as? UISlider }).first {
            slider.addTarget(context.coordinator, action: #selector(Coordinator.sliderChanged(_:)), for: .valueChanged)
            context.coordinator.slider = slider
        }
        return view
    }

    func updateUIView(_ uiView: MPVolumeView, context: Context) {
        guard let slider = context.coordinator.slider ?? uiView.subviews.compactMap({ $0 as? UISlider }).first else {
            return
        }
        context.coordinator.slider = slider
        if abs(slider.value - volume) > 0.02 {
            slider.setValue(volume, animated: false)
        }
    }

    @MainActor
    final class Coordinator: NSObject {
        var volume: Binding<Float>
        weak var slider: UISlider?

        init(volume: Binding<Float>) {
            self.volume = volume
        }

        @objc func sliderChanged(_ sender: UISlider) {
            if abs(volume.wrappedValue - sender.value) > 0.01 {
                volume.wrappedValue = sender.value
            }
        }
    }
}

private func skinFormatTime(_ seconds: TimeInterval) -> String {
    guard seconds.isFinite && seconds >= 0 else { return "0:00" }
    let total = Int(seconds)
    return String(format: "%d:%02d", total / 60, total % 60)
}
