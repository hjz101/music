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
    let streamCacheManager: StreamCacheManager
    let downloadManager: DownloadManager
    let playerService: AudioPlayerService

    private var hasBootstrapped = false

    init() {
        let schema = Schema([
            InstalledPluginRecord.self,
            FavoriteTrackRecord.self,
            UserPlaylistRecord.self,
            PlaybackStateRecord.self,
            DownloadedTrackRecord.self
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
        let streamCacheDir = cachesDir.appendingPathComponent("StreamCache", isDirectory: true)

        let libStore = LibraryStore(modelContext: modelContainer.mainContext)
        let plugManager = PluginManager(
            modelContext: modelContainer.mainContext,
            pluginsDirectory: pluginsDir,
            secretStore: KeychainSecretStore(),
            httpClient: URLSessionHTTPBridgeClient()
        )
        let cacheManager = StreamCacheManager(directory: streamCacheDir)
        let dlManager = DownloadManager(
            modelContext: modelContainer.mainContext,
            downloadsDirectory: downloadsDir,
            maxConcurrentDownloads: 2,
            transport: URLSessionFileDownloadTransport(),
            playbackResolver: PlaybackResolver(preferExternalResolvers: true),
            originProviderLookup: { sourceId in
                plugManager.catalogProvider(forPluginId: sourceId)
            },
            resolversProvider: {
                plugManager.enabledMediaResolvers()
            }
        )

        self.libraryStore = libStore
        self.pluginManager = plugManager
        self.streamCacheManager = cacheManager
        self.downloadManager = dlManager
        self.playerService = AudioPlayerService(
            backend: AVAudioPlayerBackend(streamCacheManager: cacheManager),
            playbackResolver: PlaybackResolver(preferExternalResolvers: true),
            originProviderLookup: { sourceId in
                plugManager.catalogProvider(forPluginId: sourceId)
            },
            resolversProvider: {
                plugManager.enabledMediaResolvers()
            },
            localMediaLookup: { track, quality in
                dlManager.localMediaSource(for: track)
                    ?? cacheManager.completeCachedSource(for: track, quality: quality)
            },
            cacheKeyProvider: { track, quality in
                cacheManager.cacheKey(for: track, quality: quality)
            },
            onSnapshotChanged: { snapshot in
                libStore.savePlaybackSnapshot(snapshot)
            }
        )
    }

    func bootstrapIfNeeded() async {
        guard !hasBootstrapped else { return }
        hasBootstrapped = true
        await pluginManager.loadAllEnabledPlugins()
        if let snapshot = libraryStore.loadPlaybackSnapshot() {
            playerService.restore(snapshot: snapshot)
        }
    }
}
