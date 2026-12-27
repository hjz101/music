import Foundation
import SwiftData

extension ModelContext {
    /// On macOS 26 a rollback can clear hasChanges while a retained model still exposes
    /// the edited Data. Rehydrate changed track payloads from the committed store first.
    func rollbackTrackChanges() {
        processPendingChanges()
        let reader = ModelContext(container)
        func saved<T: PersistentModel>(_ record: T) -> T? {
            let id = record.persistentModelID
            return try? reader.fetch(FetchDescriptor<T>(predicate: #Predicate { $0.persistentModelID == id })).first
        }

        let inserted = Set(insertedModelsArray.map(\.persistentModelID))
        for record in changedModelsArray where !record.isDeleted && !inserted.contains(record.persistentModelID) {
            switch record {
            case let row as UserPlaylistRecord:
                if let original = saved(row) {
                    row.name = original.name
                    row.tracksJSON = original.tracksJSON
                    row.updatedAt = original.updatedAt
                }
            case let row as FavoriteTrackRecord:
                if let original = saved(row) { row.trackJSON = original.trackJSON }
            case let row as DownloadedTrackRecord:
                if let original = saved(row) { row.trackJSON = original.trackJSON }
            case let row as PlayHistoryRecord:
                if let original = saved(row) {
                    row.trackJSON = original.trackJSON
                    row.playedAt = original.playedAt
                    row.playCount = original.playCount
                    row.totalListenSeconds = original.totalListenSeconds
                }
            case let row as DailyListenRecord:
                if let original = saved(row) {
                    row.trackJSON = original.trackJSON
                    row.playCount = original.playCount
                    row.listenSeconds = original.listenSeconds
                }
            default: break
            }
        }
        rollback()
    }
}

@Model
public final class InstalledPluginRecord {
    @Attribute(.unique) public var pluginId: String
    public var name: String
    public var version: String
    public var author: String?
    public var pluginDescription: String?
    public var protocolKindRaw: String
    public var platformName: String?
    public var sourceURLString: String?
    public var isEnabled: Bool
    public var resolverPriority: Int
    public var userVariablesSpecJSON: String
    public var supportedPlatformsJSON: String
    public var installedAt: Date

    public init(
        pluginId: String,
        name: String,
        version: String,
        author: String? = nil,
        pluginDescription: String? = nil,
        protocolKind: PluginProtocolKind,
        platformName: String? = nil,
        sourceURLString: String? = nil,
        isEnabled: Bool = true,
        resolverPriority: Int = 0,
        userVariablesSpecJSON: String = "[]",
        supportedPlatformsJSON: String = "{}",
        installedAt: Date = Date()
    ) {
        self.pluginId = pluginId
        self.name = name
        self.version = version
        self.author = author
        self.pluginDescription = pluginDescription
        self.protocolKindRaw = protocolKind.rawValue
        self.platformName = platformName
        self.sourceURLString = sourceURLString
        self.isEnabled = isEnabled
        self.resolverPriority = resolverPriority
        self.userVariablesSpecJSON = userVariablesSpecJSON
        self.supportedPlatformsJSON = supportedPlatformsJSON
        self.installedAt = installedAt
    }

    public var protocolKind: PluginProtocolKind {
        PluginProtocolKind(rawValue: protocolKindRaw) ?? .musicFree
    }

    public func decodedUserVariableSpecs() -> [PluginUserVariableSpec] {
        guard let data = userVariablesSpecJSON.data(using: .utf8),
              let specs = try? JSONDecoder().decode([PluginUserVariableSpec].self, from: data) else {
            return []
        }
        return specs
    }

    public func decodedSupportedPlatforms() -> [String] {
        guard let data = supportedPlatformsJSON.data(using: .utf8),
              let map = try? JSONDecoder().decode([String: [String]].self, from: data) else {
            return []
        }
        return map.keys.sorted()
    }

    public func decodedSupportedQualitiesByPlatform() -> [PlatformCode: [AudioQuality]] {
        guard let data = supportedPlatformsJSON.data(using: .utf8),
              let map = try? JSONDecoder().decode([String: [String]].self, from: data) else {
            return [:]
        }
        var result: [PlatformCode: [AudioQuality]] = [:]
        for (rawPlatform, rawQualities) in map {
            let platform = PlatformCode.normalize(rawPlatform)
            let parsed = rawQualities.compactMap { AudioQuality(rawValue: $0.lowercased()) }
            let merged = Set(result[platform] ?? []).union(parsed)
            result[platform] = Array(merged).sorted()
        }
        return result
    }
}

@Model
public final class PluginSubscriptionRecord {
    @Attribute(.unique) public var urlString: String
    public var name: String
    public var pluginCount: Int
    public var lastUpdatedAt: Date

    public init(urlString: String, name: String, pluginCount: Int = 0, lastUpdatedAt: Date = Date()) {
        self.urlString = urlString
        self.name = name
        self.pluginCount = pluginCount
        self.lastUpdatedAt = lastUpdatedAt
    }
}

@Model
public final class FavoriteTrackRecord {
    @Attribute(.unique) public var trackKey: String
    public var trackJSON: Data
    public var addedAt: Date

    public init(trackKey: String, trackJSON: Data, addedAt: Date = Date()) {
        self.trackKey = trackKey
        self.trackJSON = trackJSON
        self.addedAt = addedAt
    }

    public func decodedTrack() -> Track? {
        try? JSONDecoder().decode(Track.self, from: trackJSON)
    }
}

@Model
public final class PlayHistoryRecord {
    @Attribute(.unique) public var trackKey: String
    public var trackJSON: Data
    public var playedAt: Date
    public var playCount: Int
    public var totalListenSeconds: TimeInterval = 0

    public init(
        trackKey: String,
        trackJSON: Data,
        playedAt: Date = Date(),
        playCount: Int = 1,
        totalListenSeconds: TimeInterval = 0
    ) {
        self.trackKey = trackKey
        self.trackJSON = trackJSON
        self.playedAt = playedAt
        self.playCount = playCount
        self.totalListenSeconds = totalListenSeconds
    }

    public func decodedTrack() -> Track? {
        try? JSONDecoder().decode(Track.self, from: trackJSON)
    }
}

@Model
public final class DailyListenRecord {
    @Attribute(.unique) public var bucketKey: String
    public var dayStart: Date
    public var trackKey: String
    public var trackJSON: Data
    public var playCount: Int
    public var listenSeconds: TimeInterval

    public init(
        bucketKey: String,
        dayStart: Date,
        trackKey: String,
        trackJSON: Data,
        playCount: Int = 1,
        listenSeconds: TimeInterval = 0
    ) {
        self.bucketKey = bucketKey
        self.dayStart = dayStart
        self.trackKey = trackKey
        self.trackJSON = trackJSON
        self.playCount = playCount
        self.listenSeconds = listenSeconds
    }

    public func decodedTrack() -> Track? {
        try? JSONDecoder().decode(Track.self, from: trackJSON)
    }
}

@Model
public final class UserPlaylistRecord {
    @Attribute(.unique) public var playlistId: String
    public var name: String
    public var tracksJSON: Data
    @Transient private var decoded: (data: Data, tracks: [Track])?
    public var createdAt: Date
    public var updatedAt: Date

    public init(
        playlistId: String = UUID().uuidString,
        name: String,
        tracksJSON: Data = Data("[]".utf8),
        createdAt: Date = Date(),
        updatedAt: Date = Date()
    ) {
        self.playlistId = playlistId
        self.name = name
        self.tracksJSON = tracksJSON
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    public func decodedTracks() -> [Track] {
        // Key by the payload itself so edits and SwiftData rollbacks both invalidate the cached value.
        (try? checkedTracks()) ?? []
    }

    func checkedTracks() throws -> [Track] {
        let data = tracksJSON
        if let decoded, decoded.data == data { return decoded.tracks }
        let tracks = try JSONDecoder().decode([Track].self, from: data)
        decoded = (data, tracks)
        return tracks
    }
}

@Model
public final class PlaybackStateRecord {
    @Attribute(.unique) public var key: String
    public var snapshotJSON: Data
    public var updatedAt: Date

    public init(key: String = "default", snapshotJSON: Data, updatedAt: Date = Date()) {
        self.key = key
        self.snapshotJSON = snapshotJSON
        self.updatedAt = updatedAt
    }
}

@Model
public final class DownloadedTrackRecord {
    @Attribute(.unique) public var trackKey: String
    public var trackJSON: Data
    @Transient private var decoded: (data: Data, track: Track?)?
    public var fileName: String
    public var qualityRaw: String
    public var byteSize: Int64
    public var downloadedAt: Date

    public init(
        trackKey: String,
        trackJSON: Data,
        fileName: String,
        quality: AudioQuality,
        byteSize: Int64,
        downloadedAt: Date = Date()
    ) {
        self.trackKey = trackKey
        self.trackJSON = trackJSON
        self.fileName = fileName
        self.qualityRaw = quality.rawValue
        self.byteSize = byteSize
        self.downloadedAt = downloadedAt
    }

    public var quality: AudioQuality {
        AudioQuality(rawValue: qualityRaw) ?? .q320k
    }

    public func decodedTrack() -> Track? {
        let data = trackJSON
        if let decoded, decoded.data == data { return decoded.track }
        let track = try? JSONDecoder().decode(Track.self, from: data)
        decoded = (data, track)
        return track
    }
}

@Model
public final class LocalTrackRecord {
    @Attribute(.unique) public var trackId: String
    public var bookmarkData: Data
    public var title: String
    public var artist: String
    public var album: String?
    public var duration: TimeInterval?
    public var artworkFileName: String?
    public var addedAt: Date

    public init(
        trackId: String = UUID().uuidString,
        bookmarkData: Data,
        title: String,
        artist: String,
        album: String? = nil,
        duration: TimeInterval? = nil,
        artworkFileName: String? = nil,
        addedAt: Date = Date()
    ) {
        self.trackId = trackId
        self.bookmarkData = bookmarkData
        self.title = title
        self.artist = artist
        self.album = album
        self.duration = duration
        self.artworkFileName = artworkFileName
        self.addedAt = addedAt
    }
}

@Model
public final class LocalFolderRecord {
    @Attribute(.unique) public var folderId: String
    public var name: String
    public var bookmarkData: Data
    public var lastScannedAt: Date

    public init(
        folderId: String = UUID().uuidString,
        name: String,
        bookmarkData: Data,
        lastScannedAt: Date = Date()
    ) {
        self.folderId = folderId
        self.name = name
        self.bookmarkData = bookmarkData
        self.lastScannedAt = lastScannedAt
    }
}

@Model
public final class RemoteSourceRecord {
    @Attribute(.unique) public var sourceId: String
    public var name: String
    public var kindRaw: String
    public var baseURLString: String
    public var basePath: String
    public var username: String
    public var createdAt: Date

    public init(
        sourceId: String = UUID().uuidString,
        name: String,
        kind: RemoteSourceKind,
        baseURLString: String,
        basePath: String = "/",
        username: String = "",
        createdAt: Date = Date()
    ) {
        self.sourceId = sourceId
        self.name = name
        self.kindRaw = kind.rawValue
        self.baseURLString = baseURLString
        self.basePath = basePath
        self.username = username
        self.createdAt = createdAt
    }

    public var kind: RemoteSourceKind {
        RemoteSourceKind(rawValue: kindRaw) ?? .webdav
    }

    public func toConfig() -> RemoteSourceConfig? {
        guard let url = URL(string: baseURLString) else { return nil }
        return RemoteSourceConfig(
            id: sourceId,
            name: name,
            kind: kind,
            baseURL: url,
            basePath: basePath,
            username: username
        )
    }
}
