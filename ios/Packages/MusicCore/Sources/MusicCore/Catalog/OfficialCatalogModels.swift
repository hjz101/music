import Foundation

public enum OfficialCatalogError: Error, LocalizedError, Equatable, Sendable {
    case invalidURL
    case httpError(statusCode: Int, platform: PlatformCode)
    case invalidResponse(platform: PlatformCode)
    case emptyResult(platform: PlatformCode)
    case platformRequiresPluginFallback(PlatformCode)

    public var errorDescription: String? {
        switch self {
        case .invalidURL:
            return "官方接口地址无效"
        case .httpError(let code, let platform):
            return "\(platform.displayName)官方接口返回 HTTP \(code)"
        case .invalidResponse(let platform):
            return "\(platform.displayName)官方接口数据解析失败"
        case .emptyResult(let platform):
            return "\(platform.displayName)官方接口未返回数据"
        case .platformRequiresPluginFallback(let platform):
            return "\(platform.displayName)官方接口受限，自动回退至插件数据源"
        }
    }
}

public struct OfficialAlbumSummary: Codable, Hashable, Identifiable, Sendable {
    public let id: String
    public let sourceId: String
    public let platformCode: PlatformCode
    public let title: String
    public let artist: String
    public let artworkURL: URL?
    public let releaseDate: String?
    public let trackCount: Int?
    public let rawPayload: [String: JSONValue]?

    public init(
        id: String,
        sourceId: String,
        platformCode: PlatformCode,
        title: String,
        artist: String,
        artworkURL: URL? = nil,
        releaseDate: String? = nil,
        trackCount: Int? = nil,
        rawPayload: [String: JSONValue]? = nil
    ) {
        self.id = id
        self.sourceId = sourceId
        self.platformCode = platformCode
        self.title = title
        self.artist = artist
        self.artworkURL = artworkURL
        self.releaseDate = releaseDate
        self.trackCount = trackCount
        self.rawPayload = rawPayload
    }
}
