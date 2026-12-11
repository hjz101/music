import Foundation

public struct BackupPlaylist: Codable, Equatable, Sendable {
    public let name: String
    public let tracks: [Track]

    public init(name: String, tracks: [Track]) {
        self.name = name
        self.tracks = tracks
    }
}

public struct BackupRemoteSource: Codable, Equatable, Sendable {
    public let name: String
    public let kind: RemoteSourceKind
    public let baseURLString: String
    public let basePath: String
    public let username: String

    public init(
        name: String,
        kind: RemoteSourceKind,
        baseURLString: String,
        basePath: String,
        username: String
    ) {
        self.name = name
        self.kind = kind
        self.baseURLString = baseURLString
        self.basePath = basePath
        self.username = username
    }
}

public struct MusicBackupPayload: Codable, Equatable, Sendable {
    public static let currentSchemaVersion = 1

    public let schemaVersion: Int
    public let exportedAt: Date
    public let favorites: [Track]
    public let playlists: [BackupPlaylist]
    public let pluginSubscriptionURLs: [String]
    public let pluginSourceURLs: [String]
    public let remoteSources: [BackupRemoteSource]
    public let curation: TrackCurationBackup?

    public init(
        schemaVersion: Int = Self.currentSchemaVersion,
        exportedAt: Date = Date(),
        favorites: [Track],
        playlists: [BackupPlaylist],
        pluginSubscriptionURLs: [String],
        pluginSourceURLs: [String],
        remoteSources: [BackupRemoteSource],
        curation: TrackCurationBackup? = nil
    ) {
        self.schemaVersion = schemaVersion
        self.exportedAt = exportedAt
        self.favorites = favorites
        self.playlists = playlists
        self.pluginSubscriptionURLs = pluginSubscriptionURLs
        self.pluginSourceURLs = pluginSourceURLs
        self.remoteSources = remoteSources
        self.curation = curation
    }
}

public struct BackupImportSummary: Equatable, Sendable {
    public let favoritesAdded: Int
    public let playlistsAdded: Int
    public let subscriptionsAdded: Int
    public let remoteSourcesAdded: Int
    public let pluginSourceURLs: [String]
    public let curationMerge: TrackCurationMergeResult?

    public init(
        favoritesAdded: Int,
        playlistsAdded: Int,
        subscriptionsAdded: Int,
        remoteSourcesAdded: Int,
        pluginSourceURLs: [String],
        curationMerge: TrackCurationMergeResult? = nil
    ) {
        self.favoritesAdded = favoritesAdded
        self.playlistsAdded = playlistsAdded
        self.subscriptionsAdded = subscriptionsAdded
        self.remoteSourcesAdded = remoteSourcesAdded
        self.pluginSourceURLs = pluginSourceURLs
        self.curationMerge = curationMerge
    }
}

public enum BackupError: Error, LocalizedError, Equatable, Sendable {
    case unsupportedSchemaVersion(Int)
    case invalidPayload

    public var errorDescription: String? {
        switch self {
        case .unsupportedSchemaVersion(let v):
            return "不支持的备份文件版本（v\(v)）"
        case .invalidPayload:
            return "备份文件格式无效"
        }
    }
}

@MainActor
public enum LibraryBackupService {
    /// Exports library metadata and non-secret source configurations.
    /// Explicitly excludes Keychain passwords, plugin API keys (`userVariables`), local bookmarks, and inline JS code.
    public static func exportPayload(
        libraryStore: LibraryStore,
        pluginManager: PluginManager,
        remoteLibraryManager: RemoteLibraryManager,
        curationStore: TrackCurationStore? = nil
    ) -> MusicBackupPayload {
        let sanitizedFavorites = libraryStore.favorites.map(sanitizeTrackForBackup)
        let sanitizedPlaylists = libraryStore.playlists.map { record in
            BackupPlaylist(
                name: record.name,
                tracks: record.decodedTracks().map(sanitizeTrackForBackup)
            )
        }
        let subscriptionURLs = pluginManager.subscriptions
            .map(\.urlString)
            .filter(isSafeHTTPURLString)
        let pluginURLs = pluginManager.installedPlugins
            .compactMap(\.sourceURLString)
            .filter(isSafeHTTPURLString)
        let remoteConfigs: [BackupRemoteSource] = remoteLibraryManager.sources.compactMap { source in
            guard isSafeHTTPURLString(source.baseURLString),
                  LogRedactor.redact(source.basePath) == source.basePath else {
                return nil
            }
            return BackupRemoteSource(
                name: source.name,
                kind: source.kind,
                baseURLString: source.baseURLString,
                basePath: source.basePath,
                username: source.username
            )
        }

        let curationSnapshot = curationStore?.exportBackup()
        return MusicBackupPayload(
            schemaVersion: MusicBackupPayload.currentSchemaVersion,
            exportedAt: Date(),
            favorites: sanitizedFavorites,
            playlists: sanitizedPlaylists,
            pluginSubscriptionURLs: Array(Set(subscriptionURLs)).sorted(),
            pluginSourceURLs: Array(Set(pluginURLs)).sorted(),
            remoteSources: remoteConfigs,
            curation: (curationSnapshot?.isEmpty == false) ? curationSnapshot : nil
        )
    }

    public static func exportJSON(
        libraryStore: LibraryStore,
        pluginManager: PluginManager,
        remoteLibraryManager: RemoteLibraryManager,
        curationStore: TrackCurationStore? = nil
    ) throws -> Data {
        let payload = exportPayload(
            libraryStore: libraryStore,
            pluginManager: pluginManager,
            remoteLibraryManager: remoteLibraryManager,
            curationStore: curationStore
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(payload)
    }

    public static func inspectJSON(_ data: Data) throws -> MusicBackupPayload {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let payload: MusicBackupPayload
        do {
            payload = try decoder.decode(MusicBackupPayload.self, from: data)
        } catch {
            throw BackupError.invalidPayload
        }

        guard payload.schemaVersion == MusicBackupPayload.currentSchemaVersion else {
            throw BackupError.unsupportedSchemaVersion(payload.schemaVersion)
        }
        return payload
    }

    public static func importJSON(
        _ data: Data,
        libraryStore: LibraryStore,
        pluginManager: PluginManager,
        remoteLibraryManager: RemoteLibraryManager,
        curationStore: TrackCurationStore? = nil
    ) throws -> BackupImportSummary {
        let payload = try inspectJSON(data)

        var favoritesAdded = 0
        for track in payload.favorites.reversed() {
            if !libraryStore.isFavorite(track) {
                libraryStore.toggleFavorite(track)
                favoritesAdded += 1
            }
        }

        var playlistsAdded = 0
        var existingPlaylistSignatures: Set<String> = Set(libraryStore.playlists.map { record in
            let keys = record.decodedTracks().map { "\($0.sourceId)::\($0.id)" }.joined(separator: ",")
            return "\(record.name)|\(keys)"
        })
        for playlist in payload.playlists {
            let keys = playlist.tracks.map { "\($0.sourceId)::\($0.id)" }.joined(separator: ",")
            let sig = "\(playlist.name)|\(keys)"
            if existingPlaylistSignatures.insert(sig).inserted {
                libraryStore.importPlaylist(name: playlist.name, tracks: playlist.tracks)
                playlistsAdded += 1
            }
        }

        var subscriptionsAdded = 0
        var existingSubs = Set(pluginManager.subscriptions.map(\.urlString))
        for rawURL in payload.pluginSubscriptionURLs where isSafeHTTPURLString(rawURL) {
            if existingSubs.insert(rawURL).inserted, let url = URL(string: rawURL) {
                pluginManager.saveSubscriptionURL(url)
                subscriptionsAdded += 1
            }
        }

        var remoteSourcesAdded = 0
        var existingRemotes = Set(remoteLibraryManager.sources.map {
            "\($0.kindRaw)|\($0.baseURLString)|\($0.basePath)|\($0.username)"
        })
        for remote in payload.remoteSources {
            let sig = "\(remote.kind.rawValue)|\(remote.baseURLString)|\(remote.basePath)|\(remote.username)"
            guard isSafeHTTPURLString(remote.baseURLString),
                  WebDAVProvider.isSafePathString(remote.basePath),
                  LogRedactor.redact(remote.basePath) == remote.basePath,
                  !existingRemotes.contains(sig),
                  let baseURL = URL(string: remote.baseURLString),
                  WebDAVProvider.isSafePathString(baseURL.path) else { continue }
            if (try? remoteLibraryManager.addSource(
                name: remote.name,
                kind: remote.kind,
                baseURL: baseURL,
                basePath: remote.basePath,
                username: remote.username,
                password: ""
            )) != nil {
                existingRemotes.insert(sig)
                remoteSourcesAdded += 1
            }
        }

        let curationMerge: TrackCurationMergeResult?
        if let curationStore, let incoming = payload.curation {
            curationMerge = curationStore.mergeBackup(incoming)
        } else {
            curationMerge = nil
        }

        let safePluginURLs = payload.pluginSourceURLs.filter(isSafeHTTPURLString)
        return BackupImportSummary(
            favoritesAdded: favoritesAdded,
            playlistsAdded: playlistsAdded,
            subscriptionsAdded: subscriptionsAdded,
            remoteSourcesAdded: remoteSourcesAdded,
            pluginSourceURLs: safePluginURLs,
            curationMerge: curationMerge
        )
    }

    /// Strips device-specific sandbox `file://` artwork URLs so backups remain portable across app updates/devices.
    private static func sanitizeTrackForBackup(_ track: Track) -> Track {
        let base = track.sanitizedForPersistence()
        guard let artworkURL = base.artworkURL, artworkURL.isFileURL else {
            return base
        }
        return Track(
            id: base.id,
            sourceId: base.sourceId,
            sourceKind: base.sourceKind,
            platformCode: base.platformCode,
            title: base.title,
            artist: base.artist,
            album: base.album,
            artworkURL: nil,
            duration: base.duration,
            rawPayload: base.rawPayload
        )
    }

    private static func isSafeHTTPURLString(_ raw: String) -> Bool {
        guard let url = URL(string: raw),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              url.host?.isEmpty == false,
              url.user == nil,
              url.password == nil,
              LogRedactor.redact(raw) == raw else {
            return false
        }
        return true
    }
}
