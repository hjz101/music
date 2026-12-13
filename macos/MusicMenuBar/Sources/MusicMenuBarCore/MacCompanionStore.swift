import Foundation
import MusicCore
import Observation
import SwiftData

public enum MenuBarLabelFormatter {
    public static func statusTitle(
        track: Track?,
        isPlaying: Bool,
        activeLyricLine: String?,
        showLyricsInMenuBar: Bool,
        maxLength: Int = 20
    ) -> String {
        guard let track else { return "" }
        let raw: String
        if showLyricsInMenuBar,
           isPlaying,
           let lyric = activeLyricLine?.trimmingCharacters(in: .whitespacesAndNewlines),
           !lyric.isEmpty {
            raw = lyric
        } else {
            let artist = track.artist.trimmingCharacters(in: .whitespacesAndNewlines)
            raw = artist.isEmpty ? track.title : "\(track.title) - \(artist)"
        }
        let cleaned = raw
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\r", with: " ")
            .replacingOccurrences(of: "\t", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard maxLength > 1, cleaned.count > maxLength else { return cleaned }
        return String(cleaned.prefix(maxLength - 1)) + "…"
    }

    public static func formatTime(_ seconds: TimeInterval) -> String {
        guard seconds.isFinite && seconds >= 0 else { return "0:00" }
        let total = Int(seconds)
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}

@Observable
@MainActor
public final class MacCompanionStore {
    public let modelContainer: ModelContainer
    public let libraryStore: LibraryStore
    public let pluginManager: PluginManager
    public let localLibraryManager: LocalLibraryManager
    public let remoteLibraryManager: RemoteLibraryManager
    public let streamCacheManager: StreamCacheManager
    public let lyricCacheStore: LyricCacheStore
    public let playerService: AudioPlayerService

    public var showLyricsInMenuBar: Bool = true
    public var statusMessage: String?
    public var searchQuery: String = ""
    public var searchResults: [Track] = []
    public var isSearching: Bool = false

    private var bootstrapTask: Task<Void, Never>?
    private var searchTask: Task<Void, Never>?
    private static let eqSettingsKey = "com.hjz101.music.menubar.equalizerSettings"

    public init(inMemory: Bool = false, baseDirectory: URL? = nil, secretStore: (any SecretStore)? = nil) {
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
        let supportRoot: URL
        if let baseDirectory {
            supportRoot = baseDirectory
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? FileManager.default.temporaryDirectory
            supportRoot = appSupport.appendingPathComponent("MusicMenuBar", isDirectory: true)
        }
        try? FileManager.default.createDirectory(at: supportRoot, withIntermediateDirectories: true)

        let config: ModelConfiguration
        if inMemory {
            config = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
        } else {
            config = ModelConfiguration(
                schema: schema,
                url: supportRoot.appendingPathComponent("music-menubar.store")
            )
        }
        var fellBackToMemory = false
        do {
            self.modelContainer = try ModelContainer(for: schema, configurations: [config])
        } catch {
            fellBackToMemory = true
            self.modelContainer = try! ModelContainer(
                for: schema,
                configurations: [ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)]
            )
        }

        let context = modelContainer.mainContext
        let secrets = secretStore ?? (inMemory ? InMemorySecretStore() : KeychainSecretStore(service: "com.hjz101.music.menubar.secrets"))
        let pluginsDir = supportRoot.appendingPathComponent("Plugins", isDirectory: true)
        let localArtDir = supportRoot.appendingPathComponent("LocalArtwork", isDirectory: true)
        let cacheDir = supportRoot.appendingPathComponent("StreamCache", isDirectory: true)
        let lyricCacheDir = supportRoot.appendingPathComponent("LyricCache", isDirectory: true)

        let libStore = LibraryStore(modelContext: context)
        let plugManager = PluginManager(modelContext: context, pluginsDirectory: pluginsDir, secretStore: secrets)
        let localManager = LocalLibraryManager(modelContext: context, artworkDirectory: localArtDir)
        let remoteManager = RemoteLibraryManager(modelContext: context, secretStore: secrets)
        let cacheManager = StreamCacheManager(directory: cacheDir, maxBytes: 512 * 1024 * 1024)
        let lrcCache = LyricCacheStore(directory: lyricCacheDir)

        let providerLookup: @MainActor (String) -> (any MusicSourceProvider)? = { sourceId in
            plugManager.playbackProvider(forSourceId: sourceId) ?? remoteManager.provider(forSourceId: sourceId)
        }

        self.libraryStore = libStore
        self.pluginManager = plugManager
        self.localLibraryManager = localManager
        self.remoteLibraryManager = remoteManager
        self.streamCacheManager = cacheManager
        self.lyricCacheStore = lrcCache
        self.playerService = AudioPlayerService(
            backend: AVAudioPlayerBackend(streamCacheManager: cacheManager),
            playbackResolver: PlaybackResolver(preferExternalResolvers: true),
            originProviderLookup: providerLookup,
            resolversProvider: { plugManager.enabledMediaResolvers() },
            localMediaLookup: { track, quality in
                if track.sourceKind == .local {
                    return try localManager.resolveLocalMediaSource(for: track)
                }
                localManager.releaseActiveScopedAccess()
                return cacheManager.completeCachedSource(for: track, quality: quality)
            },
            cachedMediaLookup: { track, quality in
                guard track.sourceKind != .local else { return nil }
                return cacheManager.completeCachedSource(for: track, quality: quality)
            },
            localLyricsLookup: { track, fileURL in
                if let fileURL {
                    return await LocalLibraryManager.readEmbeddedOrSiblingLyrics(from: fileURL)
                }
                if track.sourceKind == .local {
                    return await localManager.readLocalLyrics(for: track)
                }
                return nil
            },
            cacheKeyProvider: { track, quality in
                cacheManager.cacheKey(for: track, quality: quality)
            },
            onSnapshotChanged: { snapshot in
                libStore.savePlaybackSnapshot(snapshot)
            },
            onTrackStarted: { track in
                libStore.recordPlay(track)
            },
            onListenSecondsAccumulated: { track, secs in
                libStore.recordListenDuration(secs, for: track)
            }
        )
        self.playerService.lyricCacheStore = lrcCache
        if !inMemory,
           let data = UserDefaults.standard.data(forKey: Self.eqSettingsKey),
           let savedEQ = try? JSONDecoder().decode(EqualizerSettings.self, from: data) {
            self.playerService.equalizerSettings = savedEQ
        }
        if fellBackToMemory {
            self.statusMessage = "数据库初始化失败，已降级为临时内存模式（退出后改动不会保存）"
        }
    }

    public func applyEqualizerPreset(_ preset: EqualizerPreset) {
        var updated = playerService.equalizerSettings
        let base = EqualizerSettings.preset(preset, enabled: preset != .flat)
        updated.preset = preset
        updated.isEnabled = preset != .flat
        updated.bandGainsDB = base.bandGainsDB
        updated.tenBandGainsDB = base.tenBandGainsDB
        playerService.equalizerSettings = updated
        if let data = try? JSONEncoder().encode(updated) {
            UserDefaults.standard.set(data, forKey: Self.eqSettingsKey)
        }
    }

    public var currentActiveLyricLine: String? {
        guard let doc = playerService.lyrics, !doc.lines.isEmpty else { return nil }
        guard let idx = doc.activeLineIndex(at: playerService.currentTime), doc.lines.indices.contains(idx) else {
            return nil
        }
        return doc.lines[idx].text
    }

    public var menuBarTitle: String {
        MenuBarLabelFormatter.statusTitle(
            track: playerService.currentTrack,
            isPlaying: playerService.status == .playing,
            activeLyricLine: currentActiveLyricLine,
            showLyricsInMenuBar: showLyricsInMenuBar
        )
    }

    public func bootstrapIfNeeded() async {
        if let existing = bootstrapTask {
            await existing.value
            return
        }
        let task = Task { @MainActor in
            await pluginManager.loadAllEnabledPlugins()
            await localLibraryManager.refreshFolders()
            if playerService.queue.isEmpty, let snapshot = libraryStore.loadPlaybackSnapshot() {
                playerService.restore(snapshot: snapshot)
            }
        }
        bootstrapTask = task
        await task.value
    }

    public func performSearch() {
        searchTask?.cancel()
        searchTask = nil
        let trimmed = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            isSearching = false
            searchResults = []
            return
        }
        let providers = pluginManager.enabledCatalogProviders() + remoteLibraryManager.enabledSearchProviders()
        guard !providers.isEmpty else {
            isSearching = false
            statusMessage = "请先在「曲库与源」中导入目录插件"
            return
        }
        isSearching = true
        statusMessage = nil
        searchTask = Task { @MainActor in
            var merged: [Track] = []
            var seen = Set<String>()
            var errors: [String] = []

            await withTaskGroup(of: (String, Result<SearchPage, Error>).self) { group in
                for provider in providers {
                    let name = provider.displayName
                    group.addTask {
                        do {
                            let page = try await provider.search(query: trimmed, page: 1, type: .music)
                            return (name, .success(page))
                        } catch {
                            return (name, .failure(error))
                        }
                    }
                }
                for await (name, result) in group {
                    if Task.isCancelled { return }
                    switch result {
                    case .success(let page):
                        for track in page.tracks {
                            let key = "\(track.sourceId)::\(track.id)"
                            if seen.insert(key).inserted {
                                merged.append(track)
                            }
                        }
                    case .failure(let err):
                        errors.append("\(name): \(LogRedactor.redact(err.localizedDescription))")
                    }
                }
            }
            guard !Task.isCancelled else { return }
            searchResults = merged
            isSearching = false
            if merged.isEmpty && !errors.isEmpty {
                statusMessage = "搜索失败：\(errors.first ?? "")"
            }
        }
    }

    public func importPluginFile(url: URL) async {
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }
        do {
            let code = try String(contentsOf: url, encoding: .utf8)
            let record = try await pluginManager.importPlugin(code: code, sourceURL: nil)
            statusMessage = "已导入音源插件：\(record.name)"
        } catch {
            statusMessage = "导入插件失败：\(LogRedactor.redact(error.localizedDescription))"
        }
    }

    public func importPluginURL(_ urlString: String) async {
        guard let url = URL(string: urlString.trimmingCharacters(in: .whitespacesAndNewlines)) else {
            statusMessage = "无效的插件订阅链接"
            return
        }
        do {
            let records = try await pluginManager.importFromURL(url)
            statusMessage = "已导入 \(records.count) 个音源插件"
        } catch {
            statusMessage = "URL 导入失败：\(LogRedactor.redact(error.localizedDescription))"
        }
    }

    public func importLocalAudio(urls: [URL]) async {
        var count = 0
        for url in urls {
            if (try? await localLibraryManager.importFile(url: url)) != nil {
                count += 1
            }
        }
        statusMessage = count > 0 ? "已导入 \(count) 首本地音频" : "未导入支持的音频文件"
    }

    public func importLocalFolder(url: URL) async {
        do {
            _ = try await localLibraryManager.importFolder(url: url)
            statusMessage = "已关联本地文件夹：\(url.lastPathComponent)"
        } catch {
            statusMessage = "关联文件夹失败：\(LogRedactor.redact(error.localizedDescription))"
        }
    }
}
