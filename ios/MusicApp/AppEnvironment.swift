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
    let playerService: AudioPlayerService

    private var hasBootstrapped = false

    init() {
        let schema = Schema([
            InstalledPluginRecord.self,
            FavoriteTrackRecord.self,
            UserPlaylistRecord.self,
            PlaybackStateRecord.self
        ])
        let config = ModelConfiguration(schema: schema, isStoredInMemoryOnly: false)
        do {
            modelContainer = try ModelContainer(for: schema, configurations: [config])
        } catch {
            fatalError("Failed to initialize SwiftData ModelContainer: \(error)")
        }

        let supportDir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let pluginsDir = supportDir.appendingPathComponent("Plugins", isDirectory: true)

        let libStore = LibraryStore(modelContext: modelContainer.mainContext)
        let plugManager = PluginManager(
            modelContext: modelContainer.mainContext,
            pluginsDirectory: pluginsDir,
            secretStore: KeychainSecretStore(),
            httpClient: URLSessionHTTPBridgeClient()
        )

        self.libraryStore = libStore
        self.pluginManager = plugManager
        self.playerService = AudioPlayerService(
            backend: AVAudioPlayerBackend(),
            playbackResolver: PlaybackResolver(preferExternalResolvers: true),
            originProviderLookup: { sourceId in
                plugManager.catalogProvider(forPluginId: sourceId)
            },
            resolversProvider: {
                plugManager.enabledMediaResolvers()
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
