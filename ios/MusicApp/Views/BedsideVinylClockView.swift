import MusicCore
import SwiftUI
import UIKit

/// Minimalist landscape-first StandBy / desk vinyl clock mode featuring a live spinning turntable,
/// large digital clock, synced lyric line, 60-second OLED burn-in pixel drift, red-tint night mode,
/// dim mode, idle-timer management, and tactile playback controls.
struct BedsideVinylClockView: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.dismiss) private var dismiss
    @Environment(\.verticalSizeClass) private var verticalSizeClass

    @AppStorage("com.hjz101.music.lyricDisplayMode") private var lyricDisplayModeRaw: String = LyricDisplayMode.bilingual.rawValue
    @AppStorage("com.hjz101.music.bedsideNightMode") private var isNightMode: Bool = false
    @AppStorage("com.hjz101.music.bedsideDimMode") private var isDimmed: Bool = false
    @AppStorage("com.hjz101.music.bedsideShowSeconds") private var showSeconds: Bool = false

    @State private var keepScreenAwake: Bool = true
    @State private var showControlsChrome: Bool = true
    @State private var showAmbientSheet: Bool = false
    @State private var hideChromeTask: Task<Void, Never>?

    private static let timeFormatter: DateFormatter = {
        let df = DateFormatter()
        df.dateFormat = "HH:mm"
        return df
    }()

    private static let secondsFormatter: DateFormatter = {
        let df = DateFormatter()
        df.dateFormat = ":ss"
        return df
    }()

    private static let dateFormatter: DateFormatter = {
        let df = DateFormatter()
        df.locale = Locale(identifier: "zh_CN")
        df.dateFormat = "M月d日 EEEE"
        return df
    }()

    var body: some View {
        let player = env.playerService
        let track = player.currentTrack
        let isLandscape = verticalSizeClass == .compact

        TimelineView(.periodic(from: .now, by: 1.0)) { timeline in
            let now = timeline.date
            let drift = oledBurnInOffset(for: now)

            ZStack {
                backgroundLayer(track: track)

                if MetalVisualizerStore.shared.isEnabled && MetalVisualizerStore.shared.enableInBedsideMode {
                    MetalAudioVisualizerStageView(
                        player: player,
                        isSceneActive: env.isSceneActive,
                        primaryColor: AppTheme.accentPrimary,
                        secondaryColor: AppTheme.accentLavender
                    )
                    .ignoresSafeArea()
                    .opacity(0.65)
                    .allowsHitTesting(false)
                }

                Group {
                    if isLandscape {
                        landscapeStage(now: now, player: player, track: track)
                    } else {
                        portraitStage(now: now, player: player, track: track)
                    }
                }
                .offset(x: drift.width, y: drift.height)
                .animation(.easeInOut(duration: 1.4), value: Int(now.timeIntervalSince1970) / 60)
                .opacity(isDimmed ? 0.56 : 1.0)
                .animation(.easeInOut(duration: 0.35), value: isDimmed)

                if showControlsChrome {
                    VStack {
                        topControlBar(player: player)
                        Spacer()
                    }
                    .padding(.horizontal, isLandscape ? 28 : 20)
                    .padding(.top, isLandscape ? 14 : 18)
                    .transition(.opacity)
                }
            }
            .contentShape(Rectangle())
            .onTapGesture {
                withAnimation(.easeInOut(duration: 0.24)) {
                    showControlsChrome.toggle()
                }
                if showControlsChrome {
                    scheduleChromeAutoHide()
                }
            }
        }
        .preferredColorScheme(.dark)
        .statusBarHidden(true)
        .persistentSystemOverlays(.hidden)
        .sheet(isPresented: $showAmbientSheet) {
            AmbientMixerSheet()
                .environment(env)
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
        }
        .onAppear {
            applyKeepAwake(keepScreenAwake)
            scheduleChromeAutoHide()
        }
        .onChange(of: keepScreenAwake) { _, active in
            applyKeepAwake(active)
        }
        .onDisappear {
            hideChromeTask?.cancel()
            applyKeepAwake(false)
        }
    }

    // MARK: - OLED Palette

    private var clockPrimaryColor: Color {
        if isNightMode {
            return Color(red: 0.94, green: 0.28, blue: 0.22)
        }
        return Color(red: 0.97, green: 0.95, blue: 0.90)
    }

    private var clockSecondaryColor: Color {
        if isNightMode {
            return Color(red: 0.72, green: 0.22, blue: 0.18).opacity(0.82)
        }
        return Color.white.opacity(0.62)
    }

    private var accentColor: Color {
        if isNightMode {
            return Color(red: 0.90, green: 0.26, blue: 0.20)
        }
        return Color(red: 0.93, green: 0.76, blue: 0.48)
    }

    // MARK: - Background

    @ViewBuilder
    private func backgroundLayer(track: Track?) -> some View {
        ZStack {
            // Pure true-black OLED canvas
            Color.black.ignoresSafeArea()

            if !isNightMode, !isDimmed, let artURL = track?.artworkURL {
                ArtworkView(
                    url: artURL,
                    seed: track?.title ?? "bedside",
                    cornerRadius: 0,
                    icon: "music.note",
                    iconSize: 0
                )
                .blur(radius: 90)
                .saturation(1.15)
                .opacity(0.18)
                .ignoresSafeArea()
            }

            if isNightMode {
                RadialGradient(
                    colors: [Color(red: 0.26, green: 0.03, blue: 0.02).opacity(0.24), .clear],
                    center: .center,
                    startRadius: 20,
                    endRadius: 360
                )
                .ignoresSafeArea()
            }
        }
        .allowsHitTesting(false)
    }

    // MARK: - Top HUD Bar

    private func topControlBar(player: AudioPlayerService) -> some View {
        HStack(spacing: 10) {
            Button {
                dismiss()
            } label: {
                Label("退出摆台", systemImage: "xmark")
                    .font(.caption.bold())
                    .foregroundStyle(clockPrimaryColor)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(Color.white.opacity(0.10), in: Capsule())
            }
            .buttonStyle(.plain)

            Spacer()

            if let remaining = player.sleepTimerRemaining, remaining > 0 {
                Label(formatRemaining(remaining), systemImage: "moon.zzz.fill")
                    .font(.caption2.monospacedDigit().bold())
                    .foregroundStyle(accentColor)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(Color.white.opacity(0.08), in: Capsule())
            }

            Button {
                showAmbientSheet = true
            } label: {
                Image(systemName: AmbientSoundscapeEngine.shared.isEnabled ? "cloud.rain.fill" : "waveform")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(AmbientSoundscapeEngine.shared.isEnabled ? accentColor : clockSecondaryColor)
                    .frame(width: 36, height: 36)
                    .background(Color.white.opacity(0.10), in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("环境白噪音混音")

            Button {
                withAnimation(.easeInOut(duration: 0.25)) {
                    isNightMode.toggle()
                }
                scheduleChromeAutoHide()
            } label: {
                Label(isNightMode ? "红光夜视" : "夜视", systemImage: isNightMode ? "moon.stars.fill" : "moon.stars")
                    .font(.caption.bold())
                    .foregroundStyle(isNightMode ? Color(red: 0.98, green: 0.34, blue: 0.28) : clockSecondaryColor)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(Color.white.opacity(0.10), in: Capsule())
            }
            .buttonStyle(.plain)

            Button {
                withAnimation(.easeInOut(duration: 0.25)) {
                    isDimmed.toggle()
                }
                scheduleChromeAutoHide()
            } label: {
                Image(systemName: isDimmed ? "sun.min.fill" : "sun.max")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(isDimmed ? accentColor : clockSecondaryColor)
                    .frame(width: 36, height: 36)
                    .background(Color.white.opacity(0.10), in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(isDimmed ? "恢复亮度" : "柔暗省电")

            Button {
                keepScreenAwake.toggle()
                scheduleChromeAutoHide()
            } label: {
                Image(systemName: keepScreenAwake ? "lightbulb.fill" : "lightbulb.slash")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(keepScreenAwake ? accentColor : clockSecondaryColor)
                    .frame(width: 36, height: 36)
                    .background(Color.white.opacity(0.10), in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(keepScreenAwake ? "已开启防息屏" : "已关闭防息屏")
        }
    }

    // MARK: - Landscape StandBy Layout

    private func landscapeStage(now: Date, player: AudioPlayerService, track: Track?) -> some View {
        GeometryReader { geo in
            let discSize = min(geo.size.height * 0.78, geo.size.width * 0.40, 296)
            HStack(spacing: max(24, geo.size.width * 0.05)) {
                BedsideVinylTurntable(
                    track: track,
                    isSpinning: player.status == .playing && env.isSceneActive,
                    playbackRate: player.playbackRate,
                    size: discSize,
                    accentColor: accentColor,
                    isNightMode: isNightMode
                )
                .onTapGesture {
                    triggerLightHaptic()
                    player.togglePlayPause()
                }

                VStack(alignment: .leading, spacing: 14) {
                    Spacer(minLength: 4)

                    clockBlock(now: now, alignment: .leading, compact: geo.size.height < 390)

                    trackAndLyricBlock(player: player, track: track, alignment: .leading)

                    miniProgressBar(player: player)
                        .frame(maxWidth: 360)

                    transportBar(player: player, track: track, compact: true)

                    Spacer(minLength: 4)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, max(28, geo.size.width * 0.06))
            .padding(.vertical, 20)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    // MARK: - Portrait Desk Fallback Layout

    private func portraitStage(now: Date, player: AudioPlayerService, track: Track?) -> some View {
        GeometryReader { geo in
            let discSize = min(geo.size.width * 0.64, geo.size.height * 0.34, 260)
            VStack(spacing: 22) {
                Spacer(minLength: 38)

                clockBlock(now: now, alignment: .center, compact: false)

                BedsideVinylTurntable(
                    track: track,
                    isSpinning: player.status == .playing && env.isSceneActive,
                    playbackRate: player.playbackRate,
                    size: discSize,
                    accentColor: accentColor,
                    isNightMode: isNightMode
                )
                .onTapGesture {
                    triggerLightHaptic()
                    player.togglePlayPause()
                }

                trackAndLyricBlock(player: player, track: track, alignment: .center)
                    .padding(.horizontal, 26)

                miniProgressBar(player: player)
                    .padding(.horizontal, 36)

                transportBar(player: player, track: track, compact: false)

                Spacer(minLength: 18)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    // MARK: - Subcomponents

    private func clockBlock(now: Date, alignment: HorizontalAlignment, compact: Bool) -> some View {
        VStack(alignment: alignment, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 2) {
                Text(Self.timeFormatter.string(from: now))
                    .font(.system(size: compact ? 68 : 88, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(clockPrimaryColor)
                    .minimumScaleFactor(0.65)
                    .lineLimit(1)

                if showSeconds {
                    Text(Self.secondsFormatter.string(from: now))
                        .font(.system(size: compact ? 26 : 32, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(clockSecondaryColor)
                }
            }
            .onTapGesture {
                withAnimation(.easeInOut(duration: 0.2)) {
                    showSeconds.toggle()
                }
            }

            HStack(spacing: 8) {
                Text(Self.dateFormatter.string(from: now))
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(clockSecondaryColor)

                Text("· OLED 防烧屏护航")
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(clockSecondaryColor.opacity(0.65))
            }
        }
    }

    private func trackAndLyricBlock(player: AudioPlayerService, track: Track?, alignment: HorizontalAlignment) -> some View {
        let textAlignment: TextAlignment = alignment == .center ? .center : .leading
        return VStack(alignment: alignment, spacing: 6) {
            HStack(spacing: 8) {
                Text(track?.title ?? "黑胶待机摆台")
                    .font(.headline.weight(.semibold))
                    .foregroundStyle(clockPrimaryColor.opacity(0.92))
                    .lineLimit(1)

                if let artist = track?.artist, !artist.isEmpty {
                    Text("— \(artist)")
                        .font(.subheadline)
                        .foregroundStyle(clockSecondaryColor)
                        .lineLimit(1)
                }
            }

            if let lyric = currentLyricLine(player: player) {
                Text(lyric)
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(accentColor)
                    .multilineTextAlignment(textAlignment)
                    .lineLimit(2)
                    .transition(.opacity)
            } else {
                Text(player.status == .playing ? "正在静静旋转播放…" : "轻点黑胶唱片开始播放")
                    .font(.subheadline)
                    .foregroundStyle(clockSecondaryColor.opacity(0.72))
                    .multilineTextAlignment(textAlignment)
                    .lineLimit(1)
            }
        }
    }

    private func miniProgressBar(player: AudioPlayerService) -> some View {
        let ratio = player.duration > 0 ? min(1, max(0, player.currentTime / player.duration)) : 0
        return GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Color.white.opacity(isNightMode ? 0.10 : 0.14))
                Capsule()
                    .fill(accentColor)
                    .frame(width: max(4, geo.size.width * ratio))
            }
        }
        .frame(height: 3.5)
    }

    private func transportBar(player: AudioPlayerService, track: Track?, compact: Bool) -> some View {
        HStack(spacing: compact ? 18 : 24) {
            Button {
                triggerLightHaptic()
                player.previous()
                scheduleChromeAutoHide()
            } label: {
                Image(systemName: "backward.fill")
                    .font(.system(size: compact ? 19 : 22, weight: .semibold))
                    .foregroundStyle(clockPrimaryColor.opacity(0.86))
                    .frame(width: compact ? 44 : 52, height: compact ? 44 : 52)
                    .background(Color.white.opacity(0.08), in: Circle())
            }
            .accessibilityLabel("上一首")

            Button {
                triggerLightHaptic()
                player.togglePlayPause()
                scheduleChromeAutoHide()
            } label: {
                ZStack {
                    Circle()
                        .fill(accentColor)
                        .frame(width: compact ? 54 : 62, height: compact ? 54 : 62)
                    Image(systemName: player.status == .playing ? "pause.fill" : "play.fill")
                        .font(.system(size: compact ? 22 : 25, weight: .bold))
                        .foregroundStyle(Color.black)
                        .offset(x: player.status == .playing ? 0 : 2)
                }
            }
            .accessibilityLabel(player.status == .playing ? "暂停" : "播放")

            Button {
                triggerLightHaptic()
                player.next()
                scheduleChromeAutoHide()
            } label: {
                Image(systemName: "forward.fill")
                    .font(.system(size: compact ? 19 : 22, weight: .semibold))
                    .foregroundStyle(clockPrimaryColor.opacity(0.86))
                    .frame(width: compact ? 44 : 52, height: compact ? 44 : 52)
                    .background(Color.white.opacity(0.08), in: Circle())
            }
            .accessibilityLabel("下一首")

            if let track {
                let isFav = env.libraryStore.isFavorite(track)
                Button {
                    triggerLightHaptic()
                    env.toggleFavorite(track)
                    scheduleChromeAutoHide()
                } label: {
                    Image(systemName: isFav ? "heart.fill" : "heart")
                        .font(.system(size: compact ? 18 : 20, weight: .semibold))
                        .foregroundStyle(isFav ? (isNightMode ? clockPrimaryColor : AppTheme.accentRose) : clockSecondaryColor)
                        .frame(width: compact ? 44 : 52, height: compact ? 44 : 52)
                        .background(Color.white.opacity(0.08), in: Circle())
                }
                .accessibilityLabel(isFav ? "取消收藏" : "红心收藏")
            }
        }
        .buttonStyle(TactileScaleButtonStyle(pressedScale: 0.92))
    }

    // MARK: - Helpers

    /// Subtle deterministic 60-second orbital pixel drift (±7pt X, ±5pt Y) for OLED burn-in protection.
    private func oledBurnInOffset(for date: Date) -> CGSize {
        let minuteStep = Double(Int(date.timeIntervalSince1970) / 60)
        let dx = sin(minuteStep * 0.71) * 7.0
        let dy = cos(minuteStep * 0.53) * 5.0
        return CGSize(width: dx, height: dy)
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

    private func formatRemaining(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds.rounded()))
        return String(format: "%02d:%02d", total / 60, total % 60)
    }

    private func applyKeepAwake(_ active: Bool) {
        env.setDrivingModeActive(active)
        UIApplication.shared.isIdleTimerDisabled = active
    }

    private func scheduleChromeAutoHide() {
        hideChromeTask?.cancel()
        hideChromeTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 6_000_000_000)
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.45)) {
                showControlsChrome = false
            }
        }
    }

    private func triggerLightHaptic() {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }
}

// MARK: - Dedicated Bedside Spinning Vinyl Turntable

private struct BedsideVinylTurntable: View {
    let track: Track?
    let isSpinning: Bool
    let playbackRate: Float
    let size: CGFloat
    let accentColor: Color
    let isNightMode: Bool

    @State private var accumulatedAngle: Double = 0
    @State private var lastTickDate: Date?

    var body: some View {
        let discSize = size * 0.94
        let labelSize = discSize * 0.43

        ZStack(alignment: .topTrailing) {
            TimelineView(.animation(minimumInterval: 1.0 / 60.0, paused: !isSpinning)) { timeline in
                let angle = currentAngle(at: timeline.date)
                ZStack {
                    Circle()
                        .fill(
                            RadialGradient(
                                colors: [
                                    Color(red: 0.14, green: 0.14, blue: 0.16),
                                    Color(red: 0.04, green: 0.04, blue: 0.05),
                                    Color(red: 0.11, green: 0.11, blue: 0.13),
                                    Color(red: 0.03, green: 0.03, blue: 0.04)
                                ],
                                center: .center,
                                startRadius: labelSize * 0.46,
                                endRadius: discSize * 0.5
                            )
                        )
                        .frame(width: discSize, height: discSize)
                        .overlay {
                            Circle()
                                .strokeBorder(accentColor.opacity(isNightMode ? 0.24 : 0.16), lineWidth: 1.2)
                        }
                        .overlay {
                            AngularGradient(
                                colors: [
                                    .clear,
                                    Color.white.opacity(isNightMode ? 0.06 : 0.14),
                                    .clear,
                                    Color.white.opacity(isNightMode ? 0.04 : 0.09),
                                    .clear
                                ],
                                center: .center
                            )
                            .clipShape(Circle())
                        }
                        .overlay {
                            ForEach([0.58, 0.68, 0.78, 0.88], id: \.self) { ratio in
                                Circle()
                                    .stroke(Color.white.opacity(isNightMode ? 0.04 : 0.065), lineWidth: 0.6)
                                    .frame(width: discSize * ratio, height: discSize * ratio)
                            }
                        }
                        .shadow(color: accentColor.opacity(isNightMode ? 0.14 : 0.22), radius: 24, y: 8)

                    ArtworkView(
                        url: track?.artworkURL,
                        seed: "\(track?.title ?? "bedside-vinyl")-\(track?.artist ?? "")",
                        cornerRadius: labelSize * 0.5,
                        icon: "music.note",
                        iconSize: labelSize * 0.32
                    )
                    .frame(width: labelSize, height: labelSize)
                    .clipShape(Circle())
                    .overlay {
                        if isNightMode {
                            Circle()
                                .fill(Color(red: 0.35, green: 0.02, blue: 0.02).opacity(0.62))
                        }
                    }
                    .overlay(Circle().strokeBorder(accentColor.opacity(0.55), lineWidth: 1.4))

                    Circle()
                        .fill(Color.black)
                        .frame(width: 11, height: 11)
                        .overlay(Circle().strokeBorder(accentColor.opacity(0.6), lineWidth: 1))
                }
                .rotationEffect(.degrees(angle))
            }
            .frame(width: size, height: size)

            tonearmView
                .offset(x: -size * 0.04, y: -size * 0.02)
        }
        .frame(width: size, height: size)
        .onChange(of: isSpinning) { oldVal, newVal in
            let now = Date()
            if oldVal && !newVal, let last = lastTickDate {
                let dt = max(0, now.timeIntervalSince(last))
                accumulatedAngle = (accumulatedAngle + dt * 33.3 * Double(playbackRate)).truncatingRemainder(dividingBy: 360.0)
                lastTickDate = nil
            } else if !oldVal && newVal {
                lastTickDate = now
            }
        }
        .onChange(of: playbackRate) { oldRate, _ in
            guard isSpinning, let last = lastTickDate else { return }
            let now = Date()
            let dt = max(0, now.timeIntervalSince(last))
            accumulatedAngle = (accumulatedAngle + dt * 33.3 * Double(oldRate)).truncatingRemainder(dividingBy: 360.0)
            lastTickDate = now
        }
        .onAppear {
            lastTickDate = isSpinning ? Date() : nil
        }
    }

    private func currentAngle(at date: Date) -> Double {
        guard isSpinning, let last = lastTickDate else { return accumulatedAngle }
        let dt = max(0, date.timeIntervalSince(last))
        return (accumulatedAngle + dt * 33.3 * Double(playbackRate)).truncatingRemainder(dividingBy: 360.0)
    }

    private var tonearmView: some View {
        ZStack(alignment: .top) {
            Circle()
                .fill(
                    LinearGradient(
                        colors: [Color.white.opacity(isNightMode ? 0.35 : 0.85), Color.gray.opacity(0.4)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                .frame(width: 22, height: 22)

            VStack(spacing: 0) {
                RoundedRectangle(cornerRadius: 2)
                    .fill(
                        LinearGradient(
                            colors: [Color.white.opacity(isNightMode ? 0.35 : 0.86), Color.gray.opacity(0.45)],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                    )
                    .frame(width: 4, height: size * 0.30)

                RoundedRectangle(cornerRadius: 3)
                    .fill(accentColor)
                    .frame(width: 10, height: 16)
                    .rotationEffect(.degrees(16))
                    .offset(x: -2, y: -2)
            }
            .offset(y: 11)
        }
        .rotationEffect(.degrees(isSpinning ? 24 : 2), anchor: UnitPoint(x: 0.5, y: 0.10))
        .animation(.spring(response: 0.52, dampingFraction: 0.78), value: isSpinning)
    }
}
