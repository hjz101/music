import Foundation
import SwiftData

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
public final class UserPlaylistRecord {
    @Attribute(.unique) public var playlistId: String
    public var name: String
    public var tracksJSON: Data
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
        (try? JSONDecoder().decode([Track].self, from: tracksJSON)) ?? []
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
        try? JSONDecoder().decode(Track.self, from: trackJSON)
    }
}
