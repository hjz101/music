import CoreSpotlight
import Foundation
import MusicCore
import MusicWidgetShared
import Observation
import SwiftData
import UIKit

@Observable
@MainActor
final class AppEnvironment {
    static let shared = AppEnvironment()

    let modelContainer: ModelContainer
    let libraryStore: LibraryStore
    let pluginManager: PluginManager
    let localLibraryManager: LocalLibraryManager
    let remoteLibraryManager: RemoteLibraryManager
    let streamCacheManager: StreamCacheManager
    let downloadManager: DownloadManager
    let lyricOverrideStore: LyricOverrideStore
    let lyricCacheStore: LyricCacheStore
    let localMetadataOverrideStore: LocalMetadataOverrideStore
    let curationStore: TrackCurationStore
    let longAudioBookmarkStore: LongAudioBookmarkStore
    let pomodoroManager: PomodoroFocusManager
    let playlistCoverStore: PlaylistCoverStore
    let networkMonitor: NetworkMonitor
    enum ActiveFullScreenCover: String, Identifiable {
        case nowPlaying
        case drivingMode
        var id: String { rawValue }
    }

    let playerService: AudioPlayerService
    let liveActivityCoordinator = LiveActivityCoordinator()
    let spotlightIndexer = SpotlightIndexer()
    let artworkPaletteStore = ArtworkPaletteStore()
    let wifiTransferServer = WiFiTransferServer()
    let lyricsPiPController = LyricsPiPController()

    var selectedTab: Int = 0
    var activeCover: ActiveFullScreenCover?
    private var pendingCover: ActiveFullScreenCover?
    private var isRootViewMounted: Bool = false

    static let streamCacheCapKey = "com.hjz101.music.streamCacheMaxBytes"
    static let appearanceModeKey = "com.hjz101.music.appearanceMode"
    static let equalizerSettingsKey = "com.hjz101.music.equalizerSettings"
    static let playbackRateKey = "com.hjz101.music.playbackRate"
    static let crossfadeDurationKey = "com.hjz101.music.crossfadeDuration"
    static let dataSaverSettingsKey = "com.hjz101.music.dataSaverSettings"
    static let shakeToSkipKey = "com.hjz101.music.shakeToSkipEnabled"
    static let audioRoutePolicyKey = "com.hjz101.music.audioRoutePolicy"
    static let keepScreenAwakeKey = "com.hjz101.music.keepScreenAwakeOnNowPlaying"
    static let sleepTimerFadeOutKey = "com.hjz101.music.sleepTimerFadeOutEnabled"
    static let sleepTimerFinishTrackKey = "com.hjz101.music.sleepTimerFinishCurrentTrack"
    static let nextTrackPreloadKey = "com.hjz101.music.nextTrackPreloadEnabled"
    static let spectrumVisualizerKey = "com.hjz101.music.spectrumVisualizerEnabled"
    static let dynamicArtworkThemeKey = "com.hjz101.music.dynamicArtworkThemeEnabled"
    var appearanceMode: AppAppearanceMode {
        didSet {
            UserDefaults.standard.set(appearanceMode.rawValue, forKey: Self.appearanceModeKey)
        }
    }
    var equalizerSettings: EqualizerSettings {
        didSet {
            if let data = try? JSONEncoder().encode(equalizerSettings) {
                UserDefaults.standard.set(data, forKey: Self.equalizerSettingsKey)
            }
            playerService.equalizerSettings = equalizerSettings
        }
    }
    var playbackRate: Float {
        didSet {
            UserDefaults.standard.set(playbackRate, forKey: Self.playbackRateKey)
            playerService.playbackRate = playbackRate
        }
    }
    var crossfadeDuration: TimeInterval {
        didSet {
            UserDefaults.standard.set(crossfadeDuration, forKey: Self.crossfadeDurationKey)
            playerService.crossfadeDuration = crossfadeDuration
        }
    }
    var dataSaverSettings: DataSaverSettings {
        didSet {
            dataSaverBox.value = dataSaverSettings
            if let data = try? JSONEncoder().encode(dataSaverSettings) {
                UserDefaults.standard.set(data, forKey: Self.dataSaverSettingsKey)
            }
            playerService.invalidatePreload()
            applyDownloadNetworkPolicy()
        }
    }
    var shakeToSkipEnabled: Bool {
        didSet {
            UserDefaults.standard.set(shakeToSkipEnabled, forKey: Self.shakeToSkipKey)
        }
    }
    var audioRoutePolicy: AudioRoutePolicy {
        didSet {
            if let data = try? JSONEncoder().encode(audioRoutePolicy) {
                UserDefaults.standard.set(data, forKey: Self.audioRoutePolicyKey)
            }
            playerService.routePolicy = audioRoutePolicy
        }
    }
    var keepScreenAwakeOnNowPlaying: Bool {
        didSet {
            UserDefaults.standard.set(keepScreenAwakeOnNowPlaying, forKey: Self.keepScreenAwakeKey)
            screenAwakePolicy.keepAwakeOnNowPlaying = keepScreenAwakeOnNowPlaying
            applyIdleTimerPolicy()
        }
    }
    var sleepTimerFadeOutEnabled: Bool {
        didSet {
            UserDefaults.standard.set(sleepTimerFadeOutEnabled, forKey: Self.sleepTimerFadeOutKey)
            playerService.sleepTimerFadeOutSeconds = sleepTimerFadeOutEnabled ? 15.0 : 0.0
        }
    }
    var sleepTimerFinishCurrentTrack: Bool {
        didSet {
            UserDefaults.standard.set(sleepTimerFinishCurrentTrack, forKey: Self.sleepTimerFinishTrackKey)
            playerService.sleepTimerFinishCurrentTrack = sleepTimerFinishCurrentTrack
        }
    }
    var nextTrackPreloadEnabled: Bool {
        didSet {
            UserDefaults.standard.set(nextTrackPreloadEnabled, forKey: Self.nextTrackPreloadKey)
            playerService.nextTrackPreloadEnabled = nextTrackPreloadEnabled
        }
    }
    var spectrumVisualizerEnabled: Bool {
        didSet {
            UserDefaults.standard.set(spectrumVisualizerEnabled, forKey: Self.spectrumVisualizerKey)
            playerService.spectrumVisualizerEnabled = spectrumVisualizerEnabled && isSceneActive
        }
    }
    var dynamicArtworkThemeEnabled: Bool {
        didSet {
            UserDefaults.standard.set(dynamicArtworkThemeEnabled, forKey: Self.dynamicArtworkThemeKey)
            artworkPaletteStore.update(for: playerService.currentTrack?.artworkURL, enabled: dynamicArtworkThemeEnabled)
        }
    }
    private var screenAwakePolicy: ScreenAwakePolicy
    private var lastShakeSkipAt: Date = .distantPast
    private var lastQuickActionsFingerprint: String?
    private var bootstrapTask: Task<Void, Never>?
    private let dataSaverBox: DataSaverBox
    var isSceneActive: Bool = false

    private final class DataSaverBox {
        var value: DataSaverSettings
        init(_ value: DataSaverSettings) { self.value = value }
    }

    init() {
        let schema = Schema([
            InstalledPluginRecord.self,
            PluginSubscriptionRecord.self,
            FavoriteTrackRecord.self,
            PlayHistoryRecord.self,
            DailyListenRecord.self,
            UserPlaylistRecord.self,
            PlaybackStateRecord.self,
            DownloadedTrackRecord.self,
            LocalTrackRecord.self,
            LocalFolderRecord.self,
            RemoteSourceRecord.self
        ])
        let config = ModelConfiguration(schema: schema, isStoredInMemoryOnly: false)
        do {
            modelContainer = try ModelContainer(for: schema, configurations: [config])
        } catch {
            fatalError("Failed to initialize SwiftData ModelContainer: \(error)")
        }

        let supportDir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let cachesDir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory

        let pluginsDir = supportDir.appendingPathComponent("Plugins", isDirectory: true)
        let downloadsDir = supportDir.appendingPathComponent("Downloads", isDirectory: true)
        let localArtworkDir = supportDir.appendingPathComponent("LocalArtwork", isDirectory: true)
        let localMetadataOverridesDir = supportDir.appendingPathComponent("LocalMetadataOverrides", isDirectory: true)
        let curationDir = supportDir.appendingPathComponent("TrackCuration", isDirectory: true)
        let longAudioDir = supportDir.appendingPathComponent("LongAudioBookmarks", isDirectory: true)
        let customLyricsDir = supportDir.appendingPathComponent("CustomLyrics", isDirectory: true)
        let playlistCoversDir = supportDir.appendingPathComponent("PlaylistCovers", isDirectory: true)
        let streamCacheDir = cachesDir.appendingPathComponent("StreamCache", isDirectory: true)
        let lyricCacheDir = cachesDir.appendingPathComponent("LyricCache", isDirectory: true)

        let secretStore = KeychainSecretStore()
        let httpClient = URLSessionHTTPBridgeClient()
        let metadataOverrideStore = LocalMetadataOverrideStore(directory: localMetadataOverridesDir)

        let libStore = LibraryStore(modelContext: modelContainer.mainContext)
        let plugManager = PluginManager(
            modelContext: modelContainer.mainContext,
            pluginsDirectory: pluginsDir,
            secretStore: secretStore,
            httpClient: httpClient
        )
        let localManager = LocalLibraryManager(
            modelContext: modelContainer.mainContext,
            artworkDirectory: localArtworkDir,
            metadataOverrideStore: metadataOverrideStore
        )
        let remoteManager = RemoteLibraryManager(
            modelContext: modelContainer.mainContext,
            secretStore: secretStore,
            httpClient: httpClient
        )

        let savedCap = Int64(UserDefaults.standard.integer(forKey: Self.streamCacheCapKey))
        let initialCacheBytes: Int64 = savedCap > 0 ? savedCap : 1_073_741_824
        let cacheManager = StreamCacheManager(directory: streamCacheDir, maxBytes: initialCacheBytes)

        let providerLookup: @MainActor (String) -> (any MusicSourceProvider)? = { sourceId in
            plugManager.catalogProvider(forPluginId: sourceId)
                ?? remoteManager.provider(forSourceId: sourceId)
        }

        let netMonitor = NetworkMonitor()
        let savedDataSaver: DataSaverSettings
        if let dsData = UserDefaults.standard.data(forKey: Self.dataSaverSettingsKey),
           let decoded = try? JSONDecoder().decode(DataSaverSettings.self, from: dsData) {
            savedDataSaver = decoded
        } else {
            savedDataSaver = DataSaverSettings()
        }
        let dsBox = DataSaverBox(savedDataSaver)
        self.dataSaverBox = dsBox

        let dlManager = DownloadManager(
            modelContext: modelContainer.mainContext,
            downloadsDirectory: downloadsDir,
            maxConcurrentDownloads: 2,
            transport: URLSessionFileDownloadTransport(),
            playbackResolver: PlaybackResolver(preferExternalResolvers: true),
            originProviderLookup: providerLookup,
            resolversProvider: {
                plugManager.enabledMediaResolvers()
            },
            canDownloadNow: {
                dsBox.value.allowsDownload(isCellular: netMonitor.isCellular)
            }
        )

        let savedModeRaw = UserDefaults.standard.string(forKey: Self.appearanceModeKey) ?? AppAppearanceMode.light.rawValue
        self.appearanceMode = AppAppearanceMode(rawValue: savedModeRaw) ?? .light
        if let eqData = UserDefaults.standard.data(forKey: Self.equalizerSettingsKey),
           let decodedEQ = try? JSONDecoder().decode(EqualizerSettings.self, from: eqData) {
            self.equalizerSettings = decodedEQ
        } else {
            self.equalizerSettings = EqualizerSettings()
        }
        let savedRate = UserDefaults.standard.float(forKey: Self.playbackRateKey)
        self.playbackRate = (savedRate >= 0.5 && savedRate <= 2.0) ? savedRate : 1.0
        let savedCrossfade = UserDefaults.standard.double(forKey: Self.crossfadeDurationKey)
        self.crossfadeDuration = (savedCrossfade >= 0 && savedCrossfade <= 8.0) ? savedCrossfade : 0.0
        self.dataSaverSettings = savedDataSaver
        self.shakeToSkipEnabled = UserDefaults.standard.bool(forKey: Self.shakeToSkipKey)
        if let routeData = UserDefaults.standard.data(forKey: Self.audioRoutePolicyKey),
           let decodedRoute = try? JSONDecoder().decode(AudioRoutePolicy.self, from: routeData) {
            self.audioRoutePolicy = decodedRoute
        } else {
            self.audioRoutePolicy = AudioRoutePolicy()
        }
        let savedKeepAwake = UserDefaults.standard.bool(forKey: Self.keepScreenAwakeKey)
        self.keepScreenAwakeOnNowPlaying = savedKeepAwake
        self.screenAwakePolicy = ScreenAwakePolicy(keepAwakeOnNowPlaying: savedKeepAwake)
        if UserDefaults.standard.object(forKey: Self.sleepTimerFadeOutKey) != nil {
            self.sleepTimerFadeOutEnabled = UserDefaults.standard.bool(forKey: Self.sleepTimerFadeOutKey)
        } else {
            self.sleepTimerFadeOutEnabled = true
        }
        self.sleepTimerFinishCurrentTrack = UserDefaults.standard.bool(forKey: Self.sleepTimerFinishTrackKey)
        if UserDefaults.standard.object(forKey: Self.nextTrackPreloadKey) != nil {
            self.nextTrackPreloadEnabled = UserDefaults.standard.bool(forKey: Self.nextTrackPreloadKey)
        } else {
            self.nextTrackPreloadEnabled = true
        }
        if UserDefaults.standard.object(forKey: Self.spectrumVisualizerKey) != nil {
            self.spectrumVisualizerEnabled = UserDefaults.standard.bool(forKey: Self.spectrumVisualizerKey)
        } else {
            self.spectrumVisualizerEnabled = true
        }
        if UserDefaults.standard.object(forKey: Self.dynamicArtworkThemeKey) != nil {
            self.dynamicArtworkThemeEnabled = UserDefaults.standard.bool(forKey: Self.dynamicArtworkThemeKey)
        } else {
            self.dynamicArtworkThemeEnabled = true
        }
        self.libraryStore = libStore
        self.pluginManager = plugManager
        self.localLibraryManager = localManager
        self.remoteLibraryManager = remoteManager
        let lrcStore = LyricOverrideStore(directory: customLyricsDir)
        let lrcCache = LyricCacheStore(directory: lyricCacheDir)
        let curation = TrackCurationStore(directory: curationDir)
        let longAudioStore = LongAudioBookmarkStore(directory: longAudioDir)
        let pomoManager = PomodoroFocusManager()
        let coverStore = PlaylistCoverStore(directory: playlistCoversDir)
        self.streamCacheManager = cacheManager
        self.downloadManager = dlManager
        self.lyricOverrideStore = lrcStore
        self.lyricCacheStore = lrcCache
        self.localMetadataOverrideStore = metadataOverrideStore
        self.curationStore = curation
        self.longAudioBookmarkStore = longAudioStore
        self.pomodoroManager = pomoManager
        self.playlistCoverStore = coverStore
        self.networkMonitor = netMonitor
        self.playerService = AudioPlayerService(
            backend: AVAudioPlayerBackend(streamCacheManager: cacheManager),
            playbackResolver: PlaybackResolver(preferExternalResolvers: true),
            originProviderLookup: providerLookup,
            resolversProvider: {
                plugManager.enabledMediaResolvers()
            },
            localMediaLookup: { track, quality in
                if track.sourceKind == .local {
                    return try localManager.resolveLocalMediaSource(for: track)
                }
                localManager.releaseActiveScopedAccess()
                return dlManager.localMediaSource(for: track)
                    ?? cacheManager.completeCachedSource(for: track, quality: quality)
            },
            cachedMediaLookup: { track, quality in
                guard track.sourceKind != .local else { return nil }
                return dlManager.localMediaSource(for: track)
                    ?? cacheManager.completeCachedSource(for: track, quality: quality)
            },
            localLyricsLookup: { track, fileURL in
                if let fileURL {
                    return await LocalLibraryManager.readEmbeddedOrSiblingLyrics(from: fileURL)
                }
                if track.sourceKind == .local {
                    return await localManager.readLocalLyrics(for: track)
                }
                if let dlURL = dlManager.localMediaSource(for: track)?.url {
                    return await LocalLibraryManager.readEmbeddedOrSiblingLyrics(from: dlURL)
                }
                return nil
            },
            customLyricsLookup: { track in
                lrcStore.loadLyric(for: track)
            },
            cacheKeyProvider: { track, quality in
                cacheManager.cacheKey(for: track, quality: quality)
            },
            effectiveQualityProvider: { preferred in
                dsBox.value.effectiveQuality(preferred: preferred, isCellular: netMonitor.isCellular)
            },
            onSnapshotChanged: { snapshot in
                libStore.savePlaybackSnapshot(snapshot)
            },
            onTrackStarted: { track in
                libStore.recordPlay(track)
            },
            onListenSecondsAccumulated: { track, seconds in
                libStore.recordListenDuration(seconds, for: track)
            }
        )
        self.playerService.equalizerSettings = self.equalizerSettings
        self.playerService.routePolicy = self.audioRoutePolicy
        self.playerService.playbackRate = self.playbackRate
        self.playerService.crossfadeDuration = self.crossfadeDuration
        self.playerService.sleepTimerFadeOutSeconds = self.sleepTimerFadeOutEnabled ? 15.0 : 0.0
        self.playerService.sleepTimerFinishCurrentTrack = self.sleepTimerFinishCurrentTrack
        self.playerService.nextTrackPreloadEnabled = self.nextTrackPreloadEnabled
        self.playerService.spectrumVisualizerEnabled = false
        self.playerService.onNowPlayingPresentationChanged = { [weak self] in
            guard let self else { return }
            self.liveActivityCoordinator.sync(from: self.playerService)
            self.artworkPaletteStore.update(
                for: self.playerService.currentTrack?.artworkURL,
                enabled: self.dynamicArtworkThemeEnabled
            )
            self.refreshHomeQuickActions()
            self.lyricsPiPController.notifyPlaybackStateChanged()
        }
        self.lyricsPiPController.configure(playerService: self.playerService)
        self.playerService.isTrackFavoriteProvider = { [weak libStore] track in
            libStore?.isFavorite(track) ?? false
        }
        self.playerService.onToggleTrackFavorite = { [weak libStore] track in
            libStore?.toggleFavorite(track)
        }
        self.playerService.lyricCacheStore = lrcCache
        self.playerService.longAudioBookmarkStore = longAudioStore
        self.pomodoroManager.onShouldPauseMusic = { [weak self] in
            if self?.playerService.status == .playing {
                self?.playerService.pause()
            }
        }
        self.pomodoroManager.onShouldResumeMusic = { [weak self] in
            guard let player = self?.playerService else { return }
            if player.status == .paused && player.currentTrack != nil {
                player.togglePlayPause()
            }
        }
        self.playerService.shuffleExcludePredicate = { [weak curation] track in
            curation?.isExcludedFromShuffle(track) ?? false
        }
        curation.onBlacklistChanged = { [weak self] in
            self?.playerService.invalidatePreload()
        }
        libStore.onFavoritesChanged = { [weak self] in
            self?.playerService.refreshFavoriteCommandState()
            self?.refreshHomeQuickActions()
        }
        libStore.onLibraryChanged = { [weak self] in
            self?.scheduleSpotlightReindex()
        }
        self.localLibraryManager.onTracksChanged = { [weak self] in
            self?.scheduleSpotlightReindex()
        }
        netMonitor.onNetworkChanged = { [weak self] _, _ in
            self?.playerService.invalidatePreload()
            self?.applyDownloadNetworkPolicy()
        }
        AppCommandCenter.shared.environment = self
        WidgetPlaybackBridge.handler = { [weak self] action in
            await self?.handleWidgetAction(action)
        }
    }

    /// Deduplicated pool of all tracks across favorites, playlists, local library, downloads, and recent play history.
    var allCuratableTracks: [Track] {
        var seen = Set<String>()
        var result: [Track] = []
        func append(_ tracks: [Track]) {
            for track in tracks {
                let key = "\(track.sourceId)::\(track.id)"
                if seen.insert(key).inserted {
                    result.append(track)
                }
            }
        }
        append(libraryStore.favorites)
        for playlist in libraryStore.playlists {
            append(playlist.decodedTracks())
        }
        append(localLibraryManager.allTracks)
        append(downloadManager.downloadedRecords.compactMap { $0.decodedTrack() })
        append(libraryStore.playHistory)
        return result
    }

    @discardableResult
    func migrateTrack(_ oldTrack: Track, to newTrack: Track) -> Int {
        let updated = libraryStore.replaceTrack(oldTrack, with: newTrack)
        curationStore.migrateTrack(from: oldTrack, to: newTrack)
        lyricOverrideStore.migrateLyric(from: oldTrack, to: newTrack)
        longAudioBookmarkStore.migrateTrack(from: oldTrack, to: newTrack)
        playerService.replaceTrack(oldTrack, with: newTrack)
        return updated
    }

    func handleDeepLink(_ url: URL) async {
        guard let action = WidgetDeepLink.parse(url) else { return }
        await handleWidgetAction(action)
    }

    func handleWidgetAction(_ action: WidgetDeepLink.Action) async {
        // Open Driving Mode immediately without stalling UI on plugin/folder bootstrap.
        if action == .openDrivingMode {
            openDrivingMode()
            Task { @MainActor [weak self] in
                await self?.bootstrapIfNeeded()
                guard let self else { return }
                self.liveActivityCoordinator.sync(from: self.playerService, force: true)
            }
            return
        }

        await bootstrapIfNeeded()
        switch action {
        case .open:
            break
        case .togglePlayPause:
            if playerService.currentTrack == nil {
                let pool = !libraryStore.favorites.isEmpty ? libraryStore.favorites : localLibraryManager.allTracks
                if !pool.isEmpty {
                    playerService.play(tracks: pool, startIndex: 0)
                    await playerService.waitUntilLoadSettles()
                }
            } else {
                playerService.togglePlayPause()
                await playerService.waitUntilLoadSettles()
            }
        case .play:
            if playerService.currentTrack == nil {
                let pool = !libraryStore.favorites.isEmpty ? libraryStore.favorites : localLibraryManager.allTracks
                if !pool.isEmpty {
                    playerService.play(tracks: pool, startIndex: 0)
                    await playerService.waitUntilLoadSettles()
                }
            } else if playerService.status != .playing {
                playerService.togglePlayPause()
                await playerService.waitUntilLoadSettles()
            }
        case .pause:
            if playerService.status == .playing || playerService.status == .loading {
                playerService.pause()
                await playerService.waitUntilLoadSettles()
            }
        case .next:
            playerService.next()
            await playerService.waitUntilLoadSettles()
        case .previous:
            playerService.previous()
            await playerService.waitUntilLoadSettles()
        case .openDrivingMode:
            break
        }
        liveActivityCoordinator.sync(from: playerService, force: true)
        refreshHomeQuickActions()
    }

    func handleDeviceShake() {
        guard shakeToSkipEnabled, playerService.status == .playing else { return }
        let now = Date()
        guard now.timeIntervalSince(lastShakeSkipAt) >= 1.5 else { return }
        lastShakeSkipAt = now
        playerService.next()
    }

    func setNowPlayingVisible(_ visible: Bool) {
        screenAwakePolicy.isNowPlayingVisible = visible
        applyIdleTimerPolicy()
    }

    func setDrivingModeActive(_ active: Bool) {
        screenAwakePolicy.isDrivingModeActive = active
        applyIdleTimerPolicy()
    }

    private func applyIdleTimerPolicy() {
        UIApplication.shared.isIdleTimerDisabled = screenAwakePolicy.shouldDisableIdleTimer
    }

    func handleScenePhaseChanged(isForegroundActive: Bool, isBackground: Bool) {
        isSceneActive = isForegroundActive
        screenAwakePolicy.isSceneActive = isForegroundActive
        applyIdleTimerPolicy()
        playerService.spectrumVisualizerEnabled = spectrumVisualizerEnabled && isForegroundActive
        if isForegroundActive {
            applyDownloadNetworkPolicy()
            pomodoroManager.tick()
        } else if isBackground {
            downloadManager.pauseAll()
            if wifiTransferServer.isRunning {
                wifiTransferServer.stop()
            }
        }
    }

    func handleSceneActiveChanged(_ active: Bool) {
        handleScenePhaseChanged(isForegroundActive: active, isBackground: !active)
    }

    private func applyDownloadNetworkPolicy() {
        if isSceneActive && dataSaverSettings.allowsDownload(isCellular: networkMonitor.isCellular) {
            downloadManager.resumeAll()
        } else {
            downloadManager.pauseAll()
        }
    }

    func markRootViewMounted() {
        guard !isRootViewMounted else { return }
        isRootViewMounted = true
        if activeCover == nil, let queued = pendingCover {
            pendingCover = nil
            activeCover = queued
        }
        QuickActionRouter.shared.markUIMountedAndDrain()
    }

    func presentCover(_ cover: ActiveFullScreenCover) {
        guard isRootViewMounted else {
            pendingCover = cover
            return
        }
        if activeCover == cover {
            pendingCover = nil
            return
        }
        if activeCover == nil {
            pendingCover = nil
            activeCover = cover
        } else {
            // Sequence modal swap via fullScreenCover onDismiss so UIKit never drops concurrent presentations.
            pendingCover = cover
            activeCover = nil
        }
    }

    func handleCoverDismissed() {
        guard isRootViewMounted, activeCover == nil, let next = pendingCover else { return }
        pendingCover = nil
        activeCover = next
    }

    func openNowPlaying() {
        presentCover(.nowPlaying)
    }

    func openDrivingMode() {
        presentCover(.drivingMode)
    }

    func openSearchTab() {
        pendingCover = nil
        activeCover = nil
        selectedTab = 2
    }

    func scheduleSpotlightReindex() {
        spotlightIndexer.scheduleReindex { [weak self] in
            guard let self else { return ([], [], []) }
            return (
                favorites: self.libraryStore.favorites,
                localTracks: self.localLibraryManager.allTracks,
                playlists: self.libraryStore.playlists
            )
        }
    }

    @discardableResult
    func reindexSpotlightNow() async -> Bool {
        await spotlightIndexer.reindexNow(
            favorites: libraryStore.favorites,
            localTracks: localLibraryManager.allTracks,
            playlists: libraryStore.playlists
        )
    }

    func handleSpotlightActivity(_ userActivity: NSUserActivity) async {
        guard userActivity.activityType == CSSearchableItemActionType,
              let identifier = userActivity.userInfo?[CSSearchableItemActivityIdentifier] as? String,
              let target = SpotlightIndexBuilder.parseIdentifier(identifier) else {
            return
        }
        await bootstrapIfNeeded()

        switch target {
        case .track(let sourceId, let trackId):
            if let favIdx = libraryStore.favorites.firstIndex(where: { $0.sourceId == sourceId && $0.id == trackId }) {
                playerService.play(tracks: libraryStore.favorites, startIndex: favIdx)
                openNowPlaying()
                return
            }
            let locals = localLibraryManager.allTracks
            if let localIdx = locals.firstIndex(where: { $0.sourceId == sourceId && $0.id == trackId }) {
                playerService.play(tracks: locals, startIndex: localIdx)
                openNowPlaying()
                return
            }
            for playlist in libraryStore.playlists {
                let tracks = playlist.decodedTracks()
                if let idx = tracks.firstIndex(where: { $0.sourceId == sourceId && $0.id == trackId }) {
                    playerService.play(tracks: tracks, startIndex: idx)
                    openNowPlaying()
                    return
                }
            }
            if let hist = libraryStore.playHistory.first(where: { $0.sourceId == sourceId && $0.id == trackId }) {
                playerService.play(tracks: [hist], startIndex: 0)
                openNowPlaying()
            }

        case .playlist(let playlistId):
            guard let playlist = libraryStore.playlists.first(where: { $0.playlistId == playlistId }) else {
                selectedTab = 0
                return
            }
            let tracks = playlist.decodedTracks()
            if !tracks.isEmpty {
                playerService.play(tracks: tracks, startIndex: 0)
                openNowPlaying()
            } else {
                selectedTab = 0
            }
        }
    }

    func refreshHomeQuickActions(force: Bool = false) {
        let track = playerService.currentTrack
        let isPlaying = playerService.status == .playing
        let favCount = libraryStore.favorites.count
        let fingerprint = "\(track?.id ?? "")|\(track?.title ?? "")|\(track?.artist ?? "")|\(isPlaying)|\(favCount)"
        guard force || fingerprint != lastQuickActionsFingerprint else { return }
        lastQuickActionsFingerprint = fingerprint

        let descriptors = HomeQuickActionBuilder.buildDynamicDescriptors(
            currentTrackTitle: track?.title,
            currentTrackArtist: track?.artist,
            isPlaying: isPlaying,
            favoritesCount: favCount
        )
        UIApplication.shared.shortcutItems = descriptors.map { item in
            UIApplicationShortcutItem(
                type: item.action.rawValue,
                localizedTitle: item.title,
                localizedSubtitle: item.subtitle,
                icon: UIApplicationShortcutIcon(systemImageName: item.systemImageName)
            )
        }
    }

    func handleQuickAction(_ action: HomeQuickAction) async {
        // Immediate UI-only actions don't need to wait on plugin/folder bootstrap.
        if action == .search {
            openSearchTab()
            return
        }
        if action == .drivingMode {
            openDrivingMode()
            Task { @MainActor [weak self] in
                await self?.bootstrapIfNeeded()
            }
            return
        }

        await bootstrapIfNeeded()
        switch action {
        case .resumePlayback:
            if playerService.currentTrack == nil {
                let pool = !libraryStore.favorites.isEmpty ? libraryStore.favorites : localLibraryManager.allTracks
                if !pool.isEmpty {
                    playerService.play(tracks: pool, startIndex: 0)
                    openNowPlaying()
                } else {
                    selectedTab = 0
                }
            } else {
                playerService.togglePlayPause()
                openNowPlaying()
            }
        case .search, .drivingMode:
            break
        case .shuffleFavorites:
            let pool = !libraryStore.favorites.isEmpty ? libraryStore.favorites : localLibraryManager.allTracks
            if !pool.isEmpty {
                playerService.playMode = .shuffle
                let eligible = pool.indices.filter { !curationStore.isExcludedFromShuffle(pool[$0]) }
                let startIndex = eligible.randomElement() ?? Int.random(in: 0..<pool.count)
                playerService.play(tracks: pool, startIndex: startIndex)
                openNowPlaying()
            } else {
                selectedTab = 0
            }
        }
        liveActivityCoordinator.sync(from: playerService, force: true)
        refreshHomeQuickActions()
    }

    func bootstrapIfNeeded() async {
        if let existing = bootstrapTask {
            await existing.value
            return
        }
        let task = Task { @MainActor in
            await pluginManager.loadAllEnabledPlugins()
            await localLibraryManager.refreshFolders()
            rehydratePersistedLocalTracks()
            if playerService.queue.isEmpty, let snapshot = libraryStore.loadPlaybackSnapshot() {
                playerService.restore(snapshot: snapshot)
                for localTrack in localLibraryManager.allTracks {
                    playerService.updateTrackMetadata(localTrack)
                }
            }
            scheduleSpotlightReindex()
            refreshHomeQuickActions(force: true)
        }
        bootstrapTask = task
        await task.value
    }

    /// Re-resolves persisted local track artwork URLs & metadata after app container UUID changes on iOS updates.
    private func rehydratePersistedLocalTracks() {
        for localTrack in localLibraryManager.allTracks {
            libraryStore.updateTrackMetadata(localTrack)
        }
    }
}
