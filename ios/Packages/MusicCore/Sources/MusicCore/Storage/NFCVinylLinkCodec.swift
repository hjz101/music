import Foundation

/// Entity kind encoded inside an NFC vinyl tag URI (`xinran://nfc?kind=track|playlist&id=...&title=...`).
public enum NFCVinylKind: String, Codable, Hashable, CaseIterable, Sendable {
    case track
    case playlist

    public var displayName: String {
        switch self {
        case .track: return "单曲"
        case .playlist: return "歌单"
        }
    }
}

/// Structured payload stored on a physical NFC vinyl tag or printable QR vinyl card.
public struct NFCVinylPayload: Codable, Hashable, Sendable {
    public let kind: NFCVinylKind
    public let id: String
    public let title: String?
    public let artist: String?
    public let sourceId: String?

    public init(
        kind: NFCVinylKind,
        id: String,
        title: String? = nil,
        artist: String? = nil,
        sourceId: String? = nil
    ) {
        self.kind = kind
        self.id = id
        self.title = title
        self.artist = artist
        self.sourceId = sourceId
    }

    public func matchingTrack(in tracks: [Track]) -> Track? {
        guard kind == .track else { return nil }
        let candidates = tracks.filter { $0.id == id }
        if let exact = candidates.first(where: { $0.sourceId == sourceId }) { return exact }
        // Early cards omitted the source or stored only its first 32 characters.
        let legacy = candidates.filter { track in
            guard let sourceId else { return true }
            return sourceId.count == NFCVinylLinkCodec.maxSecondaryFieldLength && track.sourceId.hasPrefix(sourceId)
        }
        guard let first = legacy.first, legacy.allSatisfy({ $0.sourceId == first.sourceId }) else { return nil }
        return first
    }

    public var identityOnly: Self {
        Self(kind: kind, id: id, sourceId: sourceId)
    }
}

public enum NFCVinylCodecError: Error, Equatable, LocalizedError, Sendable {
    case emptyIdentifier
    case invalidURL
    case unsupportedScheme(String)
    case unsupportedHost(String)
    case missingKind
    case unsupportedKind(String)
    case missingIdentifier
    case payloadTooLarge(Int)

    public var errorDescription: String? {
        switch self {
        case .emptyIdentifier:
            return "曲目或歌单 ID 不能为空。"
        case .invalidURL:
            return "无效的黑胶标签链接格式。"
        case .unsupportedScheme(let scheme):
            return "不支持的链接协议：\(scheme)（仅支持 xinran://）。"
        case .unsupportedHost(let host):
            return "不支持的链接路径：\(host)（期望 nfc）。"
        case .missingKind:
            return "链接缺少 kind 参数（track 或 playlist）。"
        case .unsupportedKind(let kind):
            return "不支持的黑胶标签类型：\(kind)。"
        case .missingIdentifier:
            return "链接缺少 id 参数。"
        case .payloadTooLarge(let bytes):
            return "标签内容过长（\(bytes) 字节），超出 NFC URI 承载上限。"
        }
    }
}

/// Deterministic URI codec for NFC vinyl tags and QR vinyl cards.
/// Format: `xinran://nfc?kind=track|playlist&id=<id>&title=<title>[&artist=<artist>][&sourceId=<sourceId>]`
public enum NFCVinylLinkCodec: Sendable {
    public static let scheme = "xinran"
    public static let host = "nfc"
    public static let maxTitleLength = 48
    public static let maxSecondaryFieldLength = 32
    public static let maxEncodedBytes = 1024

    public static func payload(for track: Track) -> NFCVinylPayload {
        NFCVinylPayload(
            kind: .track,
            id: track.id,
            title: track.title,
            artist: track.artist,
            sourceId: track.sourceId
        )
    }

    public static func payload(forPlaylistId id: String, name: String) -> NFCVinylPayload {
        NFCVinylPayload(
            kind: .playlist,
            id: id,
            title: name,
            artist: nil,
            sourceId: nil
        )
    }

    public static func isNFCVinylURL(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == scheme,
              url.host?.lowercased() == host else {
            return false
        }
        return true
    }

    public static func encode(_ payload: NFCVinylPayload) throws -> URL {
        let trimmedId = payload.id.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedId.isEmpty else {
            throw NFCVinylCodecError.emptyIdentifier
        }

        var items: [URLQueryItem] = [
            URLQueryItem(name: "kind", value: payload.kind.rawValue),
            URLQueryItem(name: "id", value: trimmedId)
        ]

        if let title = normalizedOptional(payload.title, maxLength: maxTitleLength) {
            items.append(URLQueryItem(name: "title", value: title))
        }
        if let artist = normalizedOptional(payload.artist, maxLength: maxSecondaryFieldLength) {
            items.append(URLQueryItem(name: "artist", value: artist))
        }
        if let sourceId = normalizedOptional(payload.sourceId, maxLength: nil) {
            items.append(URLQueryItem(name: "sourceId", value: sourceId))
        }

        var components = URLComponents()
        components.scheme = scheme
        components.host = host
        components.queryItems = items

        guard let url = components.url else {
            throw NFCVinylCodecError.invalidURL
        }
        let byteCount = url.absoluteString.utf8.count
        if byteCount > maxEncodedBytes {
            if payload.title != nil || payload.artist != nil { return try encode(payload.identityOnly) }
            throw NFCVinylCodecError.payloadTooLarge(byteCount)
        }
        return url
    }

    public static func encodeString(_ payload: NFCVinylPayload) throws -> String {
        try encode(payload).absoluteString
    }

    public static func decode(_ rawString: String) throws -> NFCVinylPayload {
        let trimmed = rawString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let url = URL(string: trimmed) else {
            throw NFCVinylCodecError.invalidURL
        }
        return try decode(url)
    }

    public static func decode(_ url: URL) throws -> NFCVinylPayload {
        let byteCount = url.absoluteString.utf8.count
        if byteCount > maxEncodedBytes * 2 {
            throw NFCVinylCodecError.payloadTooLarge(byteCount)
        }

        guard let rawScheme = url.scheme, !rawScheme.isEmpty else {
            throw NFCVinylCodecError.invalidURL
        }
        guard rawScheme.lowercased() == scheme else {
            throw NFCVinylCodecError.unsupportedScheme(rawScheme)
        }

        let rawHost = url.host ?? ""
        guard rawHost.lowercased() == host else {
            throw NFCVinylCodecError.unsupportedHost(rawHost)
        }

        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let queryItems = components.queryItems else {
            throw NFCVinylCodecError.missingKind
        }

        var lookup: [String: String] = [:]
        for item in queryItems {
            let key = item.name.lowercased()
            if lookup[key] == nil, let value = item.value {
                lookup[key] = value
            }
        }

        guard let rawKind = lookup["kind"]?.trimmingCharacters(in: .whitespacesAndNewlines),
              !rawKind.isEmpty else {
            throw NFCVinylCodecError.missingKind
        }
        guard let kind = NFCVinylKind(rawValue: rawKind.lowercased()) else {
            throw NFCVinylCodecError.unsupportedKind(rawKind)
        }

        guard let rawId = lookup["id"]?.trimmingCharacters(in: .whitespacesAndNewlines),
              !rawId.isEmpty else {
            throw NFCVinylCodecError.missingIdentifier
        }

        let title = normalizedOptional(lookup["title"], maxLength: nil)
        let artist = normalizedOptional(lookup["artist"], maxLength: nil)
        let sourceId = normalizedOptional(lookup["sourceid"], maxLength: nil)

        return NFCVinylPayload(
            kind: kind,
            id: rawId,
            title: title,
            artist: artist,
            sourceId: sourceId
        )
    }

    private static func normalizedOptional(_ raw: String?, maxLength: Int?) -> String? {
        guard let raw else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if let maxLength, trimmed.count > maxLength {
            return String(trimmed.prefix(maxLength))
        }
        return trimmed
    }
}
