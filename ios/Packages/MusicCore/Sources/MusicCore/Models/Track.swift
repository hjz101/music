import Foundation

public enum SourceKind: String, Codable, Hashable, Sendable {
    case plugin
    case local
    case webdav
    case opensubsonic
}

public struct Track: Codable, Hashable, Identifiable, Sendable {
    public let id: String
    public let sourceId: String
    public let sourceKind: SourceKind
    public let platformCode: PlatformCode?
    public let title: String
    public let artist: String
    public let album: String?
    public let artworkURL: URL?
    public let duration: TimeInterval?
    public let rawPayload: [String: JSONValue]?

    public init(
        id: String,
        sourceId: String,
        sourceKind: SourceKind,
        platformCode: PlatformCode? = nil,
        title: String,
        artist: String,
        album: String? = nil,
        artworkURL: URL? = nil,
        duration: TimeInterval? = nil,
        rawPayload: [String: JSONValue]? = nil
    ) {
        self.id = id
        self.sourceId = sourceId
        self.sourceKind = sourceKind
        self.platformCode = platformCode
        self.title = title
        self.artist = artist
        self.album = album
        self.artworkURL = artworkURL
        self.duration = duration
        self.rawPayload = rawPayload
    }

    /// Canonical identifier used by LX / QT audio resolvers (`hash ?? songmid ?? id`).
    public var resolverSongId: String {
        if let hash = rawPayload?["hash"]?.stringValue, !hash.isEmpty {
            return hash
        }
        if let songmid = rawPayload?["songmid"]?.stringValue, !songmid.isEmpty {
            return songmid
        }
        return id
    }

    /// Strips ephemeral or credential-bearing artwork URLs (e.g. OpenSubsonic salted `t`/`s` tokens) before writing to SwiftData.
    public func sanitizedForPersistence() -> Track {
        guard let artworkURL else { return self }
        if artworkURL.user != nil || artworkURL.password != nil {
            return Track(
                id: id,
                sourceId: sourceId,
                sourceKind: sourceKind,
                platformCode: platformCode,
                title: title,
                artist: artist,
                album: album,
                artworkURL: nil,
                duration: duration,
                rawPayload: rawPayload
            )
        }
        if let queryItems = URLComponents(url: artworkURL, resolvingAgainstBaseURL: false)?.queryItems {
            let sensitiveKeys: Set<String> = ["t", "s", "p", "token", "key", "apikey", "api_key", "vkey", "sign", "mask", "password", "passwd"]
            if queryItems.contains(where: { sensitiveKeys.contains($0.name.lowercased()) }) {
                return Track(
                    id: id,
                    sourceId: sourceId,
                    sourceKind: sourceKind,
                    platformCode: platformCode,
                    title: title,
                    artist: artist,
                    album: album,
                    artworkURL: nil,
                    duration: duration,
                    rawPayload: rawPayload
                )
            }
        }
        return self
    }
}
