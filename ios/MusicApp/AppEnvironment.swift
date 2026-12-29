import AVFoundation
import BackgroundTasks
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
    let platformAccountStore: PlatformAccountStore
    let scrobbleService: ScrobbleService
    let dlnaService: DLNACastingService
    let syncRoomService: SyncRoomService
    let uiLayoutStore: UILayoutCustomizationStore
    let playlistOfflineSyncStore: PlaylistOfflineSyncStore
    let customThemeStore: CustomThemeStore
    let customFontManager: CustomFontManager
    let smartRuleStore: SmartRulePlaylistStore
    let networkMonitor: NetworkMonitor
    enum ActiveFullScreenCover: String, Identifiable {
        case nowPlaying
        case drivingMode
        case bedsideClock
        var id: String { rawValue }
    }

    let playerService: AudioPlayerService
    let liveActivityCoordinator = LiveActivityCoordinator()
    let spotlightIndexer = SpotlightIndexer()
    let artworkPaletteStore = ArtworkPaletteStore()
    let wifiTransferServer = WiFiTransferServer()
    let lyricsPiPController = LyricsPiPController()
    let deviceEQProfileStore = DeviceEQProfileStore()
    let musicAlarmStore = MusicAlarmStore.shared
    let sleepEnhancementController = SleepEnhancementController.shared
    let playerGestureConfigStore = PlayerGestureConfigStore.shared
    let lanWebRemoteServer = LANWebRemoteServer.shared

    var selectedTab: Int = 0
    var showSongRecognitionSheet = false
    var activeCover: ActiveFullScreenCover?
    var showSearchSheet: Bool = false
    var shareImportBanner: String?
    var pendingSearchQuery: String?
    var pendingSearchPlatform: PlatformCode?
    var activeCommandSheet: QuickCommandID?
    private var pendingCommandSheet: QuickCommandID?
    private var automationPlaybackID: UUID?
    private var pendingCover: ActiveFullScreenCover?
    private var isRootViewMounted: Bool = false
    private var starSyncTasksByTrackKey: [String: Task<Void, Never>] = [:]
    private var scrobbleTrackKey: String?
    private var scrobbleStartedAt: Date = Date()
    private var scrobbleAccumulatedSeconds: TimeInterval = 0
    private var scrobbleSubmittedForCurrent = false
    private var shareDrainTask: Task<Void, Never>?
    private var pendingDirectShareURLs: [URL] = []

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
    static let gaplessPlaybackKey = "com.hjz101.music.gaplessPlaybackEnabled"
    static let spectrumVisualizerKey = "com.hjz101.music.spectrumVisualizerEnabled"
    static let dynamicArtworkThemeKey = "com.hjz101.music.dynamicArtworkThemeEnabled"
    static let allowMixWithOtherAppsKey = "com.hjz101.music.allowMixWithOtherApps"
    static let cacheWhilePlayingKey = "com.hjz101.music.cacheWhilePlayingEnabled"
    static let globalFontIdKey = "com.hjz101.music.globalFontId"
    var appearanceMode: AppAppearanceMode {
        didSet {
            UserDefaults.standard.set(appearanceMode.rawValue, forKey: Self.appearanceModeKey)
        }
    }
    var globalFontId: String {
        didSet {
            UserDefaults.standard.set(globalFontId, forKey: Self.globalFontIdKey)
        }
    }
    var globalFontChoice: AppFontChoice {
        AppFontChoice(storedId: globalFontId)
    }
    var skinTheme: AppSkinTheme {
        didSet {
            UserDefaults.standard.set(skinTheme.rawValue, forKey: AppSkinTheme.storageKey)
        }
    }
    var allowMixWithOtherApps: Bool {
        didSet {
            UserDefaults.standard.set(allowMixWithOtherApps, forKey: Self.allowMixWithOtherAppsKey)
            playerService.allowMixWithOtherApps = allowMixWithOtherApps
        }
    }
    var cacheWhilePlayingEnabled: Bool {
        didSet {
            UserDefaults.standard.set(cacheWhilePlayingEnabled, forKey: Self.cacheWhilePlayingKey)
            playerService.cacheWhilePlayingEnabled = cacheWhilePlayingEnabled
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
    var currentAudioOutputName: String = ""
    private var currentAudioOutputKey: String = ""
    var deviceEQAutoSwitchEnabled: Bool {
        didSet {
            deviceEQProfileStore.isAutoSwitchEnabled = deviceEQAutoSwitchEnabled
        }
    }
    var deviceEQProfilesRevision: UInt64 = 0
    private var isApplyingDeviceEQProfile = false
    private var audioRouteObserver: NSObjectProtocol?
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
    var gaplessPlaybackEnabled: Bool {
        didSet {
            UserDefaults.standard.set(gaplessPlaybackEnabled, forKey: Self.gaplessPlaybackKey)
            if gaplessPlaybackEnabled && crossfadeDuration > 0 {
                crossfadeDuration = 0
            }
            playerService.gaplessPlaybackEnabled = gaplessPlaybackEnabled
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
    private var downloadSourcesReady = false
    private let dataSaverBox: DataSaverBox
    var isSceneActive: Bool = false
    @ObservationIgnored private var isSceneBackground = false
    nonisolated static let cloudRefreshIdentifier = "com.hjz101.music.incremental-sync"
    @ObservationIgnored private var foregroundSyncTask: Task<Void, Never>?
    @ObservationIgnored private var foregroundSyncToken = 0
    @ObservationIgnored private var pendingForegroundImport: Task<Void, Never>?
    @ObservationIgnored private var handoffPushTask: Task<Void, Never>?
    private(set) var cloudScheduleError: String?
    var editingCloudSettings = false {
        didSet { if editingCloudSettings != oldValue { updateCloudSchedule() } }
    }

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
        let customFontsDir = supportDir.appendingPathComponent("CustomFonts", isDirectory: true)
        let smartRulesDir = supportDir.appendingPathComponent("SmartRulePlaylists", isDirectory: true)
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
            if let plugin = plugManager.playbackProvider(forSourceId: sourceId) {
                return plugin
            }
            if let remote = remoteManager.provider(forSourceId: sourceId) {
                return remote
            }
            if sourceId == PodcastAndRadioService.sourceId {
                return PodcastRadioSourceProvider()
            }
            if let officialPlatform = OfficialCatalogProvider.platform(forOfficialSourceId: sourceId) {
                return OfficialCatalogProvider(platform: officialPlatform)
            }
            return nil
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

        let accountStore = PlatformAccountStore(secretStore: secretStore)
        let scrobbler = ScrobbleService(secretStore: secretStore, httpClient: httpClient)
        let fontManager = CustomFontManager(directory: customFontsDir)
        let officialAccountResolver = OfficialAccountMediaResolver(httpClient: httpClient)
        let combinedResolversProvider: @MainActor () -> [any MediaURLResolver] = {
            let pluginResolvers = plugManager.enabledMediaResolvers()
            if accountStore.preferOfficialAccountPlayback && !accountStore.loggedInPlatforms.isEmpty {
                return [officialAccountResolver] + pluginResolvers
            }
            return pluginResolvers + [officialAccountResolver]
        }

        let dlManager = DownloadManager(
            modelContext: modelContainer.mainContext,
            downloadsDirectory: downloadsDir,
            maxConcurrentDownloads: 2,
            transport: URLSessionFileDownloadTransport(),
            playbackResolver: PlaybackResolver(preferExternalResolvers: true),
            originProviderLookup: providerLookup,
            resolversProvider: combinedResolversProvider,
            canDownloadNow: {
                !AppExperienceModesStore.isOffline && netMonitor.isConnected && dsBox.value.allowsDownload(isCellular: netMonitor.isCellular)
            },
            cachedMediaLookup: { track, quality in
                guard track.sourceKind != .local else { return nil }
                return cacheManager.completeCachedSource(for: track, quality: quality)
            }
        )

        let savedModeRaw = UserDefaults.standard.string(forKey: Self.appearanceModeKey) ?? AppAppearanceMode.system.rawValue
        self.appearanceMode = AppAppearanceMode(rawValue: savedModeRaw) ?? .system
        self.globalFontId = UserDefaults.standard.string(forKey: Self.globalFontIdKey) ?? BuiltInFontPreset.system.rawValue
        let savedSkinRaw = UserDefaults.standard.string(forKey: AppSkinTheme.storageKey) ?? AppSkinTheme.aurora.rawValue
        self.skinTheme = AppSkinTheme(rawValue: savedSkinRaw) ?? .aurora
        self.allowMixWithOtherApps = UserDefaults.standard.bool(forKey: Self.allowMixWithOtherAppsKey)
        if UserDefaults.standard.object(forKey: Self.cacheWhilePlayingKey) != nil {
            self.cacheWhilePlayingEnabled = UserDefaults.standard.bool(forKey: Self.cacheWhilePlayingKey)
        } else {
            self.cacheWhilePlayingEnabled = true
        }
        let activeRoute = AudioRouteDescriptor.currentActiveRoute()
        self.currentAudioOutputName = activeRoute.displayTitle
        self.currentAudioOutputKey = activeRoute.canonicalKey
        let autoSwitch = deviceEQProfileStore.isAutoSwitchEnabled
        self.deviceEQAutoSwitchEnabled = autoSwitch
        if autoSwitch, let matchedProfile = deviceEQProfileStore.audioProfile(for: activeRoute) {
            self.equalizerSettings = matchedProfile.resolvedEqualizerSettings()
        } else if let eqData = UserDefaults.standard.data(forKey: Self.equalizerSettingsKey),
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
        if UserDefaults.standard.object(forKey: Self.gaplessPlaybackKey) != nil {
            self.gaplessPlaybackEnabled = UserDefaults.standard.bool(forKey: Self.gaplessPlaybackKey)
        } else {
            self.gaplessPlaybackEnabled = true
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
        self.platformAccountStore = accountStore
        self.scrobbleService = scrobbler
        self.dlnaService = DLNACastingService()
        self.syncRoomService = SyncRoomService()
        self.uiLayoutStore = UILayoutCustomizationStore()
        self.playlistOfflineSyncStore = PlaylistOfflineSyncStore()
        self.customThemeStore = CustomThemeStore()
        self.customFontManager = fontManager
        self.smartRuleStore = SmartRulePlaylistStore(directory: smartRulesDir)
        self.networkMonitor = netMonitor
        final class WeakEnvBox { weak var env: AppEnvironment? }
        let envBox = WeakEnvBox()
        self.playerService = AudioPlayerService(
            backend: AVAudioPlayerBackend(streamCacheManager: cacheManager),
            playbackResolver: PlaybackResolver(preferExternalResolvers: true),
            originProviderLookup: providerLookup,
            resolversProvider: combinedResolversProvider,
            localMediaLookup: { track, quality in
                if track.sourceKind == .local {
                    if let mpMediaSource = SystemMusicLibraryBridge.resolveMediaSource(for: track) {
                        localManager.releaseActiveScopedAccess()
                        return mpMediaSource
                    }
                    return nil
                }
                localManager.releaseActiveScopedAccess()
                return dlManager.localMediaSource(for: track)
                    ?? cacheManager.completeCachedSource(for: track, quality: quality)
            },
            localTrackLookup: { track in
                try await localManager.resolveLocalMediaSource(for: track)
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
                    if track.sourceId == SystemMusicLibraryBridge.sourceId {
                        return nil
                    }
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
                guard let env = envBox.env else { return }
                let key = "\(track.sourceId)::\(track.id)"
                env.scrobbleTrackKey = key
                env.scrobbleStartedAt = Date()
                env.scrobbleAccumulatedSeconds = 0
                env.scrobbleSubmittedForCurrent = false
                guard !AppExperienceModesStore.isOffline else { return }
                Task { await scrobbler.submitNowPlaying(track: track) }
                if env.syncRoomService.isActive {
                    env.syncRoomService.broadcastPlaybackState(track: track, isPlaying: true, position: 0)
                }
            },
            onListenSecondsAccumulated: { track, seconds in
                libStore.recordListenDuration(seconds, for: track)
                guard let env = envBox.env else { return }
                let key = "\(track.sourceId)::\(track.id)"
                if env.scrobbleTrackKey != key {
                    env.scrobbleTrackKey = key
                    env.scrobbleStartedAt = Date().addingTimeInterval(-seconds)
                    env.scrobbleAccumulatedSeconds = seconds
                    env.scrobbleSubmittedForCurrent = false
                } else {
                    env.scrobbleAccumulatedSeconds += seconds
                }
                let dur = max(track.duration ?? 0, env.playerService.duration)
                if !env.scrobbleSubmittedForCurrent,
                   ScrobbleService.shouldScrobble(playedSeconds: env.scrobbleAccumulatedSeconds, duration: dur) {
                    env.scrobbleSubmittedForCurrent = true
                    let started = env.scrobbleStartedAt
                    if !AppExperienceModesStore.isOffline {
                        Task { await scrobbler.submitScrobble(track: track, startedAt: started) }
                    }
                }
            }
        )
        envBox.env = self
        self.playerService.offlineModeEnabled = AppExperienceModesStore.shared.pureOfflineModeEnabled
        IncrementalCloudSyncStore.shared.onAutomaticSyncSettingsChanged = { [weak self] in
            self?.updateCloudSchedule()
        }
        self.remoteLibraryManager.onSourcesChanged = { [weak self] in
            self?.updateCloudSchedule()
        }
        AppExperienceModesStore.shared.onOfflineModeChanged = { [weak self] enabled in
            guard let self else { return }
            self.playerService.offlineModeEnabled = enabled
            self.updateCloudSchedule()
            self.applyDownloadNetworkPolicy()
            if enabled {
                ArtworkImageCache.shared.cancelPendingLoads()
                self.liveActivityCoordinator.cancelPendingArtwork()
                if self.syncRoomService.isActive { self.syncRoomService.leaveRoom() }
            } else {
                self.flushPendingRemoteEvents()
            }
        }
        self.playerService.equalizerSettings = self.equalizerSettings
        self.playerService.routePolicy = self.audioRoutePolicy
        self.playerService.playbackRate = self.playbackRate
        self.playerService.crossfadeDuration = self.crossfadeDuration
        self.playerService.sleepTimerFadeOutSeconds = self.sleepTimerFadeOutEnabled ? 15.0 : 0.0
        self.playerService.sleepTimerFinishCurrentTrack = self.sleepTimerFinishCurrentTrack
        self.playerService.nextTrackPreloadEnabled = self.nextTrackPreloadEnabled
        self.playerService.gaplessPlaybackEnabled = self.gaplessPlaybackEnabled
        self.playerService.sandboxLocalPreloadLookup = { track in
            localManager.resolveSandboxLocalMediaForPreload(for: track)
        }
        self.playerService.allowMixWithOtherApps = self.allowMixWithOtherApps
        self.playerService.cacheWhilePlayingEnabled = self.cacheWhilePlayingEnabled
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
            ControlCenterActionBridge.syncState(from: self)
        }
        self.syncRoomService.onReceiveSyncState = { [weak self] incomingTrack, incomingPlaying, incomingPosition in
            guard let self else { return }
            if let incomingTrack {
                let currentKey = self.playerService.currentTrack.map { "\($0.sourceId)::\($0.id)" }
                let incomingKey = "\(incomingTrack.sourceId)::\(incomingTrack.id)"
                if currentKey != incomingKey {
                    self.playerService.play(tracks: [incomingTrack], startIndex: 0)
                }
            }
            if let pos = incomingPosition, abs(self.playerService.currentTime - pos) > 1.8 {
                self.playerService.seek(to: pos)
            }
            if let shouldPlay = incomingPlaying {
                if shouldPlay && self.playerService.status == .paused {
                    self.playerService.togglePlayPause()
                } else if !shouldPlay && self.playerService.status == .playing {
                    self.playerService.togglePlayPause()
                }
            }
        }
        self.lyricsPiPController.configure(playerService: self.playerService)
        self.playerService.isTrackFavoriteProvider = { [weak libStore] track in
            libStore?.isFavorite(track) ?? false
        }
        self.playerService.onToggleTrackFavorite = { [weak self] track in
            self?.toggleFavorite(track)
        }
        self.playerService.lyricCacheStore = lrcCache
        self.playerService.longAudioBookmarkStore = longAudioStore
        self.playerService.crossSourceLyricLookup = { [weak self] track, currentBestScore in
            guard let self else { return nil }
            if !AppExperienceModesStore.shared.pureOfflineModeEnabled,
               currentBestScore < 100,
               let amllPayload = await AMLLLyricProvider.shared.fetchLyric(for: track) {
                let amllDoc = LRCParser.parse(lyric: amllPayload.rawLyric, translation: amllPayload.translation)
                if !amllDoc.lines.isEmpty {
                    self.lyricCacheStore.save(payload: amllPayload, for: track)
                    return amllDoc
                }
            }
            if AppExperienceModesStore.shared.pureOfflineModeEnabled {
                return nil
            }
            var providers = self.pluginManager.enabledCatalogProviders()
            providers.append(LRCLIBProvider())
            guard let hit = await LyricMatcher.findBestCrossSourceLyric(
                for: track,
                providers: providers,
                currentBestScore: currentBestScore,
                maxProviders: 7
            ) else {
                return nil
            }
            self.lyricCacheStore.save(payload: hit.payload, for: track)
            return hit.document
        }
        self.playerService.onAutoQueueNeeded = { [weak self] seedTrack in
            guard let self else { return [] }
            let radioStore = AutoQueueRadioStore.shared
            guard radioStore.isEnabled else { return [] }
            let offlineOnly = AppExperienceModesStore.shared.pureOfflineModeEnabled
            let downloaded = self.downloadManager.downloadedRecords.compactMap { $0.decodedTrack() }
            let candidates: [Track] = offlineOnly
                ? (self.localLibraryManager.allTracks + downloaded)
                : (self.allCuratableTracks + self.localLibraryManager.allTracks + downloaded)
            let queueKeys = Set(self.playerService.queue.map { "\($0.sourceId)::\($0.id)" })
            let recentKeys = Set(self.libraryStore.playHistory.prefix(20).map { "\($0.sourceId)::\($0.id)" })
            let scored = AutoQueueRadioEngine.recommendNext(
                seed: seedTrack,
                candidates: candidates,
                existingQueueKeys: queueKeys,
                recentHistoryKeys: recentKeys,
                mode: radioStore.mode,
                limit: radioStore.batchSize
            )
            if let first = scored.first {
                radioStore.recordEnqueueSummary(count: scored.count, topReason: first.reason)
            }
            return scored.map(\.track)
        }
        let crossSourceLookup: @Sendable (Track) async -> Track? = { [weak self] track in
            guard let self, !Task.isCancelled, !AppExperienceModesStore.isOffline else { return nil }
            let providers = await MainActor.run { self.pluginManager.enabledCatalogProviders() }
            return await LyricMatcher.findBestCrossSourceTrack(for: track, providers: providers)
        }
        self.playerService.crossSourceTrackLookup = crossSourceLookup
        self.downloadManager.crossSourceTrackLookup = crossSourceLookup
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
            if let self { ControlCenterActionBridge.syncState(from: self) }
            self?.refreshHomeQuickActions()
        }
        libStore.onLibraryChanged = { [weak self] in
            self?.scheduleSpotlightReindex()
            self?.syncAutoOfflinePlaylists()
        }
        self.localLibraryManager.onTracksChanged = { [weak self] in
            self?.scheduleSpotlightReindex()
        }
        RemoteTranscodePolicyStore.shared.updateNetworkState(isCellular: netMonitor.isCellular)
        netMonitor.onNetworkChanged = { [weak self] isConnected, isCellular in
            RemoteTranscodePolicyStore.shared.updateNetworkState(isCellular: isCellular)
            self?.playerService.invalidatePreload()
            self?.applyDownloadNetworkPolicy()
            if self?.isSceneActive == true { self?.updateCloudSchedule(restartForeground: false) }
            if isConnected { self?.flushPendingRemoteEvents() }
        }
        AppCommandCenter.shared.environment = self
        WidgetPlaybackBridge.handler = { [weak self] action in
            await self?.handleWidgetAction(action)
        }
        WidgetPlaybackBridge.controlHandler = { [weak self] action in
            guard let self else { return }
            await ControlCenterActionBridge.handle(action, env: self)
        }
        HapticBeatEngine.shared.attach(player: self.playerService)
        ConvolverAndSpatialStore.shared.onAudioTapRequirementChanged = { [weak self] in
            guard let self else { return }
            let current = self.playerService.equalizerSettings
            self.playerService.equalizerSettings = current
        }
        HeadTrackingSpatialService.shared.syncWithStore()
        self.audioRouteObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.routeChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.handleAudioOutputRouteChanged()
            }
        }
    }

    static func resolveActiveAudioOutputName() -> String {
        let outputs = AVAudioSession.sharedInstance().currentRoute.outputs
        if let name = outputs.first?.portName.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty {
            return name
        }
        return "本机扬声器"
    }

    private func handleAudioOutputRouteChanged() {
        let route = AudioRouteDescriptor.currentActiveRoute()
        guard route.canonicalKey != currentAudioOutputKey || route.displayTitle != currentAudioOutputName else { return }
        currentAudioOutputKey = route.canonicalKey
        currentAudioOutputName = route.displayTitle
        guard deviceEQAutoSwitchEnabled, !isApplyingDeviceEQProfile else { return }
        if let profile = deviceEQProfileStore.audioProfile(for: route) {
            isApplyingDeviceEQProfile = true
            equalizerSettings = profile.resolvedEqualizerSettings()
            isApplyingDeviceEQProfile = false
        }
    }

    func saveCurrentEQForActiveDevice() {
        let target = currentAudioOutputName.isEmpty ? Self.resolveActiveAudioOutputName() : currentAudioOutputName
        currentAudioOutputName = target
        deviceEQProfileStore.saveProfile(equalizerSettings, forDevice: target)
        deviceEQProfilesRevision &+= 1
    }

    func applySavedEQ(forDevice deviceName: String) {
        guard let saved = deviceEQProfileStore.profile(forDevice: deviceName) else { return }
        isApplyingDeviceEQProfile = true
        equalizerSettings = saved
        isApplyingDeviceEQProfile = false
    }

    func removeSavedEQ(forDevice deviceName: String) {
        deviceEQProfileStore.removeProfile(forDevice: deviceName)
        deviceEQProfilesRevision &+= 1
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
    func migrateTrack(_ oldTrack: Track, to newTrack: Track, mergingDuplicate: Bool = false) -> Int {
        let updated = libraryStore.replaceTrack(oldTrack, with: newTrack)
        // A local copy remains independently playable. Keep its own lyrics, tags and bookmarks.
        if mergingDuplicate && (updated == 0 || oldTrack.sourceKind == .local) { return updated }
        curationStore.migrateTrack(from: oldTrack, to: newTrack)
        smartRuleStore.migrateTrack(from: oldTrack, to: newTrack)
        lyricOverrideStore.migrateLyric(from: oldTrack, to: newTrack)
        longAudioBookmarkStore.migrateTrack(from: oldTrack, to: newTrack)
        playerService.replaceTrack(oldTrack, with: newTrack)
        return updated
    }

    @discardableResult
    func syncAutoOfflinePlaylists() -> Int {
        guard isSceneActive, downloadSourcesReady else { return 0 }
        let count = downloadManager.synchronizeAutoOffline(
            playlists: libraryStore.playlists, enabledIDs: playlistOfflineSyncStore.autoOfflinePlaylistIds,
            wiFiAvailable: !AppExperienceModesStore.isOffline && networkMonitor.isUnmeteredWiFi, preferredQuality: playerService.preferredQuality
        )
        if count > 0 { enforceOfflineDownloadStorageCap() }
        return count
    }

    @discardableResult
    func enforceOfflineDownloadStorageCap() -> (removedCount: Int, freedBytes: Int64) {
        guard let maxBytes = playlistOfflineSyncStore.maxDownloadBytes else { return (0, 0) }
        var protectedKeys = Set<String>()
        for pid in playlistOfflineSyncStore.autoOfflinePlaylistIds {
            if let pl = libraryStore.playlists.first(where: { $0.playlistId == pid }) {
                for t in pl.decodedTracks() {
                    protectedKeys.insert(DownloadManager.trackKey(t))
                }
            }
        }
        return downloadManager.pruneOldestDownloads(toMaxBytes: maxBytes, protectedTrackKeys: protectedKeys)
    }

    private func flushPendingRemoteEvents() {
        guard networkMonitor.isConnected, !AppExperienceModesStore.isOffline,
              RemoteOfflineSyncQueue.shared.pendingCount > 0 else { return }
        Task { _ = await RemoteOfflineSyncQueue.shared.flush(using: remoteLibraryManager) }
    }

    func toggleFavorite(_ track: Track) {
        guard libraryStore.toggleFavorite(track) else { return }
        let isNowFav = libraryStore.isFavorite(track)
        ControlCenterActionBridge.syncState(from: self)
        if !AppExperienceModesStore.isOffline, platformAccountStore.syncLikesBackToOfficialAccount {
            if track.platformCode == .wy, platformAccountStore.session(for: .wy) != nil {
                Task {
                    await OfficialAccountService().syncNeteaseLike(track: track, like: isNowFav)
                }
            } else if track.platformCode == .tx, platformAccountStore.session(for: .tx) != nil {
                Task {
                    await OfficialAccountService().syncQQLike(track: track, like: isNowFav)
                }
            }
        }
        if track.sourceKind == .opensubsonic || track.sourceKind == .jellyfin || track.sourceKind == .plex {
            let serverKind: RemoteSourceKind = switch track.sourceKind {
            case .opensubsonic: .opensubsonic
            case .jellyfin: .jellyfin
            case .plex: .plex
            default: .opensubsonic
            }
            if AppExperienceModesStore.isOffline || !networkMonitor.isConnected {
                RemoteOfflineSyncQueue.shared.enqueue(
                    RemoteOfflineSyncEvent(
                        sourceId: track.sourceId,
                        serverKind: serverKind,
                        trackId: track.id,
                        trackTitle: track.title,
                        action: isNowFav ? .favorite : .unfavorite
                    )
                )
                return
            }
        }
        guard track.sourceKind == .opensubsonic,
              let provider = remoteLibraryManager.openSubsonicProvider(forSourceId: track.sourceId) else {
            return
        }
        // Serialize per-track star/unstar mutations so rapid taps never finish out of order on the server.
        let key = "\(track.sourceId)::\(track.id)"
        let previous = starSyncTasksByTrackKey[key]
        starSyncTasksByTrackKey[key] = Task {
            await previous?.value
            do {
                if isNowFav {
                    try await provider.star(songId: track.id)
                } else {
                    try await provider.unstar(songId: track.id)
                }
            } catch {
                RemoteOfflineSyncQueue.shared.enqueue(
                    RemoteOfflineSyncEvent(
                        sourceId: track.sourceId,
                        serverKind: .opensubsonic,
                        trackId: track.id,
                        trackTitle: track.title,
                        action: isNowFav ? .favorite : .unfavorite
                    )
                )
            }
        }
    }

    func syncOpenSubsonicStarred(sourceId: String) async throws -> (pulled: Int, pushed: Int, failed: Int) {
        guard let provider = remoteLibraryManager.openSubsonicProvider(forSourceId: sourceId) else {
            throw OpenSubsonicError.invalidResponse("未找到 OpenSubsonic 源")
        }
        let remoteStarred = try await provider.fetchStarredTracks()
        let remoteIds = Set(remoteStarred.map(\.id))

        let pulled = libraryStore.addFavoritesBatch(remoteStarred)

        let localOpenSubsonicFavs = libraryStore.favorites.filter {
            $0.sourceKind == .opensubsonic && $0.sourceId == sourceId && !remoteIds.contains($0.id)
        }
        var pushed = 0
        var failed = 0
        for track in localOpenSubsonicFavs {
            do {
                try await provider.star(songId: track.id)
                pushed += 1
            } catch {
                failed += 1
            }
        }
        return (pulled, pushed, failed)
    }

    func pushPlaylistToOpenSubsonic(_ playlist: UserPlaylistRecord, sourceId: String) async throws -> Int {
        guard let provider = remoteLibraryManager.openSubsonicProvider(forSourceId: sourceId) else {
            throw OpenSubsonicError.invalidResponse("未找到 OpenSubsonic 源")
        }
        var seen = Set<String>()
        var matchingIds: [String] = []
        for track in playlist.decodedTracks() where track.sourceKind == .opensubsonic && track.sourceId == sourceId {
            if seen.insert(track.id).inserted {
                matchingIds.append(track.id)
            }
        }
        guard !matchingIds.isEmpty else { return 0 }

        let existingPage = try await provider.searchSheets(query: "", page: 1)
        if let existing = existingPage.playlists.first(where: { $0.title == playlist.name }) {
            let detail = try await provider.fetchPlaylistDetail(sheet: existing, page: 1)
            let remoteExistingIds = Set(detail.tracks.map(\.id))
            let missingIds = matchingIds.filter { !remoteExistingIds.contains($0) }
            if !missingIds.isEmpty {
                try await provider.updateRemotePlaylist(playlistId: existing.id, songIdsToAdd: missingIds)
            }
            return missingIds.count
        } else {
            _ = try await provider.createRemotePlaylist(name: playlist.name, songIds: matchingIds)
            return matchingIds.count
        }
    }

    func handleDeepLink(_ url: URL) async {
        if url.isFileURL {
            await handleIncomingFileURL(url)
            return
        }
        if NFCVinylLinkCodec.isNFCVinylURL(url), let payload = try? NFCVinylLinkCodec.decode(url) {
            await bootstrapIfNeeded()
            handleNFCVinylPayload(payload)
            return
        }
        if let autoRoute = ExternalURLSchemeRouter.parse(url) {
            await bootstrapIfNeeded()
            await handleExternalAutomationRoute(autoRoute)
            return
        }
        guard let action = WidgetDeepLink.parse(url) else { return }
        if action == .shareImport {
            let directURL = WidgetDeepLink.extractSharedURL(from: url)
            await enqueueAndDrainSharedImportInbox(directURL: directURL)
            return
        }
        await handleWidgetAction(action)
    }

    private func handleExternalAutomationRoute(_ route: ExternalAutomationRoute) async {
        automationPlaybackID = nil
        switch route {
        case .search(let query, let platform):
            activeCommandSheet = nil
            pendingSearchPlatform = platform
            pendingSearchQuery = query
            openSearchTab()
        case .playURL(let streamURL, let title, let artist):
            let directTrack = Track(
                id: ExternalURLSchemeRouter.streamID(streamURL),
                sourceId: PodcastAndRadioService.sourceId,
                sourceKind: .podcast,
                title: title?.isEmpty == false ? title! : (streamURL.lastPathComponent.isEmpty ? "外部直链音频" : streamURL.lastPathComponent),
                artist: artist?.isEmpty == false ? artist! : (streamURL.host ?? "直链"),
                rawPayload: ["streamURL": .string(streamURL.absoluteString)]
            )
            await playFromAutomation(directTrack)
        case .playTrack(let sourceId, let trackId):
            let candidates = playerService.queue
                + libraryStore.favorites
                + localLibraryManager.allTracks
                + allCuratableTracks
            if let matched = candidates.first(where: { $0.id == trackId && (sourceId.isEmpty || $0.sourceId == sourceId) }) {
                await playFromAutomation(matched)
            } else {
                shareImportBanner = "未在曲库中找到指定曲目（\(trackId)）"
            }
        case .importPlugin(let pluginURL):
            guard !AppExperienceModesStore.isOffline else { shareImportBanner = "纯离线模式下无法导入网络插件"; return }
            do {
                let records = try await pluginManager.importFromURL(pluginURL)
                let names = records.map(\.name).joined(separator: "、")
                shareImportBanner = names.isEmpty ? "已导入音源插件" : "已导入音源插件：「\(names)」"
            } catch {
                shareImportBanner = "导入音源失败：\(LogRedactor.redact(error.localizedDescription))"
            }
        case .importPlaylist(let playlistURL):
            guard !AppExperienceModesStore.isOffline else { shareImportBanner = "纯离线模式下无法导入网络歌单"; return }
            await enqueueAndDrainSharedImportInbox(directURL: playlistURL)
        case .openCommand(let commandId):
            shareImportBanner = nil
            switch ExternalURLSchemeRouter.command(commandId) {
            case .driving: openDrivingMode()
            case .recognition: showSongRecognitionSheet = true
            case .toggleRadio:
                AutoQueueRadioStore.shared.isEnabled.toggle()
                shareImportBanner = AutoQueueRadioStore.shared.isEnabled ? "已开启相似曲风无限续播" : "已关闭无限续播"
            case .tool(.toggleOfflineMode):
                AppExperienceModesStore.shared.togglePureOfflineMode()
                shareImportBanner = AppExperienceModesStore.isOffline ? "已开启纯离线模式" : "已关闭纯离线模式"
            case .tool(.bedsideClock): openBedsideClock()
            case .tool(let tool):
                showSearchSheet = false
                showSongRecognitionSheet = false
                if activeCover != nil {
                    pendingCommandSheet = tool
                    activeCover = nil
                } else {
                    activeCommandSheet = tool
                }
            case nil:
                shareImportBanner = "不支持的快捷指令：\(commandId)"
            }
        }
    }

    private func playFromAutomation(_ track: Track) async {
        let id = UUID()
        automationPlaybackID = id
        shareImportBanner = nil
        playerService.play(tracks: [track])
        let deadline = ContinuousClock.now + .seconds(10)
        while !Task.isCancelled, automationPlaybackID == id, playerService.currentTrack == track {
            if case .failed(let reason) = playerService.status {
                shareImportBanner = "无法播放：\(LogRedactor.redact(reason))"
                return
            }
            if playerService.isPlayingAudio {
                shareImportBanner = "正在播放「\(track.title)」"
                return
            }
            guard playerService.status == .loading || playerService.status == .playing,
                  .now < deadline else { return }
            try? await Task.sleep(for: .milliseconds(100))
        }
    }

    private func handleNFCVinylPayload(_ payload: NFCVinylPayload) {
        switch payload.kind {
        case .playlist:
            if let playlist = libraryStore.playlists.first(where: { $0.playlistId == payload.id }) {
                let tracks = playlist.decodedTracks()
                if !tracks.isEmpty {
                    playerService.play(tracks: tracks, startIndex: 0)
                    shareImportBanner = "黑胶触发播放歌单：「\(playlist.name)」"
                    return
                }
            }
            shareImportBanner = "未在本地曲库找到对应黑胶歌单"
        case .track:
            let candidates = playerService.queue
                + libraryStore.favorites
                + localLibraryManager.allTracks
                + allCuratableTracks
            if let matched = payload.matchingTrack(in: candidates) {
                playerService.play(tracks: [matched], startIndex: 0)
                shareImportBanner = "黑胶触发播放：「\(matched.title)」"
            } else {
                shareImportBanner = "曲库中暂未找到黑胶曲目「\(payload.title ?? payload.id)」"
            }
        }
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
        case .shareImport:
            await enqueueAndDrainSharedImportInbox(directURL: nil)
        }
        liveActivityCoordinator.sync(from: playerService, force: true)
        refreshHomeQuickActions()
    }

    func handleDeviceShake() {
        let sleepOutcome = sleepEnhancementController.handleShake(player: playerService)
        if case .ignored = sleepOutcome {
            guard shakeToSkipEnabled, playerService.status == .playing else { return }
            let now = Date()
            guard now.timeIntervalSince(lastShakeSkipAt) >= 1.5 else { return }
            lastShakeSkipAt = now
            playerService.next()
        } else {
            ControlCenterActionBridge.syncState(from: self)
        }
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

    private func updateCloudSchedule(restartForeground: Bool = true) {
        let store = IncrementalCloudSyncStore.shared
        guard !editingCloudSettings, store.canSyncAutomatically(remoteLibraryManager: remoteLibraryManager) else {
            foregroundSyncTask?.cancel()
            foregroundSyncTask = nil
            handoffPushTask?.cancel()
            handoffPushTask = nil
            BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: Self.cloudRefreshIdentifier)
            cloudScheduleError = nil
            return
        }
        if isSceneBackground {
            foregroundSyncTask?.cancel()
            foregroundSyncTask = nil
            handoffPushTask?.cancel()
            handoffPushTask = nil
            scheduleBackgroundCloudSync()
        } else if isSceneActive {
            handoffPushTask?.cancel()
            handoffPushTask = nil
            guard networkMonitor.isConnected else {
                foregroundSyncTask?.cancel()
                foregroundSyncTask = nil
                return
            }
            if !restartForeground && foregroundSyncTask != nil { return }
            foregroundSyncTask?.cancel()
            foregroundSyncToken &+= 1
            let token = foregroundSyncToken
            foregroundSyncTask = Task { [weak self] in
                defer {
                    if let self, self.foregroundSyncToken == token { self.foregroundSyncTask = nil }
                }
                guard let self else { return }
                await self.pendingForegroundImport?.value
                guard !Task.isCancelled, self.isSceneActive else { return }
                await self.runCloudSync(repeating: true)
            }
        } else if restartForeground {
            foregroundSyncTask?.cancel()
            foregroundSyncTask = nil
        }
    }

    private func runCloudSync(repeating: Bool) async {
        let store = IncrementalCloudSyncStore.shared
        await store.runAutomaticSync(remoteLibraryManager: remoteLibraryManager, repeating: repeating) {
            try Task.checkCancellation()
            _ = try await store.syncNow(
                libraryStore: self.libraryStore, pluginManager: self.pluginManager,
                remoteLibraryManager: self.remoteLibraryManager, customThemeStore: self.customThemeStore,
                playlistFolderStore: PlaylistFolderStore.shared
            )
        }
    }

    private func scheduleBackgroundCloudSync() {
        let request = BGAppRefreshTaskRequest(identifier: Self.cloudRefreshIdentifier)
        request.earliestBeginDate = Date().addingTimeInterval(IncrementalCloudSyncStore.shared.automaticSyncInterval)
        do {
            try BGTaskScheduler.shared.submit(request)
            cloudScheduleError = nil
        } catch {
            cloudScheduleError = "无法安排后台刷新，请检查系统后台 App 刷新设置。前台仍会按间隔同步。"
        }
    }

    func handleBackgroundCloudSync() async {
        guard !editingCloudSettings, !isSceneActive,
              IncrementalCloudSyncStore.shared.canSyncAutomatically(remoteLibraryManager: remoteLibraryManager) else { return }
        scheduleBackgroundCloudSync()
        // SwiftUI cancels this task when iOS expires the refresh. Propagate cancellation to the transfer.
        await runCloudSync(repeating: false)
    }

    func handleScenePhaseChanged(isForegroundActive: Bool, isBackground: Bool) {
        let wasActive = isSceneActive
        let wasBackground = isSceneBackground
        isSceneActive = isForegroundActive
        isSceneBackground = isBackground
        screenAwakePolicy.isSceneActive = isForegroundActive
        applyIdleTimerPolicy()
        playerService.spectrumVisualizerEnabled = spectrumVisualizerEnabled && isForegroundActive
        HapticBeatEngine.shared.handleScenePhaseChanged(isActive: isForegroundActive)
        if isForegroundActive {
            musicAlarmStore.expireMissedOneShots()
            applyDownloadNetworkPolicy()
            pomodoroManager.tick()
            flushPendingRemoteEvents()
            pendingForegroundImport = Task { @MainActor [weak self] in
                guard let self else { return }
                ControlCenterActionBridge.syncState(from: self)
                await self.enqueueAndDrainSharedImportInbox(directURL: nil)
            }
        }
        if isBackground && !wasBackground {
            updateCloudSchedule(restartForeground: true)
        } else if isForegroundActive && !wasActive {
            updateCloudSchedule(restartForeground: foregroundSyncTask == nil)
        }
        if isBackground {
            if !editingCloudSettings, !IncrementalCloudSyncStore.shared.isSyncing,
               IncrementalCloudSyncStore.shared.canSyncAutomatically(remoteLibraryManager: remoteLibraryManager),
               playerService.status == .playing,
               let current = playerService.currentTrack {
                IncrementalCloudSyncStore.shared.recordLivePlayback(
                    track: current,
                    positionSeconds: playerService.currentTime,
                    isPlaying: playerService.status == .playing
                )
                handoffPushTask = Task { @MainActor [weak self] in
                    guard let self, !Task.isCancelled else { return }
                    try? await IncrementalCloudSyncStore.shared.pushLivePlaybackNow(remoteLibraryManager: self.remoteLibraryManager)
                }
            }
            downloadManager.pauseAll()
            if wifiTransferServer.isRunning {
                wifiTransferServer.stop()
            }
            if lanWebRemoteServer.isRunning {
                lanWebRemoteServer.stop()
            }
        }
    }

    func handleSceneActiveChanged(_ active: Bool) {
        handleScenePhaseChanged(isForegroundActive: active, isBackground: !active)
    }

    private func applyDownloadNetworkPolicy() {
        syncAutoOfflinePlaylists()
        if !AppExperienceModesStore.isOffline && isSceneActive && networkMonitor.isConnected && dataSaverSettings.allowsDownload(isCellular: networkMonitor.isCellular) {
            downloadManager.resumeAll()
        } else {
            downloadManager.pauseAll()
        }
    }

    /// Standby, previews and notification taps share the same playback and volume lifecycle.
    @discardableResult
    func startMusicAlarm(_ schedule: MusicAlarmSchedule) -> Bool {
        let tracks: [Track]
        switch schedule.targetSource {
        case .favorites:
            tracks = libraryStore.favorites.isEmpty ? localLibraryManager.allTracks : libraryStore.favorites
        case .playlist(let id, _):
            let selected = libraryStore.playlists.first { $0.playlistId == id }?.decodedTracks() ?? []
            tracks = selected.isEmpty ? libraryStore.favorites : selected
        case .daily:
            let pool = libraryStore.favorites + libraryStore.playHistory + localLibraryManager.allTracks
            var seen = Set<String>()
            tracks = Array(pool.filter { seen.insert(DownloadManager.trackKey($0)).inserted }.shuffled().prefix(30))
        }
        guard !tracks.isEmpty || playerService.currentTrack != nil else { return false }
        if musicAlarmStore.activeRingingAlarmId != nil { stopMusicAlarm() }
        let player = playerService
        musicAlarmStore.startFadeIn(for: schedule, previousVolume: player.alarmVolumeFactor,
            applyVolume: { [weak player] in player?.setAlarmVolumeFactor($0) },
            onStartPlayback: { _ in
                if !tracks.isEmpty { player.play(tracks: tracks, startIndex: 0) }
                else if player.status != .playing { player.togglePlayPause() }
            })
        return true
    }

    func stopMusicAlarm() {
        guard musicAlarmStore.activeRingingAlarmId != nil else { return }
        playerService.pause()
        musicAlarmStore.stopActiveAlarm()
    }

    func handleAlarmNotification(identifier: String, deliveredAt: Date) async {
        await bootstrapIfNeeded()
        guard let schedule = musicAlarmStore.consumeNotification(identifier: identifier, deliveredAt: deliveredAt) else { return }
        if !startMusicAlarm(schedule) {
            shareImportBanner = "音乐闹钟：暂无可播放的唤醒曲目，请先添加歌曲。"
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
        if let tool = pendingCommandSheet {
            pendingCommandSheet = nil
            activeCommandSheet = tool
            return
        }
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

    func openBedsideClock() {
        presentCover(.bedsideClock)
    }

    func openSearchTab() {
        pendingCover = nil
        activeCover = nil
        showSearchSheet = true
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
                selectedTab = 3
                return
            }
            let tracks = playlist.decodedTracks()
            if !tracks.isEmpty {
                playerService.play(tracks: tracks, startIndex: 0)
                openNowPlaying()
            } else {
                selectedTab = 3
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
                    selectedTab = 3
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
                selectedTab = 3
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
            downloadSourcesReady = true
            syncAutoOfflinePlaylists()
            if UserDefaults.standard.object(forKey: "com.hjz101.music.autoRefreshPluginSubs") == nil
                || UserDefaults.standard.bool(forKey: "com.hjz101.music.autoRefreshPluginSubs"),
               !AppExperienceModesStore.isOffline, !pluginManager.subscriptions.isEmpty {
                let lastRefreshKey = "com.hjz101.music.lastPluginSubAutoRefreshAt"
                let last = UserDefaults.standard.double(forKey: lastRefreshKey)
                if Date().timeIntervalSince1970 - last >= 86400 {
                    UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: lastRefreshKey)
                    Task { @MainActor [pluginManager] in
                        _ = await pluginManager.refreshAllSubscriptions()
                    }
                }
            }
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

    /// Serializes inbox draining across foreground transitions and deep links, always awaiting bootstrap first.
    func enqueueAndDrainSharedImportInbox(directURL: URL?) async {
        if let directURL {
            pendingDirectShareURLs.append(directURL)
        }
        if let existing = shareDrainTask {
            await existing.value
            return
        }
        let task = Task { @MainActor [weak self] in
            guard let self else { return }
            await self.bootstrapIfNeeded()
            while true {
                let directBatch = self.pendingDirectShareURLs
                self.pendingDirectShareURLs.removeAll()
                var items = SharedImportInbox.drainPendingItems()
                for url in directBatch {
                    items.append(SharedImportItem(kind: .url, urlString: url.absoluteString))
                }
                if items.isEmpty { break }
                await self.processSharedImportItems(items)
            }
            self.shareDrainTask = nil
        }
        shareDrainTask = task
        await task.value
    }

    private func processSharedImportItems(_ items: [SharedImportItem]) async {
        var importedPlugins = 0
        var importedAudio = 0
        var importedLyrics = 0
        var failures: [String] = []
        var routedSearchText: String?

        func recordFailure(_ category: String, _ error: Error) {
            let detail = LogRedactor.redact(error.localizedDescription)
                .split(whereSeparator: \.isWhitespace).joined(separator: " ")
            failures.append("\(category) · \(detail.prefix(44))\(detail.count > 44 ? "…" : "")")
        }

        for item in items {
            switch item.kind {
            case .pluginScript:
                if let fileURL = SharedImportInbox.resolveFileURL(for: item) {
                    do {
                        let code = try String(contentsOf: fileURL, encoding: .utf8)
                        _ = try await pluginManager.importPlugin(code: code, sourceURL: nil)
                        importedPlugins += 1
                    } catch {
                        recordFailure("插件", error)
                    }
                    SharedImportInbox.cleanupStagedFile(for: item)
                } else {
                    failures.append("分享文件已失效，请重新分享")
                }

            case .audioFile:
                if let fileURL = SharedImportInbox.resolveFileURL(for: item) {
                    var copiedURL: URL?
                    do {
                        let dest = try copySharedAudioToManagedDirectory(from: fileURL, fileName: item.originalFileName ?? fileURL.lastPathComponent)
                        copiedURL = dest
                        _ = try await localLibraryManager.importFile(url: dest)
                        importedAudio += 1
                    } catch {
                        if let dest = copiedURL {
                            try? FileManager.default.removeItem(at: dest)
                            let parent = dest.deletingLastPathComponent()
                            if parent.lastPathComponent != "ShareImports" {
                                try? FileManager.default.removeItem(at: parent)
                            }
                        }
                        recordFailure("音频", error)
                    }
                    SharedImportInbox.cleanupStagedFile(for: item)
                } else {
                    failures.append("分享文件已失效，请重新分享")
                }

            case .lyricFile:
                if let fileURL = SharedImportInbox.resolveFileURL(for: item) {
                    if let current = playerService.currentTrack {
                        do {
                            _ = try lyricOverrideStore.saveLyric(fromFileURL: fileURL, for: current)
                            playerService.reloadCurrentLyrics()
                            importedLyrics += 1
                        } catch {
                            recordFailure("歌词", error)
                        }
                    } else {
                        failures.append("请先播放目标歌曲再导入歌词")
                    }
                    SharedImportInbox.cleanupStagedFile(for: item)
                } else {
                    failures.append("分享文件已失效，请重新分享")
                }

            case .url:
                guard let urlStr = item.urlString, let url = URL(string: urlStr), SharedImportInbox.isSafeHTTPURL(url) else {
                    failures.append("分享链接无效或不受支持")
                    continue
                }
                if url.pathExtension.lowercased() == "js" || url.pathExtension.lowercased() == "json" {
                    do {
                        let records = try await pluginManager.importFromURL(url)
                        importedPlugins += records.count
                        selectedTab = 2
                    } catch {
                        recordFailure("插件链接", error)
                    }
                } else {
                    let cleanText = item.sharedText?
                        .replacingOccurrences(of: urlStr, with: "")
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    routedSearchText = (cleanText?.isEmpty == false) ? cleanText : urlStr
                }
            }
        }

        var parts: [String] = []
        if importedPlugins > 0 { parts.append("导入 \(importedPlugins) 个音源插件") }
        if importedAudio > 0 { parts.append("导入 \(importedAudio) 首本地音频") }
        if importedLyrics > 0 { parts.append("应用 \(importedLyrics) 份歌词到当前歌曲") }
        if let routedSearchText {
            pendingSearchPlatform = nil
            pendingSearchQuery = routedSearchText
            openSearchTab()
            parts.append("已填入分享链接/曲目到搜索页")
        }
        if !failures.isEmpty {
            var reasons: [String] = []
            for failure in failures where !reasons.contains(failure) { reasons.append(failure) }
            let examples = reasons.prefix(2).joined(separator: "，")
            parts.append("失败 \(failures.count) 项（\(examples)\(reasons.count > 2 ? "等" : "")）")
        }
        if !parts.isEmpty {
            shareImportBanner = "系统分享：" + parts.joined(separator: "、")
        }
    }

    private func handleIncomingFileURL(_ url: URL) async {
        await bootstrapIfNeeded()
        let accessed = url.startAccessingSecurityScopedResource()
        defer {
            if accessed { url.stopAccessingSecurityScopedResource() }
            cleanupDocumentsInboxCopyIfNeeded(url)
        }

        let ext = url.pathExtension.lowercased()
        if ext == "js" {
            do {
                let maxBytes = Int(SharedImportInbox.maxScriptBytes)
                if let fileSize = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize,
                   fileSize > maxBytes {
                    shareImportBanner = "导入失败：\(url.lastPathComponent) 超过 5 MB 上限"
                    return
                }
                let data = try Data(contentsOf: url)
                guard data.count <= maxBytes else {
                    shareImportBanner = "导入失败：\(url.lastPathComponent) 超过 5 MB 上限"
                    return
                }
                guard var code = LyricOverrideStore.decodeText(from: data) else {
                    shareImportBanner = "导入失败：无法识别 \(url.lastPathComponent) 的文本编码"
                    return
                }
                if code.hasPrefix("\u{FEFF}") {
                    code.removeFirst()
                }
                let rec = try await pluginManager.importPlugin(code: code, sourceURL: nil)
                selectedTab = 2
                shareImportBanner = "已导入音源插件：\(rec.name)"
            } catch {
                shareImportBanner = "导入插件失败：\(LogRedactor.redact(error.localizedDescription))"
            }
            return
        }

        if LocalLibraryManager.supportedExtensions.contains(ext) {
            var copiedURL: URL?
            do {
                let dest = try copySharedAudioToManagedDirectory(from: url, fileName: url.lastPathComponent)
                copiedURL = dest
                _ = try await localLibraryManager.importFile(url: dest)
                shareImportBanner = "已导入本地音频：\(url.lastPathComponent)"
            } catch {
                if let dest = copiedURL {
                    try? FileManager.default.removeItem(at: dest)
                    let parent = dest.deletingLastPathComponent()
                    if parent.lastPathComponent != "ShareImports" {
                        try? FileManager.default.removeItem(at: parent)
                    }
                }
                shareImportBanner = "导入音频失败：\(LogRedactor.redact(error.localizedDescription))"
            }
            return
        }

        if ext == "lrc" {
            guard let current = playerService.currentTrack else {
                shareImportBanner = "请先播放目标歌曲后再导入 .lrc 歌词"
                return
            }
            do {
                _ = try lyricOverrideStore.saveLyric(fromFileURL: url, for: current)
                playerService.reloadCurrentLyrics()
                shareImportBanner = "已为「\(current.title)」应用歌词"
            } catch {
                shareImportBanner = "导入歌词失败：\(LogRedactor.redact(error.localizedDescription))"
            }
            return
        }

        shareImportBanner = "暂不支持直接打开此文件：\(url.lastPathComponent)"
    }

    private func cleanupDocumentsInboxCopyIfNeeded(_ url: URL) {
        guard let docsDir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first else {
            return
        }
        let inboxPath = docsDir.appendingPathComponent("Inbox", isDirectory: true)
            .standardizedFileURL.resolvingSymlinksInPath().path
        let candidatePath = url.standardizedFileURL.resolvingSymlinksInPath().path
        let prefix = inboxPath.hasSuffix("/") ? inboxPath : inboxPath + "/"
        if candidatePath.hasPrefix(prefix) {
            try? FileManager.default.removeItem(at: url)
        }
    }

    private func copySharedAudioToManagedDirectory(from sourceURL: URL, fileName: String) throws -> URL {
        guard let supportDir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else {
            throw LocalLibraryError.fileUnavailable
        }
        let token = String(UUID().uuidString.prefix(8)).lowercased()
        let safeName = SharedImportInbox.sanitizeFileName(fileName, fallbackExt: sourceURL.pathExtension.lowercased())
        let destDir = supportDir
            .appendingPathComponent("ShareImports", isDirectory: true)
            .appendingPathComponent(token, isDirectory: true)
        try FileManager.default.createDirectory(at: destDir, withIntermediateDirectories: true)
        let destURL = destDir.appendingPathComponent(safeName)
        if FileManager.default.fileExists(atPath: destURL.path) {
            try FileManager.default.removeItem(at: destURL)
        }
        try FileManager.default.copyItem(at: sourceURL, to: destURL)
        return destURL
    }

    /// Re-resolves persisted local track artwork URLs & metadata after app container UUID changes on iOS updates.
    private func rehydratePersistedLocalTracks() {
        for localTrack in localLibraryManager.allTracks {
            libraryStore.updateTrackMetadata(localTrack)
        }
    }

    struct PlaybackRouteDisplay {
        let shortLabel: String
        let detailLabel: String
        let icon: String
        let isOfficial: Bool
    }

    /// Formats `AudioPlayerService.activeResolverId` into a human-readable channel label so the user
    /// can immediately tell official API streams, JS plugin resolvers, local files, and caches apart.
    func playbackRouteDisplay(for resolverId: String) -> PlaybackRouteDisplay {
        if resolverId == PodcastAndRadioService.sourceId {
            return PlaybackRouteDisplay(shortLabel: "播客/广播", detailLabel: "播客 RSS / 网络电台", icon: "antenna.radiowaves.left.and.right", isOfficial: false)
        }
        if resolverId == "local" {
            return PlaybackRouteDisplay(shortLabel: "本地文件", detailLabel: "本地文件", icon: "internaldrive", isOfficial: false)
        }
        if resolverId == "offline" {
            return PlaybackRouteDisplay(shortLabel: "本地离线", detailLabel: "本地离线下载", icon: "arrow.down.circle.fill", isOfficial: false)
        }
        if resolverId == "cache" {
            return PlaybackRouteDisplay(shortLabel: "本地缓存", detailLabel: "本地边听边存缓存", icon: "bolt.circle.fill", isOfficial: false)
        }
        if resolverId == "official_account" || resolverId.hasPrefix("official_account::") {
            let suffix = resolverId.hasPrefix("official_account::")
                ? String(resolverId.dropFirst("official_account::".count))
                : ""
            let platform = suffix.isEmpty ? nil : PlatformCode.normalize(suffix)
            let shortPlatform: String? = {
                switch platform {
                case .wy: return "网易云"
                case .tx: return "QQ"
                case .kg: return "酷狗"
                case .kw: return "酷我"
                case .mg: return "咪咕"
                case .qs: return "汽水"
                default: return nil
                }
            }()
            let short = shortPlatform.map { "官方直链 · \($0)" } ?? "官方直链"
            let detail = platform.map { "官方直链（\($0.displayName)）" } ?? "官方账号直链"
            return PlaybackRouteDisplay(shortLabel: short, detailLabel: detail, icon: "checkmark.seal.fill", isOfficial: true)
        }
        if resolverId.hasPrefix("webdav.") {
            let id = String(resolverId.dropFirst("webdav.".count))
            let name = remoteLibraryManager.sources.first(where: { $0.sourceId == id })?.name ?? "WebDAV"
            return PlaybackRouteDisplay(shortLabel: name, detailLabel: "WebDAV（\(name)）", icon: "server.rack", isOfficial: false)
        }
        if resolverId.hasPrefix("opensubsonic.") {
            let id = String(resolverId.dropFirst("opensubsonic.".count))
            let name = remoteLibraryManager.sources.first(where: { $0.sourceId == id })?.name ?? "OpenSubsonic"
            return PlaybackRouteDisplay(shortLabel: name, detailLabel: "OpenSubsonic（\(name)）", icon: "server.rack", isOfficial: false)
        }
        let pluginName = pluginManager.installedPlugins.first(where: { $0.pluginId == resolverId })?.name ?? resolverId
        let trimmedName: String = {
            if let idx = pluginName.firstIndex(where: { $0 == "(" || $0 == "（" }) {
                let head = pluginName[..<idx].trimmingCharacters(in: .whitespacesAndNewlines)
                if !head.isEmpty { return head }
            }
            return pluginName
        }()
        return PlaybackRouteDisplay(
            shortLabel: "JS · \(trimmedName)",
            detailLabel: "JS 音源（\(pluginName)）",
            icon: "puzzlepiece.extension.fill",
            isOfficial: false
        )
    }
}
