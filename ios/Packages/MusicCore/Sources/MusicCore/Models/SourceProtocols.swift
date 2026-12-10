import Foundation

public struct SourceCapabilities: OptionSet, Sendable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }

    public static let search = SourceCapabilities(rawValue: 1 << 0)
    public static let resolveMedia = SourceCapabilities(rawValue: 1 << 1)
    public static let lyric = SourceCapabilities(rawValue: 1 << 2)
    public static let importSheet = SourceCapabilities(rawValue: 1 << 3)
    public static let browse = SourceCapabilities(rawValue: 1 << 4)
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

public struct LyricPayload: Equatable, Sendable {
    public let rawLyric: String
    public let translation: String?

    public init(rawLyric: String, translation: String? = nil) {
        self.rawLyric = rawLyric
        self.translation = translation
    }
}

public protocol MusicSourceProvider: Sendable {
    var sourceId: String { get }
    var displayName: String { get }
    var capabilities: SourceCapabilities { get }

    func search(query: String, page: Int, type: SearchType) async throws -> SearchPage
    func resolveMedia(track: Track, quality: AudioQuality) async throws -> ResolvedMediaSource
    func fetchLyric(track: Track) async throws -> LyricPayload?
}

public protocol MediaURLResolver: Sendable {
    var resolverId: String { get }
    var displayName: String { get }
    var supportedQualitiesByPlatform: [PlatformCode: [AudioQuality]] { get }

    func resolveURL(platform: PlatformCode, track: Track, quality: AudioQuality) async throws -> ResolvedMediaSource
}
