import Foundation
import MusicCore
import Observation
import SwiftData

@Observable
@MainActor
final class AppEnvironment {
    let modelContainer: ModelContainer
    let libraryStore: LibraryStore
    let pluginManager: PluginManager
    let localLibraryManager: LocalLibraryManager
    let remoteLibraryManager: RemoteLibraryManager
    let streamCacheManager: StreamCacheManager
    let downloadManager: DownloadManager
    let lyricOverrideStore: LyricOverrideStore
    let playlistCoverStore: PlaylistCoverStore
    let networkMonitor: NetworkMonitor
    let playerService: AudioPlayerService

    static let streamCacheCapKey = "com.hjz101.music.streamCacheMaxBytes"
    static let appearanceModeKey = "com.hjz101.music.appearanceMode"
    static let equalizerSettingsKey = "com.hjz101.music.equalizerSettings"
    static let playbackRateKey = "com.hjz101.music.playbackRate"
    static let crossfadeDurationKey = "com.hjz101.music.crossfadeDuration"
    static let dataSaverSettingsKey = "com.hjz101.music.dataSaverSettings"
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
            if let data = try? JSONEncoder().encode(dataSaverSettings) {
                UserDefaults.standard.set(data, forKey: Self.dataSaverSettingsKey)
            }
            applyDownloadNetworkPolicy()
        }
    }
    private var hasBootstrapped = false

    init() {
        let schema = Schema([
            InstalledPluginRecord.self,
            PluginSubscriptionRecord.self,
            FavoriteTrackRecord.self,
            PlayHistoryRecord.self,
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
        let customLyricsDir = supportDir.appendingPathComponent("CustomLyrics", isDirectory: true)
        let playlistCoversDir = supportDir.appendingPathComponent("PlaylistCovers", isDirectory: true)
        let streamCacheDir = cachesDir.appendingPathComponent("StreamCache", isDirectory: true)

        let secretStore = KeychainSecretStore()
        let httpClient = URLSessionHTTPBridgeClient()

        let libStore = LibraryStore(modelContext: modelContainer.mainContext)
        let plugManager = PluginManager(
            modelContext: modelContainer.mainContext,
            pluginsDirectory: pluginsDir,
            secretStore: secretStore,
            httpClient: httpClient
        )
        let localManager = LocalLibraryManager(
            modelContext: modelContainer.mainContext,
            artworkDirectory: localArtworkDir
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
                let currentDS: DataSaverSettings
                if let dsData = UserDefaults.standard.data(forKey: Self.dataSaverSettingsKey),
                   let decoded = try? JSONDecoder().decode(DataSaverSettings.self, from: dsData) {
                    currentDS = decoded
                } else {
                    currentDS = DataSaverSettings()
                }
                return currentDS.allowsDownload(isCellular: netMonitor.isCellular)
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
        self.libraryStore = libStore
        self.pluginManager = plugManager
        self.localLibraryManager = localManager
        self.remoteLibraryManager = remoteManager
        let lrcStore = LyricOverrideStore(directory: customLyricsDir)
        let coverStore = PlaylistCoverStore(directory: playlistCoversDir)
        self.streamCacheManager = cacheManager
        self.downloadManager = dlManager
        self.lyricOverrideStore = lrcStore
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
            localLyricsLookup: { _, fileURL in
                guard let fileURL else { return nil }
                return await LocalLibraryManager.readEmbeddedOrSiblingLyrics(from: fileURL)
            },
            customLyricsLookup: { track in
                lrcStore.loadLyric(for: track)
            },
            cacheKeyProvider: { track, quality in
                cacheManager.cacheKey(for: track, quality: quality)
            },
            effectiveQualityProvider: { preferred in
                let currentDS: DataSaverSettings
                if let dsData = UserDefaults.standard.data(forKey: Self.dataSaverSettingsKey),
                   let decoded = try? JSONDecoder().decode(DataSaverSettings.self, from: dsData) {
                    currentDS = decoded
                } else {
                    currentDS = DataSaverSettings()
                }
                return currentDS.effectiveQuality(preferred: preferred, isCellular: netMonitor.isCellular)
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
        self.playerService.playbackRate = self.playbackRate
        self.playerService.crossfadeDuration = self.crossfadeDuration
        netMonitor.onNetworkChanged = { [weak self] _, _ in
            self?.applyDownloadNetworkPolicy()
        }
        AppCommandCenter.shared.environment = self
    }

    private func applyDownloadNetworkPolicy() {
        if dataSaverSettings.allowsDownload(isCellular: networkMonitor.isCellular) {
            downloadManager.resumeAll()
        } else {
            downloadManager.pauseAll()
        }
    }

    func bootstrapIfNeeded() async {
        guard !hasBootstrapped else { return }
        hasBootstrapped = true
        await pluginManager.loadAllEnabledPlugins()
        await localLibraryManager.refreshFolders()
        if let snapshot = libraryStore.loadPlaybackSnapshot() {
            playerService.restore(snapshot: snapshot)
        }
    }
}
