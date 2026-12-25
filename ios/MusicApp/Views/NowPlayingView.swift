import MusicCore
import SwiftUI

struct NowPlayingView: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.dismiss) private var dismiss
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    private enum NowPlayingPage: Int, CaseIterable, Hashable {
        case recommend = 0
        case song = 1
        case lyrics = 2

        var title: String {
            switch self {
            case .recommend: return "推荐"
            case .song: return "歌曲"
            case .lyrics: return "歌词"
            }
        }
    }

    @AppStorage("com.hjz101.music.playerVisualStyle") private var visualStyleRaw: String = PlayerVisualStyle.frostedCover.rawValue
    @State private var activePage: NowPlayingPage = .song
    @State private var showQueue = false
    @State private var showAppearanceSheet = false
    @State private var showMoreTools = false
    @State private var showSleepTimer = false
    @State private var showEqualizer = false
    @State private var showInspector = false
    @State private var showCommentsSheet = false
    @State private var showMVPlayerSheet = false
    @State private var showClipExportSheet = false
    @State private var showDLNACastSheet = false
    @State private var showSyncRoomSheet = false
    @State private var showLayoutCustomizationSheet = false
    @State private var showKaraokeSheet = false
    @State private var showRecognitionSheet = false
    @State private var showLyricSourcePicker = false
    @State private var showPitchAndABSheet = false
    @State private var showTrackCreditsSheet = false
    @State private var showAmbientMixerSheet = false
    @State private var showNFCVinylSheet = false
    @State private var showPlayerGestureSettingsSheet = false
    @State private var showLANWebRemoteSheet = false
    @State private var showParametricEQSheet = false
    @State private var showSmartDJCrossfadeSheet = false
    @State private var showAudiobookChaptersSheet = false
    @State private var showSpeechToLyricsSheet = false
    @State private var showCreativeVisualHubSheet = false
    @State private var showAutoQueueRadioSheet = false
    @State private var showLANHandoffSheet = false
    @State private var showMetalVisualizerSheet = false
    @State private var showMetalFullScreenStage = false
    @State private var showArchitecturePickerSheet = false
    @State private var showConvolverSpatialSheet = false
    @State private var showStemsMixerSheet = false
    @State private var selectedEntityQuery: MusicEntityQuery?
    @State private var lrcImportError: String?
    @State private var lyricOffsetSeconds: Double = 0
    @State private var isScrubbing = false
    @State private var lastScrubEndDate: Date = .distantPast
    @State private var dismissDragY: CGFloat = 0
    @State private var showHeartBurst = false
    @State private var isHeartBurstFavorited = true
    @State private var heartBurstTask: Task<Void, Never>?
    @State private var isFastForwarding2x = false
    @State private var coverTapBursts: [CoverTapBurst] = []
    @State private var coverTapImpulseDate: Date?
    @State private var coverTiltX: Double = 0
    @State private var coverTiltY: Double = 0
    @State private var coverBounceScale: CGFloat = 1.0
    @State private var coverTiltTask: Task<Void, Never>?

    private var visualStyle: PlayerVisualStyle {
        PlayerVisualStyle(rawValue: visualStyleRaw) ?? .frostedCover
    }

    private var dynamicAccentPrimary: Color {
        if env.dynamicArtworkThemeEnabled, let palette = env.artworkPaletteStore.activePalette {
            return palette.primary.swiftUIColor
        }
        return env.skinTheme.primaryColor
    }

    private var dynamicAccentSecondary: Color {
        if env.dynamicArtworkThemeEnabled, let palette = env.artworkPaletteStore.activePalette {
            return palette.secondary.swiftUIColor
        }
        return env.skinTheme.secondaryColor
    }

    var body: some View {
        let player = env.playerService
        let track = player.currentTrack
        let isCompactHeight = verticalSizeClass == .compact

        ZStack {
            PastelMeshBackground(
                artworkURL: track?.artworkURL,
                artworkOpacity: 0.34,
                isNowPlaying: true,
                accentPrimary: env.dynamicArtworkThemeEnabled ? dynamicAccentPrimary : nil,
                accentSecondary: env.dynamicArtworkThemeEnabled ? dynamicAccentSecondary : nil,
                animateFluid: player.status == .playing && env.isSceneActive
            )

            if MetalVisualizerStore.shared.isEnabled && MetalVisualizerStore.shared.enableInNowPlayingBackdrop {
                MetalAudioVisualizerStageView(
                    player: player,
                    isSceneActive: env.isSceneActive,
                    primaryColor: dynamicAccentPrimary,
                    secondaryColor: dynamicAccentSecondary
                )
                .ignoresSafeArea()
                .allowsHitTesting(false)
            }

            let activeArchLayout = NowPlayingArchitectureStore.shared.layout
            if activeArchLayout != .xinranClassic && activePage != .lyrics {
                architectureSkinContent(layout: activeArchLayout, player: player, track: track)
                    .offset(y: max(0, dismissDragY))
            } else {
                VStack(spacing: isCompactHeight ? 8 : 12) {
                // Top bar: Left dismiss | True-centered 推荐 | 歌曲 | 歌词 switcher | Right unified 3-in-1 glass capsule
                HStack(spacing: 10) {
                    Button { dismiss() } label: {
                        Image(systemName: "chevron.down")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(AppTheme.textPrimary)
                            .frame(width: 36, height: 36)
                            .background(AppTheme.surfacePill, in: Circle())
                            .overlay(Circle().strokeBorder(AppTheme.borderHairline, lineWidth: 0.8))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("收起播放页")

                    Spacer(minLength: 8)

                    topUnifiedActionCapsule(player: player)
                }
                .overlay(alignment: .center) {
                    topPageSegmentSwitcher
                }
                .padding(.horizontal, 16)
                .padding(.top, isCompactHeight ? 4 : 10)
                .contentShape(Rectangle())
                .simultaneousGesture(globalSwipeAndDismissGesture(allowDismiss: true))

                GeometryReader { geo in
                    let useIPadSplit = iPadSplitNowPlayingStage<EmptyView, EmptyView, EmptyView>.prefersSplitLayout(
                        horizontalSizeClass: horizontalSizeClass,
                        containerSize: geo.size
                    )
                    if useIPadSplit {
                        iPadSplitNowPlayingStage(
                            accentPrimary: dynamicAccentPrimary,
                            cover: {
                                songCenterStage(player: player, track: track, isCompact: false)
                            },
                            lyrics: {
                                LyricsView(
                                    track: track,
                                    document: player.lyrics,
                                    player: player,
                                    lyricOffsetSeconds: $lyricOffsetSeconds,
                                    hasCustomLyric: track.map { env.lyricOverrideStore.hasCustomLyric(for: $0) } ?? false,
                                    onTapBackground: {},
                                    onPickLyricSource: track == nil ? nil : { showLyricSourcePicker = true }
                                )
                            },
                            transport: {
                                controlsCluster(player: player, track: track, isCompact: false)
                            }
                        )
                    } else if isCompactHeight {
                        HStack(alignment: .center, spacing: 20) {
                            centerPager(player: player, track: track, isCompact: true)
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                            controlsCluster(player: player, track: track, isCompact: true)
                                .frame(maxWidth: .infinity)
                                .contentShape(Rectangle())
                                .simultaneousGesture(globalSwipeAndDismissGesture(allowDismiss: activePage == .song))
                        }
                        .padding(.horizontal, 18)
                        .padding(.bottom, 8)
                    } else {
                        VStack(spacing: 12) {
                            centerPager(player: player, track: track, isCompact: false)
                            controlsCluster(player: player, track: track, isCompact: false)
                                .contentShape(Rectangle())
                                .simultaneousGesture(globalSwipeAndDismissGesture(allowDismiss: activePage == .song))
                        }
                    }
                }
            }
            .offset(y: max(0, dismissDragY))
            }
        }
        .externalMusicKeyboardShortcuts(env: env, allowBareSpaceToggle: true)
        .onChange(of: player.currentTrack.map { "\($0.sourceId)::\($0.id)" }, initial: true) { _, newKey in
            let saved = newKey.map { Self.loadSavedLyricOffset(forKey: $0) } ?? 0
            lyricOffsetSeconds = saved
            env.lyricsPiPController.updateLyricOffset(saved)
            endTemporaryFastForward()
        }
        .onChange(of: lyricOffsetSeconds) { _, newOffset in
            if let track = player.currentTrack {
                Self.saveLyricOffset(newOffset, forKey: "\(track.sourceId)::\(track.id)")
            }
            env.lyricsPiPController.updateLyricOffset(newOffset)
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
        .onChange(of: isScrubbing) { oldValue, newValue in
            if oldValue && !newValue {
                lastScrubEndDate = Date()
            }
        }
        .onChange(of: activePage) { _, newPage in
            if newPage != .song {
                endTemporaryFastForward()
                if dismissDragY > 0 {
                    dismissDragY = 0
                }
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
            coverTiltTask?.cancel()
            coverTiltTask = nil
            coverTapBursts.removeAll()
            endTemporaryFastForward()
            env.setNowPlayingVisible(false)
        }
        .sheet(isPresented: $showQueue) {
            QueueSheet()
                .environment(env)
                .preferredColorScheme(env.appearanceMode.colorScheme)
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
                .presentationCornerRadius(28)
        }
        .sheet(isPresented: $showAppearanceSheet) {
            PlayerAppearanceSheet(
                accentPrimary: dynamicAccentPrimary,
                accentSecondary: dynamicAccentSecondary
            )
            .environment(env)
            .presentationDetents([.height(340), .medium])
            .presentationDragIndicator(.visible)
            .presentationBackground(.ultraThinMaterial)
            .preferredColorScheme(env.appearanceMode.colorScheme)
        }
        .sheet(isPresented: $showMoreTools) {
            moreToolsSheet(player: player, track: track)
                .presentationDetents([.height(320), .medium])
                .presentationDragIndicator(.visible)
                .preferredColorScheme(env.appearanceMode.colorScheme)
        }
        .sheet(isPresented: $showSleepTimer) {
            SleepEnhancementSheet()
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
        .sheet(isPresented: $showCommentsSheet) {
            if let track {
                TrackCommentsSheet(track: track)
                    .presentationDetents([.medium, .large])
                    .presentationDragIndicator(.visible)
                    .preferredColorScheme(env.appearanceMode.colorScheme)
            }
        }
        .sheet(isPresented: $showMVPlayerSheet) {
            if let track {
                MusicVideoPlayerSheet(track: track)
                    .environment(env)
                    .preferredColorScheme(env.appearanceMode.colorScheme)
            }
        }
        .sheet(isPresented: $showClipExportSheet) {
            if let track {
                ClipExportSheet(track: track, lyrics: player.lyrics)
                    .environment(env)
                    .preferredColorScheme(env.appearanceMode.colorScheme)
            }
        }
        .sheet(isPresented: $showDLNACastSheet) {
            DLNACastSheet()
                .environment(env)
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
                .preferredColorScheme(env.appearanceMode.colorScheme)
        }
        .sheet(isPresented: $showSyncRoomSheet) {
            SyncRoomSheet()
                .environment(env)
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
                .preferredColorScheme(env.appearanceMode.colorScheme)
        }
        .sheet(isPresented: $showLayoutCustomizationSheet) {
            UILayoutCustomizationSheet()
                .environment(env)
                .preferredColorScheme(env.appearanceMode.colorScheme)
        }
        .sheet(isPresented: $showKaraokeSheet) {
            KaraokeSingAlongSheet()
                .environment(env)
                .preferredColorScheme(env.appearanceMode.colorScheme)
        }
        .sheet(isPresented: $showRecognitionSheet) {
            SongRecognitionSheet()
                .environment(env)
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
                .preferredColorScheme(env.appearanceMode.colorScheme)
        }
        .sheet(isPresented: $showLyricSourcePicker) {
            if let track {
                LyricSourcePickerSheet(track: track)
                    .environment(env)
                    .preferredColorScheme(env.appearanceMode.colorScheme)
            }
        }
        .sheet(isPresented: $showPitchAndABSheet) {
            PitchAndABControlSheet()
                .environment(env)
                .preferredColorScheme(env.appearanceMode.colorScheme)
        }
        .sheet(isPresented: $showTrackCreditsSheet) {
            if let track {
                TrackCreditsAndTimelineSheet(
                    track: track,
                    rawLyric: nil,
                    catalogTracks: env.allCuratableTracks
                )
                .environment(env)
                .preferredColorScheme(env.appearanceMode.colorScheme)
            }
        }
        .sheet(isPresented: $showAmbientMixerSheet) {
            AmbientMixerSheet()
                .environment(env)
                .preferredColorScheme(env.appearanceMode.colorScheme)
        }
        .sheet(isPresented: $showNFCVinylSheet) {
            NFCVinylSheet()
                .environment(env)
                .preferredColorScheme(env.appearanceMode.colorScheme)
        }
        .sheet(isPresented: $showPlayerGestureSettingsSheet) {
            PlayerGestureSettingsSheet(store: env.playerGestureConfigStore)
                .environment(env)
                .preferredColorScheme(env.appearanceMode.colorScheme)
        }
        .sheet(isPresented: $showLANWebRemoteSheet) {
            LANWebRemoteSheet(server: env.lanWebRemoteServer)
                .environment(env)
                .preferredColorScheme(env.appearanceMode.colorScheme)
        }
        .sheet(isPresented: $showParametricEQSheet) {
            ParametricEQEditorSheet()
                .environment(env)
                .preferredColorScheme(env.appearanceMode.colorScheme)
        }
        .sheet(isPresented: $showSmartDJCrossfadeSheet) {
            SmartDJCrossfadeSheet()
                .environment(env)
                .preferredColorScheme(env.appearanceMode.colorScheme)
        }
        .sheet(isPresented: $showAudiobookChaptersSheet) {
            if let track {
                AudiobookChaptersAndShowSheet(track: track)
                    .environment(env)
                    .preferredColorScheme(env.appearanceMode.colorScheme)
            }
        }
        .sheet(isPresented: $showSpeechToLyricsSheet) {
            SpeechToLyricsSheet(track: track)
                .environment(env)
                .preferredColorScheme(env.appearanceMode.colorScheme)
        }
        .sheet(isPresented: $showCreativeVisualHubSheet) {
            CreativeVisualHubView()
                .environment(env)
                .preferredColorScheme(env.appearanceMode.colorScheme)
        }
        .sheet(isPresented: $showAutoQueueRadioSheet) {
            AutoQueueRadioSheet()
                .environment(env)
                .preferredColorScheme(env.appearanceMode.colorScheme)
        }
        .sheet(isPresented: $showLANHandoffSheet) {
            LANDeviceHandoffSheet()
                .environment(env)
                .preferredColorScheme(env.appearanceMode.colorScheme)
        }
        .sheet(isPresented: $showMetalVisualizerSheet) {
            MetalVisualizerSettingsSheet()
                .environment(env)
                .preferredColorScheme(env.appearanceMode.colorScheme)
        }
        .fullScreenCover(isPresented: $showMetalFullScreenStage) {
            MetalVisualizerFullScreenStage()
                .environment(env)
                .preferredColorScheme(.dark)
        }
        .sheet(isPresented: $showArchitecturePickerSheet) {
            NowPlayingArchitecturePickerSheet(
                accentPrimary: dynamicAccentPrimary,
                accentSecondary: dynamicAccentSecondary
            )
            .environment(env)
            .preferredColorScheme(env.appearanceMode.colorScheme)
        }
        .sheet(isPresented: $showConvolverSpatialSheet) {
            ConvolverAndSpatialSheet()
                .environment(env)
                .preferredColorScheme(env.appearanceMode.colorScheme)
        }
        .sheet(isPresented: $showStemsMixerSheet) {
            StemsMixerSheet(initialTrack: track)
                .environment(env)
                .preferredColorScheme(env.appearanceMode.colorScheme)
        }
        .sheet(item: $selectedEntityQuery) { entityQuery in
            NavigationStack {
                EntityDetailView(query: entityQuery, showsDoneButton: true)
            }
            .environment(env)
            .preferredColorScheme(env.appearanceMode.colorScheme)
            .tint(AppTheme.accentInk)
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

    // MARK: - Multi-Architecture Skin Helper

    private func architectureSkinContent(
        layout: NowPlayingArchitectureLayout,
        player: AudioPlayerService,
        track: Track?
    ) -> some View {
        let context = NowPlayingSkinContext(
            track: track,
            player: player,
            accentPrimary: dynamicAccentPrimary,
            accentSecondary: dynamicAccentSecondary,
            isFavorite: track.map { env.libraryStore.isFavorite($0) } ?? false,
            lyricOffsetSeconds: lyricOffsetSeconds,
            formattedQualityBadge: player.activeQuality.map { compactQualityLabel($0) } ?? "标准",
            onTogglePlayPause: { player.togglePlayPause() },
            onNext: { player.next() },
            onPrevious: { player.previous() },
            onToggleFavorite: { if let track { env.toggleFavorite(track) } },
            onOpenQueue: { showQueue = true },
            onOpenLyrics: {
                withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) {
                    activePage = .lyrics
                }
            },
            onOpenMoreTools: { showMoreTools = true },
            onOpenEqualizer: { showEqualizer = true },
            onSeek: { player.seek(to: $0) },
            onCyclePlayMode: { player.cyclePlayMode() },
            onTapArtist: {
                if let track, !track.artist.isEmpty {
                    selectedEntityQuery = MusicEntityQuery(
                        kind: .artist,
                        name: EntityDetailAggregator.primaryArtistName(from: track.artist),
                        artworkURL: track.artworkURL
                    )
                }
            },
            onDownload: {
                if let track, track.sourceKind != .local {
                    env.downloadManager.enqueue(track: track, preferredQuality: player.preferredQuality)
                }
            },
            onDismiss: { dismiss() },
            onOpenArchitecturePicker: { showArchitecturePickerSheet = true }
        )
        return NowPlayingArchitectureSkinView(layout: layout, context: context)
    }

    // MARK: - Top Page Segment Switcher (推荐 | 歌曲 | 歌词)

    private var topPageSegmentSwitcher: some View {
        HStack(spacing: 0) {
            ForEach(Array(NowPlayingPage.allCases.enumerated()), id: \.element) { idx, page in
                let isSelected = activePage == page
                Button {
                    guard activePage != page else { return }
                    UISelectionFeedbackGenerator().selectionChanged()
                    withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) {
                        activePage = page
                    }
                } label: {
                    VStack(spacing: 4) {
                        Text(page.title)
                            .font(.system(size: isSelected ? 14.5 : 13.5, weight: isSelected ? .bold : .medium))
                            .foregroundStyle(isSelected ? AppTheme.textPrimary : AppTheme.textTertiary)
                        Capsule()
                            .fill(isSelected ? dynamicAccentPrimary : Color.clear)
                            .frame(width: 14, height: 2.5)
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("切换到\(page.title)页")
                .accessibilityAddTraits(isSelected ? .isSelected : [])

                if idx < NowPlayingPage.allCases.count - 1 {
                    Rectangle()
                        .fill(AppTheme.borderHairline)
                        .frame(width: 0.8, height: 11)
                        .offset(y: -3)
                }
            }
        }
    }

    // MARK: - 3-Page Pager (Left: 推荐 / Center: 歌曲 / Right: 歌词)

    @ViewBuilder
    private func centerPager(player: AudioPlayerService, track: Track?, isCompact: Bool) -> some View {
        TabView(selection: $activePage) {
            NowPlayingRecommendPage(
                track: track,
                player: player,
                isActivePage: activePage == .recommend,
                accentPrimary: dynamicAccentPrimary,
                onSelectEntity: { query in
                    selectedEntityQuery = query
                },
                onOpenInspector: {
                    showInspector = true
                },
                onOpenComments: {
                    showCommentsSheet = true
                },
                onOpenMV: {
                    showMVPlayerSheet = true
                }
            )
            .tag(NowPlayingPage.recommend)

            songCenterStage(player: player, track: track, isCompact: isCompact)
                .overlay {
                    PlayerGestureOverlay(
                        store: env.playerGestureConfigStore,
                        isEnabled: activePage == .song,
                        handleCenterCoverDoubleTap: false,
                        onToggleFavorite: {
                            if let track { env.toggleFavorite(track) }
                        },
                        onTogglePlayPause: {
                            player.togglePlayPause()
                        },
                        onOpenLyricCard: {
                            withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) {
                                activePage = .lyrics
                            }
                        }
                    )
                }
                .tag(NowPlayingPage.song)

            LyricsView(
                track: track,
                document: player.lyrics,
                player: player,
                lyricOffsetSeconds: $lyricOffsetSeconds,
                hasCustomLyric: track.map { env.lyricOverrideStore.hasCustomLyric(for: $0) } ?? false,
                onTapBackground: {
                    withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) {
                        activePage = .song
                    }
                },
                onImportLRC: track == nil ? nil : {
                    DocumentPickerPresenter.shared.present(mode: .lrcFiles) { urls in
                        guard let url = urls.first, let current = env.playerService.currentTrack else { return }
                        let accessed = url.startAccessingSecurityScopedResource()
                        defer {
                            if accessed { url.stopAccessingSecurityScopedResource() }
                            DocumentPickerPresenter.cleanupTemporaryCopyIfNeeded(url)
                        }
                        do {
                            _ = try env.lyricOverrideStore.saveLyric(fromFileURL: url, for: current)
                            env.playerService.reloadCurrentLyrics()
                        } catch {
                            lrcImportError = LogRedactor.redact(error.localizedDescription)
                        }
                    }
                },
                onRemoveCustomLRC: track.map { current in
                    {
                        try? env.lyricOverrideStore.removeLyric(for: current)
                        player.reloadCurrentLyrics()
                    }
                },
                onPickLyricSource: track == nil ? nil : {
                    showLyricSourcePicker = true
                },
                isPiPSupported: env.lyricsPiPController.isSupported,
                isPiPActive: env.lyricsPiPController.isActive,
                pipErrorMessage: env.lyricsPiPController.lastError,
                onTogglePiP: {
                    env.lyricsPiPController.updateLyricOffset(lyricOffsetSeconds)
                    env.lyricsPiPController.toggle()
                },
                onLyricsTranslated: track.map { currentTrack in
                    { merged in
                        player.applyTranslatedLyrics(merged, for: currentTrack)
                    }
                }
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .tag(NowPlayingPage.lyrics)
        }
        .tabViewStyle(.page(indexDisplayMode: .never))
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func songCenterStage(player: AudioPlayerService, track: Track?, isCompact: Bool) -> some View {
        VStack(spacing: isCompact ? 8 : 12) {
            if !isCompact {
                topSourceQualityPill(player: player, track: track)
                    .padding(.top, 2)
                Spacer(minLength: 2)
            }
            let artSize: CGFloat = isCompact ? 156 : 254
            let stageAccentPrimary = visualStyle == .goldenOrb
                ? Color(red: 0.96, green: 0.83, blue: 0.48)
                : dynamicAccentPrimary
            let stageAccentSecondary = visualStyle == .goldenOrb
                ? Color(red: 0.86, green: 0.67, blue: 0.32)
                : dynamicAccentSecondary

            ZStack {
                if env.spectrumVisualizerEnabled {
                    AudioSurroundVisualizerView(
                        player: player,
                        visualStyle: visualStyle,
                        isActive: player.status == .playing && env.isSceneActive && activePage == .song,
                        stageSize: artSize,
                        accentPrimary: stageAccentPrimary,
                        accentSecondary: stageAccentSecondary,
                        tapImpulseDate: coverTapImpulseDate
                    )
                }

                PlayerVisualStageView(
                    style: visualStyle,
                    track: track,
                    player: player,
                    isPlaying: player.status == .playing,
                    isSceneActive: env.isSceneActive && activePage == .song,
                    playbackRate: player.effectivePlaybackRate,
                    size: artSize,
                    accentPrimary: stageAccentPrimary,
                    accentSecondary: stageAccentSecondary,
                    qualityBadge: polaroidQualityBadge(player: player, track: track),
                    tapImpulseDate: coverTapImpulseDate
                )
                .scaleEffect(coverBounceScale)
                .rotation3DEffect(.degrees(coverTiltX), axis: (x: 1, y: 0, z: 0), perspective: 0.55)
                .rotation3DEffect(.degrees(coverTiltY), axis: (x: 0, y: 1, z: 0), perspective: 0.55)
                .overlay {
                    CoverTapInteractionOverlay(bursts: coverTapBursts)
                }
                .contentShape(Rectangle())
                .gesture(
                    SpatialTapGesture(count: 2)
                        .onEnded { value in
                            guard let track else { return }
                            switch env.playerGestureConfigStore.config.coverDoubleTapAction {
                            case .none:
                                return
                            case .playPause:
                                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                                player.togglePlayPause()
                                return
                            case .lyricCard:
                                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) {
                                    activePage = .lyrics
                                }
                                return
                            case .favorite:
                                break
                            }
                            let willFavorite = !env.libraryStore.isFavorite(track)
                            env.toggleFavorite(track)
                            isHeartBurstFavorited = willFavorite
                            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                            triggerCoverTapInteraction(
                                at: value.location,
                                stageSize: artSize,
                                isHeart: true,
                                tint: willFavorite ? AppTheme.accentRose : AppTheme.textSecondary
                            )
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
                )
                .simultaneousGesture(
                    SpatialTapGesture(count: 1)
                        .onEnded { value in
                            guard !isFastForwarding2x else { return }
                            UIImpactFeedbackGenerator(style: .soft).impactOccurred()
                            triggerCoverTapInteraction(
                                at: value.location,
                                stageSize: artSize,
                                isHeart: false,
                                tint: stageAccentPrimary
                            )
                        }
                )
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
                        .offset(y: -artSize * 0.44)
                        .transition(.opacity.combined(with: .scale(scale: 0.9)))
                        .allowsHitTesting(false)
                }
            }

            if !isCompact { Spacer(minLength: 2) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle())
        .simultaneousGesture(verticalDismissOnlyGesture)
    }

    private func globalSwipeAndDismissGesture(allowDismiss: Bool) -> some Gesture {
        DragGesture(minimumDistance: 20)
            .onChanged { value in
                guard allowDismiss, !isScrubbing, !isFastForwarding2x,
                      value.translation.height > 0,
                      abs(value.translation.height) > abs(value.translation.width) * 1.6 else { return }
                dismissDragY = value.translation.height * 0.65
            }
            .onEnded { value in
                let dx = value.translation.width
                let dy = value.translation.height

                let recentlyScrubbed = Date().timeIntervalSince(lastScrubEndDate) < 0.28
                if !isScrubbing, !recentlyScrubbed, !isFastForwarding2x, abs(dx) > abs(dy) * 1.25, abs(dx) > 42 {
                    stepActivePage(forward: dx < 0)
                    if dismissDragY > 0 {
                        withAnimation(.spring(response: 0.28, dampingFraction: 0.85)) { dismissDragY = 0 }
                    }
                    return
                }

                if allowDismiss, !isScrubbing, !isFastForwarding2x,
                   dy > 0, abs(dy) > abs(dx) * 1.6, dismissDragY > 0,
                   (dismissDragY > 90 || value.predictedEndTranslation.height > 180) {
                    dismiss()
                } else if dismissDragY > 0 {
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.82)) {
                        dismissDragY = 0
                    }
                }
            }
    }

    private var verticalDismissOnlyGesture: some Gesture {
        DragGesture(minimumDistance: 24)
            .onChanged { value in
                guard activePage == .song, !isScrubbing, !isFastForwarding2x,
                      value.translation.height > 0,
                      abs(value.translation.height) > abs(value.translation.width) * 1.7 else { return }
                dismissDragY = value.translation.height * 0.65
            }
            .onEnded { value in
                let dx = value.translation.width
                let dy = value.translation.height
                if activePage == .song, !isScrubbing, !isFastForwarding2x,
                   dy > 0, abs(dy) > abs(dx) * 1.7, dismissDragY > 0,
                   (dismissDragY > 90 || value.predictedEndTranslation.height > 180) {
                    dismiss()
                } else if dismissDragY > 0 {
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.82)) {
                        dismissDragY = 0
                    }
                }
            }
    }

    private func stepActivePage(forward: Bool) {
        let all = NowPlayingPage.allCases
        guard let currentIdx = all.firstIndex(of: activePage) else { return }
        let nextIdx = forward ? min(all.count - 1, currentIdx + 1) : max(0, currentIdx - 1)
        guard nextIdx != currentIdx else { return }
        UISelectionFeedbackGenerator().selectionChanged()
        withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) {
            activePage = all[nextIdx]
        }
    }

    private func triggerCoverTapInteraction(at location: CGPoint, stageSize: CGFloat, isHeart: Bool, tint: Color) {
        let now = Date()
        coverTapImpulseDate = now

        let burst = CoverTapBurst(origin: location, createdAt: now, isHeart: isHeart, tint: tint)
        coverTapBursts.append(burst)
        if coverTapBursts.count > 8 {
            coverTapBursts.removeFirst(coverTapBursts.count - 8)
        }

        let half = max(1, stageSize / 2)
        let nx = max(-1.0, min(1.0, Double((location.x - half) / half)))
        let ny = max(-1.0, min(1.0, Double((location.y - half) / half)))

        withAnimation(.spring(response: 0.16, dampingFraction: 0.52)) {
            coverTiltY = nx * 7.5
            coverTiltX = -ny * 7.5
            coverBounceScale = isHeart ? 0.94 : 0.965
        }

        coverTiltTask?.cancel()
        coverTiltTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(140))
            guard !Task.isCancelled else { return }
            withAnimation(.spring(response: 0.36, dampingFraction: 0.56)) {
                coverTiltX = 0
                coverTiltY = 0
                coverBounceScale = 1.0
            }
        }

        let burstId = burst.id
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(900))
            coverTapBursts.removeAll { $0.id == burstId }
        }
    }

    private func controlsCluster(player: AudioPlayerService, track: Track?, isCompact: Bool) -> some View {
        let isSongPage = activePage == .song || isCompact

        return VStack(spacing: isCompact ? 10 : (isSongPage ? 16 : 12)) {
            if isSongPage {
                VStack(spacing: 6) {
                    HStack(alignment: .center, spacing: 10) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(track?.title ?? "未播放")
                                .appFont(size: isCompact ? 17 : 22, weight: .bold)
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

                        Spacer(minLength: 6)

                        if let track {
                            if track.sourceKind != .local {
                                downloadButton(for: track)
                            }
                            Button {
                                env.toggleFavorite(track)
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
                    if let track, let dlStatus = env.downloadManager.taskStatus(for: track) {
                        if case .failed(let dlError) = dlStatus {
                            Text("下载失败：\(dlError)")
                                .font(.caption)
                                .foregroundStyle(.orange)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        } else if case .paused = dlStatus, env.downloadManager.isBlockedByNetworkPolicy {
                            Text("已暂停下载：当前为蜂窝网络且开启了「仅 Wi-Fi 下载」")
                                .font(.caption)
                                .foregroundStyle(.orange)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }
                .padding(.horizontal, isCompact ? 4 : 26)
            }

            PlaybackProgressControls(
                player: player,
                accentColors: env.dynamicArtworkThemeEnabled ? [dynamicAccentPrimary, dynamicAccentSecondary] : nil,
                isScrubbing: $isScrubbing
            )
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

            Spacer().frame(height: isCompact ? 4 : 14)
        }
        .animation(.spring(response: 0.32, dampingFraction: 0.88), value: activePage)
    }

    // MARK: - Top Unified Glass Capsules & More Tools Sheet

    private func polaroidQualityBadge(player: AudioPlayerService, track: Track?) -> String {
        let localFormat = track.flatMap { player.localFileFormat(for: $0) }
        let quality = localFormat ?? compactQualityLabel(player.activeQuality ?? player.preferredQuality)
        if let album = track?.album?.trimmingCharacters(in: .whitespacesAndNewlines), !album.isEmpty {
            return "\(quality) · \(album)"
        }
        return localFormat ?? "\(quality) · HI-FI"
    }

    @ViewBuilder
    private func topSourceQualityPill(player: AudioPlayerService, track: Track?) -> some View {
        let displayedQuality = player.activeQuality ?? player.preferredQuality
        let _ = env.longAudioBookmarkStore.revision
        let activeRate = player.effectivePlaybackRate
        let localFormat = track.flatMap { player.localFileFormat(for: $0) }
        let qualityShort = localFormat ?? compactQualityLabel(displayedQuality)
        let qualityText: String = {
            if let detail = player.qualityDetail, !detail.isEmpty {
                return "\(qualityShort) · \(detail)"
            }
            return player.qualityVerified ? "\(qualityShort) ✓" : qualityShort
        }()
        let routeDisplay = player.activeResolverId.map { env.playbackRouteDisplay(for: $0) }
        let pillTitle: String = {
            var parts: [String] = []
            if let routeDisplay {
                parts.append(routeDisplay.shortLabel)
            }
            parts.append(qualityText)
            if abs(activeRate - 1.0) > 0.01 {
                parts.append(formatPlaybackRate(activeRate))
            }
            return parts.joined(separator: " · ")
        }()

        let availablePluginResolvers: [(id: String, name: String)] = {
            let enabled = env.pluginManager.enabledMediaResolvers()
            let list: [any MediaURLResolver]
            if let platform = track?.platformCode {
                let matched = enabled.filter { ($0.supportedQualitiesByPlatform[platform]?.isEmpty == false) }
                list = matched.isEmpty ? enabled : matched
            } else {
                list = enabled
            }
            return list.map { ($0.resolverId, $0.displayName) }
        }()
        let currentPlatform = track?.platformCode
        let supportsOfficialDirect = currentPlatform == .wy || currentPlatform == .tx || currentPlatform == .qs
        let hasOfficialSession = currentPlatform == .qs
            || (currentPlatform.map { env.platformAccountStore.session(for: $0) != nil } ?? false)
        let activeId = player.activeResolverId
        let preferredId = player.preferredResolverId

        Menu {
            if let track, track.sourceKind != .local {
                Menu {
                    Button {
                        player.reloadCurrentWithResolver(nil)
                    } label: {
                        let autoTitle = routeDisplay.map { "自动选择（当前：\($0.shortLabel)）" } ?? "自动选择（推荐）"
                        if preferredId == nil {
                            Label(autoTitle, systemImage: "checkmark")
                        } else {
                            Label("自动选择（推荐）", systemImage: "sparkles")
                        }
                    }

                    if supportsOfficialDirect, let plat = currentPlatform {
                        let isPreferred = preferredId == "official_account"
                        let isActive = activeId?.hasPrefix("official_account") == true
                        Button {
                            player.reloadCurrentWithResolver("official_account")
                        } label: {
                            let title = hasOfficialSession
                                ? "官方直链（\(plat.displayName)）"
                                : "官方直链（\(plat.displayName) · 未登录）"
                            if isPreferred {
                                Label(title, systemImage: "checkmark")
                            } else {
                                Label(title, systemImage: isActive ? "checkmark.seal.fill" : "checkmark.seal")
                            }
                        }
                        .disabled(!hasOfficialSession)
                    }

                    ForEach(availablePluginResolvers, id: \.id) { resolver in
                        let isPreferred = preferredId == resolver.id
                        let isActive = activeId == resolver.id
                        Button {
                            player.reloadCurrentWithResolver(resolver.id)
                        } label: {
                            if isPreferred {
                                Label("JS · \(resolver.name)", systemImage: "checkmark")
                            } else {
                                Label(
                                    "JS · \(resolver.name)",
                                    systemImage: isActive ? "puzzlepiece.extension.fill" : "puzzlepiece.extension"
                                )
                            }
                        }
                    }
                } label: {
                    Label(
                        "更换音源（\(routeDisplay?.shortLabel ?? "自动")）",
                        systemImage: routeDisplay?.icon ?? "waveform"
                    )
                }
            } else if let routeDisplay {
                Label("通道：\(routeDisplay.detailLabel)", systemImage: routeDisplay.icon)
            }

            if let localFormat {
                Label("文件格式：\(localFormat)", systemImage: "music.note")
            } else {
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
                    Label("切换音质（\(displayedQuality.displayName)）", systemImage: "hifispeaker")
                }
            }

            Menu {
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
            } label: {
                Label("全局倍速（\(formatPlaybackRate(env.playbackRate))）", systemImage: "gauge.with.needle")
            }

            if let track {
                let customRate = env.longAudioBookmarkStore.customPlaybackRate(for: track)
                Menu {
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
                } label: {
                    Label(
                        "本曲倍速（\(customRate.map { formatPlaybackRate($0) } ?? "跟随全局")）",
                        systemImage: "timer"
                    )
                }

                Divider()

                Button {
                    showInspector = true
                } label: {
                    Label("跨平台换曲 / 音频详情...", systemImage: "arrow.triangle.2.circlepath")
                }
            }
        } label: {
            HStack(spacing: 5) {
                if let routeDisplay {
                    Image(systemName: routeDisplay.icon)
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(routeDisplay.isOfficial ? AppTheme.accentMint : dynamicAccentPrimary)
                }
                Text(pillTitle)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(AppTheme.textPrimary)
                    .lineLimit(1)
                Image(systemName: "chevron.down")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(AppTheme.textTertiary)
            }
            .padding(.horizontal, 11)
            .frame(height: 30)
            .background(AppTheme.surfacePill, in: Capsule())
            .overlay(Capsule().strokeBorder(AppTheme.borderHairline, lineWidth: 0.8))
        }
        .accessibilityLabel(localFormat == nil ? "切换音质与倍速" : "文件格式与倍速")
        .accessibilityValue(pillTitle)
    }

    private func topUnifiedActionCapsule(player: AudioPlayerService) -> some View {
        let hasActiveTool = player.sleepTimerMode.isActive
            || env.equalizerSettings.isEffectivelyActive
            || player.abLoop != nil

        return HStack(spacing: 0) {
            Button {
                showAppearanceSheet = true
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
            } label: {
                Image(systemName: visualStyle.systemImage)
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(visualStyle == .frostedCover ? AppTheme.textSecondary : dynamicAccentPrimary)
                    .frame(width: 34, height: 36)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("外观与律动（当前：\(visualStyle.displayName)）")

            Rectangle()
                .fill(AppTheme.borderHairline)
                .frame(width: 0.6, height: 14)

            AirPlayRoutePickerView(tintColor: UIColor(AppTheme.textSecondary))
                .frame(width: 34, height: 36)
                .accessibilityLabel("AirPlay 音频输出")

            Rectangle()
                .fill(AppTheme.borderHairline)
                .frame(width: 0.6, height: 14)

            Button {
                showMoreTools = true
            } label: {
                ZStack(alignment: .topTrailing) {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(hasActiveTool ? dynamicAccentPrimary : AppTheme.textPrimary)
                        .frame(width: 34, height: 36)
                    if hasActiveTool {
                        Circle()
                            .fill(dynamicAccentPrimary)
                            .frame(width: 5, height: 5)
                            .offset(x: -7, y: 9)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("更多播放工具")
        }
        .padding(.horizontal, 3)
        .background(AppTheme.surfacePill, in: Capsule())
        .overlay(Capsule().strokeBorder(AppTheme.borderHairline, lineWidth: 0.8))
    }

    private func moreToolsSheet(player: AudioPlayerService, track: Track?) -> some View {
        let columns = [
            GridItem(.flexible(), spacing: 12),
            GridItem(.flexible(), spacing: 12),
            GridItem(.flexible(), spacing: 12)
        ]
        return NavigationStack {
            ZStack {
                PastelMeshBackground()
                ScrollView(showsIndicators: false) {
                VStack(spacing: 16) {
                    let layout = env.uiLayoutStore
                    LazyVGrid(columns: columns, spacing: 12) {
                        if layout.isPlayerToolVisible(.sleepTimer) {
                            let isSleepActive = player.sleepTimerMode.isActive || env.sleepEnhancementController.isTrackCountdownActive
                            moreToolTile(
                                icon: isSleepActive ? "moon.zzz.fill" : "moon.zzz",
                                title: "助眠定时",
                                subtitle: sleepTimerBadge(player: player) ?? "未开启",
                                isActive: isSleepActive
                            ) {
                                showMoreTools = false
                                DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                                    showSleepTimer = true
                                }
                            }
                        }

                        if layout.isPlayerToolVisible(.equalizer) {
                            moreToolTile(
                                icon: "slider.vertical.3",
                                title: "均衡器",
                                subtitle: env.equalizerSettings.isEffectivelyActive ? "已开启" : "直通",
                                isActive: env.equalizerSettings.isEffectivelyActive
                            ) {
                                showMoreTools = false
                                DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                                    showEqualizer = true
                                }
                            }
                        }

                        if layout.isPlayerToolVisible(.abLoop) {
                            moreToolTile(
                                icon: "repeat",
                                title: "A-B 复读",
                                subtitle: player.abLoop != nil ? abLoopLabel(player.abLoop) : "设置起点",
                                isActive: player.abLoop != nil
                            ) {
                                player.cycleABLoop()
                                showMoreTools = false
                            }
                        }

                        if layout.isPlayerToolVisible(.driving) {
                            moreToolTile(
                                icon: "car.fill",
                                title: "驾驶模式",
                                subtitle: "大按钮防息屏",
                                isActive: false
                            ) {
                                showMoreTools = false
                                DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                                    env.openDrivingMode()
                                }
                            }
                        }

                        if layout.isPlayerToolVisible(.inspector) {
                            moreToolTile(
                                icon: "info.circle",
                                title: "歌曲详情",
                                subtitle: track != nil ? "音源与参数" : "无曲目",
                                isActive: false
                            ) {
                                guard track != nil else { return }
                                showMoreTools = false
                                DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                                    showInspector = true
                                }
                            }
                            .opacity(track == nil ? 0.45 : 1.0)
                        }

                        if layout.isPlayerToolVisible(.comments) {
                            moreToolTile(
                                icon: "text.bubble.fill",
                                title: "精彩热评",
                                subtitle: track != nil ? "看乐迷神评" : "无曲目",
                                isActive: false
                            ) {
                                guard track != nil else { return }
                                showMoreTools = false
                                DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                                    showCommentsSheet = true
                                }
                            }
                            .opacity(track == nil ? 0.45 : 1.0)
                        }

                        if layout.isPlayerToolVisible(.mv) {
                            moreToolTile(
                                icon: "play.rectangle.fill",
                                title: "观看 MV",
                                subtitle: track != nil ? "官方高清视频" : "无曲目",
                                isActive: false
                            ) {
                                guard track != nil else { return }
                                showMoreTools = false
                                DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                                    showMVPlayerSheet = true
                                }
                            }
                            .opacity(track == nil ? 0.45 : 1.0)
                        }

                        if layout.isPlayerToolVisible(.recognition) {
                            moreToolTile(
                                icon: "shazam.logo.fill",
                                title: "听歌识曲",
                                subtitle: "麦克风识别",
                                isActive: false
                            ) {
                                showMoreTools = false
                                DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                                    showRecognitionSheet = true
                                }
                            }
                        }

                        if layout.isPlayerToolVisible(.clipExport) {
                            moreToolTile(
                                icon: "scissors",
                                title: "裁剪 / 视频",
                                subtitle: track != nil ? "铃声与歌词视频" : "无曲目",
                                isActive: false
                            ) {
                                guard track != nil else { return }
                                showMoreTools = false
                                DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                                    showClipExportSheet = true
                                }
                            }
                            .opacity(track == nil ? 0.45 : 1.0)
                        }

                        if layout.isPlayerToolVisible(.dlna) {
                            moreToolTile(
                                icon: "tv.and.hifispeaker.fill",
                                title: "DLNA 投屏",
                                subtitle: env.dlnaService.activeDevice?.name ?? "局域网音箱/电视",
                                isActive: env.dlnaService.activeDevice != nil
                            ) {
                                showMoreTools = false
                                DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                                    showDLNACastSheet = true
                                }
                            }
                        }

                        if layout.isPlayerToolVisible(.syncRoom) {
                            moreToolTile(
                                icon: "person.2.wave.2.fill",
                                title: "一起听",
                                subtitle: env.syncRoomService.isActive ? "房间 #\(env.syncRoomService.roomCode)" : "近场/异地同步",
                                isActive: env.syncRoomService.isActive
                            ) {
                                showMoreTools = false
                                DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                                    showSyncRoomSheet = true
                                }
                            }
                        }

                        if layout.isPlayerToolVisible(.karaoke) {
                            moreToolTile(
                                icon: "music.mic",
                                title: "伴奏跟唱",
                                subtitle: track != nil ? "去人声+实时音高" : "无曲目",
                                isActive: false
                            ) {
                                guard track != nil else { return }
                                showMoreTools = false
                                DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                                    showKaraokeSheet = true
                                }
                            }
                            .opacity(track == nil ? 0.45 : 1.0)
                        }

                        if layout.isPlayerToolVisible(.toggleLyrics) {
                            moreToolTile(
                                icon: activePage == .lyrics ? "opticaldisc" : "quote.bubble",
                                title: activePage == .lyrics ? "切回歌曲" : "查看歌词",
                                subtitle: activePage == .lyrics ? visualStyle.displayName : "全屏滚动",
                                isActive: activePage == .lyrics
                            ) {
                                showMoreTools = false
                                withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) {
                                    activePage = (activePage == .lyrics) ? .song : .lyrics
                                }
                            }
                        }

                        moreToolTile(
                            icon: "tuningfork",
                            title: "变调与副歌",
                            subtitle: env.equalizerSettings.pitchShift.isActive
                                ? env.equalizerSettings.pitchShift.formattedLabel
                                : "A-B / 副歌",
                            isActive: env.equalizerSettings.pitchShift.isActive || player.abChorusEngine.abState.isActive
                        ) {
                            showMoreTools = false
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                                showPitchAndABSheet = true
                            }
                        }

                        moreToolTile(
                            icon: "music.quarternote.3",
                            title: "制作与时间轴",
                            subtitle: track != nil ? "词曲/演职表" : "无曲目",
                            isActive: false
                        ) {
                            guard track != nil else { return }
                            showMoreTools = false
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                                showTrackCreditsSheet = true
                            }
                        }
                        .opacity(track == nil ? 0.45 : 1.0)

                        moreToolTile(
                            icon: "clock.badge.checkmark",
                            title: "床头黑胶钟",
                            subtitle: "横屏防烧屏",
                            isActive: false
                        ) {
                            showMoreTools = false
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                                env.openBedsideClock()
                            }
                        }

                        moreToolTile(
                            icon: "waveform.circle",
                            title: "环境与触觉",
                            subtitle: AmbientSoundscapeEngine.shared.isEnabled ? "混音运行中" : "白噪/节拍",
                            isActive: AmbientSoundscapeEngine.shared.isEnabled || HapticBeatEngine.shared.isEnabled
                        ) {
                            showMoreTools = false
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                                showAmbientMixerSheet = true
                            }
                        }

                        moreToolTile(
                            icon: "wave.3.right.circle",
                            title: "NFC 黑胶",
                            subtitle: "贴纸/二维码",
                            isActive: false
                        ) {
                            showMoreTools = false
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                                showNFCVinylSheet = true
                            }
                        }

                        moreToolTile(
                            icon: "hand.tap",
                            title: "手势设置",
                            subtitle: "双击/边缘滑",
                            isActive: false
                        ) {
                            showMoreTools = false
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                                showPlayerGestureSettingsSheet = true
                            }
                        }

                        moreToolTile(
                            icon: "tv.and.mediabox",
                            title: "网页遥控",
                            subtitle: env.lanWebRemoteServer.isRunning ? "服务运行中" : "大屏歌词",
                            isActive: env.lanWebRemoteServer.isRunning
                        ) {
                            showMoreTools = false
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                                showLANWebRemoteSheet = true
                            }
                        }

                        moreToolTile(
                            icon: "slider.vertical.3",
                            title: "参数 EQ",
                            subtitle: env.equalizerSettings.parametricEQEnabled ? "PEQ 已启用" : "曲线/交叉馈送",
                            isActive: env.equalizerSettings.parametricEQEnabled || env.equalizerSettings.effectiveCrossfeedPreset != .off
                        ) {
                            showMoreTools = false
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                                showParametricEQSheet = true
                            }
                        }

                        moreToolTile(
                            icon: "dial.high.fill",
                            title: "DJ 混音",
                            subtitle: env.equalizerSettings.smartDJCrossfadeEnabled ? "BPM 对齐中" : "节拍过渡",
                            isActive: env.equalizerSettings.smartDJCrossfadeEnabled
                        ) {
                            showMoreTools = false
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                                showSmartDJCrossfadeSheet = true
                            }
                        }

                        moreToolTile(
                            icon: "book.pages",
                            title: "章节与节目",
                            subtitle: track != nil ? "章节/智能加速" : "无曲目",
                            isActive: false
                        ) {
                            guard track != nil else { return }
                            showMoreTools = false
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                                showAudiobookChaptersSheet = true
                            }
                        }
                        .opacity(track == nil ? 0.45 : 1.0)

                        moreToolTile(
                            icon: "waveform.badge.mic",
                            title: "语音转词",
                            subtitle: "离线生成 LRC",
                            isActive: false
                        ) {
                            showMoreTools = false
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                                showSpeechToLyricsSheet = true
                            }
                        }

                        moreToolTile(
                            icon: "safari.fill",
                            title: "创意视觉",
                            subtitle: "罗盘/黑胶/星图",
                            isActive: false
                        ) {
                            showMoreTools = false
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                                showCreativeVisualHubSheet = true
                            }
                        }

                        moreToolTile(
                            icon: "infinity",
                            title: "相似续播",
                            subtitle: AutoQueueRadioStore.shared.isEnabled ? "已开启电台" : "声学无限续排",
                            isActive: AutoQueueRadioStore.shared.isEnabled
                        ) {
                            showMoreTools = false
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                                showAutoQueueRadioSheet = true
                            }
                        }

                        moreToolTile(
                            icon: "laptopcomputer.and.iphone",
                            title: "Mac 接力",
                            subtitle: LANHandoffService.shared.discoveredDevices.isEmpty ? "局域网互控" : "\(LANHandoffService.shared.discoveredDevices.count) 台可用",
                            isActive: !LANHandoffService.shared.discoveredDevices.isEmpty
                        ) {
                            showMoreTools = false
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                                showLANHandoffSheet = true
                            }
                        }

                        moreToolTile(
                            icon: "sparkles.tv.fill",
                            title: "Metal 舞台",
                            subtitle: MetalVisualizerStore.shared.isEnabled ? MetalVisualizerStore.shared.preset.displayName : "120Hz 着色器",
                            isActive: MetalVisualizerStore.shared.isEnabled
                        ) {
                            showMoreTools = false
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                                showMetalVisualizerSheet = true
                            }
                        }

                        moreToolTile(
                            icon: "rectangle.stack.fill.badge.person.crop",
                            title: "播放页形态",
                            subtitle: NowPlayingArchitectureStore.shared.layout.displayName,
                            isActive: NowPlayingArchitectureStore.shared.layout != .xinranClassic
                        ) {
                            showMoreTools = false
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                                showArchitecturePickerSheet = true
                            }
                        }

                        moreToolTile(
                            icon: "airpodspro.chargingcase.wireless.fill",
                            title: "IR 与空间追踪",
                            subtitle: (ConvolverAndSpatialStore.shared.convolverEnabled || ConvolverAndSpatialStore.shared.headTrackingEnabled) ? "声学引擎已开" : "卷积/头部追踪",
                            isActive: ConvolverAndSpatialStore.shared.convolverEnabled || ConvolverAndSpatialStore.shared.headTrackingEnabled
                        ) {
                            showMoreTools = false
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                                showConvolverSpatialSheet = true
                            }
                        }

                        moreToolTile(
                            icon: "slider.horizontal.below.square.and.square.filled",
                            title: "4 轨分轨台",
                            subtitle: "人声/鼓/贝斯/伴奏",
                            isActive: false
                        ) {
                            showMoreTools = false
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                                showStemsMixerSheet = true
                            }
                        }
                    }

                    if player.abLoop != nil {
                        Button(role: .destructive) {
                            player.clearABLoop()
                            showMoreTools = false
                        } label: {
                            Label("清除当前 A-B 区间复读", systemImage: "xmark.circle")
                                .font(.footnote.weight(.semibold))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 10)
                                .background(AppTheme.surfaceRow, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(20)
                }
            }
            .navigationTitle("播放工具")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("定制") {
                        showMoreTools = false
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                            showLayoutCustomizationSheet = true
                        }
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { showMoreTools = false }
                        .fontWeight(.semibold)
                }
            }
        }
    }

    private func moreToolTile(
        icon: String,
        title: String,
        subtitle: String,
        isActive: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            VStack(spacing: 6) {
                Image(systemName: icon)
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(isActive ? dynamicAccentPrimary : AppTheme.textPrimary)
                    .frame(height: 24)
                Text(title)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(AppTheme.textPrimary)
                    .lineLimit(1)
                Text(subtitle)
                    .font(.caption2)
                    .foregroundStyle(isActive ? dynamicAccentPrimary : AppTheme.textSecondary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 14)
            .padding(.horizontal, 6)
            .background(AppTheme.surfaceRow, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(isActive ? dynamicAccentPrimary.opacity(0.45) : AppTheme.borderHairline, lineWidth: 0.9)
            )
        }
        .buttonStyle(TactileScaleButtonStyle())
    }

    private func compactQualityLabel(_ quality: AudioQuality) -> String {
        switch quality {
        case .flac: return "FLAC"
        case .flac24bit: return "24bit"
        case .hires: return "Hi-Res"
        case .atmos, .atmosPlus: return "Atmos"
        case .master: return "Master"
        default: return quality.rawValue.uppercased()
        }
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
        if env.sleepEnhancementController.isTrackCountdownActive {
            return "剩\(env.sleepEnhancementController.remainingTracksCount)首"
        }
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

    private func qualityBadgeText(_ quality: AudioQuality) -> String {
        switch quality {
        case .flac, .flac24bit: return "LOSSLESS"
        case .hires: return "HI-RES"
        case .atmos, .atmosPlus: return "ATMOS"
        case .master: return "MASTER"
        default: return quality.rawValue.uppercased()
        }
    }

    private static let lyricOffsetsStorageKey = "com.hjz101.music.perTrackLyricOffsets"

    private static func loadSavedLyricOffset(forKey key: String) -> Double {
        let map = UserDefaults.standard.dictionary(forKey: lyricOffsetsStorageKey) as? [String: Double] ?? [:]
        return map[key] ?? 0
    }

    private static func saveLyricOffset(_ offset: Double, forKey key: String) {
        var map = UserDefaults.standard.dictionary(forKey: lyricOffsetsStorageKey) as? [String: Double] ?? [:]
        if abs(offset) < 0.01 {
            map.removeValue(forKey: key)
        } else {
            if map.count >= 300, map[key] == nil, let firstKey = map.keys.first {
                map.removeValue(forKey: firstKey)
            }
            map[key] = offset
        }
        UserDefaults.standard.set(map, forKey: lyricOffsetsStorageKey)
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
        withAnimation(.easeOut(duration: 0.16)) {
            isFastForwarding2x = false
        }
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
            case .queued:
                Button {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    env.downloadManager.pause(trackKey: key)
                } label: {
                    ProgressView()
                        .scaleEffect(0.78)
                        .tint(AppTheme.accentSecondary)
                        .frame(width: 36, height: 36)
                        .background(AppTheme.surfacePill, in: Circle())
                        .overlay(Circle().strokeBorder(AppTheme.borderHairline, lineWidth: 0.7))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("排队下载中，点击暂停")
            case .downloading(let progress):
                Button {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    env.downloadManager.pause(trackKey: key)
                } label: {
                    ZStack {
                        if progress > 0.01 {
                            Circle()
                                .stroke(AppTheme.borderHairline, lineWidth: 2.2)
                                .frame(width: 24, height: 24)
                            Circle()
                                .trim(from: 0, to: CGFloat(min(1.0, max(0.0, progress))))
                                .stroke(
                                    AppTheme.accentSecondary,
                                    style: StrokeStyle(lineWidth: 2.2, lineCap: .round)
                                )
                                .rotationEffect(.degrees(-90))
                                .frame(width: 24, height: 24)
                            Image(systemName: "stop.fill")
                                .font(.system(size: 7.5, weight: .bold))
                                .foregroundStyle(AppTheme.accentSecondary)
                        } else {
                            ProgressView()
                                .scaleEffect(0.78)
                                .tint(AppTheme.accentSecondary)
                        }
                    }
                    .frame(width: 36, height: 36)
                    .background(AppTheme.surfacePill, in: Circle())
                    .overlay(Circle().strokeBorder(AppTheme.borderHairline, lineWidth: 0.7))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("正在下载 \(Int((progress * 100).rounded()))%，点击暂停")
            case .paused, .failed:
                Button {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    env.downloadManager.resume(trackKey: key)
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(.orange)
                        .frame(width: 36, height: 36)
                        .background(AppTheme.surfacePill, in: Circle())
                        .overlay(Circle().strokeBorder(Color.orange.opacity(0.35), lineWidth: 0.8))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("重试下载")
            case .completed:
                Image(systemName: "arrow.down.circle.fill")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(AppTheme.accentSecondary)
                    .frame(width: 36, height: 36)
                    .background(AppTheme.surfacePill, in: Circle())
            }
        } else {
            Button {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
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

private struct PlaybackProgressControls: View {
    let player: AudioPlayerService
    let accentColors: [Color]?
    @Binding var isScrubbing: Bool
    @State private var scrubValue: TimeInterval = 0

    var body: some View {
        VStack(spacing: 4) {
            let maxDuration = max(player.duration, player.currentTime, 1)
            GlassScrubber(
                value: Binding(
                    get: { isScrubbing ? scrubValue : player.currentTime },
                    set: { scrubValue = $0 }
                ),
                range: 0...maxDuration,
                accentColors: accentColors,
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
                if player.currentTrack != nil, player.abLoop != nil {
                    Button {
                        player.cycleABLoop()
                    } label: {
                        Text(abLoopLabel(player.abLoop))
                            .font(.caption2.monospacedDigit().weight(.semibold))
                            .foregroundStyle(AppTheme.accentPrimary)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(AppTheme.surfacePill, in: Capsule())
                            .overlay(
                                Capsule().strokeBorder(
                                    AppTheme.accentPrimary.opacity(0.45),
                                    lineWidth: 0.7
                                )
                            )
                    }
                    .buttonStyle(.plain)
                    .contextMenu {
                        Button("清除 A-B 复读", role: .destructive) {
                            player.clearABLoop()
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
    }
}

private func abLoopLabel(_ loop: ABLoopRange?) -> String {
    guard let loop else { return "A-B" }
    if let end = loop.end {
        return "A-B \(formatTime(loop.start))-\(formatTime(end))"
    }
    return "A \(formatTime(loop.start)) → B"
}

private func formatTime(_ seconds: TimeInterval) -> String {
    guard seconds.isFinite && seconds >= 0 else { return "0:00" }
    let total = Int(seconds)
    return String(format: "%d:%02d", total / 60, total % 60)
}
