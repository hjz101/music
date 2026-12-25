import Foundation

public struct SourceCapabilities: OptionSet, Sendable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }

    public static let search = SourceCapabilities(rawValue: 1 << 0)
    public static let resolveMedia = SourceCapabilities(rawValue: 1 << 1)
    public static let lyric = SourceCapabilities(rawValue: 1 << 2)
    public static let importSheet = SourceCapabilities(rawValue: 1 << 3)
    public static let browse = SourceCapabilities(rawValue: 1 << 4)
    public static let sheetDetail = SourceCapabilities(rawValue: 1 << 5)
    public static let topList = SourceCapabilities(rawValue: 1 << 6)
    public static let recommendSheets = SourceCapabilities(rawValue: 1 << 7)
}

public enum SearchType: String, Codable, Sendable {
    case music
    case sheet
}

public struct SearchPage: Equatable, Sendable {
    public let tracks: [Track]
    public let isEnd: Bool

    public init(tracks: [Track], isEnd: Bool) {
        self.tracks = tracks
        self.isEnd = isEnd
    }
}

public struct RemotePlaylist: Codable, Hashable, Identifiable, Sendable {
    public let id: String
    public let sourceId: String
    public let platformCode: PlatformCode?
    public let title: String
    public let artist: String?
    public let artworkURL: URL?
    public let playCount: Int?
    public let worksNum: Int?
    public let description: String?
    public let rawPayload: [String: JSONValue]?

    public init(
        id: String,
        sourceId: String,
        platformCode: PlatformCode? = nil,
        title: String,
        artist: String? = nil,
        artworkURL: URL? = nil,
        playCount: Int? = nil,
        worksNum: Int? = nil,
        description: String? = nil,
        rawPayload: [String: JSONValue]? = nil
    ) {
        self.id = id
        self.sourceId = sourceId
        self.platformCode = platformCode
        self.title = title
        self.artist = artist
        self.artworkURL = artworkURL
        self.playCount = playCount
        self.worksNum = worksNum
        self.description = description
        self.rawPayload = rawPayload
    }
}

public struct PlaylistSearchPage: Equatable, Sendable {
    public let playlists: [RemotePlaylist]
    public let isEnd: Bool

    public init(playlists: [RemotePlaylist], isEnd: Bool) {
        self.playlists = playlists
        self.isEnd = isEnd
    }
}

public struct PlaylistDetailPage: Equatable, Sendable {
    public let playlist: RemotePlaylist?
    public let tracks: [Track]
    public let isEnd: Bool

    public init(playlist: RemotePlaylist? = nil, tracks: [Track], isEnd: Bool) {
        self.playlist = playlist
        self.tracks = tracks
        self.isEnd = isEnd
    }
}

public struct ImportedPlaylist: Equatable, Sendable {
    public let title: String
    public let tracks: [Track]

    public init(title: String, tracks: [Track]) {
        self.title = title
        self.tracks = tracks
    }
}

public struct TopListSummary: Codable, Hashable, Identifiable, Sendable {
    public let id: String
    public let sourceId: String
    public let title: String
    public let description: String?
    public let artworkURL: URL?
    public let rawPayload: [String: JSONValue]?

    public init(
        id: String,
        sourceId: String,
        title: String,
        description: String? = nil,
        artworkURL: URL? = nil,
        rawPayload: [String: JSONValue]? = nil
    ) {
        self.id = id
        self.sourceId = sourceId
        self.title = title
        self.description = description
        self.artworkURL = artworkURL
        self.rawPayload = rawPayload
    }
}

public struct TopListGroup: Equatable, Identifiable, Sendable {
    public let id: String
    public let title: String
    public let lists: [TopListSummary]

    public init(id: String? = nil, title: String, lists: [TopListSummary]) {
        self.id = id ?? title
        self.title = title
        self.lists = lists
    }
}

public struct LyricPayload: Equatable, Sendable {
    public let rawLyric: String
    public let translation: String?

    public init(rawLyric: String, translation: String? = nil) {
        self.rawLyric = rawLyric
        self.translation = translation
    }
}

public enum BrowseItem: Equatable, Hashable, Identifiable, Sendable {
    case directory(id: String, name: String, path: String)
    case track(Track)
    case playlist(RemotePlaylist)

    public var id: String {
        switch self {
        case .directory(let id, _, _): return "dir::\(id)"
        case .track(let track): return "track::\(track.sourceId)::\(track.id)"
        case .playlist(let pl): return "playlist::\(pl.sourceId)::\(pl.id)"
        }
    }
}

public enum RemoteSourceKind: String, Codable, CaseIterable, Sendable {
    case webdav
    case opensubsonic
    case jellyfin
    case emby
    case plex
    case smb
    case openlist

    public var displayName: String {
        switch self {
        case .webdav: return "WebDAV"
        case .opensubsonic: return "OpenSubsonic"
        case .jellyfin: return "Jellyfin"
        case .emby: return "Emby"
        case .plex: return "Plex"
        case .smb: return "SMB / NAS"
        case .openlist: return "OpenList / AList"
        }
    }
}

public struct RemoteSourceConfig: Codable, Hashable, Identifiable, Sendable {
    public let id: String
    public let name: String
    public let kind: RemoteSourceKind
    public let baseURL: URL
    public let basePath: String
    public let username: String

    public init(
        id: String,
        name: String,
        kind: RemoteSourceKind,
        baseURL: URL,
        basePath: String = "/",
        username: String = ""
    ) {
        self.id = id
        self.name = name
        self.kind = kind
        self.baseURL = baseURL
        self.basePath = basePath
        self.username = username
    }
}

public protocol MusicSourceProvider: Sendable {
    var sourceId: String { get }
    var displayName: String { get }
    var capabilities: SourceCapabilities { get }

    func search(query: String, page: Int, type: SearchType) async throws -> SearchPage
    func resolveMedia(track: Track, quality: AudioQuality) async throws -> ResolvedMediaSource
    func fetchLyric(track: Track) async throws -> LyricPayload?

    func searchSheets(query: String, page: Int) async throws -> PlaylistSearchPage
    func fetchPlaylistDetail(sheet: RemotePlaylist, page: Int) async throws -> PlaylistDetailPage
    func importPlaylist(urlOrText: String) async throws -> ImportedPlaylist?
    func browse(path: String?) async throws -> [BrowseItem]
    func fetchTopLists() async throws -> [TopListGroup]
    func fetchTopListDetail(list: TopListSummary, page: Int) async throws -> PlaylistDetailPage
    func fetchRecommendSheets(tag: String?, page: Int) async throws -> PlaylistSearchPage
}

public extension MusicSourceProvider {
    func searchSheets(query: String, page: Int) async throws -> PlaylistSearchPage {
        throw PluginError.unsupportedCapability
    }

    func fetchPlaylistDetail(sheet: RemotePlaylist, page: Int) async throws -> PlaylistDetailPage {
        throw PluginError.unsupportedCapability
    }

    func importPlaylist(urlOrText: String) async throws -> ImportedPlaylist? {
        throw PluginError.unsupportedCapability
    }

    func browse(path: String?) async throws -> [BrowseItem] {
        throw PluginError.unsupportedCapability
    }

    func fetchTopLists() async throws -> [TopListGroup] {
        throw PluginError.unsupportedCapability
    }

    func fetchTopListDetail(list: TopListSummary, page: Int) async throws -> PlaylistDetailPage {
        throw PluginError.unsupportedCapability
    }

    func fetchRecommendSheets(tag: String?, page: Int) async throws -> PlaylistSearchPage {
        throw PluginError.unsupportedCapability
    }
}

public protocol MediaURLResolver: Sendable {
    var resolverId: String { get }
    var displayName: String { get }
    var supportedQualitiesByPlatform: [PlatformCode: [AudioQuality]] { get }

    func resolveURL(platform: PlatformCode, track: Track, quality: AudioQuality) async throws -> ResolvedMediaSource
}
