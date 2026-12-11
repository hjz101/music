import MusicCore
import SwiftUI

struct NowPlayingView: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.dismiss) private var dismiss
    @Environment(\.verticalSizeClass) private var verticalSizeClass

    @AppStorage("com.hjz101.music.lyricDisplayMode") private var lyricDisplayModeRaw: String = LyricDisplayMode.bilingual.rawValue
    @AppStorage("com.hjz101.music.playerVisualStyle") private var visualStyleRaw: String = PlayerVisualStyle.frostedCover.rawValue
    @State private var showLyrics = false
    @State private var showQueue = false
    @State private var showSleepTimer = false
    @State private var showEqualizer = false
    @State private var showInspector = false
    @State private var selectedEntityQuery: MusicEntityQuery?
    @State private var showLrcImporter = false
    @State private var lrcImportError: String?
    @State private var lyricOffsetSeconds: Double = 0
    @State private var isScrubbing = false
    @State private var scrubValue: TimeInterval = 0
    @State private var dismissDragY: CGFloat = 0
    @State private var stageSwipeOffsetX: CGFloat = 0
    @State private var showHeartBurst = false
    @State private var isHeartBurstFavorited = true
    @State private var heartBurstTask: Task<Void, Never>?
    @State private var isFastForwarding2x = false
    @State private var savedRateBeforeBoost: Float?

    private var visualStyle: PlayerVisualStyle {
        PlayerVisualStyle(rawValue: visualStyleRaw) ?? .frostedCover
    }

    private var dynamicAccentPrimary: Color {
        if env.dynamicArtworkThemeEnabled, let palette = env.artworkPaletteStore.activePalette {
            return palette.primary.swiftUIColor
        }
        return AppTheme.accentPrimary
    }

    private var dynamicAccentSecondary: Color {
        if env.dynamicArtworkThemeEnabled, let palette = env.artworkPaletteStore.activePalette {
            return palette.secondary.swiftUIColor
        }
        return AppTheme.accentSecondary
    }

    var body: some View {
        let player = env.playerService
        let track = player.currentTrack
        let isCompactHeight = verticalSizeClass == .compact

        ZStack {
            PastelMeshBackground(
                artworkURL: track?.artworkURL,
                artworkOpacity: 0.38,
                isNowPlaying: true
            )

            VStack(spacing: isCompactHeight ? 8 : 18) {
                // Top handle & subtle controls
                ZStack {
                    if !isCompactHeight {
                        Capsule()
                            .fill(AppTheme.surfaceSubtle)
                            .frame(width: 36, height: 4.5)
                    }

                    HStack(spacing: 6) {
                        Button { dismiss() } label: {
                            Image(systemName: "chevron.down")
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(AppTheme.textPrimary)
                                .frame(width: 34, height: 34)
                                .background(AppTheme.surfacePill, in: Circle())
                                .overlay(Circle().strokeBorder(AppTheme.borderHairline, lineWidth: 0.8))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("收起播放页")

                        Spacer(minLength: 4)

                        if let resolverId = player.activeResolverId,
                           !player.sleepTimerMode.isActive || isCompactHeight {
                            Text(sourceLabel(for: resolverId))
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(AppTheme.textSecondary)
                                .lineLimit(1)
                                .padding(.horizontal, 9)
                                .padding(.vertical, 5)
                                .background(AppTheme.surfacePill, in: Capsule())
                        }

                        Button {
                            withAnimation(.spring(response: 0.35, dampingFraction: 0.82)) {
                                visualStyleRaw = visualStyle.next.rawValue
                            }
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        } label: {
                            Image(systemName: visualStyle.systemImage)
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(visualStyle == .frostedCover ? AppTheme.textSecondary : dynamicAccentPrimary)
                                .frame(width: 34, height: 34)
                                .background(AppTheme.surfacePill, in: Circle())
                                .overlay(Circle().strokeBorder(AppTheme.borderHairline, lineWidth: 0.8))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("切换播放页视觉样式（当前：\(visualStyle.displayName)）")

                        Button {
                            showSleepTimer = true
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: player.sleepTimerMode.isActive ? "moon.zzz.fill" : "moon.zzz")
                                    .font(.system(size: 13, weight: .semibold))
                                if let badge = sleepTimerBadge(player: player) {
                                    Text(badge)
                                        .font(.caption2.monospacedDigit().weight(.semibold))
                                }
                            }
                            .foregroundStyle(player.sleepTimerMode.isActive ? AppTheme.accentPrimary : AppTheme.textSecondary)
                            .padding(.horizontal, player.sleepTimerMode.isActive ? 9 : 0)
                            .frame(minWidth: 34, minHeight: 34)
                            .background(AppTheme.surfacePill, in: Capsule())
                            .overlay(Capsule().strokeBorder(AppTheme.borderHairline, lineWidth: 0.8))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("定时关闭")

                        Button {
                            showEqualizer = true
                        } label: {
                            Image(systemName: "slider.vertical.3")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(env.equalizerSettings.isEffectivelyActive ? AppTheme.accentPrimary : AppTheme.textSecondary)
                                .frame(width: 34, height: 34)
                                .background(AppTheme.surfacePill, in: Circle())
                                .overlay(Circle().strokeBorder(AppTheme.borderHairline, lineWidth: 0.8))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("均衡器")

                        if track != nil {
                            Button {
                                showInspector = true
                            } label: {
                                Image(systemName: "info.circle")
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(AppTheme.textSecondary)
                                    .frame(width: 34, height: 34)
                                    .background(AppTheme.surfacePill, in: Circle())
                                    .overlay(Circle().strokeBorder(AppTheme.borderHairline, lineWidth: 0.8))
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("歌曲详情")
                        }

                        Button {
                            env.openDrivingMode()
                        } label: {
                            Image(systemName: "car.fill")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(AppTheme.textSecondary)
                                .frame(width: 34, height: 34)
                                .background(AppTheme.surfacePill, in: Circle())
                                .overlay(Circle().strokeBorder(AppTheme.borderHairline, lineWidth: 0.8))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("驾驶/摆台模式")

                        AirPlayRoutePickerView(tintColor: UIColor(AppTheme.textSecondary))
                            .frame(width: 34, height: 34)
                            .background(AppTheme.surfacePill, in: Circle())
                            .overlay(Circle().strokeBorder(AppTheme.borderHairline, lineWidth: 0.8))
                            .accessibilityLabel("AirPlay 音频输出")
                    }
                }
                .padding(.horizontal, 20)
                .padding(.top, isCompactHeight ? 4 : 8)

                if isCompactHeight {
                    HStack(alignment: .center, spacing: 20) {
                        centerStage(player: player, track: track, isCompact: true)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                        controlsCluster(player: player, track: track, isCompact: true)
                            .frame(maxWidth: .infinity)
                    }
                    .padding(.horizontal, 18)
                    .padding(.bottom, 8)
                } else {
                    centerStage(player: player, track: track, isCompact: false)
                    controlsCluster(player: player, track: track, isCompact: false)
                }
            }
            .offset(y: max(0, dismissDragY))
        }
        .gesture(
            DragGesture(minimumDistance: 16)
                .onChanged { value in
                    guard !showLyrics, !isScrubbing, !isFastForwarding2x,
                          value.translation.height > 0,
                          abs(value.translation.height) > abs(value.translation.width) else { return }
                    dismissDragY = value.translation.height * 0.65
                }
                .onEnded { value in
                    let isValidVerticalDismiss = !showLyrics
                        && !isScrubbing
                        && !isFastForwarding2x
                        && value.translation.height > 0
                        && abs(value.translation.height) > abs(value.translation.width)
                        && dismissDragY > 0
                    if isValidVerticalDismiss && (dismissDragY > 90 || value.predictedEndTranslation.height > 180) {
                        dismiss()
                    } else {
                        withAnimation(.spring(response: 0.3, dampingFraction: 0.82)) {
                            dismissDragY = 0
                        }
                    }
                }
        )
        .onChange(of: player.currentTrack.map { "\($0.sourceId)::\($0.id)" }) { _, _ in
            lyricOffsetSeconds = 0
            endTemporaryFastForward()
        }
        .onChange(of: player.status) { _, newStatus in
            if newStatus != .playing {
                endTemporaryFastForward()
            }
        }
        .onChange(of: env.isSceneActive) { _, active in
            if !active {
                endTemporaryFastForward()
            }
        }
        .onChange(of: showLyrics) { _, showing in
            if showing {
                endTemporaryFastForward()
            }
        }
        .onChange(of: env.playbackRate) { _, newRate in
            if isFastForwarding2x {
                savedRateBeforeBoost = newRate
            }
        }
        .onAppear {
            env.setNowPlayingVisible(true)
            env.artworkPaletteStore.update(
                for: player.currentTrack?.artworkURL,
                enabled: env.dynamicArtworkThemeEnabled
            )
        }
        .onDisappear {
            heartBurstTask?.cancel()
            heartBurstTask = nil
            endTemporaryFastForward()
            env.setNowPlayingVisible(false)
        }
        .sheet(isPresented: $showQueue) {
            QueueSheet()
                .environment(env)
                .preferredColorScheme(env.appearanceMode.colorScheme)
        }
        .sheet(isPresented: $showSleepTimer) {
            SleepTimerSheet()
                .environment(env)
                .preferredColorScheme(env.appearanceMode.colorScheme)
        }
        .sheet(isPresented: $showEqualizer) {
            EqualizerSheet()
                .environment(env)
                .preferredColorScheme(env.appearanceMode.colorScheme)
        }
        .sheet(isPresented: $showInspector) {
            if let track {
                TrackInspectorSheet(
                    track: track,
                    activeQuality: player.activeQuality,
                    activeResolverId: player.activeResolverId
                )
                .environment(env)
                .preferredColorScheme(env.appearanceMode.colorScheme)
            }
        }
        .sheet(item: $selectedEntityQuery) { entityQuery in
            NavigationStack {
                EntityDetailView(query: entityQuery, showsDoneButton: true)
            }
            .environment(env)
            .preferredColorScheme(env.appearanceMode.colorScheme)
            .tint(AppTheme.accentInk)
        }
        .sheet(isPresented: $showLrcImporter) {
            DocumentPickerSheet(
                mode: .lrcFiles,
                onPicked: { urls in
                    showLrcImporter = false
                    guard let url = urls.first, let current = env.playerService.currentTrack else { return }
                    let accessed = url.startAccessingSecurityScopedResource()
                    defer { if accessed { url.stopAccessingSecurityScopedResource() } }
                    do {
                        _ = try env.lyricOverrideStore.saveLyric(fromFileURL: url, for: current)
                        env.playerService.reloadCurrentLyrics()
                    } catch {
                        lrcImportError = LogRedactor.redact(error.localizedDescription)
                    }
                },
                onCancelled: {
                    showLrcImporter = false
                }
            )
            .ignoresSafeArea()
        }
        .alert(
            "导入歌词失败",
            isPresented: Binding(
                get: { lrcImportError != nil },
                set: { if !$0 { lrcImportError = nil } }
            )
        ) {
            Button("知道了", role: .cancel) { lrcImportError = nil }
        } message: {
            Text(lrcImportError ?? "")
        }
    }

    @ViewBuilder
    private func centerStage(player: AudioPlayerService, track: Track?, isCompact: Bool) -> some View {
        if showLyrics {
            LyricsView(
                track: track,
                document: player.lyrics,
                currentTime: player.currentTime,
                lyricOffsetSeconds: $lyricOffsetSeconds,
                hasCustomLyric: track.map { env.lyricOverrideStore.hasCustomLyric(for: $0) } ?? false,
                onSeek: { player.seek(to: $0) },
                onTapBackground: {
                    withAnimation(.easeInOut(duration: 0.25)) {
                        showLyrics = false
                    }
                },
                onImportLRC: track == nil ? nil : { showLrcImporter = true },
                onRemoveCustomLRC: track.map { current in
                    {
                        try? env.lyricOverrideStore.removeLyric(for: current)
                        player.reloadCurrentLyrics()
                    }
                },
                isPiPSupported: env.lyricsPiPController.isSupported,
                isPiPActive: env.lyricsPiPController.isActive,
                onTogglePiP: {
                    env.lyricsPiPController.updateLyricOffset(lyricOffsetSeconds)
                    env.lyricsPiPController.toggle()
                }
            )
            .onChange(of: lyricOffsetSeconds) { _, newOffset in
                env.lyricsPiPController.updateLyricOffset(newOffset)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .transition(.opacity)
        } else {
            VStack(spacing: isCompact ? 10 : 16) {
                if !isCompact { Spacer(minLength: 4) }
                let artSize: CGFloat = isCompact ? 172 : 300

                ZStack {
                    PlayerVisualStageView(
                        style: visualStyle,
                        track: track,
                        isPlaying: player.status == .playing,
                        isSceneActive: env.isSceneActive,
                        playbackRate: player.effectivePlaybackRate,
                        size: artSize,
                        accentPrimary: dynamicAccentPrimary,
                        accentSecondary: dynamicAccentSecondary
                    )
                    .offset(x: stageSwipeOffsetX)
                    .contentShape(Rectangle())
                    .onTapGesture(count: 2) {
                        guard let track else { return }
                        let willFavorite = !env.libraryStore.isFavorite(track)
                        env.libraryStore.toggleFavorite(track)
                        isHeartBurstFavorited = willFavorite
                        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                        heartBurstTask?.cancel()
                        withAnimation(.spring(response: 0.28, dampingFraction: 0.65)) {
                            showHeartBurst = true
                        }
                        heartBurstTask = Task { @MainActor in
                            try? await Task.sleep(nanoseconds: 650_000_000)
                            guard !Task.isCancelled else { return }
                            withAnimation(.easeOut(duration: 0.25)) {
                                showHeartBurst = false
                            }
                        }
                    }
                    .onTapGesture(count: 1) {
                        guard !isFastForwarding2x else { return }
                        withAnimation(.easeInOut(duration: 0.25)) {
                            showLyrics = true
                        }
                    }
                    .gesture(
                        // Sequence LongPress -> DragGesture(0) so 2.0x stays active for the full hold and ends on actual finger lift.
                        LongPressGesture(minimumDuration: 0.35, maximumDistance: 18)
                            .sequenced(before: DragGesture(minimumDistance: 0))
                            .onChanged { value in
                                if case .second(true, _) = value {
                                    beginTemporaryFastForward()
                                }
                            }
                            .onEnded { _ in
                                endTemporaryFastForward()
                            }
                    )
                    .simultaneousGesture(
                        DragGesture(minimumDistance: 18)
                            .onChanged { value in
                                guard !isFastForwarding2x, !isScrubbing else { return }
                                let dx = value.translation.width
                                let dy = value.translation.height
                                if abs(dx) > abs(dy) * 1.25 {
                                    stageSwipeOffsetX = max(-90, min(90, dx * 0.38))
                                } else if dy > 0 && abs(dy) > abs(dx) * 1.25 && stageSwipeOffsetX == 0 {
                                    dismissDragY = dy * 0.65
                                }
                            }
                            .onEnded { value in
                                let dx = value.translation.width
                                let dy = value.translation.height
                                if !isFastForwarding2x, abs(dx) > abs(dy) * 1.25, abs(dx) > 58 {
                                    UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                                    if dx < 0 {
                                        player.next()
                                    } else {
                                        player.previous()
                                    }
                                } else if !isFastForwarding2x, dy > 0, abs(dy) > abs(dx) * 1.25,
                                          dismissDragY > 0,
                                          (dismissDragY > 90 || value.predictedEndTranslation.height > 180) {
                                    dismiss()
                                }
                                withAnimation(.spring(response: 0.32, dampingFraction: 0.8)) {
                                    stageSwipeOffsetX = 0
                                    dismissDragY = 0
                                }
                            }
                    )

                    if showHeartBurst {
                        Image(systemName: isHeartBurstFavorited ? "heart.fill" : "heart.slash.fill")
                            .font(.system(size: 56, weight: .bold))
                            .foregroundStyle(isHeartBurstFavorited ? AppTheme.accentRose : AppTheme.textSecondary)
                            .shadow(color: Color.black.opacity(0.28), radius: 14, y: 4)
                            .transition(.scale(scale: 0.4).combined(with: .opacity))
                            .allowsHitTesting(false)
                    }

                    if isFastForwarding2x {
                        Label("2.0x 快进中", systemImage: "forward.fill")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 7)
                            .background(dynamicAccentPrimary.opacity(0.92), in: Capsule())
                            .shadow(color: dynamicAccentPrimary.opacity(0.4), radius: 10, y: 4)
                            .offset(y: -artSize * 0.42)
                            .transition(.opacity.combined(with: .scale(scale: 0.9)))
                            .allowsHitTesting(false)
                    }
                }
                .transition(.opacity)

                if env.spectrumVisualizerEnabled {
                    AudioSpectrumView(
                        player: player,
                        isActive: player.status == .playing && env.isSceneActive && !showLyrics,
                        barCount: 24,
                        height: isCompact ? 18 : 26,
                        luminous: false,
                        accentColors: [
                            dynamicAccentPrimary.opacity(0.90),
                            dynamicAccentSecondary.opacity(0.84)
                        ]
                    )
                    .frame(maxWidth: artSize)
                    .padding(.horizontal, 8)
                }

                if !isCompact { Spacer(minLength: 4) }
            }
        }
    }

    private func controlsCluster(player: AudioPlayerService, track: Track?, isCompact: Bool) -> some View {
        VStack(spacing: isCompact ? 10 : 18) {
            VStack(spacing: 6) {
                HStack(alignment: .center, spacing: 10) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(track?.title ?? "未播放")
                            .font(isCompact ? .headline.bold() : .title2.bold())
                            .foregroundStyle(AppTheme.textPrimary)
                            .lineLimit(1)
                        HStack(spacing: 6) {
                            if let track, EntityDetailAggregator.isMeaningfulName(track.artist) {
                                Button {
                                    selectedEntityQuery = MusicEntityQuery(
                                        kind: .artist,
                                        name: EntityDetailAggregator.primaryArtistName(from: track.artist),
                                        artworkURL: track.artworkURL
                                    )
                                } label: {
                                    HStack(spacing: 2) {
                                        Text(track.artist)
                                            .lineLimit(1)
                                        Image(systemName: "chevron.right")
                                            .font(.system(size: 10, weight: .semibold))
                                    }
                                    .font(.subheadline)
                                    .foregroundStyle(AppTheme.textSecondary)
                                }
                                .buttonStyle(.plain)
                            } else {
                                Text(track?.artist ?? "选择歌曲开始聆听")
                                    .font(.subheadline)
                                    .foregroundStyle(AppTheme.textSecondary)
                                    .lineLimit(1)
                            }

                            if let track,
                               let album = track.album,
                               EntityDetailAggregator.isMeaningfulName(album) {
                                Text("·")
                                    .font(.caption)
                                    .foregroundStyle(AppTheme.textTertiary)
                                Button {
                                    selectedEntityQuery = MusicEntityQuery(
                                        kind: .album,
                                        name: album,
                                        secondaryArtist: EntityDetailAggregator.primaryArtistName(from: track.artist),
                                        artworkURL: track.artworkURL
                                    )
                                } label: {
                                    Text("《\(album)》")
                                        .font(.caption.weight(.medium))
                                        .foregroundStyle(AppTheme.accentPrimary.opacity(0.9))
                                        .lineLimit(1)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }

                    Spacer(minLength: 4)

                    let displayedQuality = player.activeQuality ?? player.preferredQuality
                    Menu {
                        Section("切换音质") {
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
                        }
                        Section("全局播放倍速") {
                            ForEach([0.5, 0.75, 1.0, 1.25, 1.5, 2.0] as [Float], id: \.self) { rate in
                                Button {
                                    env.playbackRate = rate
                                } label: {
                                    let label = rate == 1.0 ? "1.0x（正常）" : formatPlaybackRate(rate)
                                    if abs(env.playbackRate - rate) < 0.01 {
                                        Label(label, systemImage: "checkmark")
                                    } else {
                                        Text(label)
                                    }
                                }
                            }
                        }
                        if let track {
                            let customRate = env.longAudioBookmarkStore.customPlaybackRate(for: track)
                            Menu("本曲独立倍速\(customRate.map { "（\(formatPlaybackRate($0))）" } ?? "")") {
                                Button {
                                    env.longAudioBookmarkStore.setCustomPlaybackRate(nil, for: track)
                                    player.refreshCurrentTrackPlaybackRate()
                                } label: {
                                    if customRate == nil {
                                        Label("跟随全局", systemImage: "checkmark")
                                    } else {
                                        Text("跟随全局")
                                    }
                                }
                                ForEach([0.75, 1.0, 1.25, 1.5, 1.75, 2.0] as [Float], id: \.self) { rate in
                                    Button {
                                        env.longAudioBookmarkStore.setCustomPlaybackRate(rate, for: track)
                                        player.refreshCurrentTrackPlaybackRate()
                                    } label: {
                                        if let customRate, abs(customRate - rate) < 0.01 {
                                            Label(formatPlaybackRate(rate), systemImage: "checkmark")
                                        } else {
                                            Text(formatPlaybackRate(rate))
                                        }
                                    }
                                }
                            }
                        }
                    } label: {
                        let _ = env.longAudioBookmarkStore.revision
                        let activeRate = player.effectivePlaybackRate
                        HStack(spacing: 4) {
                            Image(systemName: "waveform")
                                .font(.system(size: 10, weight: .semibold))
                            Text(
                                abs(activeRate - 1.0) > 0.01
                                    ? "\(qualityBadgeText(displayedQuality)) · \(formatPlaybackRate(activeRate))"
                                    : qualityBadgeText(displayedQuality)
                            )
                                .font(.caption2.weight(.semibold))
                        }
                        .foregroundStyle(AppTheme.textSecondary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(AppTheme.surfacePill, in: Capsule())
                        .overlay(Capsule().strokeBorder(AppTheme.borderHairline, lineWidth: 0.7))
                    }
                    .accessibilityLabel("切换音质与倍速")

                    if let track {
                        if track.sourceKind != .local {
                            downloadButton(for: track)
                        }
                        Button {
                            env.libraryStore.toggleFavorite(track)
                        } label: {
                            let isFav = env.libraryStore.isFavorite(track)
                            Image(systemName: isFav ? "heart.fill" : "heart")
                                .font(.system(size: 17, weight: .semibold))
                                .foregroundStyle(isFav ? AppTheme.accentRose : AppTheme.textSecondary)
                                .frame(width: 36, height: 36)
                                .background(AppTheme.surfacePill, in: Circle())
                                .overlay(Circle().strokeBorder(AppTheme.borderHairline, lineWidth: 0.7))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(env.libraryStore.isFavorite(track) ? "取消收藏" : "收藏")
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
            .padding(.horizontal, isCompact ? 4 : 26)

            VStack(spacing: 4) {
                let maxDuration = max(player.duration, player.currentTime, 1)
                GlassScrubber(
                    value: Binding(
                        get: { isScrubbing ? scrubValue : player.currentTime },
                        set: { scrubValue = $0 }
                    ),
                    range: 0...maxDuration,
                    accentColors: env.dynamicArtworkThemeEnabled ? [dynamicAccentPrimary, dynamicAccentSecondary] : nil,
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
                    if track != nil {
                        Button {
                            player.cycleABLoop()
                        } label: {
                            Text(abLoopLabel(player.abLoop))
                                .font(.caption2.monospacedDigit().weight(.semibold))
                                .foregroundStyle(player.abLoop != nil ? AppTheme.accentPrimary : AppTheme.textTertiary)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(AppTheme.surfacePill, in: Capsule())
                                .overlay(
                                    Capsule().strokeBorder(
                                        player.abLoop != nil ? AppTheme.accentPrimary.opacity(0.45) : AppTheme.borderHairline,
                                        lineWidth: 0.7
                                    )
                                )
                        }
                        .buttonStyle(.plain)
                        .contextMenu {
                            if player.abLoop != nil {
                                Button("清除 A-B 复读", role: .destructive) {
                                    player.clearABLoop()
                                }
                            }
                        }
                        .accessibilityLabel("A-B 区间复读")
                    }
                    Spacer()
                    Text(formatTime(player.duration))
                }
                .font(.caption2.monospacedDigit())
                .foregroundStyle(AppTheme.textTertiary)
            }
            .padding(.horizontal, isCompact ? 4 : 26)

            HStack(spacing: isCompact ? 18 : 26) {
                Button {
                    player.cyclePlayMode()
                } label: {
                    Image(systemName: player.playMode.systemImage)
                        .font(.system(size: 18, weight: .medium))
                        .foregroundStyle(AppTheme.textSecondary)
                        .frame(width: 40, height: 40)
                }
                .accessibilityLabel(player.playMode.displayName)

                Button {
                    player.previous()
                } label: {
                    Image(systemName: "backward.fill")
                        .font(.system(size: isCompact ? 20 : 22, weight: .semibold))
                        .foregroundStyle(AppTheme.accentInk)
                        .frame(width: 44, height: 44)
                }
                .accessibilityLabel("上一首")

                Button {
                    player.togglePlayPause()
                } label: {
                    ZStack {
                        Circle()
                            .fill(AppTheme.accentInk)
                            .frame(width: isCompact ? 56 : 66, height: isCompact ? 56 : 66)
                            .shadow(color: AppTheme.accentInk.opacity(0.26), radius: 14, y: 6)
                        if player.status == .loading {
                            ProgressView()
                                .tint(AppTheme.accentInkForeground)
                        } else {
                            Image(systemName: player.status == .playing ? "pause.fill" : "play.fill")
                                .font(.system(size: isCompact ? 21 : 24, weight: .bold))
                                .foregroundStyle(AppTheme.accentInkForeground)
                                .offset(x: player.status == .playing ? 0 : 2)
                        }
                    }
                }
                .buttonStyle(TactileScaleButtonStyle(pressedScale: 0.90))
                .accessibilityLabel(player.status == .playing ? "暂停" : "播放")

                Button {
                    player.next()
                } label: {
                    Image(systemName: "forward.fill")
                        .font(.system(size: isCompact ? 20 : 22, weight: .semibold))
                        .foregroundStyle(AppTheme.accentInk)
                        .frame(width: 44, height: 44)
                }
                .accessibilityLabel("下一首")

                Button {
                    showQueue = true
                } label: {
                    Image(systemName: "list.bullet")
                        .font(.system(size: 18, weight: .medium))
                        .foregroundStyle(AppTheme.textSecondary)
                        .frame(width: 40, height: 40)
                }
                .accessibilityLabel("播放队列")
            }
            .buttonStyle(.plain)

            inlineLyricsPeek(document: player.lyrics, currentTime: player.currentTime)
                .padding(.horizontal, isCompact ? 4 : 26)
                .padding(.bottom, isCompact ? 2 : 12)
                .onTapGesture {
                    withAnimation(.easeInOut(duration: 0.25)) {
                        showLyrics.toggle()
                    }
                }
        }
    }

    private func abLoopLabel(_ loop: ABLoopRange?) -> String {
        guard let loop else { return "A-B" }
        if let end = loop.end {
            return "A-B \(formatTime(loop.start))-\(formatTime(end))"
        }
        return "A \(formatTime(loop.start)) → B"
    }

    private func formatPlaybackRate(_ rate: Float) -> String {
        if abs(rate - Float(Int(rate))) < 0.001 {
            return String(format: "%.1fx", rate)
        }
        if abs((rate * 10).rounded() - rate * 10) < 0.01 {
            return String(format: "%.1fx", rate)
        }
        return String(format: "%.2fx", rate)
    }

    private func sleepTimerBadge(player: AudioPlayerService) -> String? {
        switch player.sleepTimerMode {
        case .off:
            return nil
        case .endOfTrack:
            return "本曲"
        case .countdown:
            let secs = max(0, Int(ceil(player.sleepTimerRemaining ?? 0)))
            return String(format: "%d:%02d", secs / 60, secs % 60)
        }
    }

    @ViewBuilder
    private func inlineLyricsPeek(document: LyricDocument?, currentTime: TimeInterval) -> some View {
        if let document, !document.lines.isEmpty {
            let mode = LyricDisplayMode(rawValue: lyricDisplayModeRaw) ?? .bilingual
            let idx = document.activeLineIndex(at: currentTime, extraOffsetSeconds: lyricOffsetSeconds) ?? 0
            let currentLine = document.lines[idx]
            let formatted = mode.formattedLines(for: currentLine)
            let nextFormatted = document.lines.indices.contains(idx + 1)
                ? mode.formattedLines(for: document.lines[idx + 1]).primary
                : nil
            VStack(spacing: 4) {
                Text(formatted.primary)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(AppTheme.textPrimary)
                    .lineLimit(1)
                if let second = formatted.secondary ?? nextFormatted, !second.isEmpty {
                    Text(second)
                        .font(.caption)
                        .foregroundStyle(AppTheme.textSecondary)
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, minHeight: 40)
        } else {
            Text(showLyrics ? "轻点返回封面" : "轻点封面查看歌词")
                .font(.caption)
                .foregroundStyle(AppTheme.textTertiary)
                .frame(maxWidth: .infinity, minHeight: 40)
        }
    }

    private func qualityBadgeText(_ quality: AudioQuality) -> String {
        switch quality {
        case .flac, .flac24bit: return "LOSSLESS"
        case .hires: return "HI-RES"
        case .atmos, .atmosPlus: return "ATMOS"
        case .master: return "MASTER"
        default: return quality.rawValue.uppercased()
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

    private func beginTemporaryFastForward() {
        guard env.playerService.status == .playing, !isFastForwarding2x else { return }
        env.playerService.temporaryPlaybackRateOverride = 2.0
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        withAnimation(.easeInOut(duration: 0.16)) {
            isFastForwarding2x = true
        }
    }

    private func endTemporaryFastForward() {
        guard isFastForwarding2x || env.playerService.temporaryPlaybackRateOverride != nil else { return }
        env.playerService.temporaryPlaybackRateOverride = nil
        savedRateBeforeBoost = nil
        withAnimation(.easeOut(duration: 0.16)) {
            isFastForwarding2x = false
        }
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
                .foregroundStyle(AppTheme.accentSecondary)
                .frame(width: 36, height: 36)
                .background(AppTheme.surfacePill, in: Circle())
        } else if let status = env.downloadManager.taskStatus(for: track) {
            switch status {
            case .queued, .downloading:
                Button {
                    env.downloadManager.pause(trackKey: key)
                } label: {
                    ProgressView()
                        .tint(AppTheme.accentSecondary)
                        .frame(width: 36, height: 36)
                        .background(AppTheme.surfacePill, in: Circle())
                }
                .buttonStyle(.plain)
            case .paused, .failed:
                Button {
                    env.downloadManager.resume(trackKey: key)
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(.orange)
                        .frame(width: 36, height: 36)
                        .background(AppTheme.surfacePill, in: Circle())
                }
                .buttonStyle(.plain)
            case .completed:
                Image(systemName: "arrow.down.circle.fill")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(AppTheme.accentSecondary)
                    .frame(width: 36, height: 36)
                    .background(AppTheme.surfacePill, in: Circle())
            }
        } else {
            Button {
                env.downloadManager.enqueue(
                    track: track,
                    preferredQuality: env.playerService.preferredQuality
                )
            } label: {
                Image(systemName: "arrow.down")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(AppTheme.textSecondary)
                    .frame(width: 36, height: 36)
                    .background(AppTheme.surfacePill, in: Circle())
                    .overlay(Circle().strokeBorder(AppTheme.borderHairline, lineWidth: 0.7))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("离线下载")
        }
    }
}
