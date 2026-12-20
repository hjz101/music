import Foundation

public enum SourceKind: String, Codable, Hashable, Sendable {
    case plugin
    case local
    case webdav
    case opensubsonic
    case jellyfin
    case plex
    case podcast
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

    /// Strips ephemeral or credential-bearing artwork URLs and sensitive `rawPayload` fields before persistence or export.
    public func sanitizedForPersistence() -> Track {
        let safeArtwork: URL? = {
            guard let artworkURL else { return nil }
            return Self.isSensitiveURL(artworkURL) ? nil : artworkURL
        }()
        let safePayload: [String: JSONValue]? = rawPayload.flatMap { dict in
            let cleaned = Self.sanitizePayloadObject(dict)
            return cleaned.isEmpty ? nil : cleaned
        }
        return Track(
            id: id,
            sourceId: sourceId,
            sourceKind: sourceKind,
            platformCode: platformCode,
            title: title,
            artist: artist,
            album: album,
            artworkURL: safeArtwork,
            duration: duration,
            rawPayload: safePayload
        )
    }

    private static let sensitiveFieldKeys: Set<String> = [
        "t", "s", "p", "token", "access_token", "refresh_token",
        "key", "apikey", "api_key", "vkey", "sign", "mask",
        "password", "passwd", "secret", "cookie", "cookies",
        "authorization", "auth", "headers", "url", "playurl", "mediaurl", "qualities"
    ]

    private static func isSensitiveURL(_ url: URL) -> Bool {
        if url.user != nil || url.password != nil {
            return true
        }
        if LogRedactor.redact(url.absoluteString) != url.absoluteString {
            return true
        }
        if let queryItems = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems {
            let sensitiveQueryKeys: Set<String> = ["t", "s", "p", "token", "key", "apikey", "api_key", "vkey", "sign", "mask", "password", "passwd"]
            if queryItems.contains(where: { sensitiveQueryKeys.contains($0.name.lowercased()) }) {
                return true
            }
        }
        return false
    }

    private static func sanitizePayloadObject(_ dict: [String: JSONValue]) -> [String: JSONValue] {
        var out: [String: JSONValue] = [:]
        for (key, value) in dict {
            let lower = key.lowercased()
            if sensitiveFieldKeys.contains(lower) {
                continue
            }
            if let sanitized = sanitizePayloadValue(value) {
                out[key] = sanitized
            }
        }
        return out
    }

    private static func sanitizePayloadValue(_ value: JSONValue) -> JSONValue? {
        switch value {
        case .string(let str):
            if let url = URL(string: str),
               let scheme = url.scheme?.lowercased(),
               (scheme == "http" || scheme == "https" || scheme == "dav" || scheme == "davs"),
               isSensitiveURL(url) {
                return nil
            }
            if LogRedactor.redact(str) != str {
                return nil
            }
            return .string(str)
        case .object(let obj):
            let cleaned = sanitizePayloadObject(obj)
            return cleaned.isEmpty ? nil : .object(cleaned)
        case .array(let arr):
            let cleaned = arr.compactMap { sanitizePayloadValue($0) }
            return .array(cleaned)
        default:
            return value
        }
    }
}
