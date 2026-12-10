import Foundation

public final class QTPluginResolver: MediaURLResolver, @unchecked Sendable {
    public let resolverId: String
    public let metadata: PluginMetadata
    private let runtime: JSPluginContext
    private let declaredPlatformKeys: [PlatformCode: String]

    public var displayName: String { metadata.name }
    public var supportedQualitiesByPlatform: [PlatformCode: [AudioQuality]] {
        metadata.supportedQualitiesByPlatform
    }

    public init(
        pluginId: String,
        code: String,
        httpClient: any HTTPBridgeClient,
        timeoutSeconds: TimeInterval = 15
    ) async throws {
        self.resolverId = pluginId
        let ctx = try JSPluginContext(
            label: "qt.\(pluginId)",
            httpClient: httpClient,
            timeoutSeconds: timeoutSeconds
        )
        try ctx.loadBootstrap(named: "bootstrap-qt")
        try ctx.evaluateSync(code, sourceURL: "music-plugin:///\(pluginId).js")

        let infoJson = try ctx.callFunctionSync("__qtGetInfo", arguments: [])
        guard let data = infoJson.data(using: .utf8),
              let dict = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            throw PluginError.invalidScript("QT 插件缺少有效 MusicPlugin.info")
        }

        let name = dict["name"] as? String ?? pluginId
        let version = dict["version"] as? String ?? "1.0.0"
        let description = dict["description"] as? String
        let rawSupport = dict["support"] as? [String] ?? []

        let defaultQualities: [AudioQuality] = [.q128k, .q320k, .flac, .flac24bit, .hires, .atmos, .master]
        var supported: [PlatformCode: [AudioQuality]] = [:]
        var declaredKeys: [PlatformCode: String] = [:]
        for item in rawSupport {
            let normalized = PlatformCode.normalize(item)
            supported[normalized] = defaultQualities
            declaredKeys[normalized] = item
        }

        guard !supported.isEmpty else {
            throw PluginError.invalidScript("QT 插件未声明任何支持平台 (support)")
        }

        self.declaredPlatformKeys = declaredKeys
        self.metadata = PluginMetadata(
            id: pluginId,
            name: name,
            version: version,
            author: nil,
            description: description,
            protocolKind: .qtPlugin,
            supportedQualitiesByPlatform: supported
        )
        self.runtime = ctx
    }

    public func recentLogs() -> [PluginLogEntry] {
        runtime.recentLogs()
    }

    public func resolveURL(platform: PlatformCode, track: Track, quality: AudioQuality) async throws -> ResolvedMediaSource {
        let sourceKey = declaredPlatformKeys[platform] ?? platform.code
        let result = try await runtime.callAsyncFunction(
            "__qtResolve",
            argumentsPrefix: [sourceKey, track.resolverSongId, quality.rawValue]
        )

        guard let urlStr = result.stringValue,
              let url = URL(string: urlStr),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https" else {
            throw PluginError.invalidResponse("QT 插件未返回有效 HTTP(S) 音频链接")
        }

        return ResolvedMediaSource(
            url: url,
            headers: [:],
            quality: quality,
            contentLength: nil,
            isLocalFile: false,
            resolverId: resolverId
        )
    }
}
