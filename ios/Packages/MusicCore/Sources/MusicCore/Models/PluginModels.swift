import Foundation

public enum PluginProtocolKind: String, Codable, Hashable, Sendable {
    case musicFree
    case lxMusic
    case qtPlugin
    case cr3

    public var displayBadge: String {
        switch self {
        case .musicFree: return "MusicFree"
        case .lxMusic: return "LX"
        case .qtPlugin: return "QT"
        case .cr3: return "CR3"
        }
    }
}

public struct PluginUserVariableSpec: Codable, Hashable, Sendable {
    public let key: String
    public let name: String?
    public let hint: String?

    public init(key: String, name: String? = nil, hint: String? = nil) {
        self.key = key
        self.name = name
        self.hint = hint
    }
}

public struct PluginMetadata: Codable, Hashable, Sendable {
    public let id: String
    public let name: String
    public let version: String
    public let author: String?
    public let description: String?
    public let protocolKind: PluginProtocolKind
    public let platformName: String?
    public let userVariables: [PluginUserVariableSpec]
    public let supportedQualitiesByPlatform: [PlatformCode: [AudioQuality]]

    public init(
        id: String,
        name: String,
        version: String,
        author: String? = nil,
        description: String? = nil,
        protocolKind: PluginProtocolKind,
        platformName: String? = nil,
        userVariables: [PluginUserVariableSpec] = [],
        supportedQualitiesByPlatform: [PlatformCode: [AudioQuality]] = [:]
    ) {
        self.id = id
        self.name = name
        self.version = version
        self.author = author
        self.description = description
        self.protocolKind = protocolKind
        self.platformName = platformName
        self.userVariables = userVariables
        self.supportedQualitiesByPlatform = supportedQualitiesByPlatform
    }
}

public struct ResolvedMediaSource: Equatable, Sendable {
    public let url: URL
    public let headers: [String: String]
    public let quality: AudioQuality
    public let contentLength: Int64?
    public var availableOffline: Bool {
        if url.isFileURL { return !["m3u8", "m3u"].contains(url.pathExtension.lowercased()) }
        return isLocalFile && resolverId == SystemMusicLibraryBridge.sourceId && url.scheme?.lowercased() == "ipod-library"
    }
    public let isLocalFile: Bool
    public let resolverId: String

    public init(
        url: URL,
        headers: [String: String] = [:],
        quality: AudioQuality,
        contentLength: Int64? = nil,
        isLocalFile: Bool = false,
        resolverId: String
    ) {
        self.url = url
        self.headers = headers
        self.quality = quality
        self.contentLength = contentLength
        self.isLocalFile = isLocalFile
        self.resolverId = resolverId
    }
}
